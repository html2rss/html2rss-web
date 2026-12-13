import { useEffect, useRef, useState } from 'preact/hooks';
import { isAbortError } from '../feeds/feedsService';
import {
  classifyFailure,
  listStrategies,
  previewOptions,
  suggestSelectors,
  validateSelectors,
  type RefineCandidates,
  type RefineFailure,
  type RefineIssue,
  type RefinePreview,
} from './refineService';
import {
  emptyDraft,
  optionsFromDraft,
  isUsingSelectors,
  type RefineDraft,
  type RefineFeedOptions,
  type RefineFieldId,
} from './refineDraft';

/**
Typing pauses shorter than this coalesce into one live fetch.
*/
const PREVIEW_DELAY_MS = 900;
const BROWSER_STRATEGY = 'botasaurus';

interface UseRefineOptions {
  readonly url: string;
  readonly token: string;
  /**
  Suggestions by page URL, owned by the caller so Back and reopen does not fetch the page again.
  */
  readonly suggestions: Map<string, RefineCandidates>;
  /**
  Called when the server rejects the access token, so the caller can ask for a new one.
  */
  readonly onAuthFailure: () => void;
}

/**
Fills empty selector fields from the best suggestions so "Pick items yourself" opens almost right.
*/
function seedSelectors(draft: RefineDraft, candidates: RefineCandidates | undefined): RefineDraft {
  const [best] = candidates?.items ?? [];
  if (!best || draft.items) return draft;
  const first = (field: RefineFieldId) => candidates?.fields[field][0]?.selector ?? '';
  return {
    ...draft,
    items: best.selector,
    enhance: best.enhance,
    fields: { title: first('title'), link: first('link'), published: first('published') },
  };
}

const isRateLimited = (state: { status: string; failure?: RefineFailure }) =>
  state.status === 'failed' && state.failure?.kind === 'rate_limited';

