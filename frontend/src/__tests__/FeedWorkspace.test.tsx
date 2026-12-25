/* eslint-disable unicorn/no-null -- the API contract sends null for absent values. */
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { fireEvent, render, screen, waitFor } from '@testing-library/preact';
import { http, HttpResponse } from 'msw';
import { FeedWorkspace, PublicFeedPage } from '../components/FeedWorkspace';
import { COPY } from '../journey/copy';
import { server } from './mocks/server';

const FEED = {
  id: 'test-id',
  name: 'Test Feed',
  url: 'https://example.com',
  feed_token: 'test-feed-token',
  public_url: 'https://example.com/feed.xml',
  json_public_url: 'https://example.com/feed.json',
  created_at: '2024-01-01T00:00:00Z',
  updated_at: '2024-01-01T00:00:00Z',
};

const ITEMS = Array.from({ length: 9 }, (_, index) => ({
  title: `Item ${index + 1}`,
  url: `https://example.com/item-${index + 1}`,
  date_published: `Jan ${index + 1}, 2024`,
  summary: index === 0 ? 'First item summary.' : undefined,
}));

const copyStatus = () => document.querySelector('.feed-summary__status');

function serveJsonFeed(respond: () => Response = () => HttpResponse.json({ items: ITEMS })) {
  const calls = { json: 0 };
  server.use(
    http.get('https://example.com/feed.json', () => {
      calls.json += 1;
      return respond();
    })
  );
  return calls;
}

const preview = (itemCount = 2) => ({
  item_count: itemCount,
  sample_items: [
    {
      title: 'Created one',
      url: 'https://example.com/1',
      published_at: '2024-01-05T10:00:00+00:00',
      excerpt: 'Created teaser.',
    },
    { title: 'Created two', url: null, published_at: null, excerpt: null },
  ],
});

