/* eslint-disable unicorn/no-null -- the API contract sends null for absent values. */
import { afterEach, describe, expect, it, vi } from 'vitest';
import { fireEvent, render, screen, waitFor, within } from '@testing-library/preact';
import { http, HttpResponse } from 'msw';
import { COPY } from '../journey/copy';
import { requestFeedCreation } from '../feeds/feedsService';
import { CustomizeWorkspace } from '../customize';
import { server } from './mocks/server';

const URL_UNDER_CUSTOMIZE = 'https://example.com/articles';

const candidates = {
  items: [{ selector: 'article', enhance: true, sample: 'First' }],
  title: [{ selector: 'h2', sample: 'First' }],
  link: [{ selector: 'a', sample: '' }],
  published: [],
};

const autoPreview = {
  item_count: 1,
  sample_items: [{ title: 'First post', url: 'https://example.com/1', published_at: null }],
  failure_kind: null,
  quality_report: null,
  validation_issues: null,
};

interface Stubs {
  issues?: object[];
  preview?: object;
  suggest?: object | 'fail';
  sponsored?: number;
  strategies?: string[];
}

function stub({
  issues = [],
  preview,
  suggest = candidates,
  sponsored = 0,
  strategies = ['faraday'],
}: Stubs = {}) {
  const previews: Record<string, unknown>[] = [];
  const calls = { suggest: 0 };
  server.use(
    http.get('/api/v1/strategies', () =>
      HttpResponse.json({
        success: true,
        data: { strategies: strategies.map((id) => ({ id, name: id, display_name: id })) },
        meta: { total: strategies.length },
      })
    ),
    http.post('/api/v1/feeds/suggestions', () => {
      calls.suggest += 1;
      return suggest === 'fail'
        ? HttpResponse.json(
            { success: false, error: { kind: 'server', message: 'Upstream page timed out' } },
            { status: 504 }
          )
        : HttpResponse.json({
            success: true,
            data: { candidates: suggest, strategy: 'faraday', admission_drops: { sponsored } },
          });
    }),
    http.post('/api/v1/feeds/validate', () =>
      HttpResponse.json({ success: true, data: { report: { success: issues.length === 0, issues } } })
    ),
    http.post('/api/v1/feeds/preview', async ({ request }) => {
      previews.push((await request.json()) as Record<string, unknown>);
      return HttpResponse.json({ success: true, data: preview ?? autoPreview });
    })
  );
  return Object.assign(previews, { calls });
}

const FEED = {
  id: 'feed-1',
  name: 'Example Feed',
  url: URL_UNDER_CUSTOMIZE,
  feed_token: 'feed-token',
  public_url: '/api/v1/feeds/feed-token',
  json_public_url: '/api/v1/feeds/feed-token.json',
  created_at: '2024-01-01T00:00:00Z',
  updated_at: '2024-01-01T00:00:00Z',
};
const JSON_ITEMS = Array.from({ length: 7 }, (_, index) => ({
  title: `Feed item ${index + 1}`,
  url: `https://example.com/items/${index + 1}`,
}));

/**
Serves the created feed's JSON Feed and counts its reads.
*/
function stubJsonFeed() {
  const calls = { json: 0 };
  server.use(
    http.get('/api/v1/feeds/feed-token.json', () => {
      calls.json += 1;
      return HttpResponse.json({ items: JSON_ITEMS });
    })
  );
  return calls;
}

const unload = () => {
  const event = new Event('beforeunload', { cancelable: true });
  dispatchEvent(event);
  return event.defaultPrevented;
};

// The action bar repeats the preview state for phones; these assertions are about the preview pane itself.
const previewPaneText = (text: string, options?: { exact: boolean }) =>
  within(document.querySelector('.workbench__preview') as HTMLElement).getByText(text, options);

const customizeToggle = () => screen.getByRole('button', { name: new RegExp(`^${COPY.customize}`) });

// A workspace with a feed starts on the result; the tests that edit open Customize from its disclosure row.
function renderWorkspace(overrides: Partial<Parameters<typeof CustomizeWorkspace>[0]> = {}, isOpened = true) {
  const onSave = vi.fn(async () => true);
  const onCancel = vi.fn();
  const onCreateAnother = vi.fn();
  const onAuthFailure = vi.fn();
  const view = render(
    <CustomizeWorkspace
      url={URL_UNDER_CUSTOMIZE}
      token="tok"
      isSaving={false}
      onSave={onSave}
      onCancel={onCancel}
      onCreateAnother={onCreateAnother}
      onAuthFailure={onAuthFailure}
      {...overrides}
    />
  );
  if (isOpened && overrides.feed) fireEvent.click(customizeToggle());
  return { onSave, onCancel, onAuthFailure, view };
}

const rateLimited = (seconds: string) => () =>
  HttpResponse.json(
    { success: false, error: { kind: 'server', message: 'Too many requests' } },
    { status: 429, headers: { 'Retry-After': seconds } }
  );
const badGateway = () => new HttpResponse('', { status: 502, headers: { 'Content-Type': 'text/plain' } });
const createButton = () => screen.getByRole('button', { name: COPY.createFeed });
// Past the typing pause, so a debounced preview starts; tests that call it use fake timers.
const pastTypingPause = () => vi.advanceTimersByTimeAsync(1000);
const unfoldPick = () => fireEvent.click(screen.getByText(COPY.customizePickTitle));
const pickSwitch = () => screen.getByLabelText(COPY.customizePickSwitch);
// Unfolds "Choose items" and turns on the person's own selectors.
const openPick = () => {
  unfoldPick();
  fireEvent.click(pickSwitch());
};
const keepSponsoredName = new RegExp(`^${COPY.customizeKeepSponsoredLabel()}`);
const keepSponsored = () => screen.getByRole('checkbox', { name: keepSponsoredName });
/**
Opens "Choose items" so suggestions load, then folds back to the automatic feed.
*/
const loadSuggestions = async () => {
  openPick();
  await screen.findByLabelText(COPY.customizeItemsLabel);
  fireEvent.click(pickSwitch());
  await waitFor(() => expect(screen.queryByLabelText(COPY.customizeItemsLabel)).not.toBeInTheDocument());
};

const copyButton = () => screen.getByRole('button', { name: COPY.copyFeedUrl });
const updateButton = () => screen.getByRole('button', { name: COPY.updateFeedUrl });
const rejectTimeZone = (issues: unknown[]) =>
  server.use(
    http.post('/api/v1/feeds/preview', async ({ request }) => {
      const body = (await request.json()) as { channel?: { time_zone?: string } };
      return body.channel?.time_zone === 'Mars/Olympus'
        ? HttpResponse.json(
            { success: false, error: { kind: 'input', message: 'whole report', issues } },
            { status: 400 }
          )
        : HttpResponse.json({ success: true, data: autoPreview });
    })
  );
