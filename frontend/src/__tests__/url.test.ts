import { describe, expect, it } from 'vitest';
import { expandCreateUrl, isNormalizedHttpUrl, normalizeUserUrl } from '../utils/url';

describe('url', () => {
  it('normalizes host-like values to https', () => {
    expect(normalizeUserUrl('example.com/articles')).toBe('https://example.com/articles');
    expect(normalizeUserUrl('//example.com')).toBe('https://example.com');
  });

  it('accepts only http(s) after normalization', () => {
    expect(isNormalizedHttpUrl('example.com')).toBe(true);
    expect(isNormalizedHttpUrl('https://example.com/path')).toBe(true);
    expect(isNormalizedHttpUrl('ftp://example.com')).toBe(false);
    expect(isNormalizedHttpUrl('not a url')).toBe(false);
    expect(isNormalizedHttpUrl('')).toBe(false);
  });

  it('expandCreateUrl returns ok for host-like and http(s) urls', () => {
    expect(expandCreateUrl('example.com/articles')).toEqual({
      ok: 'https://example.com/articles',
    });
    expect(expandCreateUrl('https://example.com/path')).toEqual({
      ok: 'https://example.com/path',
    });
  });

  it('expandCreateUrl maps empty and invalid inputs', () => {
    expect(expandCreateUrl('')).toEqual({ error: 'empty' });
    expect(expandCreateUrl(' '.repeat(3))).toEqual({ error: 'empty' });
    expect(expandCreateUrl('ftp://example.com')).toEqual({ error: 'invalid' });
    expect(expandCreateUrl('not a url')).toEqual({ error: 'invalid' });
  });

  it.each([
    ['example.xn--p1ai', 'https://example.xn--p1ai'],
    ['пример.рф', 'https://пример.рф'],
    ['example.com:8080/feed', 'https://example.com:8080/feed'],
    ['192.168.0.1', 'https://192.168.0.1'],
    ['localhost', 'https://localhost'],
    ['localhost:3000', 'https://localhost:3000'],
    ['example.com/a/b?x=1#top', 'https://example.com/a/b?x=1#top'],
    ['example.com?x=1', 'https://example.com?x=1'],
  ])('normalizeUserUrl prefixes host-like %s', (input, expected) => {
    expect(normalizeUserUrl(input)).toBe(expected);
    expect(isNormalizedHttpUrl(input)).toBe(true);
  });

  it.each(['hello world', 'foo', 'user@example.com'])(
    'normalizeUserUrl leaves free text %s alone',
    (input) => {
      expect(normalizeUserUrl(input)).toBe(input);
      expect(isNormalizedHttpUrl(input)).toBe(false);
    }
  );
});
