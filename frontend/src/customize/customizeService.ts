import {
  buildCreateHeaders,
  normalizeFeedCreationErrorFromResponse,
  readJsonResponse,
  resolveApiUrl,
} from '../feeds/feedsService';
import type {
  ListStrategiesResponses,
  PreviewFeedData,
  PreviewFeedResponses,
  SuggestFeedSelectorsResponses,
  ValidateFeedSelectorsResponses,
} from '../api/generated';
import type { CustomizeFeedOptions, CustomizeFieldId, CustomizeSelectors } from './customizeDraft';

type SuggestData = SuggestFeedSelectorsResponses[200]['data'];
type ValidateData = ValidateFeedSelectorsResponses[200]['data'];
type PreviewData = PreviewFeedResponses[200]['data'];

export interface CustomizeCandidate {
  readonly selector: string;
  readonly sample: string;
  readonly enhance: boolean;
}

export interface CustomizeCandidates {
  readonly items: readonly CustomizeCandidate[];
  readonly fields: Readonly<Record<CustomizeFieldId, readonly CustomizeCandidate[]>>;
  /**
  Sponsored items automatic extraction dropped from this page.
  */
  readonly sponsoredDropped: number;
}

export type CustomizeIssue = Pick<ValidateData['report']['issues'][number], 'path' | 'message'>;

export type CustomizeFailureKind = NonNullable<PreviewData['failure_kind']>;

interface CustomizeSampleItem {
  readonly title: string;
  readonly url: string;
  /**
  Locale date of `published_at`, empty when the item has none.
  */
  readonly publishedLabel: string;
}

export interface CustomizePreview {
  readonly itemCount: number;
  readonly items: readonly CustomizeSampleItem[];
  readonly failureKind?: CustomizeFailureKind;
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
  URL of the site's own feed, when the page advertises one.
  */
  readonly nativeFeedUrl?: string;
  /**
  Core's fixes by warning code: a config patch that clears the warning and a sentence on what it changes.
  */
  readonly suggestions: Readonly<Record<string, readonly CustomizeSuggestion[]>>;
}

export interface CustomizeSuggestion {
  readonly patch: Readonly<Record<string, unknown>>;
  readonly summary: string;
}

/**
Why a Customize request failed, in the terms the UI acts on.
*/
export type CustomizeFailure =
  | { readonly kind: 'rate_limited'; readonly retryAfter: number }
  | { readonly kind: 'auth' }
  | { readonly kind: 'offline' }
  | { readonly kind: 'timeout' }
  | { readonly kind: 'server'; readonly status: number }
  | { readonly kind: 'message'; readonly message: string };

interface ThrownFailure {
  name?: string;
  kind?: string;
  nextAction?: string;
  status?: number;
  retryAfter?: number;
  /**
  The server's own sentence, absent when the body was not an API envelope (for example a proxy error page).
  */
  wireMessage?: string;
  /**
  The keys core's schema rejected, when the server named them.
  */
  issues?: CustomizeIssue[];
}

const DEFAULT_RETRY_AFTER_SECONDS = 30;
/**
Reading a page through a browser fetch can take most of a minute; past this, say it took too long.
*/
const REQUEST_TIMEOUT_MS = 90_000;

/**
Only a request that got no response is "offline"; any HTTP answer is described by its message or status.
*/
export function classifyFailure(error: unknown): CustomizeFailure {
  const { name, kind, nextAction, status, retryAfter, wireMessage } = (error ?? {}) as ThrownFailure;
  if (name === 'TimeoutError') return { kind: 'timeout' };
  if (kind === 'auth' || nextAction === 'enter_token') return { kind: 'auth' };
  if (status === 429) return { kind: 'rate_limited', retryAfter: retryAfter ?? DEFAULT_RETRY_AFTER_SECONDS };
  if (status === undefined) return { kind: 'offline' };
  return wireMessage ? { kind: 'message', message: wireMessage } : { kind: 'server', status };
}

