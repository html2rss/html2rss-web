import type { ComponentChildren } from 'preact';
import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { FeedPreviewItem, FeedRecord } from '../api/contracts';
import { createdPreviewItems } from '../feeds/feedsService';
import { useFeedPreview, type FeedPreview } from '../feed/useFeedPreview';
import { COPY } from '../journey/copy';
import { CheckIcon, ChevronIcon, SpinnerIcon } from './icons';
import { Notice } from './Notice';
import { PreviewItem } from './PreviewItem';

export const WORKSPACE_TITLE_ID = 'feed-workspace-title';
export const CUSTOMIZE_TOGGLE_ID = 'customize-toggle';

// Statuses no retry fixes: a bad or revoked token, a missing feed. 422 keeps its own sentence (recreate the feed).
const UNSERVABLE_CODES = new Set(
  ['400', '401', '403', '404', '410'].map((status) => `PREVIEW_HTTP_${status}`)
);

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
  source?: string;
}) {
  return (
    <header class="pane-header">
      <p class="ui-eyebrow pane-header__eyebrow">{eyebrow}</p>
      <h1 id={WORKSPACE_TITLE_ID} class="pane-header__title" title={title}>
        {title}
      </h1>
      {source && <p class="pane-header__source">{source}</p>}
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
  /**
  The public page: its own eyebrow, and Copy JSON Feed URL as a secondary action.
  */
  isPublicPage?: boolean;
  /**
  Last line of the pane: the way out of this view.
  */
  footer: ComponentChildren;
}

/**
Copy feedback for one URL: `copied` shows for a moment after a successful write. Where the clipboard API is missing
or refuses (plain HTTP, restricted contexts), `isManual` is set and `onManual` runs so the caller can select the
text for the reader to copy by hand.
*/
function useCopyUrl(url: string, onManual: () => void) {
  const [state, setState] = useState<'idle' | 'copied' | 'manual'>('idle');
  const resetReference = useRef<ReturnType<typeof globalThis.setTimeout> | undefined>(undefined);

  useEffect(() => setState('idle'), [url]);
  useEffect(
    () => () => {
      if (resetReference.current) clearTimeout(resetReference.current);
    },
    []
  );

  const copy = async () => {
    if (resetReference.current) clearTimeout(resetReference.current);
    try {
      await navigator.clipboard.writeText(url);
      setState('copied');
      resetReference.current = setTimeout(() => setState('idle'), 2500);
    } catch {
      setState('manual');
      onManual();
    }
  };

  return { copied: state === 'copied', isManual: state === 'manual', copy };
}

/**
The feed: its URL with Copy, the subscribe link, the Customize entry where available, and the way out. Copy
takes focus whenever a feed lands.
*/
export function FeedSummary({
  feed,
  notice,
  customizeSummary,
  onCustomize,
  isPublicPage,
  footer,
}: FeedSummaryProperties) {
  const copyButtonReference = useRef<HTMLButtonElement>(null);
  const feedUrl = absolute(feed.public_url);
  const jsonFeedUrl = absolute(feed.json_public_url);
  const subscribeUrl = /^https?:\/\//i.test(feedUrl) ? `feed:${feedUrl}` : undefined;
  const inputReference = useRef<HTMLInputElement>(null);
  const jsonUrlReference = useRef<HTMLSpanElement>(null);
  const rss = useCopyUrl(feedUrl, () => {
    inputReference.current?.focus();
    inputReference.current?.select();
  });
  // The JSON URL has no field: it appears in the status line, selected.
  const json = useCopyUrl(jsonFeedUrl, () =>
    setTimeout(() => {
      if (jsonUrlReference.current) getSelection()?.selectAllChildren(jsonUrlReference.current);
    }, 0)
  );
  const isManual = rss.isManual || json.isManual;
  const manualOrNotice = isManual ? COPY.copyManually : notice;
  const status = rss.copied || json.copied ? COPY.copied : manualOrNotice;

  useEffect(() => {
    copyButtonReference.current?.focus();
  }, [feed.feed_token]);

  return (
    <div class="feed-summary">
      <PaneHeader
        eyebrow={
          isPublicPage ? (
            COPY.feedEyebrow
          ) : (
            <>
              <CheckIcon /> {COPY.feedReady}
            </>
          )
        }
        title={feed.name}
        source={feed.url}
      />
      <div class="feed-summary__url">
        <label class="feed-summary__label" htmlFor="feed-url">
          {COPY.feedUrl}
        </label>
        <input
          id="feed-url"
          class="input input--mono feed-summary__input"
          ref={inputReference}
          value={feedUrl}
          readOnly
        />
        <button
          type="button"
          class="btn btn--primary btn--block"
          ref={copyButtonReference}
          onClick={() => void rss.copy()}
        >
          {rss.copied ? COPY.copied : COPY.copyFeedUrl}
        </button>
        {isPublicPage && (
          <button type="button" class="btn btn--ghost btn--block" onClick={() => void json.copy()}>
            {json.copied ? COPY.copied : COPY.copyJsonFeedUrl}
          </button>
        )}
        <p class="field-help feed-summary__status" role="status">
          {status}
          {json.isManual && status === COPY.copyManually && (
            <>
              {' '}
              <span class="feed-summary__manual-url" ref={jsonUrlReference}>
                {jsonFeedUrl}
              </span>
            </>
          )}
        </p>
        {subscribeUrl && (
          <div class="feed-summary__links">
            <a href={subscribeUrl}>{COPY.openInFeedReader}</a>
          </div>
        )}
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
      {footer}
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
The created feed on an instance without Customize: the feed and every item it serves, as creating it listed them
when they fit, else read from its JSON Feed.
*/
export function FeedWorkspace({ feed, onCreateAnother }: { feed: FeedRecord; onCreateAnother: () => void }) {
  const seed = useMemo(() => createdPreviewItems(feed.preview), [feed.preview]);
  const { preview, retry } = useFeedPreview(feed.json_public_url, true, seed);
  return (
    <Workbench
      side={<FeedSummary feed={feed} footer={<CreateAnotherLink onCreateAnother={onCreateAnother} />} />}
      count={preview.status === 'ready' ? COPY.previewItemCount(preview.items.length) : undefined}
      preview={<JsonFeedItems preview={preview} onRetry={retry} />}
    />
  );
}

/**
The quiet way from a public feed page to the app home.
*/
export function CreateYourOwnLink() {
  return (
    <a class="btn btn--quiet btn--linkish create-another" href="#/create">
      {COPY.createYourOwn}
    </a>
  );
}

/**
Any served feed by its URL path, with no token and no Customize: the side pane copies the feed URLs, the preview
lists the `.json` feed's items. Title and source come from that JSON Feed.
*/
export function PublicFeedPage({ path }: { path: string }) {
  const rssPath = `/${path}`;
  const jsonPath = `${rssPath}.json`;
  const { preview, retry } = useFeedPreview(jsonPath, true);

  if (preview.status === 'failed' && UNSERVABLE_CODES.has(preview.code ?? '')) {
    return (
      <div class="layout-grid page-loading">
        <Notice className="layout-center" tone="error" title={COPY.feedNotFoundTitle}>
          <p>{COPY.feedNotFoundBody}</p>
          <CreateYourOwnLink />
        </Notice>
      </div>
    );
  }

  const ready = preview.status === 'ready' ? preview : undefined;
  const feed: FeedRecord = {
    id: path,
    name: ready?.title ?? path,
    url: ready?.homePageUrl ?? '',
    feed_token: path,
    public_url: rssPath,
    json_public_url: jsonPath,
    created_at: '',
    updated_at: '',
  };

  return (
    <Workbench
      side={<FeedSummary feed={feed} isPublicPage footer={<CreateYourOwnLink />} />}
      count={ready ? COPY.previewItemCount(ready.items.length) : undefined}
      preview={<JsonFeedItems preview={preview} onRetry={retry} />}
    />
  );
}
