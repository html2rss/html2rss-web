import { describe, expect, it } from 'vitest';
import { act, renderHook } from '@testing-library/preact';
import { buildAppRouteHref, buildCreatePrefillPrefix, readAppRoute, useAppRoute } from '../routes/appRoute';

const read = (search: string) => readAppRoute({ pathname: '/', search, hash: '' });

describe('appRoute', () => {
  it('reads result routes without attaching a prefillUrl husk', () => {
    expect(
      readAppRoute({
        pathname: '/',
        search: '',
        hash: '#/result/example-token?url=https%3A%2F%2Fexample.com',
      })
    ).toEqual({ kind: 'result', feedToken: 'example-token' });
  });

  it('reads feed routes with slashes in the path', () => {
    expect(readAppRoute({ pathname: '/', search: '', hash: '#/feed/api/v1/feeds/abc' })).toEqual({
      kind: 'feed',
      path: 'api/v1/feeds/abc',
    });
    expect(buildAppRouteHref({ kind: 'feed', path: 'example' }, 'http://localhost/')).toBe(
      'http://localhost/#/feed/example'
    );
  });

  it('rejects feed paths that would leave this origin or its feed paths', () => {
    for (const hash of [
      '#/feed//evil.example/x',
      String.raw`#/feed/\evil.example`,
      '#/feed/a/../b',
      '#/feed/a//b',
    ]) {
      expect(readAppRoute({ pathname: '/', search: '', hash }).kind).not.toBe('feed');
    }
  });

  describe('Web Share Target prefill', () => {
    it('prefers url over text', () => {
      expect(read('?url=https%3A%2F%2Fa.example&text=https%3A%2F%2Fb.example')).toEqual({
        kind: 'create',
        prefillUrl: 'https://a.example',
      });
    });

    it('takes the first http(s) URL from text', () => {
      expect(read(`?text=${encodeURIComponent('Check this out https://example.com/a')}`)).toEqual({
        kind: 'create',
        prefillUrl: 'https://example.com/a',
      });
    });

    it('falls back to title when url and text carry no URL', () => {
      expect(read(`?text=hello&title=${encodeURIComponent('see https://example.com/t')}`)).toEqual({
        kind: 'create',
        prefillUrl: 'https://example.com/t',
      });
    });

    it('trims a trailing period from a shared link', () => {
      expect(read(`?text=${encodeURIComponent('see https://x.com/a.')}`)).toEqual({
        kind: 'create',
        prefillUrl: 'https://x.com/a',
      });
    });

    it('trims a trailing parenthesis from a shared link', () => {
      expect(read(`?text=${encodeURIComponent('(see https://x.com/a)')}`)).toEqual({
        kind: 'create',
        prefillUrl: 'https://x.com/a',
      });
    });

    it('gives no prefill when text has no URL', () => {
      expect(read('?text=just+some+words')).toEqual({ kind: 'create' });
    });

    it('ignores javascript: and ftp: tokens', () => {
      expect(read(`?text=${encodeURIComponent('javascript:alert(1) ftp://example.com/x')}`)).toEqual({
        kind: 'create',
      });
    });
  });

  it('builds result hrefs without url prefill query', () => {
    expect(buildAppRouteHref({ kind: 'result', feedToken: 'example-token' }, 'http://localhost/')).toBe(
      'http://localhost/#/result/example-token'
    );
  });

  it('builds the shared create-prefill prefix from the route builder', () => {
    expect(buildCreatePrefillPrefix('http://localhost:3000/#/create')).toBe(
      'http://localhost:3000/#/create?url='
    );
    expect(buildCreatePrefillPrefix('http://127.0.0.1:4001/')).toBe('http://127.0.0.1:4001/#/create?url=');
  });

  it('keeps create and token prefill on their own variants only', () => {
    expect(
      readAppRoute({
        pathname: '/',
        search: '',
        hash: '#/create?url=https%3A%2F%2Fexample.com%2Farticles',
      })
    ).toEqual({ kind: 'create', prefillUrl: 'https://example.com/articles' });

    expect(
      buildAppRouteHref({ kind: 'token', prefillUrl: 'https://example.com/articles' }, 'http://localhost/')
    ).toBe('http://localhost/#/token?url=https%3A%2F%2Fexample.com%2Farticles');
  });

  it('reads hashbang create routes as create', () => {
    expect(
      readAppRoute({
        pathname: '/',
        search: '',
        hash: '#!/create',
      })
    ).toEqual({ kind: 'create' });

    expect(
      readAppRoute({
        pathname: '/',
        search: '',
        hash: '#!/create?url=https%3A%2F%2Fexample.com%2Farticles',
      })
    ).toEqual({ kind: 'create', prefillUrl: 'https://example.com/articles' });
  });

  it('canonicalizes hashbang create hashes to #/create and bumps createEntryKey', () => {
    history.replaceState({}, '', 'http://localhost:3000/#!/create');

    const { result, unmount } = renderHook(() => useAppRoute());

    expect(location.hash).toBe('#/create');
    expect(result.current.createEntryKey).toBeGreaterThan(0);
    unmount();
  });

  it('bumps createEntryKey when navigating to create while already on create', () => {
    history.replaceState({}, '', 'http://localhost:3000/#/create');

    const { result, unmount } = renderHook(() => useAppRoute());

    expect(result.current.createEntryKey).toBe(0);

    act(() => {
      result.current.navigate({ kind: 'create' });
    });

    expect(result.current.createEntryKey).toBeGreaterThan(0);
    unmount();
  });

  it('canonicalizes hashbang create hashes with a url query', () => {
    history.replaceState({}, '', 'http://localhost:3000/#!/create?url=https%3A%2F%2Fexample.com%2Farticles');

    const { result, unmount } = renderHook(() => useAppRoute());

    expect(location.hash).toBe('#/create?url=https%3A%2F%2Fexample.com%2Farticles');
    expect(result.current.route).toEqual({
      kind: 'create',
      prefillUrl: 'https://example.com/articles',
    });
    unmount();
  });
});
