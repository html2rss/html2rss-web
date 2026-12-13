import type { JSX } from 'preact';
import { useEffect, useRef } from 'preact/hooks';
import { ResultDisplay } from './ResultDisplay';
import { CreateFeedPanel, UtilityStrip } from './AppPanels';
import { IosShortcutHelp } from './IosShortcutHelp';
import { REFINE_ENTRY_ID, RefineWorkspace, type RefineCandidates, type RefinePreview } from '../refine';
import { Notice } from './Notice';
import { COPY } from '../journey/copy';
import { useSession } from '../session';
import { useFeedFlow, type UtilityHelpKind } from '../feed';
import { buildAppRouteHref, buildCreatePrefillPrefix, useAppRoute } from '../routes/appRoute';

function BrandLockup({ onNavigateHome }: { onNavigateHome: () => void }) {
  return (
    <a
      class="brand-lockup"
      href={buildAppRouteHref({ kind: 'create' })}
      aria-label="html2rss"
      onClick={(event) => {
        event.preventDefault();
        onNavigateHome();
      }}
    >
      <span class="brand-lockup__mark" aria-hidden="true">
        <span />
        <span />
        <span />
      </span>
      <strong class="brand-lockup__wordmark">html2rss</strong>
    </a>
  );
}

function utilityHelpControlId(kind: UtilityHelpKind): string {
  return kind === 'bookmarklet' ? 'bookmarklet' : 'ios-shortcut';
}

