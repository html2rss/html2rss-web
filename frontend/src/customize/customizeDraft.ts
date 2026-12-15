import type { CreateFeedData } from '../api/generated';

export const CUSTOMIZE_FIELDS = ['title', 'link', 'published'] as const;
export type CustomizeFieldId = (typeof CUSTOMIZE_FIELDS)[number];

/**
Everything the person set in Customize. The first level tunes the automatic feed; `pick` switches to the second
level, where their own selectors replace automatic extraction.
*/
export interface CustomizeDraft {
  /**
  Comma-separated words; an item whose title or link contains one is hidden.
  */
  readonly hideTitle: string;
  readonly hideLink: string;
  readonly keepSponsored: boolean;
  readonly language: string;
  readonly timeZone: string;
  /**
  Fetch strategy the person chose; empty keeps the instance default.
  */
  readonly fetchMethod: string;
  readonly pick: boolean;
  readonly items: string;
  readonly enhance: boolean;
  readonly fields: Readonly<Record<CustomizeFieldId, string>>;
  /**
  CSS selector; an item that matches it, or contains a match, is dropped.
  */
  readonly itemsExclude: string;
  /**
  Pages to follow; 1 reads only the given page.
  */
  readonly pages: number;
}

/**
Selector map signed into the feed token; the server (SelectorsDocument) is the authority on shape.
*/
export type CustomizeSelectors = {
  items: { selector: string; enhance: boolean; exclude?: string; pagination?: number };
} & Partial<Record<'title' | 'url' | 'published_at', { selector: string; extractor: 'text' | 'href' }>>;

type CreateBody = NonNullable<CreateFeedData['body']>;

/**
What a customized feed token signs. Preview and create send the same value, so the minted token serves what
preview showed, fetched the same way.
*/
export type CustomizeFeedOptions = { selectors?: CustomizeSelectors; strategy?: string } & Pick<
  CreateBody,
  'filters' | 'auto_source' | 'channel'
>;

const FIELD_WIRE = {
  title: { key: 'title', extractor: 'text' },
  link: { key: 'url', extractor: 'href' },
  published: { key: 'published_at', extractor: 'text' },
} as const;

export const MAX_PAGES = 10;

export function emptyDraft(): CustomizeDraft {
  return {
    hideTitle: '',
    hideLink: '',
    keepSponsored: false,
    language: '',
    timeZone: '',
    fetchMethod: '',
    pick: false,
    items: '',
    enhance: false,
    fields: { title: '', link: '', published: '' },
    itemsExclude: '',
    pages: 1,
  };
}

export function withItems(draft: CustomizeDraft, items: string, enhance = draft.enhance): CustomizeDraft {
  return { ...draft, items, enhance };
}

export function withField(draft: CustomizeDraft, field: CustomizeFieldId, selector: string): CustomizeDraft {
  return { ...draft, fields: { ...draft.fields, [field]: selector } };
}

/**
True when the person's own selectors are in use: the second level is open and names an item.
*/
export function isUsingSelectors(draft: CustomizeDraft): boolean {
  return draft.pick && draft.items.trim().length > 0;
}

export function selectorsFromDraft(draft: CustomizeDraft): CustomizeSelectors {
  const items: CustomizeSelectors['items'] = { selector: draft.items.trim(), enhance: draft.enhance };
  const exclude = draft.itemsExclude.trim();
  if (exclude) items.exclude = exclude;
  if (draft.pages > 1) items.pagination = Math.min(draft.pages, MAX_PAGES);
  const selectors: CustomizeSelectors = { items };

  for (const field of CUSTOMIZE_FIELDS) {
    const selector = draft.fields[field].trim();
    if (!selector) continue;
    const { key, extractor } = FIELD_WIRE[field];
    selectors[key] = { selector, extractor };
  }

  return selectors;
}

export function terms(text: string): string[] {
  return [
    ...new Set(
      text
        .split(',')
        .map((term) => term.trim())
        .filter(Boolean)
    ),
  ];
}

/**
The one mapping from draft to wire options: empty choices are left out, so an untouched draft keeps the
automatic feed. Only a fetch method the person chose is signed; otherwise the feed keeps core's automatic
fetch, so its link survives an instance dropping a strategy.
*/
export function optionsFromDraft(draft: CustomizeDraft): CustomizeFeedOptions {
  const options: CustomizeFeedOptions = {};
  const selectors = isUsingSelectors(draft) ? selectorsFromDraft(draft) : undefined;
  if (selectors) options.selectors = selectors;

  const exclude = [
    ...terms(draft.hideTitle).map((contains) => ({ field: 'title' as const, contains })),
    ...terms(draft.hideLink).map((contains) => ({ field: 'url' as const, contains })),
  ];
  if (exclude.length > 0) options.filters = { exclude };

  // Sponsored cleanup belongs to automatic extraction; the server rejects it beside selectors.
  if (!selectors && draft.keepSponsored) options.auto_source = { cleanup: { keep_sponsored: true } };

  const language = draft.language.trim();
  const timeZone = draft.timeZone.trim();
  if (language || timeZone) {
    options.channel = {
      ...(language && { language }),
      ...(timeZone && { time_zone: timeZone }),
    };
  }

  if (draft.fetchMethod) options.strategy = draft.fetchMethod;
  return options;
}

export type ChannelFieldId = 'language' | 'timeZone';

const CHANNEL_WIRE: Readonly<Record<ChannelFieldId, string>> = {
  language: 'language',
  timeZone: 'time_zone',
};

/**
Which channel control a rejected-options issue belongs to: only an exact `channel.<key>` path is placed.
*/
export function channelIssueField(path: readonly string[]): ChannelFieldId | undefined {
  return path.length === 2 && path[0] === 'channel'
    ? (Object.keys(CHANNEL_WIRE) as ChannelFieldId[]).find((field) => CHANNEL_WIRE[field] === path[1])
    : undefined;
}

/**
Which draft control a gem validation issue belongs to; unplaced issues are shown in the summary.
*/
export function issueField(path: readonly string[]): 'items' | CustomizeFieldId | undefined {
  const head = path[path.indexOf('selectors') + 1];
  return head === 'items' ? 'items' : CUSTOMIZE_FIELDS.find((field) => FIELD_WIRE[field].key === head);
}

/**
Signed option keys a core suggestion may patch, by dotted path, each with the draft change it maps to.
*/
const PATCH_KEYS: Readonly<
  Record<string, (draft: CustomizeDraft, value: unknown) => CustomizeDraft | undefined>
> = {
  'selectors.items.enhance': (draft, value) =>
    typeof value === 'boolean' ? { ...draft, enhance: value } : undefined,
};

function patchLeaves(value: unknown, path: readonly string[] = []): [string, unknown][] {
  return typeof value === 'object' && value !== null && !Array.isArray(value)
    ? Object.entries(value).flatMap(([key, child]) => patchLeaves(child, [...path, key]))
    : [[path.join('.'), value]];
}

/**
The draft with a core suggestion's config patch deep-merged in. Undefined when the patch sets a key the draft has
no control for or changes nothing, so the suggestion offers no Apply.
*/
export function withPatch(
  draft: CustomizeDraft,
  patch: Readonly<Record<string, unknown>>
): CustomizeDraft | undefined {
  let next: CustomizeDraft | undefined = draft;
  for (const [path, value] of patchLeaves(patch)) next &&= PATCH_KEYS[path]?.(next, value);
  return next && JSON.stringify(next) !== JSON.stringify(draft) ? next : undefined;
}