const sendTimeZone = async () => {
  renderWorkspace();
  await screen.findByText('First post');
  const timeZone = screen.getByLabelText(COPY.customizeTimeZoneLabel);
  fireEvent.input(timeZone, { target: { value: 'Mars/Olympus' } });
  fireEvent.keyDown(timeZone, { key: 'Enter' });
  await pastTypingPause();
  return timeZone;
};

describe('CustomizeWorkspace', () => {
  afterEach(() => {
    vi.useRealTimers();
    sessionStorage.clear();
  });

  it('opens on the automatic feed, and previews and creates it without selectors or a strategy', async () => {
    const previews = stub();
    const { onSave } = renderWorkspace();

    expect(await screen.findByText('First post')).toBeInTheDocument();
    expect(previews).toHaveLength(1);
    // An untouched feed keeps core's automatic fetch, and nothing asks for suggestions yet.
    expect(previews[0]).toEqual({ url: URL_UNDER_CUSTOMIZE });
    expect(previews.calls.suggest).toBe(0);

    await waitFor(() => expect(createButton()).toBeEnabled());
    fireEvent.click(createButton());
    expect(onSave).toHaveBeenCalledWith({});
  });

  it('sends the hide filter and channel options to preview and to create, identically', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const previews = stub();
    const created: unknown[] = [];
    server.use(
      http.post('/api/v1/feeds', async ({ request }) => {
        created.push(await request.json());
        return HttpResponse.json({ success: true, data: { feed: {} } }, { status: 201 });
      })
    );
    renderWorkspace({
      onSave: async (options) => {
        try {
          await requestFeedCreation(URL_UNDER_CUSTOMIZE, 'tok', options);
        } catch {
          // The body is what this test checks; the stubbed feed record need not parse.
        }
        return true;
      },
    });
    await screen.findByText('First post');

    fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), {
      target: { value: 'Anzeige, heise+' },
    });
    fireEvent.input(screen.getByLabelText(COPY.customizeHideLinkLabel), { target: { value: '/plus/' } });
    // Comboboxes write to the draft on Enter, so half-typed text never previews.
    for (const [label, value] of [
      [COPY.customizeLanguageLabel, 'de'],
      [COPY.customizeTimeZoneLabel, 'Europe/Berlin'],
    ]) {
      const field = screen.getByLabelText(label);
      fireEvent.input(field, { target: { value } });
      fireEvent.keyDown(field, { key: 'Enter' });
    }

    await pastTypingPause();
    await waitFor(() => expect(previews).toHaveLength(2));
    await waitFor(() => expect(createButton()).toBeEnabled());
    fireEvent.click(createButton());
    await waitFor(() => expect(created).toHaveLength(1));

    expect(previews[1]).toEqual({
      url: URL_UNDER_CUSTOMIZE,
      filters: {
        exclude: [
          { field: 'title', contains: 'Anzeige' },
          { field: 'title', contains: 'heise+' },
          { field: 'url', contains: '/plus/' },
        ],
      },
      channel: { language: 'de', time_zone: 'Europe/Berlin' },
    });
    expect(created[0]).toEqual(previews[1]);
  });

  it('coalesces a burst of edits into one preview', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const previews = stub();
    renderWorkspace();
    await screen.findByText('First post');

    const field = screen.getByLabelText(COPY.customizeHideTitleLabel);
    for (const value of ['A', 'An', 'Anz', 'Anzeige']) {
      fireEvent.input(field, { target: { value } });
      await vi.advanceTimersByTimeAsync(300);
    }
    expect(previews).toHaveLength(1);

    await vi.advanceTimersByTimeAsync(5000);
    await waitFor(() => expect(previews).toHaveLength(2));
    expect(previews[1]).toHaveProperty('filters.exclude', [{ field: 'title', contains: 'Anzeige' }]);
  });

  describe('with the preview creating the feed already ran', () => {
    const created = {
      item_count: 1,
      sample_items: [
        { title: 'Created post', url: 'https://example.com/c', published_at: null, excerpt: null },
      ],
      quality_report: { warnings: [], metrics: { item_count: 1 } },
      failure_kind: null,
      validation_issues: null,
      failure: null,
      dom_outline: [],
    };

    it('says so above the items when core rates the created feed poor', () => {
      stub();
      renderWorkspace({ feed: { ...FEED, preview: { ...created, looks_poor: true } } });

      expect(screen.getByText(COPY.feedLooksPoor).closest('[role="status"]')).toBeInTheDocument();
      expect(screen.getByText('Created post')).toBeInTheDocument();
    });

    it('hides the poor-feed notice once the draft is edited', () => {
      stub();
      renderWorkspace({ feed: { ...FEED, preview: { ...created, looks_poor: true } } });
      expect(screen.getByText(COPY.feedLooksPoor)).toBeInTheDocument();

      fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });

      expect(screen.queryByText(COPY.feedLooksPoor)).not.toBeInTheDocument();
    });

    it.each([false, undefined])('shows no poor-feed notice when looks_poor is %s', (looksPoor) => {
      stub();
      renderWorkspace({ feed: { ...FEED, preview: { ...created, looks_poor: looksPoor } } });

      expect(screen.queryByText(COPY.feedLooksPoor)).not.toBeInTheDocument();
    });

    it('shows it at once and sends no preview or feed read until an option changes', async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      const previews = stub();
      const feedReads = stubJsonFeed();
      renderWorkspace({ feed: { ...FEED, preview: created } });

      expect(screen.getByText('Created post')).toBeInTheDocument();
      expect(screen.queryByText(COPY.previewChecking)).not.toBeInTheDocument();
      await vi.advanceTimersByTimeAsync(2000);
      expect(previews).toHaveLength(0);
      expect(feedReads.json).toBe(0);

      fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });
      // The first live request still waits for a typing pause.
      await vi.advanceTimersByTimeAsync(300);
      expect(previews).toHaveLength(0);
      await vi.advanceTimersByTimeAsync(1000);
      await waitFor(() => expect(previews).toHaveLength(1));
      expect(previews[0]).toHaveProperty('filters.exclude', [{ field: 'title', contains: 'Anzeige' }]);
    });

    it('lets the person save the shown feed options after returning to them without a request', async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      const previews = stub();
      renderWorkspace({ feed: { ...FEED, preview: created } });

      const field = screen.getByLabelText(COPY.customizeHideTitleLabel);
      fireEvent.input(field, { target: { value: 'Anzeige' } });
      await pastTypingPause();
      await waitFor(() => expect(previews).toHaveLength(1));
      fireEvent.input(field, { target: { value: '' } });
      await pastTypingPause();

      expect(screen.getByText('Created post')).toBeInTheDocument();
      expect(previews).toHaveLength(1);
    });

    it('requests the first preview itself when create sent the items alone', async () => {
      const previews = stub();
      const itemsOnly = { ...created, quality_report: undefined };
      renderWorkspace({ feed: { ...FEED, preview: itemsOnly } });

      expect(await screen.findByText('First post')).toBeInTheDocument();
      expect(previews).toHaveLength(1);
    });
  });

  it('reuses a preview already shown when the options return to it', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const previews = stub();
    renderWorkspace();
    await screen.findByText('First post');

    const field = screen.getByLabelText(COPY.customizeHideTitleLabel);
    fireEvent.input(field, { target: { value: 'Anzeige' } });
    await pastTypingPause();
    await waitFor(() => expect(previews).toHaveLength(2));
    fireEvent.input(field, { target: { value: '' } });
    await pastTypingPause();

    await waitFor(() => expect(createButton()).toBeEnabled());
    expect(previews).toHaveLength(2);
  });

  it('offers keep sponsored from the start, counts hidden items once suggestions load, and hides it with selectors', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const previews = stub({ sponsored: 2 });
    renderWorkspace();
    await screen.findByText('First post');
    // The sponsored count arrives with the suggestions, which wait until the person picks; the option does not.
    expect(keepSponsored()).not.toBeChecked();
    expect(keepSponsored()).toHaveAccessibleName(COPY.customizeKeepSponsoredLabel());
    await loadSuggestions();

    expect(keepSponsored()).toHaveAccessibleName(COPY.customizeKeepSponsoredLabel(2));
    fireEvent.click(keepSponsored());
    // Kept items are no longer hidden, so the count goes away.
    expect(keepSponsored()).toHaveAccessibleName(COPY.customizeKeepSponsoredLabel());
    await pastTypingPause();
    await waitFor(() =>
      expect(previews.at(-1)).toMatchObject({ auto_source: { cleanup: { keep_sponsored: true } } })
    );

    fireEvent.click(pickSwitch());
    expect(await screen.findByLabelText(COPY.customizeItemsLabel)).toHaveValue('article');
    expect(screen.queryByRole('checkbox', { name: keepSponsoredName })).not.toBeInTheDocument();
    await pastTypingPause();
    await waitFor(() => expect(previews.at(-1)).toHaveProperty('selectors.items.selector', 'article'));
    expect(previews.at(-1)).not.toHaveProperty('auto_source');
  });

  it('shows no count when suggestions report nothing hidden', async () => {
    stub({ sponsored: 0 });
    renderWorkspace();
    await screen.findByText('First post');
    await loadSuggestions();

    expect(keepSponsored()).toHaveAccessibleName(COPY.customizeKeepSponsoredLabel());
  });

  it('sends keep sponsored when ticked before suggestions load', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const previews = stub({ sponsored: 2 });
    renderWorkspace();
    await screen.findByText('First post');

    fireEvent.click(keepSponsored());
    await pastTypingPause();
    await waitFor(() =>
      expect(previews.at(-1)).toMatchObject({ auto_source: { cleanup: { keep_sponsored: true } } })
    );
  });

  it('says why when there is nothing to pick, and keeps the automatic feed creatable', async () => {
    stub({ suggest: { items: [], title: [], link: [], published: [] } });
    const { onSave } = renderWorkspace();

    openPick();
    expect(await screen.findByText(COPY.customizeNoSuggestions)).toBeInTheDocument();
    expect(await screen.findByLabelText(COPY.customizeItemsLabel)).toHaveRole('textbox');
    expect(await screen.findByText('First post')).toBeInTheDocument();
    await waitFor(() => expect(createButton()).toBeEnabled());
    fireEvent.click(createButton());
    expect(onSave).toHaveBeenCalledWith({});
  });

  it('seeds the item when suggestions arrive while "Pick items yourself" is open', async () => {
    stub();
    const { promise: gate, resolve: release } = Promise.withResolvers<void>();
    server.use(
      http.post('/api/v1/feeds/suggestions', async () => {
        await gate;
        return HttpResponse.json({
          success: true,
          data: { candidates, strategy: 'faraday', admission_drops: {} },
        });
      })
    );
    renderWorkspace();
    openPick();
    release();

    expect(await screen.findByLabelText(COPY.customizeItemsLabel)).toHaveValue('article');
  });

  it('stops previewing after a rate-limited preview until Try again', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const previews = stub();
    server.use(
      http.post(
        '/api/v1/feeds/preview',
        async ({ request }) => {
          previews.push((await request.json()) as Record<string, unknown>);
          return HttpResponse.json(
            { success: false, error: { kind: 'server', message: 'Too many requests' } },
            { status: 429, headers: { 'Retry-After': '9' } }
          );
        },
        { once: true }
      )
    );
    renderWorkspace();

    expect(await screen.findByText(COPY.customizeRateLimited(9))).toBeInTheDocument();
    fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });
    await vi.advanceTimersByTimeAsync(3000);
    expect(previews).toHaveLength(1);

    fireEvent.click(screen.getByRole('button', { name: COPY.tryAgain }));
    await vi.advanceTimersByTimeAsync(3000);
    await waitFor(() => expect(previews).toHaveLength(2));
    expect(await screen.findByText('First post')).toBeInTheDocument();
  });

  it('keeps the automatic preview when suggestions fail, showing the server message', async () => {
    stub({ suggest: 'fail' });
    renderWorkspace();
    openPick();

    expect(await screen.findByText('Upstream page timed out')).toBeInTheDocument();
    expect(await screen.findByText('First post')).toBeInTheDocument();
  });

  it('names the wait on a rate limit and retries suggestions on request', async () => {
    const previews = stub();
    server.use(
      http.post(
        '/api/v1/feeds/suggestions',
        () =>
          HttpResponse.json(
            { success: false, error: { kind: 'server', message: 'Too many requests' } },
            { status: 429, headers: { 'Retry-After': '17' } }
          ),
        { once: true }
      )
    );
    renderWorkspace();
    openPick();

    expect(await screen.findByText(COPY.customizeRateLimited(17))).toBeInTheDocument();
    expect(await screen.findByText('First post')).toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: COPY.tryAgain }));
    await waitFor(() => expect(previews.calls.suggest).toBe(1));
    await waitFor(() => expect(screen.queryByText(COPY.customizeRateLimited(17))).not.toBeInTheDocument());
  });

  it('previews the automatic feed without asking for suggestions until "Pick items yourself" opens', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const previews = stub();
    renderWorkspace();

    expect(await screen.findByText('First post')).toBeInTheDocument();
    fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });
    await pastTypingPause();
    await waitFor(() => expect(previews).toHaveLength(2));
    expect(previews.calls.suggest).toBe(0);

    openPick();
    await waitFor(() => expect(previews.calls.suggest).toBe(1));
  });

  it('stays on the automatic feed when nothing is suggested, and leaves the page outline unrendered', async () => {
    const previews = stub();
    server.use(
      http.post('/api/v1/feeds/suggestions', () =>
        HttpResponse.json({
          success: true,
          data: {
            candidates: { items: [], title: [], link: [], published: [] },
            admission_drops: {},
            dom_outline: [{ selector: 'article.teaser', count: 15, sample: 'Outline sample text' }],
          },
        })
      )
    );
    renderWorkspace();

    expect(await screen.findByText('First post')).toBeInTheDocument();
    openPick();
    expect(await screen.findByText(COPY.customizeNoSuggestions)).toBeInTheDocument();
    expect(screen.queryByText(/Outline sample text|article\.teaser/)).not.toBeInTheDocument();
    expect(previews[0]).toEqual({ url: URL_UNDER_CUSTOMIZE });
    expect(screen.queryByRole('alert')).not.toBeInTheDocument();
  });

  it('shows one card when suggestions and preview fail for the same reason', async () => {
    stub();
    server.use(
      http.post('/api/v1/feeds/suggestions', badGateway),
      http.post('/api/v1/feeds/preview', badGateway)
    );
    renderWorkspace();
    openPick();

    expect(await screen.findByText(COPY.customizeSuggestFailed)).toBeInTheDocument();
    await waitFor(() => expect(screen.getAllByText(COPY.customizeServerFailed(502))).toHaveLength(1));
    expect(screen.queryByText(COPY.customizeOffline)).not.toBeInTheDocument();
  });

  it("recommends the site's own feed as a highlighted notice, not a problem", async () => {
    stub({
      preview: {
        ...autoPreview,
        quality_report: { warnings: ['native_feed_present'], native_feed: 'https://example.com/feed.xml' },
      },
    });
    renderWorkspace();

    const notice = await screen.findByText(COPY.customizeWarnNativeFeed);
    expect(notice.closest('li')).toHaveClass('customize-warning--native');
    expect(screen.getByRole('link', { name: COPY.customizeNativeFeedLink })).toHaveAttribute(
      'href',
      'https://example.com/feed.xml'
    );
  });

  it('shows one card naming the longer wait when suggestions and preview are both rate-limited', async () => {
    stub();
    server.use(
      http.post('/api/v1/feeds/suggestions', rateLimited('12')),
      http.post('/api/v1/feeds/preview', rateLimited('30'))
    );
    renderWorkspace();
    openPick();

    expect(await screen.findByText(COPY.customizeRateLimited(30))).toBeInTheDocument();
    expect(screen.queryByText(COPY.customizeRateLimited(12))).not.toBeInTheDocument();
    expect(screen.getAllByRole('button', { name: COPY.tryAgain })).toHaveLength(1);
  });

  it('shows warnings above the preview, links each to its control, and asks for Create anyway', async () => {
    stub({
      preview: {
        ...autoPreview,
        item_count: 2,
        quality_report: { warnings: ['items_without_url'], metrics: { items_without_url: 1 } },
      },
    });
    const { onSave } = renderWorkspace();

    expect(await screen.findByText(COPY.customizeWarnNoUrl)).toBeInTheDocument();
    expect(await screen.findByRole('button', { name: COPY.customizeCreateAnyway })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: COPY.createFeed })).not.toBeInTheDocument();

    // On the automatic feed, Show unfolds "Choose items" onto its switch and leaves the draft alone.
    const show = () =>
      screen.getByRole('button', { name: COPY.customizeWarnShowLabel(COPY.customizeWarnNoUrl) });
    expect(show()).toHaveTextContent(COPY.customizeWarnShow);
    fireEvent.click(show());
    await waitFor(() => expect(pickSwitch()).toHaveFocus());
    expect(pickSwitch()).not.toBeChecked();
    expect(screen.getByText(COPY.customizePickTitle).closest('details')).toHaveAttribute('open');
    expect(screen.queryByLabelText(COPY.customizeLinkLabel)).not.toBeInTheDocument();

    const anyway = screen.getByRole('button', { name: COPY.customizeCreateAnyway });
    await waitFor(() => expect(anyway).toBeEnabled());
    fireEvent.click(anyway);
    expect(onSave).toHaveBeenCalledWith({});

    // With selectors on, Show reaches the link control itself.
    fireEvent.click(pickSwitch());
    await screen.findByLabelText(COPY.customizeLinkLabel);
    fireEvent.click(show());
    await waitFor(() => expect(screen.getByLabelText(COPY.customizeLinkLabel)).toHaveFocus());
  });

  it('repeats the preview state in the action bar, and warns before the page unloads with unsaved edits', async () => {
    stub({ preview: { ...autoPreview, item_count: 3 } });
    renderWorkspace({ feed: FEED });
    await waitFor(() =>
      expect(document.querySelector('.workbench__actions')).toHaveTextContent(COPY.previewItemCount(1, 3))
    );

    expect(document.querySelector('.customize-feedback')).toHaveAttribute('aria-hidden', 'true');
    expect(unload()).toBe(false);

    fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'ad' } });
    fireEvent.keyDown(screen.getByLabelText(COPY.customizeHideTitleLabel), { key: 'Enter' });
    expect(await screen.findByText(COPY.unsavedChanges)).toBeInTheDocument();
    expect(unload()).toBe(true);

    fireEvent.click(screen.getByRole('button', { name: COPY.discardChanges }));
    expect(unload()).toBe(false);
  });

  it('shows a failed preview in the action bar', async () => {
    stub({ suggest: 'fail' });
    server.use(
      http.post('/api/v1/feeds/preview', () =>
        HttpResponse.json({ success: false, error: { kind: 'server', message: 'nope' } }, { status: 500 })
      )
    );
    renderWorkspace();
    await waitFor(() =>
      expect(document.querySelector('.customize-feedback')).toHaveTextContent(COPY.customizePreviewFailed)
    );
  });

  describe('kept unsaved edits', () => {
    const draftKey = 'html2rss_customize_draft:feed-token';
    const keep = (draft: object, version = 1) =>
      sessionStorage.setItem(draftKey, JSON.stringify({ version, draft }));

    it('keeps edits per feed while dirty and restores them, reopening Customize with focus on the first field', async () => {
      stub();
      const first = renderWorkspace({ feed: FEED });
      const hide = screen.getByLabelText(COPY.customizeHideTitleLabel);
      fireEvent.input(hide, { target: { value: 'ad' } });
      fireEvent.keyDown(hide, { key: 'Enter' });
      await screen.findByText(COPY.unsavedChanges);
      expect(JSON.parse(sessionStorage.getItem(draftKey) ?? '{}')).toMatchObject({
        version: 1,
        draft: { hideTitle: expect.stringContaining('ad') },
      });
      first.view.unmount();

      renderWorkspace({ feed: FEED }, false);
      // Customize is open from the first render: no result state, no Copy button, nothing to flash.
      expect(screen.queryByRole('button', { name: COPY.copyFeedUrl })).not.toBeInTheDocument();
      expect(screen.getByText('ad')).toBeInTheDocument();
      expect(screen.getByText(COPY.unsavedChanges)).toBeInTheDocument();
      await waitFor(() => expect(screen.getByLabelText(COPY.customizeHideTitleLabel)).toHaveFocus());
    });

    it('drops the kept edits after Update', async () => {
      stub();
      keep({ hideTitle: 'ad, ' });
      const { onSave } = renderWorkspace({ feed: FEED }, false);
      await screen.findByText('ad');
      await waitFor(() => expect(updateButton()).toBeEnabled());
      fireEvent.click(updateButton());
      await waitFor(() => expect(onSave).toHaveBeenCalled());
      await waitFor(() => expect(sessionStorage.getItem(draftKey)).toBeNull());
    });

    it('drops the kept edits on Discard', async () => {
      stub();
      keep({ hideTitle: 'promo, ' });
      renderWorkspace({ feed: FEED }, false);
      expect(await screen.findByText('promo')).toBeInTheDocument();
      fireEvent.click(screen.getByRole('button', { name: COPY.discardChanges }));
      expect(sessionStorage.getItem(draftKey)).toBeNull();
    });

    it.each([
      ['corrupt JSON', () => sessionStorage.setItem(draftKey, '{nope')],
      ['a version mismatch', () => keep({ hideTitle: 'old, ' }, 99)],
      ['a missing version', () => sessionStorage.setItem(draftKey, JSON.stringify({ hideTitle: 'old, ' }))],
      [
        'a non-object draft',
        () => sessionStorage.setItem(draftKey, JSON.stringify({ version: 1, draft: 'x' })),
      ],
    ])('ignores %s and starts clean', async (_name, seed) => {
      stub();
      seed();
      renderWorkspace({ feed: FEED }, false);
      await screen.findByRole('button', { name: new RegExp(`^${COPY.customize}`) });
      expect(screen.queryByLabelText(COPY.customizeHideTitleLabel)).not.toBeInTheDocument();
    });

    it('restores a partial draft over the empty one, tolerating a non-object fields', async () => {
      stub();
      keep({ hideTitle: 'ad, ', fields: 'oops' });
      renderWorkspace({ feed: FEED }, false);
      expect(await screen.findByText('ad')).toBeInTheDocument();
    });

    it('keeps only known keys of the right type, with pages inside its range', async () => {
      stub();
      keep({
        hideTitle: 'ad, ',
        hideLink: 42,
        keepSponsored: 'yes',
        pick: 1,
        pages: 99,
        fields: { title: 5, link: 'a', extra: 'x' },
        unexpected: 'x',
      });
      renderWorkspace({ feed: FEED }, false);
      await screen.findByText('ad');
      const kept = JSON.parse(sessionStorage.getItem(draftKey) ?? '{}').draft;
      await waitFor(() =>
        expect(kept).toMatchObject({
          hideTitle: 'ad, ',
          hideLink: '',
          keepSponsored: false,
          pick: false,
          pages: 1,
          fields: { title: '', link: 'a', published: '' },
        })
      );
      expect(kept).not.toHaveProperty('unexpected');
      expect(kept.fields).not.toHaveProperty('extra');
    });

    it('opens on the result, with Copy focused, when the kept draft equals the saved options', async () => {
      stub();
      keep({ hideTitle: '' });
      renderWorkspace({ feed: FEED }, false);
      await waitFor(() => expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toHaveFocus());
      expect(screen.queryByLabelText(COPY.customizeHideTitleLabel)).not.toBeInTheDocument();
    });

    it('works when sessionStorage throws on read and write', async () => {
      stub();
      const broken = vi.spyOn(Storage.prototype, 'getItem').mockImplementation(() => {
        throw new Error('blocked');
      });
      const blockedWrite = vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
        throw new Error('full');
      });
      renderWorkspace({ feed: FEED });
      const hide = screen.getByLabelText(COPY.customizeHideTitleLabel);
      fireEvent.input(hide, { target: { value: 'ad' } });
      fireEvent.keyDown(hide, { key: 'Enter' });
      expect(await screen.findByText(COPY.unsavedChanges)).toBeInTheDocument();
      broken.mockRestore();
      blockedWrite.mockRestore();
    });
  });

  it('keeps the draft unchanged when Show unfolds the group, and keeps selectors when it folds', async () => {
    stub({ preview: { ...autoPreview, quality_report: { warnings: ['duplicate_urls'] } } });
    const { onSave } = renderWorkspace({ feed: FEED });
    await screen.findByText(COPY.customizeWarnDuplicateUrls);

    fireEvent.click(
      screen.getByRole('button', { name: COPY.customizeWarnShowLabel(COPY.customizeWarnDuplicateUrls) })
    );
    await waitFor(() => expect(pickSwitch()).toHaveFocus());
    expect(screen.queryByText(COPY.unsavedChanges)).not.toBeInTheDocument();

    fireEvent.click(pickSwitch());
    expect(await screen.findByLabelText(COPY.customizeItemsLabel)).toHaveValue('article');
    unfoldPick();
    expect(screen.getByText(COPY.customizePickTitle).closest('details')).not.toHaveAttribute('open');
    expect(pickSwitch()).toBeChecked();
    expect(screen.getByText(COPY.customizePickCustom('article'))).toBeInTheDocument();
    await waitFor(() => expect(updateButton()).toBeEnabled());
    fireEvent.click(updateButton());
    await waitFor(() =>
      expect(onSave).toHaveBeenCalledWith(expect.objectContaining({ selectors: expect.anything() }))
    );
  });

  it('offers a browser fetch only when the instance has it, and sends the pick on preview and create', async () => {
    const previews = stub({ strategies: ['faraday', 'botasaurus'] });
    const { onSave } = renderWorkspace();

    await screen.findByText('First post');
    fireEvent.click(await screen.findByRole('radio', { name: COPY.customizeFetchBrowser }));
    await waitFor(() => expect(previews).toHaveLength(2));
    expect(previews[1]).toEqual({ url: URL_UNDER_CUSTOMIZE, strategy: 'botasaurus' });
    await waitFor(() => expect(createButton()).toBeEnabled());
    fireEvent.click(createButton());
    expect(onSave).toHaveBeenCalledWith({ strategy: 'botasaurus' });
  });

  it('hides the fetch method when the instance has no browser', async () => {
    stub();
    renderWorkspace();
    await screen.findByText('First post');
    expect(screen.queryByRole('radiogroup', { name: COPY.customizeFetchLabel })).not.toBeInTheDocument();
  });

  it('sends selector-level toggles from "Pick items yourself"', async () => {
    const previews = stub();
    renderWorkspace();
    await screen.findByText('First post');
    openPick();

    fireEvent.input(await screen.findByLabelText(COPY.customizeItemsExcludeLabel), {
      target: { value: '.ad' },
    });
    fireEvent.change(screen.getByLabelText(COPY.customizePagesLabel), { target: { value: '3' } });
    fireEvent.click(screen.getByLabelText(new RegExp(COPY.customizeEnhanceLabel)));

    await waitFor(() =>
      expect(previews.at(-1)).toMatchObject({
        selectors: {
          items: { selector: 'article', enhance: false, exclude: '.ad', pagination: 3 },
          title: { selector: 'h2', extractor: 'text' },
          url: { selector: 'a', extractor: 'href' },
        },
      })
    );
  });

  it('places validation issues under their field and does not preview them', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const previews = stub({
      issues: [{ path: ['selectors', 'items', 'selector'], message: 'is not valid CSS' }],
    });
    renderWorkspace();
    await screen.findByText('First post');
    openPick();
    // Seeded selectors validate only after the typing pause, which would eat most of findBy's budget.
    await screen.findByLabelText(COPY.customizeItemsLabel);
    await pastTypingPause();

    expect(await screen.findByText('is not valid CSS')).toBeInTheDocument();
    expect(previews).toHaveLength(1);
    expect(createButton()).toBeDisabled();
    expect(previewPaneText(COPY.customizePreviewWaitsForFix)).toBeInTheDocument();
    expect(screen.queryByText(COPY.previewChecking)).not.toBeInTheDocument();
  });

  it('shows a plain next step instead of schema codes when nothing matches', async () => {
    stub({ preview: { ...autoPreview, item_count: 0, sample_items: [], failure_kind: 'min_items' } });
    renderWorkspace();

    await waitFor(() => previewPaneText(COPY.customizeFailureMinItems));
    expect(createButton()).toBeDisabled();
  });

  it('hands a rejected token to the caller instead of dead-ending', async () => {
    stub();
    server.use(
      http.post('/api/v1/feeds/preview', () =>
        HttpResponse.json(
          {
            success: false,
            error: { code: 'UNAUTHORIZED', message: 'nope', kind: 'auth', next_action: 'enter_token' },
          },
          { status: 401 }
        )
      )
    );
    const { onAuthFailure } = renderWorkspace();

    await waitFor(() => expect(onAuthFailure).toHaveBeenCalled());
  });

  it('never shows raw network text and offers to check again', async () => {
    stub();
    server.use(http.post('/api/v1/feeds/preview', () => HttpResponse.error(), { once: true }));
    renderWorkspace();

    expect(await screen.findByText(COPY.customizeOffline)).toBeInTheDocument();
    expect(screen.queryByText(/failed to fetch/i)).not.toBeInTheDocument();

    fireEvent.click(screen.getByRole('button', { name: COPY.tryAgain }));
    expect(await screen.findByText('First post')).toBeInTheDocument();
  });

  it('does not let a newer, unchecked draft be saved', async () => {
    stub();
    const { onSave } = renderWorkspace();
    await waitFor(() => expect(createButton()).toBeEnabled());

    fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });

    expect(createButton()).toBeDisabled();
    fireEvent.submit(document.querySelector('#customize-form')!);
    expect(onSave).not.toHaveBeenCalled();
    await waitFor(() => expect(createButton()).toBeEnabled());
  });

  it('surfaces a save failure and disables actions while saving', async () => {
    stub();
    renderWorkspace({ saveError: 'Could not save', isSaving: true });

    expect(screen.getByText('Could not save')).toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.creating })).toBeDisabled();
    expect(screen.getByRole('button', { name: COPY.back })).toBeDisabled();
  });

  it('goes back', () => {
    stub();
    const { onCancel } = renderWorkspace();

    fireEvent.click(screen.getByRole('button', { name: COPY.back }));
    expect(onCancel).toHaveBeenCalled();
  });

  describe('on a created feed', () => {
    it('focuses an enabled Copy while the preview is pending', async () => {
      stub();
      stubJsonFeed();
      const { promise: gate, resolve: release } = Promise.withResolvers<void>();
      server.use(
        http.post('/api/v1/feeds/preview', async () => {
          await gate;
          return HttpResponse.json({ success: true, data: autoPreview });
        })
      );
      renderWorkspace({ feed: FEED }, false);

      expect(await screen.findByText(COPY.previewChecking)).toBeInTheDocument();
      expect(copyButton()).toBeEnabled();
      expect(copyButton()).toHaveFocus();
      release();
      expect(await screen.findByText('First post')).toBeInTheDocument();
      expect(copyButton()).toHaveFocus();
    });

    it('keeps Copy focused and lists the feed items when the preview fails', async () => {
      stub();
      const calls = stubJsonFeed();
      server.use(http.post('/api/v1/feeds/preview', badGateway));
      renderWorkspace({ feed: FEED }, false);

      expect(await screen.findByText(COPY.customizeServerFailed(502))).toBeInTheDocument();
      expect(screen.getByRole('button', { name: COPY.tryAgain })).toBeInTheDocument();
      expect(await screen.findByText('Feed item 7')).toBeInTheDocument();
      expect(screen.getByText(COPY.previewItemCount(7))).toBeInTheDocument();
      expect(screen.getByText(COPY.previewChecksUnavailable)).toBeInTheDocument();
      expect(calls.json).toBe(1);
      expect(copyButton()).toBeEnabled();
      expect(copyButton()).toHaveFocus();
    });

    it('names the wait after a rate-limited preview and reads nothing else until Try again', async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      stub();
      const calls = stubJsonFeed();
      let previewRequests = 0;
      server.use(
        http.post('/api/v1/feeds/preview', () => {
          previewRequests += 1;
          return rateLimited('9')();
        })
      );
      renderWorkspace({ feed: FEED }, false);

      expect(await screen.findByText(COPY.customizeRateLimited(9))).toBeInTheDocument();
      await vi.advanceTimersByTimeAsync(5000);
      expect(previewRequests).toBe(1);
      expect(calls.json).toBe(0);
      expect(screen.queryByText(COPY.previewChecksUnavailable)).not.toBeInTheDocument();
      expect(copyButton()).toBeEnabled();
      expect(copyButton()).toHaveFocus();

      fireEvent.click(screen.getByRole('button', { name: COPY.tryAgain }));
      await waitFor(() => expect(previewRequests).toBe(2));
      expect(calls.json).toBe(0);
    });

    it('reads the items from one customize preview and never from the JSON feed', async () => {
      const previews = stub();
      const calls = stubJsonFeed();
      renderWorkspace({ feed: FEED });

      expect(await screen.findByText('First post')).toBeInTheDocument();
      expect(previews).toHaveLength(1);
      expect(calls.json).toBe(0);
      expect(previews.calls.suggest).toBe(0);
      expect(screen.queryByText(COPY.previewChecksUnavailable)).not.toBeInTheDocument();
    });

    it('shows the sample size against the whole feed when the server caps the sample', async () => {
      stub({ preview: { ...autoPreview, item_count: 240 } });
      renderWorkspace({ feed: FEED });

      expect(await waitFor(() => previewPaneText(COPY.previewItemCount(1, 240)))).toBeInTheDocument();
    });

    it('asks for suggestions only when "Pick items yourself" opens', async () => {
      const previews = stub();
      renderWorkspace({ feed: FEED });
      await screen.findByText('First post');
      expect(previews.calls.suggest).toBe(0);

      openPick();
      await waitFor(() => expect(previews.calls.suggest).toBe(1));
      expect(await screen.findByLabelText(COPY.customizeItemsLabel)).toHaveValue('article');
    });

    it('marks unsaved edits and updates the feed URL with exactly the previewed options', async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      const previews = stub();
      const { onSave, view } = renderWorkspace({ feed: FEED });
      await screen.findByText('First post');
      expect(updateButton()).toBeDisabled();
      expect(screen.queryByText(COPY.unsavedChanges)).not.toBeInTheDocument();
      expect(screen.queryByRole('button', { name: COPY.back })).not.toBeInTheDocument();

      fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });
      expect(screen.getByText(COPY.unsavedChanges)).toBeInTheDocument();
      await pastTypingPause();
      await waitFor(() => expect(updateButton()).toBeEnabled());
      fireEvent.click(updateButton());

      await waitFor(() =>
        expect(onSave).toHaveBeenCalledWith(previews.at(-1) && { filters: previews.at(-1)!.filters })
      );
      await waitFor(() => expect(screen.queryByText(COPY.unsavedChanges)).not.toBeInTheDocument());
      // The app swaps in the new feed; its token closes Customize and the result says the old link still works.
      view.rerender(
        <CustomizeWorkspace
          url={URL_UNDER_CUSTOMIZE}
          token="tok"
          feed={{ ...FEED, feed_token: 'next-token' }}
          isSaving={false}
          onSave={onSave}
          onCancel={vi.fn()}
          onCreateAnother={vi.fn()}
          onAuthFailure={vi.fn()}
        />
      );
      expect(await screen.findByText(COPY.feedUrlUpdated)).toBeInTheDocument();
      expect(screen.queryByLabelText(COPY.customizeHideTitleLabel)).not.toBeInTheDocument();
    });

    it('keeps the edit unsaved when the update fails', async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      stub();
      renderWorkspace({ feed: FEED, onSave: async () => false, saveError: 'Disk full' });
      await screen.findByText('First post');

      fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });
      await pastTypingPause();
      await waitFor(() => expect(updateButton()).toBeEnabled());
      fireEvent.click(updateButton());

      expect(screen.getByText('Disk full')).toBeInTheDocument();
      await waitFor(() => expect(screen.getByText(COPY.unsavedChanges)).toBeInTheDocument());
      expect(screen.queryByText(COPY.feedUrlUpdated)).not.toBeInTheDocument();
    });

    it('asks for Update anyway in the secondary style when the preview has a severe warning', async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      stub({
        preview: {
          ...autoPreview,
          item_count: 2,
          quality_report: { warnings: ['items_without_url'], metrics: { items_without_url: 1 } },
        },
      });
      renderWorkspace({ feed: FEED });
      await screen.findByText(COPY.customizeWarnNoUrl);

      fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });
      await pastTypingPause();
      const anyway = await screen.findByRole('button', { name: COPY.updateAnyway });
      await waitFor(() => expect(anyway).toBeEnabled());
      expect(anyway).not.toHaveClass('btn--primary');
      expect(screen.queryByRole('button', { name: COPY.updateFeedUrl })).not.toBeInTheDocument();
    });

    it('summarizes the current settings on the collapsed Customize row', () => {
      stub();
      renderWorkspace({ feed: FEED }, false);

      expect(customizeToggle()).toHaveAttribute('aria-expanded', 'false');
      expect(customizeToggle()).toHaveTextContent(
        `${COPY.customizeAutomaticItems} · ${COPY.customizeFetchDefaultSummary} · ${COPY.customizeAutoLanguage}`
      );
      expect(screen.queryByLabelText(COPY.customizeHideTitleLabel)).not.toBeInTheDocument();
    });

    it('names an active filter and the sponsored choice on the row once they differ from the default', async () => {
      vi.useFakeTimers({ shouldAdvanceTime: true });
      stub();
      const { onSave, view } = renderWorkspace({ feed: FEED });
      await screen.findByText('First post');

      fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), {
        target: { value: 'Anzeige, heise' },
      });
      fireEvent.click(keepSponsored());
      await pastTypingPause();
      await waitFor(() => expect(updateButton()).toBeEnabled());
      fireEvent.click(updateButton());
      await waitFor(() => expect(onSave).toHaveBeenCalled());
      view.rerender(
        <CustomizeWorkspace
          url={URL_UNDER_CUSTOMIZE}
          token="tok"
          feed={{ ...FEED, feed_token: 'next-token' }}
          isSaving={false}
          onSave={onSave}
          onCancel={vi.fn()}
          onCreateAnother={vi.fn()}
          onAuthFailure={vi.fn()}
        />
      );

      await waitFor(() => expect(customizeToggle()).toHaveAttribute('aria-expanded', 'false'));
      expect(customizeToggle()).toHaveTextContent(
        [
          COPY.customizeAutomaticItems,
          COPY.customizeFilterSummary(2),
          COPY.customizeKeepSponsoredSummary,
          COPY.customizeFetchDefaultSummary,
          COPY.customizeAutoLanguage,
        ].join(' · ')
      );
    });

    it('offers Create another feed instead of Back', () => {
      stub();
      const onCreateAnother = vi.fn();
      renderWorkspace({ feed: FEED, onCreateAnother }, false);

      fireEvent.click(screen.getByRole('button', { name: COPY.createAnother }));
      expect(onCreateAnother).toHaveBeenCalled();
    });
  });
  it('folds two or more checks behind one summary line and shows a single one inline', async () => {
    stub({
      preview: {
        ...autoPreview,
        quality_report: {
          warnings: ['short_titles', 'duplicate_urls', 'native_feed_present'],
          metrics: { excluded_items: 3 },
        },
      },
    });
    renderWorkspace();

    const toggle = await screen.findByRole('button', {
      name: `${COPY.customizeIssueCount(2)} · ${COPY.customizeNoteCount(1)}`,
    });
    expect(previewPaneText(COPY.previewHidden(3), { exact: false })).toBeInTheDocument();
    expect(toggle).toHaveAttribute('aria-expanded', 'false');
    expect(screen.getByText(COPY.customizeWarnShortTitles)).not.toBeVisible();
    fireEvent.click(toggle);
    expect(toggle).toHaveAttribute('aria-expanded', 'true');
    expect(screen.getByText(COPY.customizeWarnShortTitles)).toBeVisible();
  });

  it('shows a single check inline, expanded, without a summary toggle', async () => {
    stub({ preview: { ...autoPreview, quality_report: { warnings: ['short_titles'] } } });
    renderWorkspace();

    expect(await screen.findByText(COPY.customizeWarnShortTitles)).toBeVisible();
    expect(document.querySelector('.customize-diagnostics__toggle')).toBeNull();
    fireEvent.click(
      screen.getByRole('button', { name: COPY.customizeWarnShowLabel(COPY.customizeWarnShortTitles) })
    );
    await waitFor(() => expect(screen.getByLabelText(COPY.customizeHideTitleLabel)).toHaveFocus());
  });

  it("applies core's suggested patch to the draft, which previews again without enhance", async () => {
    const summary = 'Turn off enhance: it adds nothing the item selectors miss.';
    const previews = stub({
      preview: {
        ...autoPreview,
        quality_report: {
          warnings: ['enhance_no_op'],
          suggestions: { enhance_no_op: [{ patch: { selectors: { items: { enhance: false } } }, summary }] },
        },
      },
    });
    renderWorkspace();
    openPick();
    await waitFor(() => expect(previews.at(-1)).toHaveProperty('selectors.items.enhance', true));
    // Web words the fix; core's summary is the fallback for codes web has no copy for.
    expect(await screen.findByText(COPY.customizeFixEnhanceNoOp)).toBeVisible();
    expect(screen.queryByText(summary)).toBeNull();

    fireEvent.click(
      await screen.findByRole('button', { name: COPY.customizeWarnApplyLabel(COPY.customizeWarnEnhanceNoOp) })
    );
    expect(screen.getByLabelText(new RegExp(COPY.customizeEnhanceLabel))).not.toBeChecked();
    await waitFor(() => expect(previews.at(-1)).toHaveProperty('selectors.items.enhance', false));
  });

  it("shows core's summary for a fix to a warning web has no copy for", async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    const summary = 'Core words for a new fix.';
    stub({
      preview: {
        ...autoPreview,
        quality_report: {
          warnings: ['something_new'],
          suggestions: { something_new: [{ patch: { selectors: { items: { enhance: false } } }, summary }] },
        },
      },
    });
    renderWorkspace();
    openPick();
    await pastTypingPause();
    expect(await screen.findByText(summary)).toBeVisible();
    expect(
      screen.getByRole('button', { name: COPY.customizeWarnApplyLabel(COPY.customizeWarnUnknown) })
    ).toBeVisible();
  });

  it('offers Show, not Apply, for a warning core sends no fix for', async () => {
    stub({ preview: { ...autoPreview, quality_report: { warnings: ['enhance_no_op'] } } });
    renderWorkspace();
    await screen.findByText(COPY.customizeWarnEnhanceNoOp);
    expect(
      screen.queryByRole('button', { name: COPY.customizeWarnApplyLabel(COPY.customizeWarnEnhanceNoOp) })
    ).toBeNull();
    expect(
      screen.getByRole('button', { name: COPY.customizeWarnShowLabel(COPY.customizeWarnEnhanceNoOp) })
    ).toBeVisible();
  });

  it('summarizes each folded group in one line', async () => {
    stub();
    renderWorkspace();
    await screen.findByText('First post');
    const pickState = () => screen.getByText(COPY.customizePickTitle).nextElementSibling;
    const readingState = () => screen.getByText(COPY.customizeReadingTitle).nextElementSibling;

    expect(pickState()).toHaveTextContent(COPY.customizeNone);
    expect(readingState()).toHaveTextContent(`${COPY.customizeAutoLanguage} · ${COPY.customizeAutoTimeZone}`);

    openPick();
    await waitFor(() => expect(pickState()).toHaveTextContent(COPY.customizePickCustom('article')));
    const language = screen.getByLabelText(COPY.customizeLanguageLabel);
    fireEvent.input(language, { target: { value: 'de-AT' } });
    fireEvent.keyDown(language, { key: 'Enter' });
    expect(readingState()).toHaveTextContent(`de-AT · ${COPY.customizeAutoTimeZone}`);
  });
  it('keeps a preview rejection page-level, leaving the channel fields valid', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    stub();
    const rejection = 'channel.language is in invalid format';
    server.use(
      http.post('/api/v1/feeds/preview', async ({ request }) => {
        const body = (await request.json()) as Record<string, unknown>;
        return body.channel
          ? HttpResponse.json(
              { success: false, error: { kind: 'server', message: rejection } },
              { status: 400 }
            )
          : HttpResponse.json({ success: true, data: autoPreview });
      })
    );
    renderWorkspace();
    await screen.findByText('First post');

    const language = screen.getByLabelText(COPY.customizeLanguageLabel);
    fireEvent.input(language, { target: { value: 'xq-zz-1' } });
    fireEvent.keyDown(language, { key: 'Enter' });
    await pastTypingPause();
    expect(await screen.findByText(rejection)).toBeInTheDocument();
    expect(language.closest('.field-row')).not.toHaveTextContent(rejection);
    expect(language).not.toHaveAttribute('aria-invalid');
    expect(screen.getByLabelText(COPY.customizeTimeZoneLabel)).not.toHaveAttribute('aria-invalid');
  });
  it('shows a rejected time zone on its own field and clears it when the value changes', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    stub();
    const rejection = 'is not a known IANA time zone identifier';
    server.use(
      http.post('/api/v1/feeds/preview', async ({ request }) => {
        const body = (await request.json()) as { channel?: { time_zone?: string } };
        return body.channel?.time_zone === 'Mars/Olympus'
          ? HttpResponse.json(
              {
                success: false,
                error: {
                  kind: 'input',
                  message: `channel.time_zone [invalid_value] ${rejection}`,
                  issues: [{ path: ['channel', 'time_zone'], message: rejection }],
                },
              },
              { status: 400 }
            )
          : HttpResponse.json({ success: true, data: autoPreview });
      })
    );
    renderWorkspace();
    await screen.findByText('First post');

    const timeZone = screen.getByLabelText(COPY.customizeTimeZoneLabel);
    fireEvent.input(timeZone, { target: { value: 'Mars/Olympus' } });
    fireEvent.keyDown(timeZone, { key: 'Enter' });
    await pastTypingPause();
    await waitFor(() => expect(timeZone).toHaveAttribute('aria-invalid', 'true'));
    expect(timeZone.closest('.field-row')).toHaveTextContent(rejection);
    expect(screen.getByLabelText(COPY.customizeLanguageLabel)).not.toHaveAttribute('aria-invalid');
    expect(screen.queryByText(COPY.customizePreviewFailed)).not.toBeInTheDocument();

    fireEvent.input(timeZone, { target: { value: 'Europe/Berlin' } });
    fireEvent.keyDown(timeZone, { key: 'Enter' });
    expect(timeZone).not.toHaveAttribute('aria-invalid');
    expect(timeZone.closest('.field-row')).not.toHaveTextContent(rejection);
  });
  it('keeps an issue no field owns page-level, naming only it, beside a field issue', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    stub();
    rejectTimeZone([
      { path: ['channel', 'time_zone'], message: 'is not a known IANA time zone identifier' },
      { path: ['filters', 'exclude'], message: 'must be an array' },
    ]);
    const timeZone = await sendTimeZone();

    expect(await screen.findByText('filters.exclude must be an array')).toBeInTheDocument();
    expect(timeZone).toHaveAttribute('aria-invalid', 'true');
    expect(timeZone.closest('.field-row')).toHaveTextContent('is not a known IANA time zone identifier');
    expect(screen.queryByText('whole report')).not.toBeInTheDocument();
    expect(screen.getByLabelText(COPY.customizeLanguageLabel)).not.toHaveAttribute('aria-invalid');
  });
  it('drops malformed issues instead of leaving the preview loading', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    stub();
    rejectTimeZone([
      { path: 'channel.time_zone', message: 'flat path' },
      { path: ['channel', 'time_zone'] },
      null,
    ]);
    const timeZone = await sendTimeZone();

    expect(await screen.findByText('whole report')).toBeInTheDocument();
    expect(timeZone).not.toHaveAttribute('aria-invalid');
    expect(screen.queryByText(COPY.previewChecking)).not.toBeInTheDocument();
  });
});
