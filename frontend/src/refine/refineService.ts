import {
  buildCreateHeaders,
  normalizeFeedCreationErrorFromResponse,
  readJsonResponse,
  resolveApiUrl,
} from '../feeds/feedsService';
import type {
  CreateFeedData,
  PreviewRefineFeedData,
  PreviewRefineFeedResponses,
  SuggestRefineSelectorsResponses,
  ValidateRefineSelectorsResponses,
} from '../api/generated';
import type { RefineFieldId, RefineSelectors } from './selectorDraft';

type SuggestData = SuggestRefineSelectorsResponses[200]['data'];
type ValidateData = ValidateRefineSelectorsResponses[200]['data'];
type PreviewData = PreviewRefineFeedResponses[200]['data'];
type CreateBody = NonNullable<CreateFeedData['body']>;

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
}

export type RefineIssue = Pick<ValidateData['report']['issues'][number], 'path' | 'message'>;

export type RefineFailureKind = NonNullable<PreviewData['failure_kind']>;

/**
What a refined feed token signs. Preview and create send the same value, so the minted token serves what
preview showed; only preview adds the fetch `strategy`.
*/
export type RefineFeedOptions = { selectors?: RefineSelectors } & Pick<
  CreateBody,
  'filters' | 'auto_source' | 'channel'
>;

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
}

export async function suggestSelectors(url: string, token: string, signal?: AbortSignal) {
  return parseCandidates((await post('suggest_selectors', { url }, token, signal)) as SuggestData);
}

export async function validateSelectors(selectors: RefineSelectors, token: string, signal?: AbortSignal) {
  return parseIssues((await post('validate', { selectors }, token, signal)) as ValidateData);
}

export async function previewSelectors(
  url: string,
  options: RefineFeedOptions,
  token: string,
  signal?: AbortSignal,
  strategy?: string
) {
  type PreviewBody = NonNullable<PreviewRefineFeedData['body']>;
  const body: PreviewBody = { url, ...options, strategy };
  return parsePreview((await post('preview', body, token, signal)) as PreviewData);
}

async function post(path: string, body: object, token: string, signal?: AbortSignal): Promise<unknown> {
  const response = await fetch(resolveApiUrl(`refine/${path}`), {
    method: 'POST',
    headers: buildCreateHeaders(token),
    body: JSON.stringify(body),
    signal,
  });
  const payload = await readJsonResponse<{ data?: unknown; error?: unknown }>(response);

  if (!response.ok) throw normalizeFeedCreationErrorFromResponse(response.status, payload?.error, payload);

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

function parsePreview(data: PreviewData | undefined): RefinePreview {
  return {
    itemCount: data?.item_count ?? 0,
    items: (data?.sample_items ?? []).map((item) => ({
      title: item.title,
      url: item.url ?? '',
      publishedLabel: dateLabel(item.published_at),
    })),
    failureKind: data?.failure_kind ?? undefined,
  };
}
