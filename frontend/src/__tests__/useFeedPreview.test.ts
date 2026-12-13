import { afterEach, beforeEach, describe, expect, it, vi, type SpyInstance } from 'vitest';
import { act, renderHook, waitFor } from '@testing-library/preact';
import { useFeedPreview } from '../feed/useFeedPreview';

const JSON_URL = '/api/v1/feeds/feed-token-1.json';

function previewResponse(count = 1) {
  return Response.json(
    { items: Array.from({ length: count }, (_, index) => ({ title: `Preview item ${index + 1}` })) },
    { status: 200, headers: { 'Content-Type': 'application/feed+json' } }
  );
}

describe('useFeedPreview', () => {
  let fetchMock: SpyInstance;

  beforeEach(() => {
    fetchMock = vi.spyOn(globalThis, 'fetch');
  });

  afterEach(() => {
    fetchMock.mockRestore();
    vi.useRealTimers();
  });

  it('reads nothing while disabled', () => {
    const { result } = renderHook(() => useFeedPreview(JSON_URL, false));

    expect(result.current.preview).toEqual({ status: 'idle' });
    expect(fetchMock).not.toHaveBeenCalled();
  });

  it('lists every item of the JSON feed', async () => {
    fetchMock.mockResolvedValueOnce(previewResponse(12));

    const { result } = renderHook(() => useFeedPreview(JSON_URL, true));

    await waitFor(() => expect(result.current.preview.status).toBe('ready'));
    expect(result.current.preview).toMatchObject({ items: { length: 12 } });
    expect(String(fetchMock.mock.calls[0]?.[0])).toMatch(/\/api\/v1\/feeds\/feed-token-1\.json$/);
  });

  it('retries transient failures', async () => {
    vi.useFakeTimers();
    fetchMock
      .mockResolvedValueOnce(new Response('', { status: 503 }))
      .mockResolvedValueOnce(previewResponse());

    const { result } = renderHook(() => useFeedPreview(JSON_URL, true));
    await act(async () => {
      await vi.advanceTimersByTimeAsync(260);
    });

    await waitFor(() => expect(result.current.preview.status).toBe('ready'));
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });

  it('fails without a retry offer for non-transient responses, and retries on request', async () => {
    fetchMock.mockResolvedValueOnce(new Response('', { status: 422 }));

    const { result } = renderHook(() => useFeedPreview(JSON_URL, true));
    await waitFor(() => expect(result.current.preview).toMatchObject({ status: 'failed', retryable: false }));

    fetchMock.mockResolvedValueOnce(previewResponse());
    act(() => result.current.retry());

    await waitFor(() => expect(result.current.preview.status).toBe('ready'));
    expect(fetchMock).toHaveBeenCalledTimes(2);
  });
});
