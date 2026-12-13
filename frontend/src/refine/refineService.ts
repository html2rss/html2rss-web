import {
  buildCreateHeaders,
  normalizeFeedCreationErrorFromResponse,
  readJsonResponse,
  resolveApiUrl,
} from '../feeds/feedsService';
import type {
  ListStrategiesResponses,
  PreviewRefineFeedData,
  PreviewRefineFeedResponses,
  SuggestRefineSelectorsResponses,
  ValidateRefineSelectorsResponses,
} from '../api/generated';
import type { RefineFeedOptions, RefineFieldId, RefineSelectors } from './refineDraft';

type SuggestData = SuggestRefineSelectorsResponses[200]['data'];
type ValidateData = ValidateRefineSelectorsResponses[200]['data'];
type PreviewData = PreviewRefineFeedResponses[200]['data'];

export interface RefineCandidate {
  readonly selector: string;
  readonly sample: string;
  readonly enhance: boolean;
}

export interface RefineCandidates {
  /**
  The request strategy that fetched the page; replayed on previews so they do not re-run the fallback chain.
  */
  readonly strategy?: string;
  readonly items: readonly RefineCandidate[];
  readonly fields: Readonly<Record<RefineFieldId, readonly RefineCandidate[]>>;
  /**
  Sponsored items automatic extraction dropped from this page.
  */
  readonly sponsoredDropped: number;
}

export type RefineIssue = Pick<ValidateData['report']['issues'][number], 'path' | 'message'>;

export type RefineFailureKind = NonNullable<PreviewData['failure_kind']>;

interface RefineSampleItem {
  readonly title: string;
  readonly url: string;
  /**
  Locale date of `published_at`, empty when the item has none.
  */
  readonly publishedLabel: string;
}

export interface RefinePreview {
  readonly itemCount: number;
  readonly items: readonly RefineSampleItem[];
  readonly failureKind?: RefineFailureKind;
  /**
  Server sentence for the failure, when the API sends one.
  */
  readonly failureMessage?: string;
  /**
  Quality warning codes; the UI owns their copy.
  */
  readonly warnings: readonly string[];
  readonly lowWordCount: number;
  /**
  Fields "Fill in missing details" added, by field, when enhance ran.
  */
  readonly enhanceGains?: Readonly<Record<string, number>>;
  readonly excludedCount?: number;
  /**
  Repeating blocks on the page, offered as items when suggest found none.
  */
  readonly outline: readonly RefineCandidate[];
  /**
  URL of the site's own feed, when the page advertises one.
  */
  readonly nativeFeedUrl?: string;
}

/**
Why a Refine request failed, in the terms the UI acts on.
*/
export type RefineFailure =
  | { readonly kind: 'rate_limited'; readonly retryAfter: number }
  | { readonly kind: 'auth' }
  | { readonly kind: 'offline' }
  | { readonly kind: 'message'; readonly message: string };

interface ThrownFailure {
  kind?: string;
  nextAction?: string;
  message?: unknown;
  status?: number;
  retryAfter?: number;
}

const DEFAULT_RETRY_AFTER_SECONDS = 30;

export function classifyFailure(error: unknown): RefineFailure {
  const { kind, nextAction, message, status, retryAfter } = (error ?? {}) as ThrownFailure;
  if (kind === 'auth' || nextAction === 'enter_token') return { kind: 'auth' };
  if (status === 429) return { kind: 'rate_limited', retryAfter: retryAfter ?? DEFAULT_RETRY_AFTER_SECONDS };
  if (kind === undefined || kind === 'network') return { kind: 'offline' };
  return typeof message === 'string' && message ? { kind: 'message', message } : { kind: 'offline' };
}

export async function suggestSelectors(url: string, token: string, signal?: AbortSignal) {
  return parseCandidates((await post('suggest_selectors', { url }, token, signal)) as SuggestData);
}

