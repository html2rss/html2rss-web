/* eslint-disable unicorn/no-null -- the API contract sends null for absent values. */
import { describe, expect, it } from 'vitest';
import { http, HttpResponse } from 'msw';
import {
  classifyFailure,
  previewOptions,
  suggestSelectors,
  validateSelectors,
} from '../refine/refineService';
import type {
  PreviewRefineFeedResponses,
  SuggestRefineSelectorsResponses,
  ValidateRefineSelectorsResponses,
} from '../api/generated';
import { buildStructuredErrorResponse, server } from './mocks/server';

const selectors = { items: { selector: 'article', enhance: false } };

async function rejectionOf(promise: Promise<unknown>): Promise<unknown> {
  try {
    await promise;
  } catch (error) {
    return error;
  }
  throw new Error('expected a rejection');
}

describe('refineService', () => {
  type PreviewData = PreviewRefineFeedResponses[200]['data'];
  it('posts the page URL with bearer auth and parses ranked candidates', async () => {
    let seen: { auth: string | null; body: unknown } | undefined;
    server.use(
      http.post('/api/v1/refine/suggest_selectors', async ({ request }) => {
        type SuggestData = SuggestRefineSelectorsResponses[200]['data'];
        seen = { auth: request.headers.get('authorization'), body: await request.json() };
        return HttpResponse.json({
          success: true,
          data: {
            candidates: {
              items: [{ selector: 'article', enhance: true, sample: 'Hello' }],
              title: [{ selector: 'h2', sample: 'Hello' }],
              link: [],
              published: [],
            },
            strategy: null,
            segment_strategy: null,
            admission_drops: {},
            dom_outline: [],
          } satisfies SuggestData,
        });
      })
    );

    const candidates = await suggestSelectors('https://example.com/a', ' tok ');

    expect(seen).toEqual({ auth: 'Bearer tok', body: { url: 'https://example.com/a' } });
    expect(candidates.items).toEqual([{ selector: 'article', enhance: true, sample: 'Hello' }]);
    expect(candidates.fields).toEqual({
      title: [{ selector: 'h2', sample: 'Hello', enhance: false }],
      link: [],
      published: [],
    });
  });

  it('parses a validation report into issues', async () => {
    server.use(
      http.post('/api/v1/refine/validate', async ({ request }) => {
        type ValidateData = ValidateRefineSelectorsResponses[200]['data'];
        expect(await request.json()).toEqual({ selectors });
        return HttpResponse.json({
          success: true,
          data: {
            report: {
              success: false,
              issues: [
                { path: ['selectors', 'items', 'selector'], code: 'invalid_value', message: 'is blank' },
              ],
            },
            selectors: null,
            yaml: null,
          } satisfies ValidateData,
        });
      })
    );

    expect(await validateSelectors(selectors, 'tok')).toEqual([
      { path: ['selectors', 'items', 'selector'], message: 'is blank' },
    ]);
  });

  it('parses a preview with samples and a failure kind', async () => {
    server.use(
      http.post('/api/v1/refine/preview', async ({ request }) => {
        expect(await request.json()).toEqual({ url: 'https://example.com/a', selectors });
        return HttpResponse.json({
          success: true,
          data: {
            item_count: 120,
            sample_items: [
              { title: 'A', url: 'https://example.com/1', published_at: '2024-01-05T10:00:00Z' },
              { title: 'B', url: 'https://example.com/2', published_at: 'soon' },
              { title: 'C', url: null, published_at: null },
            ],
            failure_kind: 'min_items',
            failure: null,
            dom_outline: [],
            quality_report: { warnings: [], metrics: {} },
            validation_issues: null,
          } satisfies PreviewData,
        });
      })
    );

    expect(await previewOptions('https://example.com/a', { selectors }, 'tok')).toEqual({
      itemCount: 120,
      items: [
        { title: 'A', url: 'https://example.com/1', publishedLabel: expect.stringContaining('2024') },
        { title: 'B', url: 'https://example.com/2', publishedLabel: '' },
        { title: 'C', url: '', publishedLabel: '' },
      ],
      failureKind: 'min_items',
      warnings: [],
      lowWordCount: 0,
    });
  });

  it('reads a null failure kind as a saveable preview', async () => {
    server.use(
      http.post('/api/v1/refine/preview', () =>
        HttpResponse.json({
          success: true,
          data: {
            item_count: 0,
            sample_items: [],
            failure_kind: null,
            failure: null,
            dom_outline: [],
            quality_report: null,
            validation_issues: null,
          } satisfies PreviewData,
        })
      )
    );

    expect(await previewOptions('https://example.com/a', { selectors }, 'tok')).toEqual({
      itemCount: 0,
      items: [],
      failureKind: undefined,
      warnings: [],
      lowWordCount: 0,
    });
  });

  it('sends the refine options and a chosen strategy on preview', async () => {
    let body: unknown;
    server.use(
      http.post('/api/v1/refine/preview', async ({ request }) => {
        body = await request.json();
        return HttpResponse.json({
          success: true,
          data: {
            item_count: 0,
            sample_items: [],
            failure_kind: null,
            failure: null,
            dom_outline: [],
            quality_report: null,
            validation_issues: null,
          } satisfies PreviewData,
        });
      })
    );
    const options = {
      selectors,
      filters: { exclude: [{ field: 'title' as const, contains: 'Sponsored' }] },
      channel: { language: 'en', time_zone: 'Europe/Berlin' },
    };

    await previewOptions('https://example.com/a', { ...options, strategy: 'browserless' }, 'tok');

    expect(body).toEqual({ url: 'https://example.com/a', ...options, strategy: 'browserless' });
  });

  it('reads quality signals, and the failure, exclusion and native feed fields when the API sends them', async () => {
    server.use(
      http.post('/api/v1/refine/preview', () =>
        HttpResponse.json({
          success: true,
          data: {
            item_count: 4,
            sample_items: [],
            failure_kind: 'quality',
            failure: { code: 'QUALITY', kind: 'quality', message: 'Titles look like navigation' },
            dom_outline: [{ selector: 'li.news', sample: 'Outlined', count: 9 }],
            quality_report: {
              warnings: ['low_word_count', 'native_feed_present'],
              native_feed: 'https://example.com/feed.xml',
              metrics: {
                low_word_count: 3,
                excluded_items: 2,
                enhance_gains: {
                  descriptions_added: 4,
                  items_probed: 4,
                  no_op: false,
                  keys_added: { description: 4, published_at: 2 },
                },
              },
            },
            validation_issues: null,
          } satisfies PreviewData,
        })
      )
    );

    expect(await previewOptions('https://example.com/a', {}, 'tok')).toMatchObject({
      failureMessage: 'Titles look like navigation',
      warnings: ['low_word_count', 'native_feed_present'],
      lowWordCount: 3,
      enhanceGains: { description: 4, published_at: 2 },
      excludedCount: 2,
      nativeFeedUrl: 'https://example.com/feed.xml',
    });
  });

  it('carries Retry-After on a rate limit', async () => {
    server.use(
      http.post('/api/v1/refine/preview', () =>
        HttpResponse.json(
          buildStructuredErrorResponse({
            code: 'RATE_LIMITED',
            message: 'Too many requests',
            kind: 'server',
          }),
          { status: 429, headers: { 'Retry-After': '42' } }
        )
      )
    );

    let error: unknown;
    try {
      await previewOptions('https://example.com/a', {}, 'tok');
    } catch (error_) {
      error = error_;
    }
    expect(classifyFailure(error)).toEqual({ kind: 'rate_limited', retryAfter: 42 });
  });

  it('describes an empty-bodied 5xx by its status, not as offline', async () => {
    server.use(
      http.post(
        '/api/v1/refine/preview',
        () => new HttpResponse('', { status: 502, headers: { 'Content-Type': 'text/plain' } })
      )
    );

    const error = await rejectionOf(previewOptions('https://example.com/a', {}, 'tok'));
    expect(classifyFailure(error)).toEqual({ kind: 'server', status: 502 });
  });

  it("shows the server's own message for a failed request", async () => {
    server.use(
      http.post('/api/v1/refine/preview', () =>
        HttpResponse.json(
          buildStructuredErrorResponse({
            code: 'INTERNAL',
            message: 'Upstream page timed out',
            kind: 'server',
          }),
          {
            status: 504,
          }
        )
      )
    );

    const error = await rejectionOf(previewOptions('https://example.com/a', {}, 'tok'));
    expect(classifyFailure(error)).toEqual({ kind: 'message', message: 'Upstream page timed out' });
  });

  it('carries per-field issues from the error envelope onto the failure', async () => {
    const issues = [{ path: ['channel', 'time_zone'], message: 'is not a known IANA time zone identifier' }];
    server.use(
      http.post('/api/v1/refine/preview', () =>
        HttpResponse.json(
          { success: false, error: { code: 'BAD_REQUEST', message: 'flat', kind: 'input', issues } },
          { status: 400 }
        )
      )
    );

    const error = await rejectionOf(previewOptions('https://example.com/a', {}, 'tok'));
    expect(classifyFailure(error)).toEqual({ kind: 'message', message: 'flat', issues });
  });

  it('calls only a request that got no response offline, and a timeout too slow', async () => {
    server.use(http.post('/api/v1/refine/preview', () => HttpResponse.error()));

    const error = await rejectionOf(previewOptions('https://example.com/a', {}, 'tok'));
    expect(classifyFailure(error)).toEqual({ kind: 'offline' });
    expect(classifyFailure(new DOMException('slow', 'TimeoutError'))).toEqual({ kind: 'timeout' });
  });

  it('throws a structured error for rejected requests', async () => {
    server.use(
      http.post('/api/v1/refine/preview', () =>
        HttpResponse.json(
          buildStructuredErrorResponse({
            code: 'UNAUTHORIZED',
            message: 'nope',
            kind: 'auth',
            next_action: 'enter_token',
          }),
          { status: 401 }
        )
      )
    );

    await expect(previewOptions('https://example.com/a', { selectors }, 'bad')).rejects.toMatchObject({
      kind: 'auth',
      nextAction: 'enter_token',
    });
  });
});
