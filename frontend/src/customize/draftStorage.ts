import { emptyDraft, type CustomizeDraft } from './customizeDraft';

// Unsaved Customize edits survive in-app Back, Forward and a reload within the tab. They are filters and
// selectors, never credentials, and the key carries only the feed token the page URL already shows.
const KEY_PREFIX = 'html2rss_customize_draft:';

function tabStorage(): Storage | undefined {
  try {
    return sessionStorage;
  } catch {
    return undefined;
  }
}

export function saveCustomizeDraft(feedToken: string, draft: CustomizeDraft): void {
  try {
    tabStorage()?.setItem(KEY_PREFIX + feedToken, JSON.stringify(draft));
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
The edits kept for this feed, or undefined. Stored values fill an empty draft, so a draft from another version
never leaves a field missing.
*/
export function loadCustomizeDraft(feedToken: string): CustomizeDraft | undefined {
  try {
    const raw = tabStorage()?.getItem(KEY_PREFIX + feedToken);
    if (!raw) return undefined;
    const stored = JSON.parse(raw) as Partial<CustomizeDraft> | null;
    if (!stored || typeof stored !== 'object') return undefined;
    const base = emptyDraft();
    return { ...base, ...stored, fields: { ...base.fields, ...stored.fields } };
  } catch {
    return undefined;
  }
}
