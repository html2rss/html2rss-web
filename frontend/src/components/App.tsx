import type { JSX } from 'preact';
import { useEffect, useRef } from 'preact/hooks';
import { FeedWorkspace, PublicFeedPage } from './FeedWorkspace';
import { CreateFeedPanel, ProjectLinks, TaskLinks } from './AppPanels';
import { focusTopBarControl, TopBar } from './TopBar';
import { IosShortcutHelp } from './IosShortcutHelp';
import { CUSTOMIZE_ENTRY_ID, CustomizeWorkspace } from '../customize';
import { Notice } from './Notice';
import { COPY } from '../journey/copy';
import { useSession } from '../session';
import { useFeedFlow, type UtilityHelpKind } from '../feed';
import { buildCreatePrefillPrefix, useAppRoute } from '../routes/appRoute';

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
    customizeSaveError,
    onOpenCustomize,
    onCloseCustomize,
    onCustomizeSave,
    onCustomizeAuthFailure,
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

  // Back from customizing a page without a feed returns focus to the control that opened it.
  const isReturningFromCustomize = useRef(false);
  useEffect(() => {
    if (!isReturningFromCustomize.current || viewModel.kind === 'customize') return;
    isReturningFromCustomize.current = false;
    const focusHandle = requestAnimationFrame(() => {
      document.querySelector<HTMLElement>(`#${CUSTOMIZE_ENTRY_ID}`)?.focus();
    });
    return () => cancelAnimationFrame(focusHandle);
  }, [viewModel.kind]);
  const onCancelCustomize = () => {
    isReturningFromCustomize.current = true;
    onCloseCustomize();
  };

  // Customize needs an access token and an instance that enables it; guests never see selector controls.
  const customizeAvailable = hasToken && metadata?.instance.customize?.enabled === true;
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
    navigate({ kind: 'create' });
    // Logout unmounts its own button; keep focus in the top bar unless the remounted create took it.
    requestAnimationFrame(() => {
      if (document.activeElement === document.body) focusTopBarControl(undefined);
    });
  };
  const onShowBookmarkletHelp = () => setUtilityHelp('bookmarklet');
  const onShowIosShortcutHelp = () => setUtilityHelp('iosShortcut');
  const onDismissUtilityHelp = () => {
    const invoker = lastUtilityHelpReference.current;
    setUtilityHelp(undefined);
    requestAnimationFrame(() => {
      if (!invoker) return;
      focusTopBarControl(document.querySelector<HTMLElement>(`#${utilityHelpControlId(invoker)}`));
    });
  };

  let bodyContent: JSX.Element;
  if (sessionLoading) {
    bodyContent = (
      <div class="layout-grid page-loading">
        <Notice className="layout-center" title={COPY.loadingInstance} state="loading" ariaLive="polite">
          <p>{COPY.loadingInstanceBody}</p>
        </Notice>
      </div>
    );
  } else if (viewModel.kind === 'public_feed') {
    bodyContent = <PublicFeedPage key={viewModel.path} path={viewModel.path} />;
  } else if (!customizeAvailable && viewModel.kind === 'result') {
    bodyContent = <FeedWorkspace feed={viewModel.feed} onCreateAnother={onCreateAnother} />;
  } else if (viewModel.kind === 'customize' || viewModel.kind === 'result') {
    // One instance across Update and the first save of a page without a feed, so the controls keep their draft.
    const feed = viewModel.kind === 'result' ? viewModel.feed : undefined;
    const pageUrl = viewModel.kind === 'result' ? viewModel.feed.url : viewModel.url;
    bodyContent = (
      <CustomizeWorkspace
        url={pageUrl}
        token={token ?? ''}
        feed={feed}
        isSaving={isCreating}
        saveError={customizeSaveError}
        onSave={(options) => onCustomizeSave(pageUrl, options)}
        onCancel={onCancelCustomize}
        onCreateAnother={onCreateAnother}
        onAuthFailure={() => onCustomizeAuthFailure(pageUrl)}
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
        onCustomize={
          customizeAvailable && feedFormData.url ? () => onOpenCustomize(feedFormData.url) : undefined
        }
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

  const isWorkbench = !sessionLoading && ['result', 'customize', 'public_feed'].includes(viewModel.kind);
  const hasNotices = Boolean(utilityHelpNotice || metadataError || tokenStateError);

  return (
    <div class="page-shell" data-mode={isWorkbench ? 'workbench' : 'landing'}>
      <TopBar
        onNavigateHome={() => navigate({ kind: 'create' })}
        routeKey={`${route.kind}:${createEntryKey}`}
      >
        <TaskLinks
          hasAccessToken={hasToken}
          catalogCount={catalogEntries.length}
          onClearToken={onClearToken}
          bookmarkletHelpExpanded={utilityHelp === 'bookmarklet'}
          iosShortcutHelpExpanded={utilityHelp === 'iosShortcut'}
          onShowBookmarkletHelp={onShowBookmarkletHelp}
          onShowIosShortcutHelp={onShowIosShortcutHelp}
        />
      </TopBar>

      <main class="page-main layout-page">
        {hasNotices && (
          <div class="page-notices layout-grid">
            <div class="page-notices__stack layout-center">
              {utilityHelpNotice}

              {(metadataError || tokenStateError) && (
                <Notice
                  tone="error"
                  title={metadataError ? COPY.instanceMetadataUnavailable : COPY.accessTokenUnavailable}
                >
                  <p>{metadataError ?? tokenStateError}</p>
                </Notice>
              )}
            </div>
          </div>
        )}

        {bodyContent}
      </main>

      <ProjectLinks openapiUrl={metadata?.api.openapi_url} />
    </div>
  );
}
