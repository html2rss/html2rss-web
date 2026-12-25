import { useCallback, useEffect, useState } from 'preact/hooks';

export type AppRoute =
  | {
      kind: 'create';
      prefillUrl?: string;
    }
  | {
      kind: 'token';
      prefillUrl?: string;
    }
  | {
      kind: 'result';
      feedToken: string;
    }
  | {
      /**
      The public page of any served feed: `path` is the feed's URL path without the leading slash.
      */
      kind: 'feed';
      path: string;
    };

interface RouteNavigationOptions {
  replace?: boolean;
}

interface RouteLocationLike {
  pathname: string;
  search: string;
  hash: string;
}

const ROUTE_PATHS = {
  create: '/create',
  token: '/token',
  resultPrefix: '/result/',
  feedPrefix: '/feed/',
} as const;

/**
A feed path the page may fetch as `/<path>` and `/<path>.json`: plain segments only. A leading slash or backslash
would make that a protocol-relative URL to another origin, and dot segments climb out of the feed paths.
*/
const UNSAFE_SEGMENTS = new Set(['', '.', '..']);

function isSameOriginFeedPath(path: string): boolean {
  return (
    path !== '' && !path.includes('\\') && path.split('/').every((segment) => !UNSAFE_SEGMENTS.has(segment))
  );
}

export function readAppRoute(locationLike: RouteLocationLike = getCurrentLocation()): AppRoute {
  const hashRoute = parseHashRoute(locationLike.hash);
  const pathname = normalizePathname(hashRoute.pathname);
  const prefillUrl = readPrefillUrl(new URLSearchParams(hashRoute.search || locationLike.search));

  if (pathname === '/' || pathname === ROUTE_PATHS.create) {
    return prefillUrl ? { kind: 'create', prefillUrl } : { kind: 'create' };
  }

  if (pathname === ROUTE_PATHS.token) {
    return prefillUrl ? { kind: 'token', prefillUrl } : { kind: 'token' };
  }

  if (pathname.startsWith(ROUTE_PATHS.resultPrefix)) {
    const feedToken = pathname.slice(ROUTE_PATHS.resultPrefix.length);
    if (feedToken) return { kind: 'result', feedToken };
  }

  if (pathname.startsWith(ROUTE_PATHS.feedPrefix)) {
    const path = pathname.slice(ROUTE_PATHS.feedPrefix.length);
    if (isSameOriginFeedPath(path)) return { kind: 'feed', path };
  }

  return prefillUrl ? { kind: 'create', prefillUrl } : { kind: 'create' };
}

/**
`url` wins; Web Share Target apps often put the link in `text` or `title`, so fall back to their first http(s) token.
*/
function readPrefillUrl(parameters: URLSearchParams): string | undefined {
  const url = parameters.get('url');
  if (url) return url;

  for (const field of ['text', 'title']) {
    const shared = firstHttpUrl(parameters.get(field) ?? '');
    if (shared) return shared;
  }

  return undefined;
}

const TRAILING_PUNCTUATION = '.,;:!?)]}\'"';

function trimTrailingPunctuation(token: string): string {
  let end = token.length;
  while (end > 0 && TRAILING_PUNCTUATION.includes(token.charAt(end - 1))) end -= 1;
  return token.slice(0, end);
}

function firstHttpUrl(value: string): string | undefined {
  for (const raw of value.split(/\s+/)) {
    const token = trimTrailingPunctuation(raw);
    try {
      const parsed = new URL(token);
      if ((parsed.protocol === 'http:' || parsed.protocol === 'https:') && parsed.hostname) return token;
    } catch {
      // not a URL token
    }
  }

  return undefined;
}

/**
Create-route prefix for bookmarklet / Shortcuts handoff: `<origin>/#/create?url=`.
*/
export function buildCreatePrefillPrefix(baseHref = getCurrentHref()): string {
  return `${buildAppRouteHref({ kind: 'create' }, baseHref)}?url=`;
}