describe('FeedWorkspace', () => {
  const onCreateAnother = vi.fn();

  beforeEach(() => {
    vi.clearAllMocks();
  });

  afterEach(() => {
    vi.useRealTimers();
    vi.restoreAllMocks();
  });

  it('focuses Copy and offers no link that opens a raw feed', () => {
    serveJsonFeed();
    render(<FeedWorkspace feed={FEED} onCreateAnother={onCreateAnother} />);

    expect(screen.getByText(COPY.feedReady)).toBeInTheDocument();
    expect(screen.getByRole('heading', { name: 'Test Feed' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toHaveFocus();
    expect(screen.queryByRole('link', { name: 'Open feed' })).not.toBeInTheDocument();
    expect(screen.queryByRole('link', { name: 'JSON Feed' })).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: COPY.copyJsonFeedUrl })).not.toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toHaveClass('btn--primary');
    expect(screen.getByRole('link', { name: COPY.openInFeedReader })).toHaveAttribute(
      'href',
      'feed:https://example.com/feed.xml'
    );
    expect(screen.queryByLabelText(COPY.customizeHideTitleLabel)).not.toBeInTheDocument();
  });

  it('lists every item the feed serves, beyond any sample size', async () => {
    const calls = serveJsonFeed();
    render(<FeedWorkspace feed={FEED} onCreateAnother={onCreateAnother} />);

    expect(await screen.findByText('Item 9')).toBeInTheDocument();
    expect(screen.getByText('Item 1')).toBeInTheDocument();
    expect(screen.getByText(COPY.previewItemCount(9))).toBeInTheDocument();
    expect(screen.getByText('First item summary.')).toBeInTheDocument();
    expect(calls.json).toBe(1);
  });

  describe('with the items creating the feed already extracted', () => {
    it('lists them without reading the feed', async () => {
      const calls = serveJsonFeed();
      render(<FeedWorkspace feed={{ ...FEED, preview: preview() }} onCreateAnother={onCreateAnother} />);

      expect(screen.getByText('Created one')).toBeInTheDocument();
      expect(screen.getByText('Created teaser.')).toBeInTheDocument();
      expect(screen.getByText(COPY.previewItemCount(2))).toBeInTheDocument();
      await new Promise((resolve) => setTimeout(resolve, 50));
      expect(calls.json).toBe(0);
    });

    it('reads the feed when the extraction was cut short at the item cap', async () => {
      const calls = serveJsonFeed();
      render(<FeedWorkspace feed={{ ...FEED, preview: preview(150) }} onCreateAnother={onCreateAnother} />);

      expect(await screen.findByText('Item 9')).toBeInTheDocument();
      expect(calls.json).toBe(1);
    });

    it('says so above the items when core rates the feed poor', () => {
      serveJsonFeed();
      render(
        <FeedWorkspace
          feed={{ ...FEED, preview: { ...preview(), looks_poor: true } }}
          onCreateAnother={onCreateAnother}
        />
      );

      expect(screen.getByText(COPY.feedLooksPoor).closest('[role="status"]')).toBeInTheDocument();
      expect(screen.getByText('Created one')).toBeInTheDocument();
    });

    it.each([false, undefined])('shows no notice when looks_poor is %s', (looksPoor) => {
      serveJsonFeed();
      render(
        <FeedWorkspace
          feed={{ ...FEED, preview: { ...preview(), looks_poor: looksPoor } }}
          onCreateAnother={onCreateAnother}
        />
      );

      expect(screen.queryByText(COPY.feedLooksPoor)).not.toBeInTheDocument();
    });
  });

  it('keeps Copy and the subscribe link available while the preview loads', () => {
    serveJsonFeed();
    render(<FeedWorkspace feed={FEED} onCreateAnother={onCreateAnother} />);

    expect(screen.getByText(COPY.previewChecking)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toBeEnabled();
    expect(screen.getByRole('link', { name: COPY.openInFeedReader })).toBeInTheDocument();
  });

  it('calls onCreateAnother and copies the feed URL', async () => {
    serveJsonFeed();
    render(<FeedWorkspace feed={FEED} onCreateAnother={onCreateAnother} />);

    fireEvent.click(screen.getByRole('button', { name: COPY.createAnother }));
    expect(onCreateAnother).toHaveBeenCalled();

    fireEvent.click(screen.getByRole('button', { name: COPY.copyFeedUrl }));
    await waitFor(() => {
      expect(navigator.clipboard.writeText).toHaveBeenCalledWith('https://example.com/feed.xml');
    });
    await waitFor(() => expect(copyStatus()).toHaveTextContent(COPY.copied));
  });

  describe.each([
    ['rejects', () => vi.spyOn(navigator.clipboard, 'writeText').mockRejectedValue(new Error('denied'))],
    ['is missing', () => vi.spyOn(navigator, 'clipboard', 'get').mockReturnValue(undefined as never)],
  ])('when the clipboard API %s', (_name, breakClipboard) => {
    it('selects the feed URL and says to press Ctrl/Cmd+C', async () => {
      breakClipboard();
      serveJsonFeed();
      render(<FeedWorkspace feed={FEED} onCreateAnother={onCreateAnother} />);

      fireEvent.click(screen.getByRole('button', { name: COPY.copyFeedUrl }));

      await waitFor(() => expect(copyStatus()).toHaveTextContent(COPY.copyManually));
      const field = screen.getByLabelText(COPY.feedUrl) as HTMLInputElement;
      expect(document.activeElement).toBe(field);
      expect(field.value.slice(field.selectionStart ?? 0, field.selectionEnd ?? 0)).toBe(FEED.public_url);
      expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toBeInTheDocument();
    });
  });

  it('does not copy when Enter is pressed on the feed URL field', () => {
    serveJsonFeed();
    render(<FeedWorkspace feed={FEED} onCreateAnother={onCreateAnother} />);

    const feedUrlField = screen.getByLabelText(COPY.feedUrl);
    fireEvent.keyDown(feedUrlField, { key: 'Enter' });
    fireEvent.keyDown(feedUrlField, { key: 'Enter', repeat: true });

    expect(navigator.clipboard.writeText).not.toHaveBeenCalled();
  });

  it('shows the server sentence for a final preview failure, without Check again', async () => {
    serveJsonFeed(
      () =>
        new HttpResponse('This site blocked automated access. Try another URL or site.', {
          status: 422,
          headers: { 'Content-Type': 'text/plain' },
        })
    );
    render(<FeedWorkspace feed={FEED} onCreateAnother={onCreateAnother} />);

    expect(
      await screen.findByText('This site blocked automated access. Try another URL or site.')
    ).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: COPY.checkAgain })).not.toBeInTheDocument();
  });

  it('offers Check again for a transient failure and reads the feed again', async () => {
    vi.useFakeTimers({ shouldAdvanceTime: true });
    let isDown = true;
    const calls = serveJsonFeed(() =>
      isDown ? new HttpResponse('', { status: 503 }) : HttpResponse.json({ items: ITEMS })
    );
    render(<FeedWorkspace feed={FEED} onCreateAnother={onCreateAnother} />);

    await vi.advanceTimersByTimeAsync(5000);
    const checkAgain = await screen.findByRole('button', { name: COPY.checkAgain });
    expect(screen.getByText(COPY.previewUnavailable)).toBeInTheDocument();
    const failedReads = calls.json;

    isDown = false;
    fireEvent.click(checkAgain);
    expect(await screen.findByText('Item 9')).toBeInTheDocument();
    expect(calls.json).toBe(failedReads + 1);
  });
});

