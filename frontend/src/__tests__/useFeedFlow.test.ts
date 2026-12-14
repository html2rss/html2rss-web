import { describe, it, expect, beforeEach, afterEach, vi, type SpyInstance } from 'vitest';
import { renderHook, act, waitFor } from '@testing-library/preact';
import { useFeedFlow, type FeedFlowDependencies } from '../feed';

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

async function stubFeedCreationFailure() {
  const { server, buildStructuredErrorResponse } = await import('./mocks/server');
  const { http, HttpResponse } = await import('msw');
  server.use(
    http.post('/api/v1/feeds', () =>
      HttpResponse.json(
        buildStructuredErrorResponse({
          message: 'Upstream failed',
          kind: 'server',
          retryable: true,
          next_action: 'retry',
          retry_action: 'primary',
        }),
        { status: 500 }
      )
    )
  );
}

const countFeedPosts = (fetchMock: SpyInstance) =>
  fetchMock.mock.calls.filter(([input]) =>
    String(input instanceof Request ? input.url : input).endsWith('/feeds')
  ).length;

describe('useFeedFlow', () => {
  let fetchMock: SpyInstance;
  const mockNavigate = vi.fn();
  const mockSaveToken = vi.fn();
  const mockClearToken = vi.fn();

  const feedFlowProperties = (overrides: Partial<FeedFlowDependencies> = {}): FeedFlowDependencies => ({
    token: undefined,
    isLoading: false,
    feedCreationEnabled: true,
    mayCreate: () => 'proceed',
    saveToken: mockSaveToken,
    clearToken: mockClearToken,
    route: { kind: 'create' },
    navigate: mockNavigate,
    createEntryKey: 0,
    ...overrides,
  });

  beforeEach(() => {
    vi.clearAllMocks();
    localStorage.clear();
    sessionStorage.clear();
    fetchMock = vi.spyOn(globalThis, 'fetch');
  });

  afterEach(() => {
    fetchMock.mockRestore();
  });

  it('prefills the url field from route prefill even when a draft url exists', async () => {
    localStorage.setItem(
      'html2rss_feed_draft_state',
      JSON.stringify({ url: 'https://old.example.com/page' })
    );

    const { result } = renderHook(() =>
      useFeedFlow(
        feedFlowProperties({
          route: { kind: 'create', prefillUrl: 'https://example.com/articles' },
        })
      )
    );

    await waitFor(() => {
      expect(result.current.feedFormData.url).toBe('https://example.com/articles');
    });
  });

  it('manages form input field changes and draft state', async () => {
    const { result } = renderHook(() => useFeedFlow(feedFlowProperties()));

    act(() => {
      result.current.onFeedFieldChange('url', 'https://example.com/new-articles');
    });

    expect(result.current.feedFormData.url).toBe('https://example.com/new-articles');
    expect(JSON.parse(localStorage.getItem('html2rss_feed_draft_state') || '{}').url).toBe(
      'https://example.com/new-articles'
    );
  });

  it('performs validation and creates feed on submit when no token is required', async () => {
    fetchMock
      .mockResolvedValueOnce(Response.json({ success: true, data: { feed: mockFeed } }))
      .mockResolvedValueOnce(Response.json({ items: [] }));

    const { result } = renderHook(() => useFeedFlow(feedFlowProperties()));

    act(() => {
      result.current.onFeedFieldChange('url', 'https://example.com/new-articles');
    });

    const event = { preventDefault: vi.fn() } as any;
    await act(async () => {
      await result.current.onFeedSubmit(event);
    });

    expect(fetchMock).toHaveBeenCalled();
    expect(mockNavigate).toHaveBeenCalledWith({ kind: 'result', feedToken: 'feed-token-1' });
  });

  it('replaces the token step with the result when the create runs from the token route', async () => {
    fetchMock.mockResolvedValueOnce(Response.json({ success: true, data: { feed: mockFeed } }));
    const { result } = renderHook(() =>
      useFeedFlow(feedFlowProperties({ route: { kind: 'token' }, token: 'tok' }))
    );
    act(() => result.current.onFeedFieldChange('url', 'https://example.com/new-articles'));
    await act(async () => {
      await result.current.onFeedSubmit({ preventDefault: vi.fn() } as any);
    });
    expect(mockNavigate).toHaveBeenCalledWith(
      { kind: 'result', feedToken: 'feed-token-1' },
      { replace: true }
    );
  });

  describe('bookmarklet entry', () => {
    const PAGE = 'https://example.com/articles';

    beforeEach(() => history.replaceState({}, '', `/#/create?url=${encodeURIComponent(PAGE)}`));
    afterEach(() => history.replaceState({}, '', '/'));

    for (const [label, token, mayCreate] of [
      ['with a token', 'tok', () => 'proceed'],
      ['without a token', undefined, () => 'needToken'],
    ] as const) {
      it(`auto-submits once and consumes the prefill so Back does not create again (${label})`, async () => {
        fetchMock.mockResolvedValue(Response.json({ success: true, data: { feed: mockFeed } }));
        const properties = (route: FeedFlowDependencies['route']) =>
          feedFlowProperties({ route, token, mayCreate: mayCreate as FeedFlowDependencies['mayCreate'] });
        const { result, rerender } = renderHook(
          (properties: FeedFlowDependencies) => useFeedFlow(properties),
          {
            initialProps: properties({ kind: 'create', prefillUrl: PAGE }),
          }
        );

        await waitFor(() => expect(mockNavigate).toHaveBeenCalled());
        expect(location.hash).toBe('#/create');
        const posts = countFeedPosts(fetchMock);
        expect(posts).toBe(token ? 1 : 0);

        // Back lands on the consumed entry: a bare create that keeps the URL in the field.
        const { readAppRoute } = await import('../routes/appRoute');
        expect(readAppRoute()).toEqual({ kind: 'create' });
        rerender(properties(readAppRoute()));
        await act(async () => {
          await new Promise((resolve) => setTimeout(resolve, 20));
        });
        expect(countFeedPosts(fetchMock)).toBe(posts);
        expect(result.current.feedFormData.url).toBe(PAGE);
      });
    }
  });

  it('redirects to token route when token is required but missing', async () => {
    const { result } = renderHook(() =>
      useFeedFlow(
        feedFlowProperties({
          mayCreate: () => 'needToken',
        })
      )
    );

    act(() => {
      result.current.onFeedFieldChange('url', 'https://example.com/private-articles');
    });

    const event = { preventDefault: vi.fn() } as any;
    await act(async () => {
      await result.current.onFeedSubmit(event);
    });

    expect(fetchMock).not.toHaveBeenCalled();
    expect(mockNavigate).toHaveBeenCalledWith({
      kind: 'token',
      prefillUrl: 'https://example.com/private-articles',
    });
  });

  it('navigates to token and projects token_prompt on auth creation failure', async () => {
    const { server, buildStructuredErrorResponse } = await import('./mocks/server');
    const { http, HttpResponse } = await import('msw');
    server.use(
      http.post('/api/v1/feeds', () =>
        HttpResponse.json(
          buildStructuredErrorResponse({
            message: 'Access denied',
            kind: 'auth',
            code: 'UNAUTHORIZED',
            retryable: false,
            next_action: 'enter_token',
            retry_action: 'none',
          }),
          { status: 401 }
        )
      )
    );

    const { result, rerender } = renderHook(
      ({ route }) =>
        useFeedFlow(feedFlowProperties({ route, mayCreate: () => 'proceed', token: 'bad-token' })),
      { initialProps: { route: { kind: 'create' as const } } }
    );

    act(() => {
      result.current.onFeedFieldChange('url', 'https://example.com/private-articles');
    });

    await act(async () => {
      await result.current.onFeedSubmit({ preventDefault: vi.fn() } as any);
    });

    expect(mockNavigate).toHaveBeenCalledWith({
      kind: 'token',
      prefillUrl: 'https://example.com/private-articles',
    });
    expect(mockClearToken).toHaveBeenCalled();

    rerender({ route: { kind: 'token', prefillUrl: 'https://example.com/private-articles' } });

    expect(result.current.viewModel.kind).toBe('token_prompt');
    expect(result.current.tokenError).toBeTruthy();
  });

  it('returns non-auth creation failures from token onto create', async () => {
    await stubFeedCreationFailure();

    const { result, rerender } = renderHook(
      ({ route }) =>
        useFeedFlow(
          feedFlowProperties({
            mayCreate: () => 'proceed',
            route,
          })
        ),
      {
        initialProps: {
          route: { kind: 'token' as const, prefillUrl: 'https://example.com/private-articles' },
        },
      }
    );

    act(() => {
      result.current.onFeedFieldChange('url', 'https://example.com/private-articles');
      result.current.setTokenDraft('token-123');
    });

    mockSaveToken.mockResolvedValueOnce(undefined);

    await act(async () => {
      await result.current.onSaveToken();
    });

    // Internal navigations to create are bare; the field keeps the URL.
    expect(mockNavigate).toHaveBeenCalledWith({ kind: 'create' });
    expect(result.current.feedFormData.url).toBe('https://example.com/private-articles');
    expect(result.current.tokenError).toBe('');
    expect(result.current.feedFieldErrors.form).toBe('Upstream failed');
    expect(result.current.creationError).toMatchObject({
      message: 'Upstream failed',
      nextAction: 'retry',
    });

    // Simulate router applying token→create; remount must keep Decision error for retry chrome.
    rerender({ route: { kind: 'create' } });

    expect(result.current.feedFieldErrors.form).toBe('Upstream failed');
    expect(result.current.creationError).toMatchObject({
      message: 'Upstream failed',
      nextAction: 'retry',
    });
  });

  it('recovers unmatched result routes onto remounted create without prefillUrl', async () => {
    const { result, rerender } = renderHook(
      ({ route, createEntryKey }) => useFeedFlow(feedFlowProperties({ route, createEntryKey })),
      { initialProps: { route: { kind: 'result' as const, feedToken: 'missing-token' }, createEntryKey: 0 } }
    );

    await waitFor(() => {
      expect(mockNavigate).toHaveBeenCalledWith({ kind: 'create' }, { replace: true });
    });

    for (const [route] of mockNavigate.mock.calls) {
      if (route.kind !== 'create') continue;
      expect(route).toEqual({ kind: 'create' });
      expect(route).not.toHaveProperty('prefillUrl');
    }

    rerender({ route: { kind: 'create' }, createEntryKey: 0 });

    expect(result.current.focusCreateComposerKey).toBeGreaterThan(0);
    expect(result.current.creationError).toBeUndefined();
  });

  it('remounts create on a later create-entry visit and clears creation chrome', async () => {
    await stubFeedCreationFailure();

    const { result, rerender } = renderHook(
      ({ createEntryKey }) => useFeedFlow(feedFlowProperties({ createEntryKey })),
      { initialProps: { createEntryKey: 0 } }
    );

    act(() => {
      result.current.onFeedFieldChange('url', 'https://example.com/articles');
    });

    await act(async () => {
      await result.current.onFeedSubmit({ preventDefault: vi.fn() } as any);
    });

    expect(result.current.creationError).toMatchObject({ message: 'Upstream failed' });
    expect(result.current.feedFieldErrors.form).toBe('Upstream failed');
    const previousFocusKey = result.current.focusCreateComposerKey;
    const fetchCallsAfterSubmit = fetchMock.mock.calls.length;

    rerender({ createEntryKey: 1 });

    expect(result.current.creationError).toBeUndefined();
    expect(result.current.feedFieldErrors.form).toBe('');
    expect(result.current.tokenError).toBe('');
    expect(result.current.tokenDraft).toBe('');
    expect(result.current.focusCreateComposerKey).toBeGreaterThan(previousFocusKey);
    expect(fetchMock).toHaveBeenCalledTimes(fetchCallsAfterSubmit);
  });

  it('clears token draft on cancel and create remount', async () => {
    const { result, rerender } = renderHook(
      ({ createEntryKey, route }) => useFeedFlow(feedFlowProperties({ createEntryKey, route })),
      {
        initialProps: {
          createEntryKey: 0,
          route: { kind: 'token' as const, prefillUrl: 'https://example.com' },
        },
      }
    );

    act(() => {
      result.current.setTokenDraft('secret-draft');
    });
    expect(result.current.tokenDraft).toBe('secret-draft');

    act(() => {
      result.current.onCancelTokenPrompt();
    });
    expect(result.current.tokenDraft).toBe('');
    expect(mockNavigate).toHaveBeenCalledWith({ kind: 'create' });

    act(() => {
      result.current.setTokenDraft('another-secret');
    });
    rerender({ createEntryKey: 1, route: { kind: 'create' } });
    expect(result.current.tokenDraft).toBe('');
  });

  describe('Customize', () => {
    const customizeOptions = { selectors: { items: { selector: 'article', enhance: false } } };

    it('closes the workspace when the route changes underneath it', async () => {
      const { result, rerender } = renderHook((properties: FeedFlowDependencies) => useFeedFlow(properties), {
        initialProps: feedFlowProperties({ token: 'tok' }),
      });

      act(() => result.current.onOpenCustomize('https://example.com/articles'));
      expect(result.current.viewModel).toEqual({ kind: 'customize', url: 'https://example.com/articles' });

      rerender(feedFlowProperties({ token: 'tok', route: { kind: 'token' } }));

      await waitFor(() => expect(result.current.viewModel.kind).not.toBe('customize'));
    });

    it('closes on request', () => {
      const { result } = renderHook(() => useFeedFlow(feedFlowProperties({ token: 'tok' })));

      act(() => result.current.onOpenCustomize('https://example.com/articles'));
      act(() => result.current.onCloseCustomize());

      expect(result.current.viewModel.kind).toBe('create');
    });

    it('sends the rejected token back to the token prompt', async () => {
      const { server, buildStructuredErrorResponse } = await import('./mocks/server');
      const { http, HttpResponse } = await import('msw');
      server.use(
        http.post('/api/v1/feeds', () =>
          HttpResponse.json(
            buildStructuredErrorResponse({ kind: 'auth', code: 'UNAUTHORIZED', next_action: 'enter_token' }),
            { status: 401 }
          )
        )
      );
      const { result } = renderHook(() => useFeedFlow(feedFlowProperties({ token: 'stale' })));

      act(() => result.current.onOpenCustomize('https://example.com/articles'));
      let saved: boolean | undefined;
      await act(async () => {
        saved = await result.current.onCustomizeSave('https://example.com/articles', customizeOptions);
      });

      expect(saved).toBe(false);
      expect(mockClearToken).toHaveBeenCalled();
      expect(mockNavigate).toHaveBeenCalledWith({
        kind: 'token',
        prefillUrl: 'https://example.com/articles',
      });
      expect(result.current.viewModel.kind).toBe('token_prompt');
    });

    it('keeps the workspace open with the failure message for other errors', async () => {
      await stubFeedCreationFailure();
      const { result } = renderHook(() => useFeedFlow(feedFlowProperties({ token: 'tok' })));

      act(() => result.current.onOpenCustomize('https://example.com/articles'));
      let saved: boolean | undefined;
      await act(async () => {
        saved = await result.current.onCustomizeSave('https://example.com/articles', customizeOptions);
      });

      expect(saved).toBe(false);
      expect(result.current.viewModel.kind).toBe('customize');
      expect(result.current.customizeSaveError).toBe('Upstream failed');
      expect(mockNavigate).not.toHaveBeenCalled();
    });

    it('creates the customized feed for the page and swaps to its result route', async () => {
      const { server, buildFeedResponse } = await import('./mocks/server');
      const { http, HttpResponse } = await import('msw');
      const bodies: unknown[] = [];
      server.use(
        http.post('/api/v1/feeds', async ({ request }) => {
          bodies.push(await request.json());
          return HttpResponse.json(buildFeedResponse({ feed_token: 'customized-token' }), { status: 201 });
        })
      );
      const { result } = renderHook(() => useFeedFlow(feedFlowProperties({ token: 'tok' })));

      act(() => result.current.onOpenCustomize('https://example.com/articles'));
      let saved: boolean | undefined;
      await act(async () => {
        saved = await result.current.onCustomizeSave('https://example.com/articles', customizeOptions);
      });

      expect(saved).toBe(true);
      expect(bodies).toEqual([{ url: 'https://example.com/articles', ...customizeOptions }]);
      // The first feed of a page gets its own history entry; only an update replaces one.
      expect(mockNavigate).toHaveBeenCalledWith(
        { kind: 'result', feedToken: 'customized-token' },
        { replace: false }
      );
      expect(result.current.viewModel.kind).not.toBe('customize');
      expect(result.current.customizeSaveError).toBe('');
    });
  });
});