export function useRefine({ url, token, suggestions, onAuthFailure }: UseRefineOptions) {
  type PreviewState =
    | { readonly status: 'idle' }
    | { readonly status: 'loading' }
    | { readonly status: 'ready'; readonly preview: RefinePreview }
    | { readonly status: 'failed'; readonly failure: RefineFailure };
  type SuggestionState =
    | { readonly status: 'loading' }
    | { readonly status: 'ready'; readonly candidates: RefineCandidates }
    | { readonly status: 'failed'; readonly failure: RefineFailure };
  const [draft, setDraft] = useState<RefineDraft>(emptyDraft);
  const [suggestion, setSuggestion] = useState<SuggestionState>(() => {
    const remembered = suggestions.get(url);
    return remembered ? { status: 'ready', candidates: remembered } : { status: 'loading' };
  });
  const [suggestAttempt, setSuggestAttempt] = useState(0);
  const [strategies, setStrategies] = useState<readonly string[]>([]);
  const [issues, setIssues] = useState<readonly RefineIssue[]>([]);
  const [preview, setPreview] = useState<PreviewState>({ status: 'idle' });
  // The options the shown preview sent; saving sends exactly these, and only while the draft still maps to them.
  const [previewed, setPreviewed] = useState<{ readonly key: string; readonly options: RefineFeedOptions }>();
  const [outline, setOutline] = useState<RefinePreview['outline']>([]);
  const [recheckCount, setRecheckCount] = useState(0);
  // Previews already shown, by options and Try again count, so toggling back costs no live fetch.
  const previews = useRef(new Map<string, RefinePreview>());
  const hasStarted = useRef(false);

  const fail = (error: unknown, onFailure: (failure: RefineFailure) => void) => {
    if (isAbortError(error)) return;
    const failure = classifyFailure(error);
    if (failure.kind === 'auth') onAuthFailure();
    else onFailure(failure);
  };

  useEffect(() => {
    const controller = new AbortController();
    const load = async () => {
      try {
        setStrategies(await listStrategies(controller.signal));
      } catch {
        // Without the list the default fetch method is the only choice.
      }
    };
    void load();
    return () => controller.abort();
  }, []);

  useEffect(() => {
    if (suggestAttempt === 0 && suggestions.has(url)) return;
    const controller = new AbortController();
    setSuggestion({ status: 'loading' });
    const load = async () => {
      try {
        const candidates = await suggestSelectors(url, token, controller.signal);
        if (controller.signal.aborted) return;
        suggestions.clear();
        suggestions.set(url, candidates);
        setSuggestion({ status: 'ready', candidates });
        setDraft((current) => (current.pick ? seedSelectors(current, candidates) : current));
      } catch (error) {
        fail(error, (failure) => setSuggestion({ status: 'failed', failure }));
      }
    };
    void load();
    return () => controller.abort();
  }, [url, token, suggestAttempt]);

  const candidates = suggestion.status === 'ready' ? suggestion.candidates : undefined;
  // While rate-limited, another request would be rejected too; wait for Try again.
  const isBlocked = suggestion.status === 'loading' || isRateLimited(suggestion) || isRateLimited(preview);
  const options = optionsFromDraft(draft, candidates?.strategy);
  const key = JSON.stringify(options);

  useEffect(() => {
    if (isBlocked) return;
    const cached = previews.current.get(`${recheckCount}:${key}`);
    if (cached) {
      setIssues([]);
      setPreview({ status: 'ready', preview: cached });
      setPreviewed({ key, options });
      return;
    }

    const controller = new AbortController();
    const { signal } = controller;
    const run = async () => {
      try {
        if (options.selectors) {
          const found = await validateSelectors(options.selectors, token, signal);
          if (signal.aborted) return;
          setIssues(found);
          if (found.length > 0) {
            setPreview({ status: 'idle' });
            return;
          }
        } else {
          setIssues([]);
        }
        setPreview({ status: 'loading' });
        const result = await previewOptions(url, options, token, signal);
        if (signal.aborted) return;
        previews.current.set(`${recheckCount}:${key}`, result);
        if (result.outline.length > 0) setOutline(result.outline);
        setPreview({ status: 'ready', preview: result });
        setPreviewed({ key, options });
      } catch (error) {
        if (!signal.aborted) fail(error, (failure) => setPreview({ status: 'failed', failure }));
      }
    };
    // The first attempt runs at once; every later one waits for a typing pause.
    const timer = setTimeout(() => void run(), hasStarted.current ? PREVIEW_DELAY_MS : 0);
    hasStarted.current = true;

    return () => {
      clearTimeout(timer);
      controller.abort();
    };
  }, [key, url, token, isBlocked, recheckCount]);

  const shown = preview.status === 'ready' ? preview.preview : undefined;
  const canSave =
    shown !== undefined &&
    shown.failureKind === undefined &&
    shown.itemCount > 0 &&
    issues.length === 0 &&
    previewed?.key === key;

  /**
  The options the current preview sent; defined only when they may be saved as a new feed.
  */
  const saveOptions = canSave ? previewed?.options : undefined;

  const setPick = (isOpen: boolean) =>
    setDraft((current) => ({ ...(isOpen ? seedSelectors(current, candidates) : current), pick: isOpen }));

  return {
    draft,
    setDraft,
    setPick,
    suggestion,
    candidates,
    /**
    Item choices: suggestions, else the repeating blocks the last preview outlined.
    */
    itemChoices: candidates?.items.length ? candidates.items : outline,
    isUsingSelectors: isUsingSelectors(draft),
    browserAvailable: strategies.includes(BROWSER_STRATEGY),
    issues,
    preview,
    canSave,
    saveOptions,
    recheck: () => {
      setPreview({ status: 'loading' });
      setRecheckCount((count) => count + 1);
    },
    retrySuggest: () => setSuggestAttempt((count) => count + 1),
  };
}