describe('PublicFeedPage', () => {
  beforeEach(() => {
    vi.clearAllMocks();
  });

  it('reads title, source and items from the JSON Feed, and copies both feed URLs', async () => {
    server.use(
      http.get('/some/feed.json', () =>
        HttpResponse.json({
          title: 'Static Feed',
          home_page_url: 'https://example.com/news',
          items: [{ title: 'Static item', url: 'https://example.com/news/1' }],
        })
      )
    );
    render(<PublicFeedPage path="some/feed" />);

    expect(screen.getByText(COPY.previewChecking)).toBeInTheDocument();
    expect(await screen.findByRole('heading', { name: 'Static Feed' })).toBeInTheDocument();
    expect(screen.getByText('https://example.com/news')).toBeInTheDocument();
    expect(await screen.findByText('Static item')).toBeInTheDocument();
    expect(screen.getByText(COPY.feedEyebrow)).toBeInTheDocument();
    expect(screen.queryByText(COPY.feedReady)).not.toBeInTheDocument();
    expect(screen.queryByRole('button', { name: COPY.customize })).not.toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toHaveClass('btn--primary');
    expect(screen.getByRole('button', { name: COPY.copyJsonFeedUrl })).not.toHaveClass('btn--primary');

    fireEvent.click(screen.getByRole('button', { name: COPY.copyJsonFeedUrl }));
    await waitFor(() => {
      expect(navigator.clipboard.writeText).toHaveBeenCalledWith(`${location.origin}/some/feed.json`);
    });
    fireEvent.click(screen.getByRole('button', { name: COPY.copyFeedUrl }));
    await waitFor(() => {
      expect(navigator.clipboard.writeText).toHaveBeenCalledWith(`${location.origin}/some/feed`);
    });
  });

  it('shows the JSON Feed URL selected beside the status line, and a later successful copy clears it', async () => {
    const write = vi.spyOn(navigator.clipboard, 'writeText').mockRejectedValue(new Error('denied'));
    server.use(http.get('/some/feed.json', () => HttpResponse.json({ title: 'Static Feed', items: ITEMS })));
    render(<PublicFeedPage path="some/feed" />);
    await screen.findByRole('heading', { name: 'Static Feed' });
    const url = `${location.origin}/some/feed.json`;

    fireEvent.click(screen.getByRole('button', { name: COPY.copyJsonFeedUrl }));

    await waitFor(() => expect(copyStatus()).toHaveTextContent(COPY.copyManually));
    // The live region announces the instruction only, never the long URL.
    expect(copyStatus()).not.toHaveTextContent(url);
    expect(screen.getByText(url)).toBeInTheDocument();
    await waitFor(() => expect(getSelection()?.toString()).toBe(url));

    write.mockResolvedValue(undefined);
    fireEvent.click(screen.getByRole('button', { name: COPY.copyFeedUrl }));
    await waitFor(() => expect(copyStatus()).toHaveTextContent(COPY.copied));
    expect(screen.queryByText(url)).not.toBeInTheDocument();
    // Once "Copied!" fades, the manual instruction does not come back.
    await waitFor(() => expect(copyStatus()).toBeEmptyDOMElement(), { timeout: 4000 });
  });

  it.each([400, 401, 403, 404, 410])('shows Feed not found for the own-API answer %i', async (status) => {
    server.use(
      http.get('/bad.json', () => new HttpResponse('Failed to generate feed: Invalid token', { status }))
    );
    render(<PublicFeedPage path="bad" />);

    expect(await screen.findByText(COPY.feedNotFoundTitle)).toBeInTheDocument();
    expect(screen.queryByRole('button', { name: COPY.copyFeedUrl })).not.toBeInTheDocument();
  });

  it.each([
    ['a proxy HTML page', 401, '<!DOCTYPE html><title>Sign in</title>', 'text/html'],
    ['a proxy HTML page', 403, '<html><body>Forbidden</body></html>', 'text/html'],
    ['a gate answering plain text', 401, 'Unauthorized', 'text/plain'],
    ['a gate answering plain text', 403, 'Forbidden', 'text/plain'],
  ])('keeps the URLs for %s (%i)', async (_name, status, body, contentType) => {
    server.use(
      http.get(
        '/gated.json',
        () => new HttpResponse(body, { status, headers: { 'Content-Type': contentType } })
      )
    );
    render(<PublicFeedPage path="gated" />);

    await waitFor(() => expect(document.querySelector('.preview-feedback--error')).not.toBeNull());
    expect(screen.queryByText(COPY.feedNotFoundTitle)).not.toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toBeEnabled();
  });

  it('keeps the page and offers a retry for a temporary failure', async () => {
    server.use(http.get('/busy.json', () => new HttpResponse('', { status: 503 })));
    render(<PublicFeedPage path="busy" />);

    expect(
      await screen.findByRole('button', { name: COPY.checkAgain }, { timeout: 15_000 })
    ).toBeInTheDocument();
    expect(screen.queryByText(COPY.feedNotFoundTitle)).not.toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toBeEnabled();
  }, 20_000);

  it('keeps the URLs and shows the server sentence for a link it cannot serve as written (422)', async () => {
    server.use(http.get('/flaky.json', () => new HttpResponse('', { status: 422 })));
    render(<PublicFeedPage path="flaky" />);

    expect(await screen.findByText(COPY.previewUnavailable)).toBeInTheDocument();
    expect(screen.getByRole('heading', { name: 'flaky' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toBeEnabled();
  });
});