export async function validateSelectors(selectors: RefineSelectors, token: string, signal?: AbortSignal) {
  return parseIssues((await post('validate', { selectors }, token, signal)) as ValidateData);
}

export async function previewOptions(
  url: string,
  options: RefineFeedOptions,
  token: string,
  signal?: AbortSignal
) {
  type PreviewBody = NonNullable<PreviewRefineFeedData['body']>;
  const body: PreviewBody = { url, ...options };
  return parsePreview((await post('preview', body, token, signal)) as PreviewData);
}

/**
Fetch strategies this instance offers.
*/
export async function listStrategies(signal?: AbortSignal): Promise<string[]> {
  const response = await fetch(resolveApiUrl('strategies'), {
    headers: { Accept: 'application/json' },
    signal,
  });
  if (!response.ok) return [];
  const payload = await readJsonResponse<ListStrategiesResponses[200]>(response);
  return (payload?.data?.strategies ?? []).map((strategy) => strategy.id);
}

async function post(path: string, body: object, token: string, signal?: AbortSignal): Promise<unknown> {
  const response = await fetch(resolveApiUrl(`refine/${path}`), {
    method: 'POST',
    headers: buildCreateHeaders(token),
    body: JSON.stringify(body),
    signal,
  });
  const payload = await readJsonResponse<{ data?: unknown; error?: unknown }>(response);

  if (!response.ok) {
    const error = normalizeFeedCreationErrorFromResponse(response.status, payload?.error, payload);
    const header = response.headers.get('Retry-After');
    const retryAfter = header ? Number(header) : NaN;
    throw Number.isFinite(retryAfter) ? { ...error, retryAfter } : error;
  }

  return payload?.data;
}

function toCandidates(list: SuggestData['candidates']['items'] = []): RefineCandidate[] {
  return list.map((candidate) => ({
    selector: candidate.selector,
    sample: candidate.sample ?? '',
    enhance: candidate.enhance === true,
  }));
}

function parseCandidates(data: SuggestData | undefined): RefineCandidates {
  const candidates = data?.candidates;
  return {
    strategy: data?.strategy ?? undefined,
    items: toCandidates(candidates?.items),
    fields: {
      title: toCandidates(candidates?.title),
      link: toCandidates(candidates?.link),
      published: toCandidates(candidates?.published),
    },
    sponsoredDropped: data?.admission_drops?.sponsored ?? 0,
  };
}

function parseIssues(data: ValidateData | undefined): RefineIssue[] {
  return (data?.report.issues ?? []).map(({ path, message }) => ({ path, message }));
}

function dateLabel(value: string | null | undefined): string {
  const date = value ? new Date(value) : undefined;
  return date && !Number.isNaN(date.getTime())
    ? date.toLocaleDateString(undefined, { dateStyle: 'medium' })
    : '';
}

function count(value: unknown): number {
  return typeof value === 'number' && Number.isFinite(value) ? value : 0;
}

function parsePreview(data: PreviewData | undefined): RefinePreview {
  const report = data?.quality_report ?? undefined;
  const metrics = report?.metrics ?? {};
  // Core sends the native feed URL as a string; the published contract still types it as an object.
  const nativeUrl: unknown = report?.native_feed;
  return {
    itemCount: data?.item_count ?? 0,
    items: (data?.sample_items ?? []).map((item) => ({
      title: item.title,
      url: item.url ?? '',
      publishedLabel: dateLabel(item.published_at),
    })),
    failureKind: data?.failure_kind ?? undefined,
    failureMessage: data?.failure?.message || undefined,
    warnings: report?.warnings ?? [],
    lowWordCount: count(metrics.low_word_count),
    enhanceGains: metrics.enhance_gains?.keys_added,
    excludedCount: metrics.excluded_items,
    outline: (data?.dom_outline ?? []).map(({ selector, sample }) => ({ selector, sample, enhance: true })),
    nativeFeedUrl: typeof nativeUrl === 'string' ? nativeUrl : undefined,
  };
}