export function App() {
  const { route, navigate, createEntryKey } = useAppRoute();
  const dismissHelpButtonReference = useRef<HTMLButtonElement>(null);
  const lastUtilityHelpReference = useRef<UtilityHelpKind | undefined>(undefined);
  const createPrefillPrefix = buildCreatePrefillPrefix();

  const {
    token,
    hasToken,
    metadata,
    catalogEntries,
    featuredFeeds,
    isLoading: sessionLoading,
    metadataError,
    tokenStateError,
    saveToken,
    clearToken,
    feedCreationEnabled,
    mayCreate,
  } = useSession();

  const {
    viewModel,
    isCreating,
    clearError,
    feedFormData,
    feedFieldErrors,
    tokenDraft,
    utilityHelp,
    focusCreateComposerKey,
    submitDisabled: flowSubmitDisabled,
    onFeedFieldChange,
    onFeedSubmit,
    onSaveToken,
    onCancelTokenPrompt,
    onRetryCreate,
    onCreateAnother,
    onRetryPreview,
    refineSaveError,
    onOpenRefine,
    onCloseRefine,
    onRefineSave,
    onRefineAuthFailure,
    setUtilityHelp,
    setTokenDraft,
    setTokenError,
  } = useFeedFlow({
    token,
    isLoading: sessionLoading,
    feedCreationEnabled,
    mayCreate,
    saveToken,
    clearToken,
    route,
    navigate,
    createEntryKey,
  });

  useEffect(() => {
    if (!utilityHelp) return;

    lastUtilityHelpReference.current = utilityHelp;
    const focusHandle = requestAnimationFrame(() => {
      dismissHelpButtonReference.current?.focus();
    });
    return () => cancelAnimationFrame(focusHandle);
  }, [utilityHelp]);

  // Back from Refine returns focus to the control that opened it, after the panel's own mount focus.
  const isReturningFromRefine = useRef(false);
  // Suggestions and previews outlive the workspace, so Back and reopen does not fetch the page again.
  const refineSuggestions = useRef(new Map<string, RefineCandidates>());
  const refinePreviews = useRef(new Map<string, RefinePreview>());
  useEffect(() => {
    if (!isReturningFromRefine.current || viewModel.kind === 'refine') return;
    isReturningFromRefine.current = false;
    const focusHandle = requestAnimationFrame(() => {
      document.querySelector<HTMLElement>(`#${REFINE_ENTRY_ID}`)?.focus();
    });
    return () => cancelAnimationFrame(focusHandle);
  }, [viewModel.kind]);
  const onCancelRefine = () => {
    isReturningFromRefine.current = true;
    onCloseRefine();
  };

  // Refine needs an access token and an instance that enables it; guests never see selector controls.
  const refineAvailable = hasToken && metadata?.instance.refine?.enabled === true;
  const submitDisabled = flowSubmitDisabled || viewModel.kind === 'token_prompt';
  const onTokenDraftChange = (value: string) => {
    setTokenDraft(value);
    setTokenError('');
    clearError();
  };
  const onClearToken = () => {
    clearToken();
    setTokenDraft('');
    setTokenError('');
    clearError();
    navigate({ kind: 'create', prefillUrl: feedFormData.url || undefined });
  };
  const onShowBookmarkletHelp = () => setUtilityHelp('bookmarklet');
  const onShowIosShortcutHelp = () => setUtilityHelp('iosShortcut');
  const onDismissUtilityHelp = () => {
    const invoker = lastUtilityHelpReference.current;
    setUtilityHelp(undefined);
    requestAnimationFrame(() => {
      if (!invoker) return;
      const control = document.querySelector<HTMLElement>(`#${utilityHelpControlId(invoker)}`);
      control?.focus();
    });
  };

  let bodyContent: JSX.Element;
  if (sessionLoading) {
    bodyContent = (
      <Notice title={COPY.loadingInstance} state="loading" ariaLive="polite">
        <p>{COPY.loadingInstanceBody}</p>
      </Notice>
    );
  } else if (viewModel.kind === 'refine') {
    bodyContent = (
      <RefineWorkspace
        url={viewModel.url}
        token={token ?? ''}
        isSaving={isCreating}
        saveError={refineSaveError}
        onSave={(options) => void onRefineSave(options)}
        onCancel={onCancelRefine}
        suggestions={refineSuggestions.current}
        previews={refinePreviews.current}
        onAuthFailure={onRefineAuthFailure}
      />
    );
  } else if (viewModel.kind === 'result') {
    bodyContent = (
      <ResultDisplay
        viewModel={viewModel}
        onCreateAnother={onCreateAnother}
        onRetryPreview={onRetryPreview}
        onRefine={refineAvailable ? () => onOpenRefine(viewModel.feed.url) : undefined}
      />
    );
  } else {
    bodyContent = (
      <CreateFeedPanel
        focusComposerKey={focusCreateComposerKey}
        viewModel={viewModel}
        isCreating={isCreating}
        feedFormData={feedFormData}
        feedFieldErrors={feedFieldErrors}
        submitDisabled={submitDisabled}
        feedCreationEnabled={feedCreationEnabled}
        catalogEntries={catalogEntries}
        featuredFeeds={featuredFeeds}
        tokenDraft={tokenDraft}
        onFeedSubmit={onFeedSubmit}
        onFeedFieldChange={onFeedFieldChange}
        onTokenDraftChange={onTokenDraftChange}
        onSaveToken={onSaveToken}
        onCancelTokenPrompt={onCancelTokenPrompt}
        onRetryCreate={onRetryCreate}
        onRefine={refineAvailable && feedFormData.url ? () => onOpenRefine(feedFormData.url) : undefined}
      />
    );
  }

  let utilityHelpNotice: JSX.Element | undefined;
  if (utilityHelp === 'bookmarklet') {
    utilityHelpNotice = (
      <Notice
        title={COPY.bookmarkletTitle}
        ariaLive="polite"
        onDismiss={onDismissUtilityHelp}
        dismissRef={dismissHelpButtonReference}
      >
        <p>{COPY.bookmarkletHelp}</p>
      </Notice>
    );
  } else if (utilityHelp === 'iosShortcut') {
    utilityHelpNotice = (
      <Notice
        title={COPY.iosShortcutTitle}
        ariaLive="polite"
        onDismiss={onDismissUtilityHelp}
        dismissRef={dismissHelpButtonReference}
      >
        <IosShortcutHelp createPrefillPrefix={createPrefillPrefix} />
      </Notice>
    );
  }

  return (
    <div class="page-shell">
      <main class="page-main layout-shell-padding">
        <section class="workspace-shell workspace-shell--centered">
          <header class="workspace-hero">
            <BrandLockup onNavigateHome={() => navigate({ kind: 'create' })} />
          </header>

          <div class="workspace-content">
            {utilityHelpNotice}

            {(metadataError || tokenStateError) && (
              <Notice
                tone="error"
                title={metadataError ? COPY.instanceMetadataUnavailable : COPY.accessTokenUnavailable}
              >
                <p>{metadataError ?? tokenStateError}</p>
              </Notice>
            )}

            {bodyContent}
          </div>
        </section>
      </main>

      <footer class="app-footer" aria-label={COPY.footerNav}>
        <div class="app-footer__inner">
          <UtilityStrip
            hasAccessToken={hasToken}
            catalogCount={catalogEntries.length}
            openapiUrl={metadata?.api.openapi_url}
            onClearToken={onClearToken}
            bookmarkletHelpExpanded={utilityHelp === 'bookmarklet'}
            iosShortcutHelpExpanded={utilityHelp === 'iosShortcut'}
            onShowBookmarkletHelp={onShowBookmarkletHelp}
            onShowIosShortcutHelp={onShowIosShortcutHelp}
          />
        </div>
      </footer>
    </div>
  );
}
