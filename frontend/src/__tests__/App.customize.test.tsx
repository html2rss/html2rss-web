/* eslint-disable unicorn/no-null -- the API contract sends null for absent values. */
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { fireEvent, render, screen, waitFor } from '@testing-library/preact';
import { http, HttpResponse } from 'msw';
import type { FeedCreationError } from '../api/contracts';
import { App } from '../components/App';
import { COPY } from '../journey/copy';
import { server } from './mocks/server';

vi.mock('../session/accessToken', () => ({
  useAccessToken: vi.fn(),
  resetAccessTokenMemory: vi.fn(),
}));
vi.mock('../feed/useFeedCreation', () => ({ useFeedCreation: vi.fn() }));
vi.mock('../hooks/useApiMetadata', () => ({ useApiMetadata: vi.fn() }));
vi.mock('../catalog/useCatalogEntries', () => ({
  useCatalogEntries: vi.fn(() => ({ entries: [], starters: [] })),
}));

import { useAccessToken } from '../session/accessToken';
import { useApiMetadata } from '../hooks/useApiMetadata';
import { useFeedCreation } from '../feed/useFeedCreation';

const mockUseAccessToken = useAccessToken as any;
const mockUseApiMetadata = useApiMetadata as any;
const mockUseFeedCreation = useFeedCreation as any;

const PAGE = 'https://example.com/articles';

const customizeToggle = () => screen.getByRole('button', { name: new RegExp(`^${COPY.customize}`) });

const createdFeed = (token: string) => ({
  id: 'feed-1',
  name: 'Example Feed',
  url: PAGE,
  feed_token: token,
  public_url: `/api/v1/feeds/${token}`,
  json_public_url: `/api/v1/feeds/${token}.json`,
  created_at: '2024-01-01T00:00:00Z',
  updated_at: '2024-01-01T00:00:00Z',
});

const JSON_ITEMS = Array.from({ length: 8 }, (_, index) => ({
  title: `Feed item ${index + 1}`,
  url: `https://example.com/items/${index + 1}`,
}));

const emptyExtraction: FeedCreationError = {
  kind: 'input',
  code: 'EXTRACTION_EMPTY',
  retryable: false,
  nextAction: 'correct_input',
  retryAction: 'none',
  message: 'No items found',
};

function stubCustomizeApi(suggestedUrls: unknown[] = []) {
  const calls = { preview: 0, json: 0 };
  server.use(
    http.get('/api/v1/feeds/:file', () => {
      calls.json += 1;
      return HttpResponse.json({ items: JSON_ITEMS });
    }),
    http.get('/api/v1/strategies', () =>
      HttpResponse.json({ success: true, data: { strategies: [] }, meta: { total: 0 } })
    ),
    http.post('/api/v1/feeds/suggestions', async ({ request }) => {
      suggestedUrls.push(((await request.json()) as { url?: unknown }).url);
      return HttpResponse.json({
        success: true,
        data: {
          candidates: {
            items: [{ selector: 'article', enhance: false, sample: 'A' }],
            title: [],
            link: [],
            published: [],
          },
        },
      });
    }),
    http.post('/api/v1/feeds/validate', () =>
      HttpResponse.json({ success: true, data: { report: { success: true, issues: [] } } })
    ),
    http.post('/api/v1/feeds/preview', () => {
      calls.preview += 1;
      return HttpResponse.json({
        success: true,
        data: {
          item_count: 1,
          sample_items: [{ title: 'First post', url: 'https://example.com/1', published_at: null }],
          failure_kind: null,
          quality_report: null,
          validation_issues: null,
        },
      });
    })
  );
  return calls;
}

