/* eslint-disable unicorn/no-null -- the API contract sends null for absent values. */
import { describe, expect, it } from 'vitest';
import { http, HttpResponse } from 'msw';
import { previewSelectors, suggestSelectors, validateSelectors } from '../refine/refineService';
import type {
  PreviewRefineFeedResponses,
  SuggestRefineSelectorsResponses,
  ValidateRefineSelectorsResponses,
} from '../api/generated';
import { buildStructuredErrorResponse, server } from './mocks/server';

const selectors = { items: { selector: 'article', enhance: false } };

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
          } satisfies SuggestData,
        });
      })
    );

    const candidates = await suggestSelectors('https://example.com/a', ' tok ');

    expect(seen).toEqual({ auth: 'Bearer tok', body: { url: 'https://example.com/a' } });
    expect(candidates.strategy).toBeUndefined();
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
            quality_report: { warnings: [], metrics: {} },
            validation_issues: null,
          } satisfies PreviewData,
        });
      })
    );

    expect(await previewSelectors('https://example.com/a', { selectors }, 'tok')).toEqual({
      itemCount: 120,
      items: [
        { title: 'A', url: 'https://example.com/1', publishedLabel: expect.stringContaining('2024') },
        { title: 'B', url: 'https://example.com/2', publishedLabel: '' },
        { title: 'C', url: '', publishedLabel: '' },
      ],
      failureKind: 'min_items',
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
            quality_report: null,
            validation_issues: null,
          } satisfies PreviewData,
        })
      )
    );

    expect(await previewSelectors('https://example.com/a', { selectors }, 'tok')).toEqual({
      itemCount: 0,
      items: [],
      failureKind: undefined,
    });
  });

  it('sends the refine options and the replayed strategy on preview', async () => {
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

    await previewSelectors('https://example.com/a', options, 'tok', undefined, 'browserless');

    expect(body).toEqual({ url: 'https://example.com/a', ...options, strategy: 'browserless' });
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

    await expect(previewSelectors('https://example.com/a', { selectors }, 'bad')).rejects.toMatchObject({
      kind: 'auth',
      nextAction: 'enter_token',
    });
  });
});
