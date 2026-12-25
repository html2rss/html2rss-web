import { useRef, useState } from 'preact/hooks';
import { COPY } from '../journey/copy';

/**
Body for the iOS Shortcut utility-help Notice: setup steps + a read-only prefix with Copy.
*/
export function IosShortcutHelp({ createPrefillPrefix }: { createPrefillPrefix: string }) {
  const [copied, setCopied] = useState(false);
  const copyResetReference = useRef<ReturnType<typeof globalThis.setTimeout> | undefined>(undefined);

  const copyToClipboard = async (text: string) => {
    try {
      await navigator.clipboard.writeText(text);
      setCopied(true);
      if (copyResetReference.current) clearTimeout(copyResetReference.current);
      copyResetReference.current = setTimeout(() => setCopied(false), 2500);
    } catch {
      // Clipboard may be unavailable in restricted contexts.
    }
  };

  return (
    <>
      <ol>
        <li>
          Add <strong>{COPY.iosShortcutActionShareSheet}</strong>
        </li>
        <li>
          Add <strong>{COPY.iosShortcutActionUrlEncode}</strong>
        </li>
        <li>
          Add <strong>{COPY.iosShortcutActionOpen}</strong>
          {' — '}
          <span>{COPY.iosShortcutOpenDetail}</span>
        </li>
      </ol>
      <div class="notice__prefix-field">
        <label class="ui-eyebrow ui-eyebrow--ghost" htmlFor="ios-shortcut-create-prefix">
          {COPY.prefix}
        </label>
        <input
          id="ios-shortcut-create-prefix"
          class="input input--mono"
          value={createPrefillPrefix}
          readOnly
        />
        <button
          type="button"
          class="btn btn--ghost"
          aria-label={COPY.copyCreatePrefillPrefix}
          onClick={() => void copyToClipboard(createPrefillPrefix)}
        >
          {copied ? COPY.copied : COPY.copy}
        </button>
      </div>
      <p class="notice__meta">
        <a href="shortcuts://create-shortcut" class="notice__secondary-link">
          {COPY.iosShortcutOpenEditor}
        </a>
      </p>
    </>
  );
}
