import { COPY } from '../journey/copy';
import type {
  CustomizeFailure,
  CustomizeFailureKind,
  CustomizeIssue,
  CustomizePreview,
} from './customizeService';
import {
  channelIssueField,
  issueField,
  type ChannelFieldId,
  type CustomizeDraft,
  type CustomizeFieldId,
} from './customizeDraft';

export const FIELD_LABELS: Record<'items' | CustomizeFieldId, string> = {
  items: COPY.customizeItemsLabel,
  title: COPY.customizeTitleLabel,
  link: COPY.customizeLinkLabel,
  published: COPY.customizePublishedLabel,
};

/**
Control ids a warning can send the person to. Selector controls live in "Choose items".
*/
export const CONTROL_IDS = {
  pick: 'customize-pick',
  hide: 'customize-hide-title',
  enhance: 'customize-enhance',
  items: 'customize-items',
  title: 'customize-title',
  link: 'customize-link',
} as const;
export type CustomizeControl = keyof typeof CONTROL_IDS;

export const SELECTOR_CONTROLS: ReadonlySet<CustomizeControl> = new Set([
  'items',
  'title',
  'link',
  'enhance',
]);

interface WarningCopy {
  readonly text: string;
  readonly control?: CustomizeControl;
  /**
  The one change that clears the warning, when its direction is unambiguous; otherwise the warning only shows
  its control.
  */
  readonly fix?: (draft: CustomizeDraft) => CustomizeDraft;
  /**
  Information about the page rather than a problem with the feed.
  */
  readonly isInfo?: boolean;
}

/**
UI copy per quality warning code; the API sends codes, this app owns the words. Unknown codes fall back to
a generic sentence so a new server code never shows raw.
*/
// Core raises these only beside explicit item selectors, so turning enhance off is the fix.
const enhanceOff = (draft: CustomizeDraft): CustomizeDraft => ({ ...draft, enhance: false });

const WARNINGS: Readonly<Record<string, WarningCopy>> = {
  items_without_url: { text: COPY.customizeWarnNoUrl, control: 'link' },
  duplicate_urls: { text: COPY.customizeWarnDuplicateUrls, control: 'link' },
  generic_titles: { text: COPY.customizeWarnGenericTitles, control: 'hide' },
  short_titles: { text: COPY.customizeWarnShortTitles, control: 'hide' },
  low_word_count: { text: COPY.customizeWarnLowWordCount, control: 'hide' },
  run_together_titles: { text: COPY.customizeWarnRunTogether, control: 'title' },
  list_descriptions: { text: COPY.customizeWarnListDescriptions, control: 'enhance' },
  enhance_no_op: { text: COPY.customizeWarnEnhanceNoOp, control: 'enhance', fix: enhanceOff },
  enhance_category_only_description: {
    text: COPY.customizeWarnEnhanceThin,
    control: 'enhance',
    fix: enhanceOff,
  },
  enhance_image_only_description: {
    text: COPY.customizeWarnEnhanceThin,
    control: 'enhance',
    fix: enhanceOff,
  },
  native_feed_present: { text: COPY.customizeWarnNativeFeed, isInfo: true },
};

export function describeWarning(code: string): WarningCopy {
  return WARNINGS[code] ?? { text: COPY.customizeWarnUnknown };
}

/**
Severe means the feed would mislead a reader: items without links, or mostly label-like titles. Creating
such a feed takes an explicit "Create anyway".
*/
export function isSevere(preview: CustomizePreview): boolean {
  return preview.warnings.includes('items_without_url')
    ? true
    : preview.warnings.includes('low_word_count') && preview.lowWordCount * 2 > preview.itemCount;
}

const GAIN_FIELDS = [
  ['title', COPY.customizeGainTitles],
  ['description', COPY.customizeGainDescriptions],
  ['published_at', COPY.customizeGainDates],
  ['image', COPY.customizeGainImages],
] as const;

