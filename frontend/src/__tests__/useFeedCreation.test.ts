import { describe, it, expect, beforeEach, afterEach, vi, type SpyInstance } from 'vitest';
import { renderHook, act, waitFor } from '@testing-library/preact';
import { useFeedCreation } from '../feed';

const mockFeed = {
  id: 'feed-1',
  name: 'Example Feed',
  url: 'https://example.com/articles',
  feed_token: 'feed-token-1',
  public_url: '/api/v1/feeds/feed-token-1',
  json_public_url: '/api/v1/feeds/feed-token-1.json',
  created_at: '2024-01-01T00:00:00Z',
  updated_at: '2024-01-01T00:00:00Z',
};

function createResponse() {
  return Response.json(
    { success: true, data: { feed: mockFeed } },
    {
      status: 201,
      headers: { 'Content-Type': 'application/json' },
    }
  );
}

describe('useFeedCreation', () => {
  let fetchMock: SpyInstance;

  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    sessionStorage.clear();
    fetchMock = vi.spyOn(globalThis, 'fetch');
  });

  afterEach(() => {
    fetchMock.mockRestore();
  });

  it('creates a feed without reading the created feed itself', async () => {
    fetchMock.mockResolvedValueOnce(createResponse());

    const { result } = renderHook(() => useFeedCreation());
    let created: unknown;
    await act(async () => {
      created = await result.current.createFeed('https://example.com/articles', 'token-123');
    });

    expect(fetchMock.mock.calls[0]?.[0]).toBe('/api/v1/feeds');
    expect(fetchMock.mock.calls).toHaveLength(1);
    expect(created).toMatchObject({ feed_token: 'feed-token-1' });
    await waitFor(() => expect(result.current.result).toMatchObject({ feed_token: 'feed-token-1' }));
    expect(result.current.isCreating).toBe(false);
  });

  it('keeps the created preview of a plain create, and drops it for a save with options', async () => {
    const preview = { item_count: 1, sample_items: [], looks_poor: true };
    const answer = () => Response.json({ success: true, data: { feed: mockFeed, preview } }, { status: 201 });
    fetchMock.mockResolvedValueOnce(answer()).mockResolvedValueOnce(answer());

    const { result } = renderHook(() => useFeedCreation());
    let plain: unknown;
    let saved: unknown;
    await act(async () => {
      plain = await result.current.createFeed('https://example.com/articles', 'token-123');
      saved = await result.current.createFeed('https://example.com/articles', 'token-123', {});
    });

    expect(plain).toMatchObject({ preview: { looks_poor: true } });
    expect(saved).not.toHaveProperty('preview');
  });

  it('commits the new feed inside a view transition when the browser has one', async () => {
    fetchMock.mockResolvedValueOnce(createResponse());
    const start = vi.fn((update: () => Promise<void>) => {
      void update();
      return { ready: Promise.resolve(), finished: Promise.resolve() };
    });
    Object.defineProperty(document, 'startViewTransition', { value: start, configurable: true });
    const onCreated = vi.fn();

    try {
      const { result } = renderHook(() => useFeedCreation());
      await act(async () => {
        await result.current.createFeed('https://example.com/articles', 'token-123', undefined, onCreated);
      });

      expect(start).toHaveBeenCalledTimes(1);
      expect(onCreated).toHaveBeenCalledWith(expect.objectContaining({ feed_token: 'feed-token-1' }));
      await waitFor(() => expect(result.current.result).toMatchObject({ feed_token: 'feed-token-1' }));
    } finally {
      Reflect.deleteProperty(document, 'startViewTransition');
    }
  });

  it('hands the new feed to onCreated before committing it', async () => {
    fetchMock.mockResolvedValueOnce(createResponse());
    const onCreated = vi.fn();

    const { result } = renderHook(() => useFeedCreation());
    await act(async () => {
      await result.current.createFeed('https://example.com/articles', 'token-123', undefined, onCreated);
    });

    expect(onCreated).toHaveBeenCalledWith(expect.objectContaining({ feed_token: 'feed-token-1' }));
  });

  it('drops a result that lands after clearResult', async () => {
    const { promise, resolve: release } = Promise.withResolvers<Response>();
    fetchMock.mockReturnValueOnce(promise);
    const onCreated = vi.fn();

    const { result } = renderHook(() => useFeedCreation());
    let pending: Promise<unknown> | undefined;
    act(() => {
      pending = result.current.createFeed('https://example.com/articles', 'token-123', undefined, onCreated);
    });
    act(() => result.current.clearResult());
    await act(async () => {
      release(createResponse());
      await pending;
    });

    expect(onCreated).not.toHaveBeenCalled();
    expect(result.current.result).toBeUndefined();
  });
});
