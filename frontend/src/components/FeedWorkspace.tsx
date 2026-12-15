import type { ComponentChildren } from 'preact';
import { useEffect, useRef, useState } from 'preact/hooks';
import type { FeedPreviewItem, FeedRecord } from '../api/contracts';
import { useFeedPreview, type FeedPreview } from '../feed/useFeedPreview';
import { COPY } from '../journey/copy';
import { CheckIcon, ChevronIcon, SpinnerIcon } from './icons';
import { PreviewItem } from './PreviewItem';

export const WORKSPACE_TITLE_ID = 'feed-workspace-title';
export const CUSTOMIZE_TOGGLE_ID = 'customize-toggle';

const absolute = (url: string) => (url.startsWith('http') ? url : `${location.origin}${url}`);

interface WorkbenchProperties {
  side: ComponentChildren;
  /**
  The preview's count line, e.g. "24 items".
  */
  count?: string;
  preview: ComponentChildren;
}

/**
Two panes on the page grid: the feed and its controls on columns 1-4, the preview on columns 5-12. Below 64rem
they stack, side first. On wide screens each pane scrolls on its own.
*/
export function Workbench({ side, count, preview }: WorkbenchProperties) {
  return (
    <div class="workbench layout-grid">
      <aside class="workbench__side" aria-labelledby={WORKSPACE_TITLE_ID}>
        {side}
      </aside>
      <section class="workbench__preview" aria-labelledby="preview-title">
        <div class="preview-head">
          <h2 id="preview-title" class="preview-head__title">
            {COPY.previewTitle}
          </h2>
          {count && <span class="preview-head__count">{count}</span>}
        </div>
        {preview}
      </section>
    </div>
  );
}

/**
Title block shared by the result and Customize panes. The source line carries the `source` view-transition
name, so the create URL field morphs into it.
*/
export function PaneHeader({
  eyebrow,
  title,
  source,
}: {
  eyebrow: ComponentChildren;
  title: string;
  source: string;
}) {
  return (
    <header class="pane-header">
      <p class="ui-eyebrow pane-header__eyebrow">{eyebrow}</p>
      <h1 id={WORKSPACE_TITLE_ID} class="pane-header__title">
        {title}
      </h1>
      <p class="pane-header__source">{source}</p>
    </header>
  );
}

interface FeedSummaryProperties {
  feed: FeedRecord;
  notice?: string;
  /**
  One line on the current Customize settings; present only where Customize is available.
  */
  customizeSummary?: string;
  onCustomize?: () => void;
  onCreateAnother: () => void;
}