describe('App Customize entry points', () => {
  const mockCreateFeed = vi.fn();
  let hookResult: ReturnType<typeof createdFeed> | undefined;
  let hookError: FeedCreationError | undefined;

  function setup({
    token = 'tok' as string | false,
    customize = { enabled: true } as false | { enabled: boolean },
  } = {}) {
    mockUseAccessToken.mockReturnValue({
      token: token || undefined,
      hasToken: token !== false,
      saveToken: vi.fn(),
      clearToken: vi.fn(),
      isLoading: false,
      error: undefined,
    });
    mockUseApiMetadata.mockReturnValue({
      metadata: {
        api: { name: 'html2rss-web API', description: '', openapi_url: 'https://example.test/openapi.yaml' },
        instance: {
          feed_creation: { enabled: true, access_token_required: false },
          ...(customize && { customize }),
          catalog: { enabled: true, url: '/api/v1/configs' },
        },
      },
      isLoading: false,
      error: undefined,
    });
  }

  afterEach(() => vi.useRealTimers());

  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    hookResult = undefined;
    hookError = undefined;
    mockCreateFeed.mockResolvedValue(createdFeed('customized-token'));
    mockUseFeedCreation.mockImplementation(() => ({
      isCreating: false,
      result: hookResult,
      error: hookError,
      createFeed: async (
        url: string,
        token: string,
        selectors?: unknown,
        onCreated?: (feed: ReturnType<typeof createdFeed>) => void
      ) => {
        try {
          const feed = await mockCreateFeed(url, token, selectors);
          hookResult = feed;
          onCreated?.(feed);
          return feed;
        } catch (error) {
          hookError = error as FeedCreationError;
          throw error;
        }
      },
      clearError: vi.fn(() => {
        hookError = undefined;
      }),
      clearResult: vi.fn(),
    }));
    stubCustomizeApi();
  });

  function openResult() {
    hookResult = createdFeed('generated-token');
    history.replaceState({}, '', 'http://localhost:3000/#/result/generated-token');
  }

  async function renderEmptyExtraction() {
    history.replaceState({}, '', 'http://localhost:3000/#/create');
    mockCreateFeed.mockRejectedValue(emptyExtraction);
    render(<App />);
    fireEvent.input(screen.getByLabelText(COPY.urlLabel), { target: { value: PAGE } });
    fireEvent.click(screen.getByRole('button', { name: COPY.createFeed }));
    await screen.findByText(COPY.createFailedTitle);
  }

  it('lands on the result with a collapsed Customize row, and no controls, empty-extraction entry or Back', async () => {
    setup();
    openResult();
    render(<App />);

    expect(screen.getByRole('heading', { level: 1, name: 'Example Feed' })).toBeInTheDocument();
    expect(customizeToggle()).toHaveAttribute('aria-expanded', 'false');
    expect(customizeToggle()).toHaveTextContent(COPY.customizeAutomaticItems);
    expect(screen.queryByLabelText(COPY.customizeHideTitleLabel)).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: COPY.customizeEntryEmpty })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: COPY.back })).not.toBeInTheDocument();
    await waitFor(() => expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toHaveFocus());
  });

  it('opens the Customize state from the disclosure row and Discard returns to the result', async () => {
    setup();
    openResult();
    render(<App />);
    await screen.findByText('First post');

    fireEvent.click(customizeToggle());

    expect(await screen.findByLabelText(COPY.customizeHideTitleLabel)).toBeInTheDocument();
    expect(screen.getByRole('heading', { level: 1, name: 'Example Feed' })).toBeInTheDocument();
    expect(screen.getByText(COPY.customize, { selector: '.pane-header__eyebrow' })).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: COPY.copyFeedUrl })).not.toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.updateFeedUrl })).toBeDisabled();

    fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });
    fireEvent.click(screen.getByRole('button', { name: COPY.discardChanges }));

    expect(screen.queryByLabelText(COPY.customizeHideTitleLabel)).not.toBeInTheDocument();
    await waitFor(() => expect(customizeToggle()).toHaveFocus());
    fireEvent.click(customizeToggle());
    expect(await screen.findByLabelText(COPY.customizeHideTitleLabel)).toHaveValue('');
  });

  it.each([
    ['guests', { token: false }],
    ['instances without Customize', { customize: false }],
    ['instances with Customize disabled', { customize: { enabled: false } }],
  ])('shows no selector controls and every feed item on a result for %s', async (_label, options) => {
    setup(options);
    openResult();
    render(<App />);

    expect(screen.getByText(COPY.feedReady)).toBeInTheDocument();
    expect(screen.queryByLabelText(COPY.customizeHideTitleLabel)).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: COPY.updateFeedUrl })).not.toBeInTheDocument();
    expect(await screen.findByText('Feed item 8')).toBeInTheDocument();
    expect(screen.getByText(COPY.previewItemCount(8))).toBeInTheDocument();
  });

  it('offers Customize after an empty extraction and opens it for the typed URL', async () => {
    const suggestedUrls: unknown[] = [];
    setup();
    stubCustomizeApi(suggestedUrls);
    await renderEmptyExtraction();

    fireEvent.click(screen.getByRole('button', { name: COPY.customizeEntryEmpty }));

    expect(await screen.findByRole('heading', { name: COPY.customizeTitle })).toBeInTheDocument();
    expect(suggestedUrls).toEqual([]);
    fireEvent.click(screen.getByText(COPY.customizePickTitle));
    await waitFor(() => expect(suggestedUrls).toEqual([PAGE]));
  });

  it('creates the first feed of an empty extraction into the workspace, on a new history entry', async () => {
    setup();
    await renderEmptyExtraction();
    fireEvent.click(screen.getByRole('button', { name: COPY.customizeEntryEmpty }));
    await screen.findByText('First post');
    mockCreateFeed.mockResolvedValueOnce(createdFeed('customized-token'));
    const entries = history.length;

    const create = screen.getByRole('button', { name: COPY.createFeed });
    await waitFor(() => expect(create).toBeEnabled());
    fireEvent.click(create);

    await waitFor(() => expect(location.hash).toBe('#/result/customized-token'));
    expect(history.length).toBe(entries + 1);
    expect(await screen.findByRole('heading', { name: 'Example Feed' })).toBeInTheDocument();
    await waitFor(() => expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toHaveFocus());
    // No earlier feed existed, so there is no previous link to mention.
    expect(screen.queryByText(COPY.feedUrlUpdated)).not.toBeInTheDocument();
    expect(customizeToggle()).toBeInTheDocument();
  });

  it('returns focus to the empty-extraction Customize control on Back', async () => {
    setup();
    stubCustomizeApi();
    await renderEmptyExtraction();

    fireEvent.click(screen.getByRole('button', { name: COPY.customizeEntryEmpty }));
    fireEvent.click(await screen.findByRole('button', { name: COPY.back }));

    const entry = await screen.findByRole('button', { name: COPY.customizeEntryEmpty });
    await waitFor(() => expect(entry).toHaveFocus());
  });

  it('does not offer Customize after an empty extraction to guests', async () => {
    setup({ token: false });
    await renderEmptyExtraction();

    expect(screen.queryByRole('button', { name: COPY.customizeEntryEmpty })).not.toBeInTheDocument();
  });

  it('does not offer Customize for other create failures', async () => {
    setup();
    history.replaceState({}, '', 'http://localhost:3000/#/create');
    mockCreateFeed.mockRejectedValue({ ...emptyExtraction, code: 'BLOCKED_SURFACE' });
    render(<App />);
    fireEvent.input(screen.getByLabelText(COPY.urlLabel), { target: { value: PAGE } });
    fireEvent.click(screen.getByRole('button', { name: COPY.createFeed }));
    await screen.findByText(COPY.createFailedTitle);

    expect(screen.queryByRole('button', { name: COPY.customizeEntryEmpty })).not.toBeInTheDocument();
  });

  it('updates the feed URL in place with the customized options and keeps the draft', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    setup();
    const calls = stubCustomizeApi();
    openResult();
    render(<App />);

    await screen.findByText('First post');
    fireEvent.click(customizeToggle());
    const update = screen.getByRole('button', { name: COPY.updateFeedUrl });
    expect(update).toBeDisabled();
    expect(screen.queryByText(COPY.unsavedChanges)).not.toBeInTheDocument();

    fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });
    expect(screen.getByText(COPY.unsavedChanges)).toBeInTheDocument();
    await vi.advanceTimersByTimeAsync(1000);
    await waitFor(() => expect(update).toBeEnabled());
    const previewsBeforeUpdate = calls.preview;
    const entries = history.length;
    fireEvent.click(update);

    await waitFor(() =>
      expect(mockCreateFeed).toHaveBeenCalledWith(PAGE, 'tok', {
        filters: { exclude: [{ field: 'title', contains: 'Anzeige' }] },
      })
    );
    await waitFor(() => expect(location.hash).toBe('#/result/customized-token'));
    // Replaced, not pushed: Back cannot land on the superseded token and bounce to create.
    expect(history.length).toBe(entries);
    expect(await screen.findByText(COPY.feedUrlUpdated)).toBeInTheDocument();
    expect(screen.getByLabelText(COPY.feedUrl)).toHaveValue(
      'http://localhost:3000/api/v1/feeds/customized-token'
    );
    await waitFor(() => expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toHaveFocus());
    // The update closes Customize; reopening shows the draft that was saved.
    expect(screen.queryByLabelText(COPY.customizeHideTitleLabel)).not.toBeInTheDocument();
    fireEvent.click(customizeToggle());
    expect(await screen.findByLabelText(COPY.customizeHideTitleLabel)).toHaveValue('Anzeige');
    expect(screen.queryByText(COPY.unsavedChanges)).not.toBeInTheDocument();
    await vi.advanceTimersByTimeAsync(1000);
    expect(calls.preview).toBe(previewsBeforeUpdate);
    expect(calls.json).toBe(0);
  });

  it('shows the poor-feed notice until the draft is edited, and not again after a save', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    setup();
    stubCustomizeApi();
    openResult();
    hookResult = {
      ...createdFeed('generated-token'),
      preview: { item_count: 1, sample_items: [], looks_poor: true },
    } as never;
    render(<App />);
    fireEvent.click(customizeToggle());
    await screen.findByLabelText(COPY.customizeHideTitleLabel);
    expect(screen.getByText(COPY.feedLooksPoor)).toBeInTheDocument();

    fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });
    expect(screen.queryByText(COPY.feedLooksPoor)).not.toBeInTheDocument();

    await vi.advanceTimersByTimeAsync(1000);
    const update = screen.getByRole('button', { name: COPY.updateFeedUrl });
    await waitFor(() => expect(update).toBeEnabled());
    fireEvent.click(update);
    await waitFor(() => expect(location.hash).toBe('#/result/customized-token'));
    expect(await screen.findByText(COPY.feedUrlUpdated)).toBeInTheDocument();
    expect(screen.queryByText(COPY.feedLooksPoor)).not.toBeInTheDocument();
    fireEvent.click(customizeToggle());
    await screen.findByLabelText(COPY.customizeHideTitleLabel);
    expect(screen.queryByText(COPY.feedLooksPoor)).not.toBeInTheDocument();
  });

  it('keeps the workspace open and explains a save failure', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    setup();
    openResult();
    mockCreateFeed.mockRejectedValue({ ...emptyExtraction, kind: 'server', message: 'Disk full' });
    render(<App />);

    await screen.findByText('First post');
    fireEvent.click(customizeToggle());
    fireEvent.input(screen.getByLabelText(COPY.customizeHideTitleLabel), { target: { value: 'Anzeige' } });
    await vi.advanceTimersByTimeAsync(1000);
    const update = screen.getByRole('button', { name: COPY.updateFeedUrl });
    await waitFor(() => expect(update).toBeEnabled());
    fireEvent.click(update);

    expect(await screen.findByText('Disk full')).toBeInTheDocument();
    expect(screen.getByText(COPY.customizeSaveFailed)).toBeInTheDocument();
    expect(screen.getByText(COPY.unsavedChanges)).toBeInTheDocument();
    expect(location.hash).toBe('#/result/generated-token');
  });
});
