import { useEffect, useRef, useState } from 'preact/hooks';
import { isAbortError } from '../feeds/feedsService';
import {
  classifyFailure,
  listStrategies,
  previewOptions,
  rejectedIssues,
  suggestSelectors,
  validateSelectors,
  type CustomizeCandidates,
  type CustomizeFailure,
  type CustomizeIssue,
  type CustomizePreview,
  parsePreview,
} from './customizeService';
import type { CreatedPreview } from '../api/contracts';
import {
  emptyDraft,
  optionsFromDraft,
  isUsingSelectors,
  type CustomizeDraft,
  type CustomizeFeedOptions,
  type CustomizeFieldId,
} from './customizeDraft';
import { groupChannelIssues } from './customizeModel';

/**
Typing pauses shorter than this coalesce into one live fetch.
*/
const PREVIEW_DELAY_MS = 900;
const BROWSER_STRATEGY = 'botasaurus';

interface UseCustomizeOptions {
  readonly url: string;
  readonly token: string;
  /**
  Called when the server rejects the access token, so the caller can ask for a new one.
  */
  readonly onAuthFailure: () => void;
  /**
  What creating the page's feed already extracted; stands for the preview of the empty draft, so mounting sends none.
  Only a preview with its quality checks counts: the items alone leave the first preview to the live request.
  */
  readonly seed?: CreatedPreview;
  /**
  The draft to start from (kept unsaved edits); the seed stands for the empty draft only, so it is not used then.
  */
  readonly initialDraft?: CustomizeDraft;
}

// The options of the feed a plain create makes; the empty draft maps to them.
const EMPTY_OPTIONS = optionsFromDraft(emptyDraft());
const previewKey = (url: string, options: CustomizeFeedOptions) =>
  JSON.stringify([url, JSON.stringify(options)]);

/**
Fills empty selector fields from the best suggestions so "Pick items yourself" opens almost right.
*/
function seedSelectors(draft: CustomizeDraft, candidates: CustomizeCandidates | undefined): CustomizeDraft {
  const [best] = candidates?.items ?? [];
  if (!best || draft.items) return draft;
  const first = (field: CustomizeFieldId) => candidates?.fields[field][0]?.selector ?? '';
  return {
    ...draft,
    items: best.selector,
    enhance: best.enhance,
    fields: { title: first('title'), link: first('link'), published: first('published') },
  };
}

const isRateLimited = (state: { status: string; failure?: CustomizeFailure }) =>
  state.status === 'failed' && state.failure?.kind === 'rate_limited';

