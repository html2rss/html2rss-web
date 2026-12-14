import { useEffect, useRef, useState } from 'preact/hooks';
import { useFeedCreation } from './useFeedCreation';
import { decideJourney } from './decideJourney';
import { clearFeedDraftState, loadFeedDraftState, saveFeedDraftState } from '../utils/feedWorkflowStorage';
import { expandCreateUrl } from '../utils/url';
import type { FeedCreationError } from '../api/contracts';
import { COPY } from '../journey/copy';
import { consumeRoutePrefill, type AppRoute } from '../routes/appRoute';
import type { MayCreateResult } from '../session';
import type { CustomizeFeedOptions } from '../customize';

const EMPTY_FEED_ERRORS = { url: '', form: '' };

/**
Which supporting utility Notice is open; at most one at a time.
*/
export type UtilityHelpKind = 'bookmarklet' | 'iosShortcut';

interface RouteNavigationOptions {
  replace?: boolean;
}

export interface FeedFlowDependencies {
  token: string | undefined;
  isLoading: boolean;
  feedCreationEnabled: boolean;
  mayCreate: (accessToken?: string) => MayCreateResult;
  saveToken: (token: string) => Promise<void>;
  clearToken: () => void;
  route: AppRoute;
  navigate: (route: AppRoute, options?: RouteNavigationOptions) => void;
  createEntryKey: number;
}