export function buildAppRouteHref(route: AppRoute, baseHref = getCurrentHref()): string {
  const url = new URL('/', baseHref);
  url.pathname = '/';
  url.search = '';

  if (route.kind === 'create') {
    url.hash = ROUTE_PATHS.create;
    if (route.prefillUrl) url.searchParams.set('url', route.prefillUrl);
    if (route.prefillUrl) url.hash = `${ROUTE_PATHS.create}?${url.searchParams.toString()}`;
    url.search = '';
    return url.href;
  }

  if (route.kind === 'token') {
    url.hash = ROUTE_PATHS.token;
    if (route.prefillUrl) url.searchParams.set('url', route.prefillUrl);
    if (route.prefillUrl) url.hash = `${ROUTE_PATHS.token}?${url.searchParams.toString()}`;
    url.search = '';
    return url.href;
  }

  if (route.kind === 'feed') {
    url.hash = `${ROUTE_PATHS.feedPrefix}${route.path}`;
    url.search = '';
    return url.href;
  }

  url.hash = `${ROUTE_PATHS.resultPrefix}${route.feedToken}`;
  url.search = '';
  return url.href;
}

export function useAppRoute() {
  const [route, setRoute] = useState<AppRoute>(() => readAppRoute());
  const [createEntryKey, setCreateEntryKey] = useState(0);

  const publishCreateEntry = (nextRoute: AppRoute) => {
    if (nextRoute.kind !== 'create') return;
    setCreateEntryKey((current) => current + 1);
  };

  useEffect(() => {
    if (globalThis.window === undefined) return;

    const target = globalThis;

    const canonicalize = (source: 'mount' | 'navigation') => {
      const nextRoute = readAppRoute();
      const needsReplace = !location.hash || location.pathname !== '/' || location.hash.startsWith('#!');

      if (needsReplace) replaceRoute(nextRoute);
      setRoute(nextRoute);
      if (source === 'navigation' || needsReplace) publishCreateEntry(nextRoute);
    };

    canonicalize('mount');
    const onNavigation = () => canonicalize('navigation');
    target.addEventListener('popstate', onNavigation);
    target.addEventListener('hashchange', onNavigation);

    // Detach from the captured window: the bare global can already be gone when late cleanup runs at test teardown.
    return () => {
      target.removeEventListener('popstate', onNavigation);
      target.removeEventListener('hashchange', onNavigation);
    };
  }, []);

  const navigate = useCallback((nextRoute: AppRoute, options?: RouteNavigationOptions) => {
    if (globalThis.window === undefined) return;

    const href = buildAppRouteHref(nextRoute);
    if (options?.replace) {
      history.replaceState({}, '', href);
    } else {
      history.pushState({}, '', href);
    }

    setRoute(readAppRoute());
    publishCreateEntry(nextRoute);
  }, []);

  return {
    route,
    navigate,
    createEntryKey,
  };
}

function normalizePathname(pathname: string): string {
  return pathname.length > 1 && pathname.endsWith('/') ? pathname.slice(0, -1) : pathname;
}

function parseHashRoute(hash: string): { pathname: string; search: string } {
  const normalizedHash = hash.startsWith('#') ? hash.slice(1) : hash;
  const withoutHashbang = normalizedHash.startsWith('!') ? normalizedHash.slice(1) : normalizedHash;
  if (!withoutHashbang) return { pathname: '/', search: '' };

  const [pathname = '/', search = ''] = withoutHashbang.split('?', 2);
  return {
    pathname: normalizePathname(pathname.startsWith('/') ? pathname : `/${pathname}`),
    search,
  };
}

/**
Drops the auto-submitting `?url=` from the current history entry once it has been used, so Back never replays
the create. The route state and the URL field keep the page URL.
*/
export function consumeRoutePrefill(): void {
  if (globalThis.window === undefined) return;
  const route = readAppRoute();
  if (route.kind === 'result' || route.kind === 'feed' || !route.prefillUrl) return;
  history.replaceState(history.state, '', buildAppRouteHref({ kind: route.kind }));
}

function replaceRoute(route: AppRoute) {
  const href = buildAppRouteHref(route);
  history.replaceState({}, '', href);
}

function getCurrentLocation(): RouteLocationLike {
  if (globalThis.window === undefined || !globalThis.location) {
    return { pathname: '/', search: '', hash: '' };
  }

  return {
    pathname: location.pathname,
    search: location.search,
    hash: location.hash,
  };
}

function getCurrentHref(): string {
  return globalThis.window === undefined || !globalThis.location ? 'http://localhost/' : location.href;
}