/**
The created feed: its URL with Copy, ways to open it, the Customize entry, and the way back. Copy takes focus
whenever a feed lands.
*/
export function FeedSummary({
  feed,
  notice,
  customizeSummary,
  onCustomize,
  onCreateAnother,
}: FeedSummaryProperties) {
  const [copied, setCopied] = useState(false);
  const copyResetReference = useRef<ReturnType<typeof globalThis.setTimeout> | undefined>(undefined);
  const copyButtonReference = useRef<HTMLButtonElement>(null);
  const feedUrl = absolute(feed.public_url);
  const subscribeUrl = /^https?:\/\//i.test(feedUrl) ? `feed:${feedUrl}` : undefined;

  useEffect(() => {
    setCopied(false);
    copyButtonReference.current?.focus();
  }, [feed.feed_token]);

  useEffect(
    () => () => {
      if (copyResetReference.current) clearTimeout(copyResetReference.current);
    },
    []
  );

  const copyToClipboard = async () => {
    try {
      await navigator.clipboard.writeText(feedUrl);
      setCopied(true);
      if (copyResetReference.current) clearTimeout(copyResetReference.current);
      copyResetReference.current = setTimeout(() => setCopied(false), 2500);
    } catch {
      // Clipboard may be unavailable in restricted contexts.
    }
  };

  return (
    <div class="feed-summary">
      <PaneHeader
        eyebrow={
          <>
            <CheckIcon /> {COPY.feedReady}
          </>
        }
        title={feed.name}
        source={feed.url}
      />
      <div class="feed-summary__url">
        <label class="feed-summary__label" htmlFor="feed-url">
          {COPY.feedUrl}
        </label>
        <input id="feed-url" class="input input--mono feed-summary__input" value={feedUrl} readOnly />
        <button
          type="button"
          class="btn btn--primary btn--block"
          ref={copyButtonReference}
          onClick={() => void copyToClipboard()}
        >
          {copied ? COPY.copied : COPY.copyFeedUrl}
        </button>
        <p class="field-help feed-summary__status" role="status">
          {notice}
        </p>
        <div class="feed-summary__links">
          <a href={feedUrl} target="_blank" rel="noopener noreferrer">
            {COPY.openFeed}
          </a>
          <a href={absolute(feed.json_public_url)} target="_blank" rel="noopener noreferrer">
            {COPY.openJsonFeed}
          </a>
          {subscribeUrl && <a href={subscribeUrl}>{COPY.openInFeedReader}</a>}
        </div>
      </div>
      {onCustomize && (
        <button
          id={CUSTOMIZE_TOGGLE_ID}
          type="button"
          class="feed-summary__customize"
          aria-expanded="false"
          onClick={onCustomize}
        >
          <span class="feed-summary__customize-text">
            <span class="feed-summary__customize-title">{COPY.customize}</span>
            <span class="feed-summary__customize-summary">{customizeSummary}</span>
          </span>
          <ChevronIcon />
        </button>
      )}
      <CreateAnotherLink onCreateAnother={onCreateAnother} />
    </div>
  );
}

export function ItemList({ items }: { items: readonly FeedPreviewItem[] }) {
  return (
    <ul class="ui-item-list ui-item-list--card" role="list">
      {items.map((item, index) => (
        <li key={index} class="ui-item">
          <PreviewItem
            title={item.title || COPY.customizeUntitled}
            url={item.url || undefined}
            excerpt={item.excerpt}
            publishedLabel={item.publishedLabel}
          />
        </li>
      ))}
    </ul>
  );
}

/**
The created feed's own items, as its JSON Feed serves them.
*/
export function JsonFeedItems({ preview, onRetry }: { preview: FeedPreview; onRetry: () => void }) {
  if (preview.status === 'ready') return <ItemList items={preview.items} />;
  return (
    <div role="status" aria-live="polite">
      {preview.status === 'loading' && (
        <div class="preview-feedback preview-feedback--loading">
          <SpinnerIcon />
          <span>{COPY.previewChecking}</span>
        </div>
      )}
      {preview.status === 'failed' && (
        <div class="preview-feedback preview-feedback--error">
          <span>{preview.message}</span>
          {preview.retryable && (
            <button type="button" class="btn btn--quiet btn--linkish" onClick={onRetry}>
              {COPY.checkAgain}
            </button>
          )}
        </div>
      )}
    </div>
  );
}

export function CreateAnotherLink({ onCreateAnother }: { onCreateAnother: () => void }) {
  return (
    <button type="button" class="btn btn--quiet btn--linkish create-another" onClick={onCreateAnother}>
      <span aria-hidden="true">←</span> {COPY.createAnother}
    </button>
  );
}

/**
The created feed on an instance without Customize: the feed and every item it serves.
*/
export function FeedWorkspace({ feed, onCreateAnother }: { feed: FeedRecord; onCreateAnother: () => void }) {
  const { preview, retry } = useFeedPreview(feed.json_public_url, true);
  return (
    <Workbench
      side={<FeedSummary feed={feed} onCreateAnother={onCreateAnother} />}
      count={preview.status === 'ready' ? COPY.previewItemCount(preview.items.length) : undefined}
      preview={<JsonFeedItems preview={preview} onRetry={retry} />}
    />
  );
}