/**
What "Fill in missing details" added, e.g. "Added 20 descriptions, 5 dates"; empty when it added nothing.
*/
export function describeGains(preview: CustomizePreview): string {
  const gains = preview.enhanceGains;
  if (!gains) return '';
  const parts = GAIN_FIELDS.filter(([key]) => (gains[key] ?? 0) > 0).map(([key, label]) =>
    label(gains[key] ?? 0)
  );
  return parts.length > 0 ? COPY.customizeGainsAdded(parts.join(', ')) : '';
}

/**
"5 undated → 20 dated" when enhance supplied dates and the numbers reconcile with the shown items.
*/
export function describeDateGain(preview: CustomizePreview): string {
  const added = preview.enhanceGains?.published_at ?? 0;
  if (added === 0 || preview.items.length !== preview.itemCount) return '';
  const dated = preview.items.filter((item) => item.publishedLabel).length;
  return added > dated ? '' : COPY.customizeDateGain(preview.itemCount - (dated - added), dated);
}

/**
One plain sentence that names the problem and the next step.
*/
export function describeFailure(kind: CustomizeFailureKind): string {
  switch (kind) {
    case 'schema': {
      return COPY.customizeFailureSchema;
    }
    case 'execution': {
      return COPY.customizeFailureExecution;
    }
    case 'min_items': {
      return COPY.customizeFailureMinItems;
    }
    case 'quality': {
      return COPY.customizeFailureQuality;
    }
  }
}

/**
Request failures: rate limits name the wait, server errors keep the wire message.
*/
/**
The one failure to show when suggest and preview failed for the same cause, or undefined when the
causes differ. Two rate limits are one cause; the card names the longer wait.
*/
export function sharedFailure(
  first: CustomizeFailure,
  second: CustomizeFailure
): CustomizeFailure | undefined {
  if (first.kind !== second.kind) return undefined;
  switch (first.kind) {
    case 'rate_limited': {
      const other = second as typeof first;
      return { kind: 'rate_limited', retryAfter: Math.max(first.retryAfter, other.retryAfter) };
    }
    case 'message': {
      return first.message === (second as typeof first).message ? first : undefined;
    }
    case 'server': {
      return first.status === (second as typeof first).status ? first : undefined;
    }
    default: {
      return first;
    }
  }
}

export function describeRequestFailure(failure: CustomizeFailure): string {
  switch (failure.kind) {
    case 'rate_limited': {
      return COPY.customizeRateLimited(failure.retryAfter);
    }
    case 'message': {
      return failure.message;
    }
    case 'server': {
      return COPY.customizeServerFailed(failure.status);
    }
    case 'timeout': {
      return COPY.customizeTimedOut;
    }
    case 'offline':
    case 'auth': {
      return COPY.customizeOffline;
    }
  }
}

/**
`host/path` without scheme, query or fragment: enough to recognise a page, short enough for one line.
*/
export function compactUrl(url: string): string {
  try {
    const { host, pathname } = new URL(url);
    return `${host}${pathname === '/' ? '' : pathname}`;
  } catch {
    return url;
  }
}

/**
Core's messages for a rejected preview, by channel control. `other` holds every issue no control owns, prefixed
with its key path because it is shown away from any field.
*/
export function groupChannelIssues(issues: readonly CustomizeIssue[]) {
  const groups: Partial<Record<ChannelFieldId | 'other', string[]>> = {};
  for (const { path, message } of issues) {
    const field = channelIssueField(path);
    if (field) (groups[field] ??= []).push(message);
    else (groups.other ??= []).push(path.length > 0 ? `${path.join('.')} ${message}` : message);
  }
  return groups;
}

export function groupIssues(issues: readonly CustomizeIssue[]) {
  const groups: Partial<Record<'items' | CustomizeFieldId | 'other', CustomizeIssue[]>> = {};
  // eslint-disable-next-line unicorn/prefer-group-by -- Object.groupBy is outside the configured TypeScript lib.
  for (const issue of issues) {
    const place = issueField(issue.path) ?? 'other';
    (groups[place] ??= []).push(issue);
  }
  return groups;
}
