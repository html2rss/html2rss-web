import type { ComponentChildren } from 'preact';
import { useEffect, useRef, useState } from 'preact/hooks';
import type { FeedPreviewItem, FeedRecord } from '../api/contracts';
import { useFeedPreview, type FeedPreview } from '../feed/useFeedPreview';
import { COPY } from '../journey/copy';
import { DominantField } from './DominantField';
import { PreviewItem } from './PreviewItem';

export const WORKSPACE_TITLE_ID = 'feed-workspace-title';

const absolute = (url: string) => (url.startsWith('http') ? url : `${location.origin}${url}`);

interface WorkspaceFrameProperties {
  side: ComponentChildren;
  actions: ComponentChildren;
  preview: ComponentChildren;
}

/**
Two panes under the top bar: the feed and its controls on the side, the items beside them. Each pane
scrolls on its own; the actions stay pinned under the side pane (a sticky bar when stacked). DOM order is
side, preview, actions, so stacked reading and Tab order match.
*/
export function WorkspaceFrame({ side, actions, preview }: WorkspaceFrameProperties) {
  return (
    <section class="feed-workspace" aria-labelledby={WORKSPACE_TITLE_ID}>
      <div class="feed-workspace__side layout-stack">{side}</div>
      <section
        class="feed-workspace__preview layout-stack layout-stack--tight"
        aria-label={COPY.previewRegion}
      >
        {preview}
      </section>
      <div class="feed-workspace__actions layout-stack layout-stack--tight">{actions}</div>
    </section>
  );
}

interface FeedSummaryProperties {
  feed: FeedRecord;
  /**
  The controls changed since this feed was created; its URL does not include them yet.
  */
  isStale?: boolean;
  notice?: string;
}

/**
The created feed: its URL with Copy, and ways to open it. Copy takes focus whenever a feed lands.
*/
export function FeedSummary({ feed, isStale = false, notice }: FeedSummaryProperties) {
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
    <div class="feed-summary layout-stack layout-stack--tight" data-stale={isStale || undefined}>
      <header class="layout-stack layout-stack--tight">
        <p class="ui-eyebrow">{COPY.feedReady}</p>
        <h1 id={WORKSPACE_TITLE_ID} class="feed-summary__title">
          {feed.name}
        </h1>
      </header>
      <DominantField
        className="feed-summary__url"
        id="feed-url"
        label={COPY.feedUrl}
        value={feedUrl}
        readOnly
        actionRef={copyButtonReference}
        actionLabel={COPY.copyFeedUrl}
        actionText={copied ? COPY.copied : COPY.copy}
        actionVariant={copied ? 'soft' : 'default'}
        onAction={() => void copyToClipboard()}
      />
      <p class="field-help feed-summary__status" role="status">
        {notice}
      </p>
      <div class="ui-actions feed-summary__links">
        <a href={feedUrl} class="btn btn--ghost" target="_blank" rel="noopener noreferrer">
          {COPY.openFeed}
        </a>
        <a
          href={absolute(feed.json_public_url)}
          class="btn btn--ghost"
          target="_blank"
          rel="noopener noreferrer"
        >
          {COPY.openJsonFeed}
        </a>
        {subscribeUrl && (
          <a href={subscribeUrl} class="btn btn--ghost">
            {COPY.openInFeedReader}
          </a>
        )}
      </div>
    </div>
  );
}

export function ItemList({ items, total }: { items: readonly FeedPreviewItem[]; total?: number }) {
  return (
    <>
      <p class="ui-eyebrow">{COPY.previewItemCount(items.length, total)}</p>
      <ul class="ui-item-list ui-item-list--compact" role="list">
        {items.map((item, index) => (
          <li key={index} class="ui-item">
            <PreviewItem
              title={item.title || COPY.customizeUntitled}
              url={item.url || undefined}
              publishedLabel={item.publishedLabel}
            />
          </li>
        ))}
      </ul>
    </>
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
          <span class="preview-feedback__spinner" aria-hidden="true" />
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
    <button type="button" class="btn btn--quiet btn--linkish" onClick={onCreateAnother}>
      {COPY.createAnother}
    </button>
  );
}

/**
The created feed on an instance without Customize: the feed and every item it serves.
*/
export function FeedWorkspace({ feed, onCreateAnother }: { feed: FeedRecord; onCreateAnother: () => void }) {
  const { preview, retry } = useFeedPreview(feed.json_public_url, true);
  return (
    <WorkspaceFrame
      side={<FeedSummary feed={feed} />}
      actions={
        <div class="ui-actions">
          <CreateAnotherLink onCreateAnother={onCreateAnother} />
        </div>
      }
      preview={<JsonFeedItems preview={preview} onRetry={retry} />}
    />
  );
}