/**
Sole frontend journey owner: navigate transitions + closed UI kind via decideJourney.
*/
export function useFeedFlow({
  token,
  isLoading,
  feedCreationEnabled,
  mayCreate,
  saveToken,
  clearToken,
  route,
  navigate,
  createEntryKey,
}: FeedFlowDependencies) {
  const { isCreating, result, error: creationError, createFeed, clearError, clearResult } = useFeedCreation();

  const [feedFormData, setFeedFormData] = useState(() => loadFeedDraftState() ?? { url: '' });
  const [feedFieldErrors, setFeedFieldErrors] = useState(EMPTY_FEED_ERRORS);
  const [tokenDraft, setTokenDraft] = useState('');
  const [tokenError, setTokenError] = useState('');
  const [utilityHelp, setUtilityHelp] = useState<UtilityHelpKind | undefined>(undefined);
  const [focusCreateComposerKey, setFocusCreateComposerKey] = useState(0);
  const [customizeUrl, setCustomizeUrl] = useState<string | undefined>(undefined);
  const [customizeSaveError, setCustomizeSaveError] = useState('');

  const routePrefillUrl = route.kind === 'result' ? undefined : route.prefillUrl;
  // Armed only by the prefill effect below, for an external create link.
  const autoSubmitUrlReference = useRef<string | undefined>(undefined);
  const hasAutoSubmittedReference = useRef(false);
  const previousRouteKindReference = useRef(route.kind);
  const previousCreateEntryKeyReference = useRef(createEntryKey);

  // Prefill URL effect — route prefill wins over persisted draft (bookmarklet / deep links). Internal
  // navigations to create never carry `?url=` (the field already holds it), so a create prefill is always an
  // external entry: it is consumed from history as it is read and armed for exactly one auto-submit, and Back
  // can never land on an entry that submits again. A token-step prefill only fills the field.
  useEffect(() => {
    if (!routePrefillUrl) return;
    setFeedFormData((previous) => {
      return previous.url === routePrefillUrl ? previous : { ...previous, url: routePrefillUrl };
    });
    saveFeedDraftState({ url: routePrefillUrl });
    if (route.kind !== 'create') return;
    consumeRoutePrefill();
    autoSubmitUrlReference.current = routePrefillUrl;
    hasAutoSubmittedReference.current = false;
  }, [routePrefillUrl, route.kind]);

  const submitDisabled = isCreating || !feedCreationEnabled;

  const onFeedFieldChange = (key: 'url', value: string) => {
    setFeedFormData((previous) => {
      const next = { ...previous, [key]: value };
      if (next.url.trim()) {
        saveFeedDraftState(next);
      } else {
        clearFeedDraftState();
      }
      return next;
    });
    setFeedFieldErrors((previous) => ({ ...previous, url: '', form: '' }));
    clearError();
  };

  const attemptFeedCreation = async (accessToken: string) => {
    const expanded = expandCreateUrl(feedFormData.url);
    if ('error' in expanded) {
      setFeedFieldErrors({
        ...EMPTY_FEED_ERRORS,
        url: expanded.error === 'empty' ? COPY.urlRequired : COPY.invalidUrlFormat,
      });
      return false;
    }
    const normalizedUrl = expanded.ok;

    const gate = mayCreate(accessToken);
    if (gate === 'disabled') {
      setFeedFieldErrors({
        ...EMPTY_FEED_ERRORS,
        form: COPY.creationDisabled,
      });
      return false;
    }

    if (gate === 'needToken') {
      setFeedFormData((previous) => ({ ...previous, url: normalizedUrl }));
      clearError();
      setTokenError('');
      if (route.kind !== 'token') navigate({ kind: 'token', prefillUrl: normalizedUrl });
      return false;
    }

    try {
      setFeedFormData((previous) => ({ ...previous, url: normalizedUrl }));
      // The token step is transient: the result replaces it, so Back never replays its auto-create.
      await createFeed(normalizedUrl, accessToken, undefined, (feed) => {
        const next = { kind: 'result', feedToken: feed.feed_token } as const;
        if (route.kind === 'token') navigate(next, { replace: true });
        else navigate(next);
      });
      clearFeedDraftState();
      setTokenError('');
      return true;
    } catch (submitError) {
      const failure = submitError as FeedCreationError;

      if (failure.kind === 'auth' || failure.nextAction === 'enter_token') {
        clearToken();
        clearError();
        setTokenDraft('');
        if (route.kind !== 'token') navigate({ kind: 'token', prefillUrl: normalizedUrl });
        setTokenError(COPY.tokenRejected);
        setFeedFieldErrors(EMPTY_FEED_ERRORS);
        return false;
      }

      setFeedFieldErrors({ ...EMPTY_FEED_ERRORS, form: failure.message });
      if (route.kind === 'token') {
        hasAutoSubmittedReference.current = true;
        navigate({ kind: 'create' });
      }
      return false;
    }
  };

  const onFeedSubmit = async (event: Event) => {
    event.preventDefault();
    setFeedFieldErrors(EMPTY_FEED_ERRORS);
    await attemptFeedCreation(token ?? '');
  };

  const onSaveToken = async () => {
    try {
      const normalizedToken = tokenDraft.trim();
      await saveToken(normalizedToken);
      setTokenError('');
      const created = await attemptFeedCreation(normalizedToken);
      if (created) setTokenDraft('');
    } catch (error) {
      setTokenError(error instanceof Error ? error.message : COPY.unableToSaveToken);
    }
  };

  // Auto-submit effect
  useEffect(() => {
    const autoSubmitUrl = autoSubmitUrlReference.current;
    if (
      isLoading ||
      !autoSubmitUrl ||
      hasAutoSubmittedReference.current ||
      feedFormData.url !== autoSubmitUrl
    )
      return;

    if (mayCreate(token) === 'needToken') {
      hasAutoSubmittedReference.current = true;
      const expanded = expandCreateUrl(autoSubmitUrl);
      const prefillUrl = 'error' in expanded ? autoSubmitUrl : expanded.ok;
      setFeedFormData((previous) => ({ ...previous, url: prefillUrl }));
      setTokenError('');
      if (route.kind !== 'token') {
        navigate({ kind: 'token', prefillUrl });
      }
      return;
    }

    hasAutoSubmittedReference.current = true;
    setFeedFieldErrors(EMPTY_FEED_ERRORS);
    void attemptFeedCreation(token ?? '');
  }, [feedFormData.url, isLoading, mayCreate, navigate, route.kind, token]);

  // Customizing a page without a feed overlays create; leaving that frame (back button, new result) closes it.
  const routeKey = route.kind === 'result' ? `result:${route.feedToken}` : route.kind;
  useEffect(() => {
    setCustomizeUrl(undefined);
  }, [routeKey]);

  const onOpenCustomize = (url: string) => {
    setCustomizeSaveError('');
    setCustomizeUrl(url);
  };

  const onCustomizeAuthFailure = (pageUrl: string) => {
    clearToken();
    setTokenDraft('');
    setTokenError(COPY.tokenRejected);
    setCustomizeUrl(undefined);
    navigate({ kind: 'token', prefillUrl: pageUrl });
  };

  /**
  Creates the customized feed of `pageUrl` and swaps it in; resolves whether it was created.
  */
  const onCustomizeSave = async (pageUrl: string, options: CustomizeFeedOptions) => {
    setCustomizeSaveError('');
    try {
      // An update replaces the feed's history entry, so Back never lands on the superseded token.
      const isUpdate = route.kind === 'result';
      await createFeed(pageUrl, token ?? '', options, (feed) => {
        setCustomizeUrl(undefined);
        navigate({ kind: 'result', feedToken: feed.feed_token }, { replace: isUpdate });
      });
      return true;
    } catch (submitError) {
      const failure = submitError as FeedCreationError;
      clearError();
      if (failure.kind === 'auth' || failure.nextAction === 'enter_token') {
        onCustomizeAuthFailure(pageUrl);
        return false;
      }
      setCustomizeSaveError(failure.message);
      return false;
    }
  };

  // Recover unmatched result routes onto a remounted create view.
  useEffect(() => {
    if (route.kind !== 'result') return;

    const isMatched = result?.feed_token === route.feedToken;
    if (isMatched) return;

    // Do not carry a prefill URL — that would re-trigger auto-submit and bounce back to result.
    navigate({ kind: 'create' }, { replace: true });
    // Judge on route entry only.
  }, [navigate, route]);

  useEffect(() => {
    const previousKind = previousRouteKindReference.current;
    const previousCreateEntryKey = previousCreateEntryKeyReference.current;
    previousRouteKindReference.current = route.kind;
    previousCreateEntryKeyReference.current = createEntryKey;

    if (route.kind !== 'create') return;

    const didKindChangeToCreate = previousKind !== 'create';
    const isSameKindCreateEntry = previousKind === 'create' && previousCreateEntryKey !== createEntryKey;
    if (!didKindChangeToCreate && !isSameKindCreateEntry) return;

    clearResult();
    setTokenError('');
    setTokenDraft('');
    if (isSameKindCreateEntry) {
      setFeedFieldErrors(EMPTY_FEED_ERRORS);
      clearError();
    } else if (feedFieldErrors.form) {
      // token→create non-auth failure: keep Decision error for retry chrome; do not auto-retry.
      hasAutoSubmittedReference.current = true;
    } else {
      // Kind change onto create without a projected form failure (e.g. result recovery).
      clearError();
    }
    if (!route.prefillUrl) autoSubmitUrlReference.current = undefined;
    setFocusCreateComposerKey((current) => current + 1);
  }, [clearError, clearResult, createEntryKey, feedFieldErrors.form, route]);

  const viewModel = decideJourney({
    creationError,
    feedFieldErrors,
    isCreating,
    customizeUrl,
    route,
    tokenError,
    result,
  });

  // Supporting Notices yield when the frame turns into the token dialog or another non-create frame.
  // Keyed on the frame only: help opened from the top bar inside such a frame stays open.
  useEffect(() => {
    if (route.kind === 'create' && viewModel.kind === 'create') return;
    setUtilityHelp(undefined);
  }, [route.kind, viewModel.kind]);

  return {
    viewModel,
    isCreating,
    result,
    creationError,
    clearError,
    clearResult,
    feedFormData,
    feedFieldErrors,
    tokenDraft,
    tokenError,
    utilityHelp,
    focusCreateComposerKey,
    submitDisabled,
    feedCreationEnabled,
    onFeedFieldChange,
    onFeedSubmit,
    onSaveToken,
    onCancelTokenPrompt: () => {
      setTokenError('');
      setTokenDraft('');
      clearError();
      navigate({ kind: 'create' });
    },
    onRetryCreate: () => {
      setFeedFieldErrors(EMPTY_FEED_ERRORS);
      clearError();
      void attemptFeedCreation(token ?? '');
    },
    onCreateAnother: () => {
      clearResult();
      setFocusCreateComposerKey((current) => current + 1);
      navigate({ kind: 'create' });
    },
    customizeSaveError,
    onOpenCustomize,
    onCloseCustomize: () => setCustomizeUrl(undefined),
    onCustomizeSave,
    onCustomizeAuthFailure,
    setUtilityHelp,
    setTokenDraft,
    setTokenError,
  };
}