export function useCustomize({ url, token, onAuthFailure, seed, initialDraft }: UseCustomizeOptions) {
  type PreviewState =
    | { readonly status: 'loading' }
    | { readonly status: 'invalid' }
    | { readonly status: 'ready'; readonly preview: CustomizePreview }
    | { readonly status: 'failed'; readonly failure: CustomizeFailure };
  type SuggestionState =
    | { readonly status: 'idle' }
    | { readonly status: 'loading' }
    | { readonly status: 'ready'; readonly candidates: CustomizeCandidates }
    | { readonly status: 'failed'; readonly failure: CustomizeFailure };
  const [draft, setDraft] = useState<CustomizeDraft>(() => initialDraft ?? emptyDraft());
  const [suggestion, setSuggestion] = useState<SuggestionState>({ status: 'idle' });
  // Suggest reads the whole page (up to a minute, and rate limited), so it waits until "Pick items yourself" opens.
  const [suggestAttempt, setSuggestAttempt] = useState(0);
  const [strategies, setStrategies] = useState<readonly string[]>([]);
  const [issues, setIssues] = useState<readonly CustomizeIssue[]>([]);
  // Core's rejection of the channel language or time zone, shown on that control until the draft changes.
  const [channelIssues, setChannelIssues] = useState<ReturnType<typeof groupChannelIssues>>({});
  // The empty draft's preview from creating the feed, when it came with the quality checks.
  const [seeded] = useState(() =>
    initialDraft || seed?.quality_report === undefined ? undefined : parsePreview(seed)
  );
  const [preview, setPreview] = useState<PreviewState>(() =>
    seeded ? { status: 'ready', preview: seeded } : { status: 'loading' }
  );
  // The options the shown preview sent; saving sends exactly these, and only while the draft still maps to them.
  const [previewed, setPreviewed] = useState<
    | {
        readonly key: string;
        readonly options: CustomizeFeedOptions;
      }
    | undefined
  >(() => (seeded ? { key: JSON.stringify(EMPTY_OPTIONS), options: EMPTY_OPTIONS } : undefined));
  const [recheckCount, setRecheckCount] = useState(0);
  const hasStarted = useRef(false);
  // Previews already shown, by options, so returning to earlier options does not spend another preview.
  const previews = useRef(
    new Map<string, CustomizePreview>(seeded ? [[previewKey(url, EMPTY_OPTIONS), seeded]] : [])
  ).current;

  const fail = (error: unknown, onFailure: (failure: CustomizeFailure) => void) => {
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
    if (suggestAttempt === 0) return;
    const controller = new AbortController();
    setSuggestion({ status: 'loading' });
    const load = async () => {
      try {
        const candidates = await suggestSelectors(url, token, controller.signal);
        if (controller.signal.aborted) return;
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
  // The preview reads the page alongside suggest (the server shares one fetch between them). Only a
  // rate limit holds it back, since another request would be rejected too; wait for Try again.
  const isBlocked = isRateLimited(preview);
  const options = optionsFromDraft(draft);
  const key = JSON.stringify(options);
  const cacheKey = previewKey(url, options);
  const hasRequestedSuggest = suggestAttempt > 0;

  useEffect(() => {
    setChannelIssues({});
    if (isBlocked) return;
    const cached = previews.get(cacheKey);
    if (cached) {
      // A first change after a seeded mount is the first live request, so it waits for a typing pause.
      hasStarted.current = true;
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
            setPreview({ status: 'invalid' });
            return;
          }
        } else {
          setIssues([]);
        }
        setPreview({ status: 'loading' });
        const result = await previewOptions(url, options, token, signal);
        if (signal.aborted) return;
        previews.set(cacheKey, result);
        setPreview({ status: 'ready', preview: result });
        setPreviewed({ key, options });
      } catch (error) {
        if (signal.aborted) return;
        const { other, ...placed } = groupChannelIssues(rejectedIssues(error));
        setChannelIssues(placed);
        const hasPlaced = Object.keys(placed).length > 0;
        // Every rejected key has its control: the preview waits for the fix, like a selector issue.
        if (hasPlaced && !other) setPreview({ status: 'invalid' });
        else
          fail(
            // A placed key shows on its control, so the page-level message names only the rest.
            hasPlaced ? { ...(error as object), wireMessage: other?.join('; ') } : error,
            (failure) => setPreview({ status: 'failed', failure })
          );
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

  /**
  Starts the one lazy suggest call; later calls do nothing. Loading shows from the first frame, so the fields
  never render empty before suggestions arrive.
  */
  const requestSuggest = () => {
    if (hasRequestedSuggest) return;
    setSuggestion({ status: 'loading' });
    setSuggestAttempt(1);
  };

  /**
  Switches between the automatic feed and the person's own selectors, seeded from the best suggestions.
  */
  const setPick = (isOn: boolean) => {
    if (isOn) requestSuggest();
    setDraft((current) => ({ ...(isOn ? seedSelectors(current, candidates) : current), pick: isOn }));
  };

  return {
    draft,
    /**
    The options the draft maps to, serialized; equal drafts share one key.
    */
    key,
    setDraft,
    setPick,
    requestSuggest,
    suggestion,
    candidates,
    isUsingSelectors: isUsingSelectors(draft),
    browserAvailable: strategies.includes(BROWSER_STRATEGY),
    issues,
    channelIssues,
    preview,
    canSave,
    saveOptions,
    recheck: () => {
      previews.delete(cacheKey);
      setPreview({ status: 'loading' });
      setRecheckCount((count) => count + 1);
    },
    retrySuggest: () => setSuggestAttempt((count) => count + 1),
  };
}
