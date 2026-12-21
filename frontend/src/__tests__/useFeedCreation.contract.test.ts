/* eslint-disable unicorn/no-null -- the API contract sends null for absent values. */
import { describe, it, expect } from 'vitest';
import { renderHook, act, waitFor } from '@testing-library/preact';
import { http, HttpResponse } from 'msw';
import { server, buildFeedResponse, buildStructuredErrorResponse } from './mocks/server';
import { useFeedCreation } from '../feed';
import { useFeedPreview } from '../feed/useFeedPreview';

describe('useFeedCreation contract', () => {
  it('sends feed creation requests with bearer auth and never reads the created feed', async () => {
    let receivedAuthorization: string | undefined;
    let jsonReads = 0;

    server.use(
      http.post('/api/v1/feeds', async ({ request }) => {
        const body = (await request.json()) as { url: string };
        receivedAuthorization = request.headers.get('authorization');

        expect(body).toEqual({ url: 'https://example.com/articles' });

        return HttpResponse.json(
          buildFeedResponse({
            url: body.url,
            feed_token: 'generated-token',
            public_url: '/api/v1/feeds/generated-token',
            json_public_url: '/api/v1/feeds/generated-token.json',
          }),
          { status: 201 }
        );
      }),
      http.get('/api/v1/feeds/generated-token.json', () => {
        jsonReads += 1;
        return HttpResponse.json({ items: [] });
      })
    );

    const { result } = renderHook(() => useFeedCreation());

    await act(async () => {
      await result.current.createFeed('https://example.com/articles', 'test-token-123');
    });

    expect(receivedAuthorization).toBe('Bearer test-token-123');
    expect(result.current.error).toBeUndefined();
    expect(result.current.result?.feed_token).toBe('generated-token');
    expect(jsonReads).toBe(0);
  });

  it('keeps the preview of a plain create, and drops it for a create with Customize options', async () => {
    const preview = {
      item_count: 1,
      sample_items: [{ title: 'Post', url: null, published_at: null, excerpt: null }],
    };
    server.use(
      http.post('/api/v1/feeds', () => HttpResponse.json(buildFeedResponse({ preview }), { status: 201 }))
    );

    const { result } = renderHook(() => useFeedCreation());
    let plain: unknown;
    let customized: unknown;
    await act(async () => {
      plain = await result.current.createFeed('https://example.com/articles', 'token');
      customized = await result.current.createFeed('https://example.com/articles', 'token', {
        filters: { exclude: [{ field: 'title', contains: 'Ad' }] },
      });
    });

    expect(plain).toMatchObject({ preview });
    expect(customized).not.toHaveProperty('preview');
  });

  it('propagates structured auth failures without parsing the message text', async () => {
    server.use(
      http.post('/api/v1/feeds', async () =>
        HttpResponse.json(
          buildStructuredErrorResponse({
            code: 'UNAUTHORIZED',
            message: 'Authentication required',
            kind: 'auth',
            retryable: false,
            next_action: 'enter_token',
            retry_action: 'none',
          }),
          { status: 401 }
        )
      )
    );

    const { result } = renderHook(() => useFeedCreation());

    await act(async () => {
      await expect(result.current.createFeed('https://example.com/articles', 'token')).rejects.toMatchObject({
        message: 'Authentication required',
      });
    });

    expect(result.current.result).toBeUndefined();
    expect(result.current.error).toMatchObject({
      kind: 'auth',
      code: 'UNAUTHORIZED',
      nextAction: 'enter_token',
      retryAction: 'none',
      retryable: false,
      message: 'Authentication required',
    });
  });

  it('treats extraction-empty failures as corrective input errors without strategy metadata', async () => {
    server.use(
      http.post('/api/v1/feeds', async () =>
        HttpResponse.json(
          buildStructuredErrorResponse({
            code: 'NO_FEED_ITEMS_EXTRACTED',
            message: 'Could not extract feed items. Try a more specific listing URL or explicit selectors.',
            kind: 'input',
            retryable: false,
            next_action: 'correct_input',
            retry_action: 'none',
          }),
          { status: 422 }
        )
      )
    );

    const { result } = renderHook(() => useFeedCreation());

    await act(async () => {
      await expect(result.current.createFeed('https://example.com/articles', 'token')).rejects.toMatchObject({
        kind: 'input',
        code: 'NO_FEED_ITEMS_EXTRACTED',
        nextAction: 'correct_input',
        retryAction: 'none',
        retryable: false,
        message: 'Could not extract feed items. Try a more specific listing URL or explicit selectors.',
      });
    });
  });

  it('reads a failed JSON feed as a preview failure with the server sentence', async () => {
    server.use(
      http.get('/api/v1/feeds/generated-token.json', () =>
        HttpResponse.text('No feed items', { status: 422 })
      )
    );

    const { result } = renderHook(() => useFeedPreview('/api/v1/feeds/generated-token.json', true));

    await waitFor(() =>
      expect(result.current.preview).toMatchObject({
        status: 'failed',
        message: 'No feed items',
        retryable: false,
      })
    );
  });

  it('rejects camelCase-only create payloads to enforce canonical snake_case contract', async () => {
    server.use(
      http.post('/api/v1/feeds', async () =>
        HttpResponse.json(
          {
            success: true,
            data: {
              feed: {
                id: 'feed-1',
                name: 'Example Feed',
                url: 'https://example.com/articles',
                feedToken: 'generated-token',
                publicUrl: '/api/v1/feeds/generated-token',
                jsonPublicUrl: '/api/v1/feeds/generated-token.json',
              },
            },
          },
          { status: 201 }
        )
      )
    );

    const { result } = renderHook(() => useFeedCreation());

    await act(async () => {
      await expect(result.current.createFeed('https://example.com/articles', 'token')).rejects.toMatchObject({
        kind: 'server',
        code: 'INVALID_RESPONSE',
      });
    });
  });
});
