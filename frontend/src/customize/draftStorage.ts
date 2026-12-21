import { emptyDraft, type CustomizeDraft } from './customizeDraft';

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
The edits kept for this feed, or undefined. Stored values fill an empty draft, so a partial draft never leaves a
field missing.
*/
export function loadCustomizeDraft(feedToken: string): CustomizeDraft | undefined {
  try {
    const raw = tabStorage()?.getItem(KEY_PREFIX + feedToken);
    if (!raw) return undefined;
    const stored: unknown = JSON.parse(raw);
    if (!isPlainObject(stored) || stored.version !== DRAFT_VERSION || !isPlainObject(stored.draft)) {
      return undefined;
    }
    const base = emptyDraft();
    const fields = isPlainObject(stored.draft.fields) ? stored.draft.fields : {};
    return { ...base, ...stored.draft, fields: { ...base.fields, ...fields } };
  } catch {
    return undefined;
  }
}
