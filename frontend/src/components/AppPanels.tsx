import { useEffect, useLayoutEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { JSX, RefObject } from 'preact';
import { Bookmarklet } from './Bookmarklet';
import { IosShortcut } from './IosShortcut';
import { DominantField } from './DominantField';
import { Notice } from './Notice';
import type { CatalogEntry } from '../catalog';
import { catalogFeedHref, findCatalogEntries } from '../catalog';
import type { AppViewModel } from '../feed';
import { COPY } from '../journey/copy';
import { CUSTOMIZE_ENTRY_ID } from '../customize';

export interface FeedFormData {
  url: string;
}

export interface FeedFieldErrors {
  url: string;
  form: string;
}

type CreatePanelViewModel = Exclude<AppViewModel, { kind: 'result' | 'customize' }>;

interface CreateFeedPanelProperties {
  focusComposerKey: number;
  viewModel: CreatePanelViewModel;
  isCreating: boolean;
  feedFormData: FeedFormData;
  feedFieldErrors: FeedFieldErrors;
  submitDisabled: boolean;
  feedCreationEnabled: boolean;
  catalogEntries: CatalogEntry[];
  featuredFeeds: CatalogEntry[];
  tokenDraft: string;
  onFeedSubmit: (event: Event) => void;
  onFeedFieldChange: (key: 'url', value: string) => void;
  onTokenDraftChange: (value: string) => void;
  onSaveToken: () => void;
  onCancelTokenPrompt: () => void;
  onRetryCreate: () => void;
  /**
  Present only when Customize is available; offered after an empty extraction.
  */
  onCustomize?: () => void;
}

interface UrlEntrySectionProperties {
  url: string;
  disabled: boolean;
  error: string;
  isCreating: boolean;
  feedCreationEnabled: boolean;
  catalogEntries: CatalogEntry[];
  featuredFeeds: CatalogEntry[];
  inputRef: RefObject<HTMLInputElement | null>;
  onInput: (value: string) => void;
  onClear: () => void;
}

const CATALOG_FIND_LISTBOX_ID = 'catalog-find-hits';

function catalogHitOptionId(index: number): string {
  return `${CATALOG_FIND_LISTBOX_ID}-option-${index}`;
}

function entryHost(entry: CatalogEntry): string {
  try {
    return new URL(entry.channelUrl).hostname.replace(/^www\./, '');
  } catch {
    return '';
  }
}

interface CatalogHitListProperties {
  entries: readonly CatalogEntry[];
  ariaLabel: string;
  listboxId?: string;
  activeIndex?: number;
}

/**
Catalog entries as one bordered card list; every row is the link: title, one-line description, source domain.
With `listboxId` the rows are the options of the URL field's combobox.
*/
function CatalogHitList({ entries, ariaLabel, listboxId, activeIndex }: CatalogHitListProperties) {
  const isListbox = listboxId !== undefined;

  return (
    <div
      class="ui-item-list ui-item-list--card"
      id={listboxId}
      role={isListbox ? 'listbox' : 'list'}
      aria-label={ariaLabel}
    >
      {entries.map((entry, index) => {
        const isActive = isListbox && activeIndex === index;
        const host = entryHost(entry);
        const hit = (
          <a
            key={entry.id}
            id={isListbox ? catalogHitOptionId(index) : undefined}
            href={catalogFeedHref(entry)}
            rel="noopener"
            class="ui-item__row feature-row"
            role={isListbox ? 'option' : undefined}
            aria-selected={isListbox ? isActive : undefined}
            data-active={isActive ? '' : undefined}
            aria-label={entry.title}
          >
            <span class="feature-row__title">{entry.title}</span>
            {host && <span class="feature-row__host">{host}</span>}
            {entry.description && <span class="feature-row__description">{entry.description}</span>}
          </a>
        );

        if (isListbox) return hit;

        return (
          <div key={entry.id} class="ui-item" role="listitem">
            {hit}
          </div>
        );
      })}
    </div>
  );
}

function feedDirectoryHref(): string {
  const directoryUrl = new URL('https://html2rss.github.io/feed-directory/');
  if (globalThis.window === undefined) return directoryUrl.href;

  const instanceUrl = new URL('/', location.origin);
  directoryUrl.hash = `!url=${encodeURIComponent(instanceUrl.href)}`;
  return directoryUrl.href;
}

function FeedDirectoryEscape({ catalogCount }: { catalogCount: number }) {
  return (
    <a href={feedDirectoryHref()} target="_blank" rel="noopener noreferrer" class="utility-link">
      {COPY.browseFeedDirectory(catalogCount)}
    </a>
  );
}

function FeaturedFeeds({ featuredFeeds }: { featuredFeeds: readonly CatalogEntry[] }) {
  return (
    <section class="featured" aria-labelledby="featured-feeds-title">
      <h2 id="featured-feeds-title" class="ui-eyebrow">
        {COPY.featuredFeeds}
      </h2>
      <CatalogHitList entries={featuredFeeds} ariaLabel={COPY.featuredFeeds} />
    </section>
  );
}

function UrlEntrySection({
  url,
  disabled,
  error,
  isCreating,
  feedCreationEnabled,
  catalogEntries,
  featuredFeeds,
  inputRef,
  onInput,
  onClear,
}: UrlEntrySectionProperties) {
  const catalogHits = useMemo(() => findCatalogEntries(url, catalogEntries), [url, catalogEntries]);
  const [activeHitIndex, setActiveHitIndex] = useState<number | undefined>(undefined);
  const hasHits = catalogHits.length > 0;
  const shouldShowStarters =
    featuredFeeds.length > 0 && (!feedCreationEnabled || (url.trim() === '' && !hasHits && !isCreating));

  useEffect(() => {
    setActiveHitIndex(undefined);
  }, [catalogHits]);

  const handleUrlKeyDown: NonNullable<JSX.IntrinsicElements['input']['onKeyDown']> = (event) => {
    if (!hasHits || event.isComposing || event.repeat) return;

    if (event.key === 'ArrowDown') {
      event.preventDefault();
      setActiveHitIndex((current) => (current === undefined ? 0 : (current + 1) % catalogHits.length));
      return;
    }

    if (event.key === 'ArrowUp') {
      event.preventDefault();
      setActiveHitIndex((current) =>
        current === undefined
          ? catalogHits.length - 1
          : (current - 1 + catalogHits.length) % catalogHits.length
      );
      return;
    }

    if (event.key === 'Escape') {
      if (activeHitIndex === undefined) return;
      event.preventDefault();
      setActiveHitIndex(undefined);
      return;
    }

    if (activeHitIndex === undefined || event.key !== 'Enter') return;

    const active = catalogHits[activeHitIndex];
    if (!active) return;

    event.preventDefault();
    location.assign(catalogFeedHref(active));
  };

  return (
    <>
      <DominantField
        className="create-field"
        id="url"
        label={COPY.urlLabel}
        value={url}
        placeholder={COPY.urlPlaceholder}
        inputMode="url"
        autoCapitalize="off"
        spellcheck={false}
        autoFocus
        inputRef={inputRef}
        submitLabel={isCreating ? COPY.creating : COPY.createFeed}
        clearLabel={COPY.clearUrl}
        isBusy={isCreating}
        disabled={disabled}
        error={error}
        aria-controls={hasHits ? CATALOG_FIND_LISTBOX_ID : undefined}
        aria-expanded={hasHits}
        aria-activedescendant={activeHitIndex === undefined ? undefined : catalogHitOptionId(activeHitIndex)}
        onKeyDown={handleUrlKeyDown}
        onInput={(event) => onInput(event.currentTarget.value)}
        onClear={() => {
          onClear();
          inputRef.current?.focus();
        }}
      />

      {hasHits && (
        <div role="status" class="create-hits">
          <p class="field-help">{COPY.catalogFindHint}</p>
          <CatalogHitList
            entries={catalogHits}
            ariaLabel={COPY.catalogFindHitsLabel}
            listboxId={CATALOG_FIND_LISTBOX_ID}
            activeIndex={activeHitIndex}
          />
        </div>
      )}

      {!feedCreationEnabled && <p class="field-help field-help--alert">{COPY.creationDisabled}</p>}

      {shouldShowStarters && <FeaturedFeeds featuredFeeds={featuredFeeds} />}
    </>
  );
}

interface TokenGateSectionProperties {
  tokenDraft: string;
  tokenError: string;
  isCreating: boolean;
  inputRef: RefObject<HTMLInputElement | null>;
  onTokenDraftChange: (value: string) => void;
  onSaveToken: () => void;
  onCancelTokenPrompt: () => void;
}

function TokenGateSection({
  tokenDraft,
  tokenError,
  isCreating,
  inputRef,
  onTokenDraftChange,
  onSaveToken,
  onCancelTokenPrompt,
}: TokenGateSectionProperties) {
  return (
    <div
      class="token-gate ui-card ui-card--padded ui-card--framed"
      role="group"
      aria-labelledby="access-token-title"
    >
      <div class="token-gate__copy">
        <h2 id="access-token-title" class="ui-display-title">
          {COPY.tokenTitle}
        </h2>
        <p class="ui-eyebrow">{COPY.tokenHint}</p>
      </div>
      <label class="field-block" htmlFor="access-token">
        <input
          id="access-token"
          name="access-token"
          type="password"
          class="input input--mono"
          aria-label={COPY.tokenTitle}
          placeholder={COPY.tokenPlaceholder}
          autoComplete="off"
          autoCapitalize="off"
          autoCorrect="off"
          spellcheck={false}
          data-1p-ignore="true"
          data-lpignore="true"
          ref={inputRef}
          value={tokenDraft}
          onKeyDown={(event) => {
            if (event.key !== 'Enter') return;

            event.preventDefault();
            // Same rule as the disabled Save button: a repeat submit would supersede the pending create.
            if (!isCreating) void onSaveToken();
          }}
          onInput={(event) => onTokenDraftChange(event.currentTarget.value)}
        />
        {tokenError ? <span class="field-error">{tokenError}</span> : undefined}
      </label>
      <a
        href="https://html2rss.github.io/reference/web/env-variables/#html2rss_access_token"
        target="_blank"
        rel="noopener noreferrer"
        class="token-gate__nudge token-gate__nudge-link"
      >
        {COPY.dockerSetup}
      </a>
      <div class="token-gate__actions">
        <button type="button" class="btn btn--primary" disabled={isCreating} onClick={onSaveToken}>
          {isCreating ? COPY.creating : COPY.saveAndContinue}
        </button>
      </div>
      <div class="token-gate__back">
        <button type="button" class="btn btn--quiet btn--linkish" onClick={onCancelTokenPrompt}>
          {COPY.back}
        </button>
      </div>
    </div>
  );
}

interface ActionFeedbackProperties {
  pageUrl: string;
  failureMessage: string;
  isCreating: boolean;
  isShowRetryButton: boolean;
  onRetryCreate: () => void;
  onCustomize?: () => void;
}

function pageHost(url: string): string {
  try {
    return new URL(url).hostname;
  } catch {
    return url;
  }
}

function ActionFeedback({
  pageUrl,
  failureMessage,
  isCreating,
  isShowRetryButton,
  onRetryCreate,
  onCustomize,
}: ActionFeedbackProperties) {
  return (
    <>
      {failureMessage && (
        <Notice
          tone="error"
          title={isShowRetryButton ? COPY.createFailedRetryTitle : COPY.createFailedTitle}
          actions={
            (isShowRetryButton || onCustomize) && (
              <>
                {isShowRetryButton && (
                  <button type="button" class="btn btn--ghost" onClick={onRetryCreate}>
                    {COPY.tryAgain}
                  </button>
                )}
                {onCustomize && (
                  <button id={CUSTOMIZE_ENTRY_ID} type="button" class="btn btn--ghost" onClick={onCustomize}>
                    {COPY.customizeEntryEmpty}
                  </button>
                )}
              </>
            )
          }
        >
          <p>{failureMessage}</p>
        </Notice>
      )}

      {isCreating && (
        <Notice state="loading" title={COPY.creating}>
          <p>
            {COPY.creatingReading} <span class="notice__host">{pageHost(pageUrl)}</span>.{' '}
            {COPY.creatingDetail}
          </p>
        </Notice>
      )}
    </>
  );
}

export function CreateFeedPanel({
  focusComposerKey,
  viewModel,
  isCreating: flowCreating,
  feedFormData,
  feedFieldErrors,
  submitDisabled,
  feedCreationEnabled,
  catalogEntries,
  featuredFeeds,
  tokenDraft,
  onFeedSubmit,
  onFeedFieldChange,
  onTokenDraftChange,
  onSaveToken,
  onCancelTokenPrompt,
  onRetryCreate,
  onCustomize,
}: CreateFeedPanelProperties) {
  const urlInputReference = useRef<HTMLInputElement>(null);
  const tokenInputReference = useRef<HTMLInputElement>(null);
  const tokenDialogReference = useRef<HTMLDialogElement>(null);

  const isTokenPrompt = viewModel.kind === 'token_prompt';
  const isSubmitting = viewModel.kind === 'submitting';
  const creationError =
    viewModel.kind === 'error' || viewModel.kind === 'token_prompt' ? viewModel.error : undefined;
  const tokenError = viewModel.kind === 'token_prompt' ? viewModel.tokenError : '';
  const errorKind = viewModel.kind === 'error' ? viewModel.errorKind : creationError?.kind;
  const failureMessage = isTokenPrompt
    ? ''
    : (viewModel.kind === 'error' ? viewModel.message : undefined) ||
      creationError?.message ||
      feedFieldErrors.form;
  const isShowRetryButton = Boolean(
    creationError && creationError.nextAction === 'retry' && creationError.retryAction !== 'none'
  );
  const isCreatingFeed = !isTokenPrompt && isSubmitting;
  const tokenCreating = isTokenPrompt && flowCreating;

  useLayoutEffect(() => {
    if (isTokenPrompt || !urlInputReference.current || globalThis.window === undefined) return;

    const focusHandle = requestAnimationFrame(() => {
      const input = urlInputReference.current;
      if (!input) return;

      input.focus();
      input.select();
    });

    return () => cancelAnimationFrame(focusHandle);
  }, [focusComposerKey, isTokenPrompt]);

  useLayoutEffect(() => {
    if (!isTokenPrompt || !tokenInputReference.current || globalThis.window === undefined) return;

    const focusHandle = requestAnimationFrame(() => {
      tokenInputReference.current?.focus();
    });

    return () => cancelAnimationFrame(focusHandle);
  }, [isTokenPrompt]);

  useLayoutEffect(() => {
    const dialog = tokenDialogReference.current;
    if (!dialog || !isTokenPrompt) return;

    try {
      if (!dialog.open) dialog.showModal();
    } catch {
      dialog.setAttribute('open', '');
    }

    if (!dialog.open) dialog.setAttribute('open', '');

    return () => {
      try {
        if (dialog.open) dialog.close();
      } catch {
        dialog.removeAttribute('open');
      }
    };
  }, [isTokenPrompt]);

  return (
    <form
      class="create-view layout-grid"
      onSubmit={onFeedSubmit}
      data-state={viewModel.kind}
      data-error-kind={errorKind}
    >
      <div class="create-view__column layout-center" inert={isTokenPrompt || undefined}>
        <h1 class="create-view__title">{COPY.landingTitle}</h1>
        <UrlEntrySection
          url={feedFormData.url}
          disabled={submitDisabled}
          error={feedFieldErrors.url}
          isCreating={isCreatingFeed}
          feedCreationEnabled={feedCreationEnabled}
          catalogEntries={catalogEntries}
          featuredFeeds={featuredFeeds}
          inputRef={urlInputReference}
          onInput={(value) => onFeedFieldChange('url', value)}
          onClear={() => onFeedFieldChange('url', '')}
        />
        <ActionFeedback
          pageUrl={feedFormData.url}
          failureMessage={failureMessage}
          isCreating={isCreatingFeed}
          isShowRetryButton={isShowRetryButton}
          onRetryCreate={onRetryCreate}
          onCustomize={creationError?.code === 'EXTRACTION_EMPTY' ? onCustomize : undefined}
        />
      </div>
      {isTokenPrompt ? (
        <dialog
          ref={tokenDialogReference}
          class="token-dialog"
          aria-labelledby="access-token-title"
          onCancel={(event) => {
            event.preventDefault();
            onCancelTokenPrompt();
          }}
          onClick={(event) => {
            if (event.target === event.currentTarget) onCancelTokenPrompt();
          }}
        >
          <TokenGateSection
            tokenDraft={tokenDraft}
            tokenError={tokenError}
            isCreating={tokenCreating}
            inputRef={tokenInputReference}
            onTokenDraftChange={onTokenDraftChange}
            onSaveToken={onSaveToken}
            onCancelTokenPrompt={onCancelTokenPrompt}
          />
        </dialog>
      ) : undefined}
    </form>
  );
}

interface TaskLinksProperties {
  hasAccessToken: boolean;
  catalogCount: number;
  onClearToken: () => void;
  bookmarkletHelpExpanded: boolean;
  iosShortcutHelpExpanded: boolean;
  onShowBookmarkletHelp: () => void;
  onShowIosShortcutHelp: () => void;
}

/**
Task links for the top bar: directory, utility helpers, and Logout when a token is saved.
*/
export function TaskLinks({
  hasAccessToken,
  catalogCount,
  onClearToken,
  bookmarkletHelpExpanded,
  iosShortcutHelpExpanded,
  onShowBookmarkletHelp,
  onShowIosShortcutHelp,
}: TaskLinksProperties) {
  return (
    <>
      <FeedDirectoryEscape catalogCount={catalogCount} />
      <Bookmarklet expanded={bookmarkletHelpExpanded} onClick={onShowBookmarkletHelp} />
      <IosShortcut expanded={iosShortcutHelpExpanded} onClick={onShowIosShortcutHelp} />
      {hasAccessToken && (
        <button type="button" class="utility-button" onClick={onClearToken}>
          {COPY.logout}
        </button>
      )}
    </>
  );
}

/**
In-flow page footer with project links (docs, install, API contract, source).
*/
export function ProjectLinks({ openapiUrl }: { openapiUrl?: string }) {
  const normalizedOpenapiUrl = normalizeLocalOriginUrl(openapiUrl);

  return (
    <footer class="app-footer">
      <nav class="app-footer__links layout-page" aria-label={COPY.projectLinks}>
        <a
          href="https://html2rss.github.io/web-application/"
          target="_blank"
          rel="noopener noreferrer"
          class="utility-link"
        >
          {COPY.documentation}
        </a>
        <a
          href="https://hub.docker.com/r/html2rss/web"
          target="_blank"
          rel="noopener noreferrer"
          class="utility-link"
        >
          {COPY.dockerInstall}
        </a>
        {openapiUrl && (
          <a
            href={normalizedOpenapiUrl ?? openapiUrl}
            target="_blank"
            rel="noopener noreferrer"
            class="utility-link"
          >
            {COPY.openapiSpec}
          </a>
        )}
        <a
          href="https://github.com/html2rss/html2rss-web"
          target="_blank"
          rel="noopener noreferrer"
          class="utility-link"
        >
          {COPY.sourceCode}
        </a>
      </nav>
    </footer>
  );
}

function normalizeLocalOriginUrl(value?: string): string | undefined {
  if (!value || globalThis.window === undefined) return value;

  try {
    const target = new URL(value, location.origin);
    const current = new URL(location.origin);
    const isLocalHost = (host: string) => host === 'localhost' || host === '127.0.0.1';

    return isLocalHost(current.hostname) && isLocalHost(target.hostname) && target.port !== current.port
      ? `${current.origin}${target.pathname}${target.search}${target.hash}`
      : target.href;
  } catch {
    return value;
  }
}
