import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { fireEvent, render, screen, waitFor } from '@testing-library/preact';
import { http, HttpResponse } from 'msw';
import { FeedWorkspace } from '../components/FeedWorkspace';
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

describe('FeedWorkspace', () => {
  const onCreateAnother = vi.fn();

  beforeEach(() => {
    vi.clearAllMocks();
  });

  afterEach(() => vi.useRealTimers());

  it('focuses Copy and keeps the open links demoted beside it', () => {
    serveJsonFeed();
    render(<FeedWorkspace feed={FEED} onCreateAnother={onCreateAnother} />);

    expect(screen.getByText(COPY.feedReady)).toBeInTheDocument();
    expect(screen.getByRole('heading', { name: 'Test Feed' })).toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toHaveFocus();
    expect(screen.getByRole('link', { name: COPY.openFeed })).not.toHaveClass('btn');
    expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toHaveClass('btn--primary');
    expect(screen.getByRole('link', { name: COPY.openJsonFeed })).toHaveAttribute(
      'href',
      'https://example.com/feed.json'
    );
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

  it('keeps Copy and open actions available while the preview loads', () => {
    serveJsonFeed();
    render(<FeedWorkspace feed={FEED} onCreateAnother={onCreateAnother} />);

    expect(screen.getByText(COPY.previewChecking)).toBeInTheDocument();
    expect(screen.getByRole('button', { name: COPY.copyFeedUrl })).toBeEnabled();
    expect(screen.getByRole('link', { name: COPY.openFeed })).toBeInTheDocument();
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
    expect(await screen.findByText(COPY.copied)).toBeInTheDocument();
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
