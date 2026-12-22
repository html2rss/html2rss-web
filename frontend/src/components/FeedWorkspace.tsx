import type { ComponentChildren } from 'preact';
import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { FeedPreviewItem, FeedRecord } from '../api/contracts';
import { createdPreviewItems, FEED_ERROR_PREFIX } from '../feeds/feedsService';
import { useFeedPreview, type FeedPreview } from '../feed/useFeedPreview';
import { COPY } from '../journey/copy';
import { CheckIcon, ChevronIcon, SpinnerIcon } from './icons';
import { Notice } from './Notice';
import { PreviewItem } from './PreviewItem';

export const WORKSPACE_TITLE_ID = 'feed-workspace-title';
export const CUSTOMIZE_TOGGLE_ID = 'customize-toggle';

// Statuses no retry fixes: a missing feed, a bad request. 422 keeps its own sentence (recreate the feed).
const UNSERVABLE_CODES = new Set(['400', '404', '410'].map((status) => `PREVIEW_HTTP_${status}`));
// 401 and 403 count only as this app's own answer for a token that can never work: its plain-text feed error. A
// login gate or proxy in front of the app also answers 401/403 and keeps the page and retry.
const OWN_AUTH_CODES = new Set(['PREVIEW_HTTP_401', 'PREVIEW_HTTP_403']);

const isUnservable = (preview: FeedPreview) =>
  preview.status === 'failed' &&
  (UNSERVABLE_CODES.has(preview.code ?? '') ||
    (OWN_AUTH_CODES.has(preview.code ?? '') && preview.message.startsWith(FEED_ERROR_PREFIX)));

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

type CopySource = 'rss' | 'json';

/**
Copy feedback for the feed's two URLs: `copied` shows for a moment after a successful write and ends any manual
instruction. Where the clipboard API is missing or refuses (plain HTTP, restricted contexts), the outcome is
`manual` and `onManual` runs so the caller can select the text for the reader to copy by hand.
*/
function useCopyUrls(urls: Record<CopySource, string>, onManual: (source: CopySource) => void) {
  const [state, setState] = useState<{ source: CopySource; outcome: 'copied' | 'manual' }>();
  const resetReference = useRef<ReturnType<typeof globalThis.setTimeout> | undefined>(undefined);

  useEffect(() => setState(undefined), [urls.rss, urls.json]);
  useEffect(
    () => () => {
      if (resetReference.current) clearTimeout(resetReference.current);
    },
    []
  );

  const copy = async (source: CopySource) => {
    if (resetReference.current) clearTimeout(resetReference.current);
    try {
      await navigator.clipboard.writeText(urls[source]);
      setState({ source, outcome: 'copied' });
      resetReference.current = setTimeout(() => setState(undefined), 2500);
    } catch {
      setState({ source, outcome: 'manual' });
      onManual(source);
    }
  };

  return { state, copy };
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
  const jsonUrlReference = useRef<HTMLParagraphElement>(null);
  const { state: copyState, copy } = useCopyUrls({ rss: feedUrl, json: jsonFeedUrl }, (source) => {
    if (source === 'rss') {
      inputReference.current?.focus();
      inputReference.current?.select();
      return;
    }
    // The JSON URL has no field: it stands beside the status line, selected.
    setTimeout(() => {
      if (jsonUrlReference.current) getSelection()?.selectAllChildren(jsonUrlReference.current);
    }, 0);
  });
  const isCopied = (source: CopySource) => copyState?.source === source && copyState.outcome === 'copied';
  const manualOrNotice = copyState?.outcome === 'manual' ? COPY.copyManually : notice;
  const status = copyState?.outcome === 'copied' ? COPY.copied : manualOrNotice;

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
          onClick={() => void copy('rss')}
        >
          {isCopied('rss') ? COPY.copied : COPY.copyFeedUrl}
        </button>
        {isPublicPage && (
          <button type="button" class="btn btn--ghost btn--block" onClick={() => void copy('json')}>
            {isCopied('json') ? COPY.copied : COPY.copyJsonFeedUrl}
          </button>
        )}
        <p class="field-help feed-summary__status" role="status">
          {status}
        </p>
        {copyState?.outcome === 'manual' && copyState.source === 'json' && (
          <p class="field-help feed-summary__manual-url" ref={jsonUrlReference}>
            {jsonFeedUrl}
          </p>
        )}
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
What core's poor rating says above a created feed's items; a neutral tone gives it the alert icon, so the cue is
not position alone.
*/
export function PoorFeedNotice() {
  return (
    <Notice role="status" tone="neutral">
      <p>{COPY.feedLooksPoor}</p>
    </Notice>
  );
}

/**
The created feed on an instance without Customize: the feed and every item it serves, as creating it listed them
when they fit, else read from its JSON Feed. A feed core rates poor says so above the items.
*/
export function FeedWorkspace({ feed, onCreateAnother }: { feed: FeedRecord; onCreateAnother: () => void }) {
  const seed = useMemo(() => createdPreviewItems(feed.preview), [feed.preview]);
  const { preview, retry } = useFeedPreview(feed.json_public_url, true, seed);
  return (
    <Workbench
      side={<FeedSummary feed={feed} footer={<CreateAnotherLink onCreateAnother={onCreateAnother} />} />}
      count={preview.status === 'ready' ? COPY.previewItemCount(preview.items.length) : undefined}
      preview={
        <>
          {feed.preview?.looks_poor && <PoorFeedNotice />}
          <JsonFeedItems preview={preview} onRetry={retry} />
        </>
      }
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

  if (isUnservable(preview)) {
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
