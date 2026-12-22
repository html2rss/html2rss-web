import { emptyDraft, MAX_PAGES, type CustomizeDraft } from './customizeDraft';

// Unsaved Customize edits survive in-app Back, Forward and a reload within the tab. The key carries the feed
// token, a capability the page URL already shows; tab-scoped storage adds negligible exposure. The draft is
// filters and selectors. Bump the version when the draft's shape changes: older drafts are then ignored.
const KEY_PREFIX = 'html2rss_customize_draft:';
const DRAFT_VERSION = 1;

function tabStorage(): Storage | undefined {
  try {
    return sessionStorage;
  } catch {
    return undefined;
  }
}

const isPlainObject = (value: unknown): value is Record<string, unknown> =>
  typeof value === 'object' && value !== null && !Array.isArray(value);

export function saveCustomizeDraft(feedToken: string, draft: CustomizeDraft): void {
  try {
    tabStorage()?.setItem(KEY_PREFIX + feedToken, JSON.stringify({ version: DRAFT_VERSION, draft }));
  } catch {
    // Storage full or blocked: the edits simply are not kept.
  }
}

export function clearCustomizeDraft(feedToken: string): void {
  try {
    tabStorage()?.removeItem(KEY_PREFIX + feedToken);
  } catch {
    // Nothing kept, nothing to clear.
  }
}

/**
Copies from `stored` only the keys `base` has, and only when the value has the type of the default. Unknown keys and
wrong-typed values fall back to the empty draft.
*/
function sanitize<T extends object>(base: T, stored: Record<string, unknown>): T {
  const result = { ...base } as Record<string, unknown>;
  for (const [key, fallback] of Object.entries(base)) {
    const value = stored[key];
    if (key === 'fields') {
      result[key] = sanitize(fallback as object, isPlainObject(value) ? value : {});
    } else if (key === 'pages') {
      if (Number.isSafeInteger(value) && (value as number) >= 1 && (value as number) <= MAX_PAGES) {
        result[key] = value;
      }
    } else if (typeof value === typeof fallback) {
      result[key] = value;
    }
  }
  return result as T;
}

/**
The edits kept for this feed, or undefined. Only known keys of the right type survive, over an empty draft.
*/
export function loadCustomizeDraft(feedToken: string): CustomizeDraft | undefined {
  try {
    const raw = tabStorage()?.getItem(KEY_PREFIX + feedToken);
    if (!raw) return undefined;
    const stored: unknown = JSON.parse(raw);
    const isCurrent =
      isPlainObject(stored) && stored.version === DRAFT_VERSION && isPlainObject(stored.draft);
    return isCurrent ? sanitize(emptyDraft(), stored.draft as Record<string, unknown>) : undefined;
  } catch {
    return undefined;
  }
}