/**
A wire issue the client can place: an array path and a sentence. Anything else is dropped.
*/
function isIssue(value: unknown): value is CustomizeIssue {
  const { path, message } = (value ?? {}) as { path?: unknown; message?: unknown };
  return Array.isArray(path) && path.every((part) => typeof part === 'string') && typeof message === 'string';
}

/**
The rejected keys a failed request carried; empty when the server named none.
*/
export function rejectedIssues(error: unknown): readonly CustomizeIssue[] {
  return (error as ThrownFailure | undefined)?.issues ?? [];
}

export async function suggestSelectors(url: string, token: string, signal?: AbortSignal) {
  return parseCandidates((await post('suggestions', { url }, token, signal)) as SuggestData);
}

export async function validateSelectors(selectors: CustomizeSelectors, token: string, signal?: AbortSignal) {
  return parseIssues((await post('validate', { selectors }, token, signal)) as ValidateData);
}

export async function previewOptions(
  url: string,
  options: CustomizeFeedOptions,
  token: string,
  signal?: AbortSignal
) {
  type PreviewBody = NonNullable<PreviewFeedData['body']>;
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
  // One controller carries both the caller's abort and the timeout, so either cancels the request.
  const controller = new AbortController();
  const onAbort = () => controller.abort(signal?.reason);
  signal?.addEventListener('abort', onAbort, { once: true });
  const timer = setTimeout(
    () => controller.abort(new DOMException('Request timed out', 'TimeoutError')),
    REQUEST_TIMEOUT_MS
  );
  let response: Response;
  let payload: { data?: unknown; error?: { message?: unknown; issues?: unknown } } | undefined;
  try {
    response = await fetch(resolveApiUrl(`feeds/${path}`), {
      method: 'POST',
      headers: buildCreateHeaders(token),
      body: JSON.stringify(body),
      signal: controller.signal,
    });
    payload = await readJsonResponse<{ data?: unknown; error?: { message?: unknown; issues?: unknown } }>(
      response
    );
  } catch (error) {
    throw controller.signal.reason instanceof DOMException && controller.signal.reason.name === 'TimeoutError'
      ? controller.signal.reason
      : error;
  } finally {
    clearTimeout(timer);
    signal?.removeEventListener('abort', onAbort);
  }

  if (!response.ok) {
    const error = normalizeFeedCreationErrorFromResponse(response.status, payload?.error, payload);
    const header = response.headers.get('Retry-After');
    const retryAfter = header ? Number(header) : NaN;
    const wireMessage = typeof payload?.error?.message === 'string' ? payload.error.message : undefined;
    const issues = Array.isArray(payload?.error?.issues)
      ? (payload.error.issues as unknown[]).filter(isIssue)
      : undefined;
    throw {
      ...error,
      ...(Number.isFinite(retryAfter) && { retryAfter }),
      ...(wireMessage && { wireMessage }),
      ...(issues && { issues }),
    };
  }

  return payload?.data;
}

function toCandidates(list: SuggestData['candidates']['items'] = []): CustomizeCandidate[] {
  return list.map((candidate) => ({
    selector: candidate.selector,
    sample: candidate.sample ?? '',
    enhance: candidate.enhance === true,
  }));
}

function parseCandidates(data: SuggestData | undefined): CustomizeCandidates {
  const candidates = data?.candidates;
  return {
    items: toCandidates(candidates?.items),
    fields: {
      title: toCandidates(candidates?.title),
      link: toCandidates(candidates?.link),
      published: toCandidates(candidates?.published),
    },
    sponsoredDropped: data?.admission_drops?.sponsored ?? 0,
  };
}

function parseIssues(data: ValidateData | undefined): CustomizeIssue[] {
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

/**
The preview a `POST /feeds/preview` answer, or the Customize part of a create answer, describes.
*/
export function parsePreview(data: Partial<PreviewData> | undefined): CustomizePreview {
  const report = data?.quality_report ?? undefined;
  const metrics = report?.metrics ?? {};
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
    nativeFeedUrl: report?.native_feed ?? undefined,
    suggestions: report?.suggestions ?? {},
  };
}
