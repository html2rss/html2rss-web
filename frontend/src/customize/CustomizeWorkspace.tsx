import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { FeedRecord } from '../api/contracts';
import {
  CUSTOMIZE_TOGGLE_ID,
  CreateAnotherLink,
  FeedSummary,
  ItemList,
  JsonFeedItems,
  PaneHeader,
  PoorFeedNotice,
  Workbench,
} from '../components/FeedWorkspace';
import { Notice } from '../components/Notice';
import { useFeedPreview } from '../feed/useFeedPreview';
import { withViewTransition } from '../utils/viewTransition';
import { COPY } from '../journey/copy';
import {
  CONTROL_IDS,
  FIELD_LABELS,
  SELECTOR_CONTROLS,
  describeDateGain,
  describeFailure,
  describeGains,
  describeRequestFailure,
  sharedFailure,
  describeWarning,
  groupIssues,
  isSevere,
  type CustomizeControl,
} from './customizeModel';
import type { CustomizeFailure, CustomizePreview } from './customizeService';
import {
  MAX_PAGES,
  CUSTOMIZE_FIELDS,
  emptyDraft,
  optionsFromDraft,
  withField,
  withItems,
  withPatch,
  terms,
  type CustomizeDraft,
  type CustomizeFeedOptions,
} from './customizeDraft';
import {
  CheckField,
  ChipField,
  ComboField,
  NativeSelectField,
  SegmentedField,
  SelectField,
  TextField,
} from './CustomizeFields';
import { canonicalLanguage, canonicalTimeZone, languageOptions, timeZoneOptions } from './channelChoices';
import { clearCustomizeDraft, loadCustomizeDraft, saveCustomizeDraft } from './draftStorage';
import { useActionBarHeight } from './useActionBarHeight';
import { useCustomize } from './useCustomize';

const PULSE_MS = 1200;
const PAGE_OPTIONS = Array.from({ length: MAX_PAGES }, (_, index) => ({
  value: String(index + 1),
  label: String(index + 1),
}));
// Stands for "the page has no feed yet" in the token that opened Customize.
const NO_FEED = 'no-feed';
// The options of the feed a plain create makes; a draft that maps to them has no unsaved edits.
const EMPTY_KEY = JSON.stringify(optionsFromDraft(emptyDraft()));
const FETCH_OPTIONS = [
  { value: '', label: COPY.customizeFetchDefault },
  { value: 'botasaurus', label: COPY.customizeFetchBrowser },
];

interface CustomizeWorkspaceProperties {
  /**
  The page the feed reads.
  */
  url: string;
  token: string;
  /**
  The feed the controls start from; absent while the page has no feed yet (its automatic feed came out empty).
  */
  feed?: FeedRecord;
  isSaving: boolean;
  saveError?: string;
  /**
  Receives exactly the options the shown preview sent; resolves whether the new feed was created.
  */
  onSave: (options: CustomizeFeedOptions) => Promise<boolean>;
  /**
  Leaves a workspace that has no feed yet.
  */
  onCancel: () => void;
  onCreateAnother: () => void;
  onAuthFailure: () => void;
}

function FailureNotice({
  title,
  failure,
  onRetry,
}: {
  title: string;
  failure: CustomizeFailure;
  onRetry: () => void;
}) {
  return (
    <Notice
      tone="error"
      title={title}
      actions={
        <button type="button" class="btn btn--ghost" onClick={onRetry}>
          {COPY.tryAgain}
        </button>
      }
    >
      <p>{describeRequestFailure(failure)}</p>
    </Notice>
  );
}

interface DiagnosticsProperties {
  preview: CustomizePreview;
  draft: CustomizeDraft;
  onApply: (draft: CustomizeDraft) => void;
  onShow: (control: CustomizeControl) => void;
}

/**
Quality checks atop the preview. Two or more rows fold behind one summary line; a single row shows inline.
A problem core suggests a fix for says what the fix changes and offers Apply; otherwise Show brings its control into
view.
*/
function warningClass(code: string, isInfo?: boolean): string {
  if (code === 'native_feed_present') return 'customize-warning customize-warning--native';
  return isInfo ? 'customize-warning customize-warning--info' : 'customize-warning';
}

function Diagnostics({ preview, draft, onApply, onShow }: DiagnosticsProperties) {
  const [isOpen, setIsOpen] = useState(false);
  const rows = preview.warnings.map((code) => {
    // Only core's first suggestion per warning is offered: one canonical control per outcome.
    const suggestion = preview.suggestions[code]?.[0];
    const { fixText, ...copy } = describeWarning(code);
    return {
      code,
      ...copy,
      summary: suggestion && (fixText ?? suggestion.summary),
      applied: suggestion && withPatch(draft, suggestion.patch),
    };
  });
  if (rows.length === 0) return;
  const notes = rows.filter((row) => row.isInfo).length;
  const problems = rows.length - notes;
  const isFolding = rows.length >= 2;
  const summary = [
    problems > 0 && COPY.customizeIssueCount(problems),
    notes > 0 && COPY.customizeNoteCount(notes),
  ]
    .filter(Boolean)
    .join(' · ');
  const listId = 'customize-diagnostics-list';

  return (
    <section class="customize-diagnostics" aria-label={COPY.customizeChecks}>
      {isFolding ? (
        <button
          type="button"
          class="customize-diagnostics__toggle"
          aria-expanded={isOpen}
          aria-controls={listId}
          onClick={() => setIsOpen(!isOpen)}
        >
          {problems > 0 && <span aria-hidden="true">⚠ </span>}
          {summary}
        </button>
      ) : undefined}
      <ul id={listId} class="customize-diagnostics__list" role="list" hidden={isFolding && !isOpen}>
        {rows.map(({ code, text, control, isInfo, summary, applied }) => (
          <li key={code} class={warningClass(code, isInfo)}>
            <span class="customize-warning__text">{text}</span>
            {code === 'native_feed_present' && preview.nativeFeedUrl && (
              <a
                class="customize-warning__native-link"
                href={preview.nativeFeedUrl}
                target="_blank"
                rel="noreferrer"
              >
                {COPY.customizeNativeFeedLink} <span aria-hidden="true">→</span>
              </a>
            )}
            {applied ? (
              <button
                type="button"
                class="btn btn--quiet btn--linkish"
                aria-label={COPY.customizeWarnApplyLabel(text)}
                onClick={() => onApply(applied)}
              >
                {COPY.customizeWarnApply}
              </button>
            ) : (
              control && (
                <button
                  type="button"
                  class="btn btn--quiet btn--linkish"
                  aria-label={COPY.customizeWarnShowLabel(text)}
                  onClick={() => onShow(control)}
                >
                  {COPY.customizeWarnShow}
                </button>
              )
            )}
            {summary && <span class="customize-warning__summary">{summary}</span>}
          </li>
        ))}
      </ul>
    </section>
  );
}

/**
The feed workbench: the created feed and its URL beside the preview, with the controls that customize it one
step away. Customize opens in the side pane (the same instance, so the draft survives), edits re-preview live,
and the feed URL changes only on an explicit update.
*/
export function CustomizeWorkspace({
  url,
  token,
  feed,
  isSaving,
  saveError,
  onSave,
  onCancel,
  onCreateAnother,
  onAuthFailure,
}: CustomizeWorkspaceProperties) {
  // Edits kept from before a remount (in-app Back); they seed the draft and reopen Customize on them, unless they
  // equal the feed's own options, which then stand as saved.
  const [kept] = useState(() => {
    const stored = feed && loadCustomizeDraft(feed.feed_token);
    return stored && JSON.stringify(optionsFromDraft(stored)) !== EMPTY_KEY ? stored : undefined;
  });
  const customize = useCustomize({ url, token, onAuthFailure, seed: feed?.preview, initialDraft: kept });
  const { draft, setDraft, setPick, suggestion, candidates, issues, preview, saveOptions } = customize;
  // The options the shown feed URL was created with; the landing feed is the empty draft.
  const [savedKey, setSavedKey] = useState(EMPTY_KEY);
  const [savedDraft, setSavedDraft] = useState(emptyDraft);
  const [isUpdated, setIsUpdated] = useState(false);
  // Customize is open for the feed it was opened on, so a new feed token (Update, first save) closes it in the
  // same render that swaps the feed, inside one view transition.
  const feedKey = feed?.feed_token ?? NO_FEED;
  const [openFor, setOpenFor] = useState<string | undefined>(feed ? kept && feed.feed_token : NO_FEED);
  const isCustomizing = openFor === feedKey;
  const [isLocaleOpen, setIsLocaleOpen] = useState(false);
  const isDirty = customize.key !== savedKey;
  const grouped = groupIssues(issues);
  const problems = (place: keyof typeof grouped) => (grouped[place] ?? []).map((issue) => issue.message);
  const shown = preview.status === 'ready' ? preview.preview : undefined;
  // Suggest and preview read the same page; one cause gets one card.
  const shared =
    suggestion.status === 'failed' && preview.status === 'failed'
      ? sharedFailure(suggestion.failure, preview.failure)
      : undefined;
  const isRisky = shown !== undefined && isSevere(shown);
  // Without the customize preview, the created feed's own items keep the list on screen. Not after a rate limit:
  // the per-IP limiter throttles the feed read too, so the inline wait-and-retry stands alone.
  const canFallBack =
    feed !== undefined && preview.status === 'failed' && preview.failure.kind !== 'rate_limited';
  const fallback = useFeedPreview(feed?.json_public_url ?? '', canFallBack);
  const hasNoCandidates = candidates !== undefined && candidates.items.length === 0;
  // "Choose items" folds as plain UI state; only its switch changes the draft.
  const [isPickOpen, setIsPickOpen] = useState(false);
  // A Show waiting for its control to mount (Choose items renders its fields once suggestions settle).
  const [pendingShow, setPendingShow] = useState<CustomizeControl>();
  const pulseTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  // A restored Customize counts as newly opened, so focus lands on its first field.
  const wasCustomizing = useRef(isCustomizing && !kept);
  const languages = useMemo(() => languageOptions(navigator.language), []);
  const timeZones = useMemo(() => timeZoneOptions(new Intl.DateTimeFormat().resolvedOptions().timeZone), []);
  // The option stands from the start; suggestions report the hidden count, which goes stale once they are kept.
  const sponsoredHidden = draft.keepSponsored ? 0 : (candidates?.sponsoredDropped ?? 0);
  const gains = shown && draft.enhance && customize.isUsingSelectors ? describeGains(shown) : '';
  const dateGain = shown && draft.enhance && customize.isUsingSelectors ? describeDateGain(shown) : '';
  const filterWords = terms(draft.hideTitle).length + terms(draft.hideLink).length;
  const hasChannelIssues = Object.keys(customize.channelIssues).length > 0;
  const summary = [
    customize.isUsingSelectors ? COPY.customizePickCustom(draft.items.trim()) : COPY.customizeAutomaticItems,
    filterWords > 0 ? COPY.customizeFilterSummary(filterWords) : undefined,
    !customize.isUsingSelectors && draft.keepSponsored ? COPY.customizeKeepSponsoredSummary : undefined,
    draft.fetchMethod ? COPY.customizeFetchBrowserSummary : COPY.customizeFetchDefaultSummary,
    draft.language || COPY.customizeAutoLanguage,
    draft.timeZone || undefined,
  ]
    .filter(Boolean)
    .join(' · ');

  const openPick = (isOpen: boolean) => {
    setIsPickOpen(isOpen);
    if (isOpen) customize.requestSuggest();
  };

  // Show unfolds the control's group, then focuses and briefly highlights the control once it exists. On the
  // automatic feed a selector control does not exist yet, so Show lands on the switch and leaves the draft alone.
  const show = (control: CustomizeControl) => {
    if (!SELECTOR_CONTROLS.has(control)) {
      setPendingShow(control);
      return;
    }
    openPick(true);
    setPendingShow(draft.pick ? control : 'pick');
  };
  useEffect(() => () => clearTimeout(pulseTimer.current), []);
  useEffect(() => {
    if (!pendingShow) return;
    const control = document.querySelector<HTMLElement>(`#${CONTROL_IDS[pendingShow]}`);
    if (!control) return;
    setPendingShow(undefined);
    control.focus();
    const row = control.closest<HTMLElement>('.field-row, .customize-check');
    if (!row) return;
    row.dataset.pulse = '';
    clearTimeout(pulseTimer.current);
    pulseTimer.current = setTimeout(() => delete row.dataset.pulse, PULSE_MS);
  }, [pendingShow, isPickOpen, suggestion.status]);

  // Opening from the result moves focus into the controls; Discard returns it to the entry row. Update and a
  // first save land on the new feed, where Copy takes focus.
  const wasDiscarded = useRef(false);
  useEffect(() => {
    const wasOpen = wasCustomizing.current;
    wasCustomizing.current = isCustomizing;
    if (isCustomizing === wasOpen) return;
    const target = isCustomizing ? CONTROL_IDS.hide : wasDiscarded.current && CUSTOMIZE_TOGGLE_ID;
    wasDiscarded.current = false;
    if (!target) return;
    const focusHandle = requestAnimationFrame(() =>
      document.querySelector<HTMLElement>(`#${target}`)?.focus()
    );
    return () => cancelAnimationFrame(focusHandle);
  }, [isCustomizing]);

  useActionBarHeight(isCustomizing);

  // Refresh, close and leaving the page would drop edits the feed URL does not carry yet; the browser asks first.
  const hasUnsavedEdits = isCustomizing && feed !== undefined && isDirty;
  // The same edits also survive in-app Back and a reload: kept per feed while dirty, dropped once saved or
  // discarded.
  const feedToken = feed?.feed_token;
  useEffect(() => {
    if (!feedToken) return;
    if (hasUnsavedEdits) saveCustomizeDraft(feedToken, draft);
    else if (isCustomizing) clearCustomizeDraft(feedToken);
  }, [feedToken, hasUnsavedEdits, isCustomizing, draft]);
  useEffect(() => {
    if (!hasUnsavedEdits) return;
    const warn = (event: BeforeUnloadEvent) => event.preventDefault();
    addEventListener('beforeunload', warn);
    return () => removeEventListener('beforeunload', warn);
  }, [hasUnsavedEdits]);

  const openCustomize = () => {
    setIsUpdated(false);
    withViewTransition(() => setOpenFor(feedKey));
  };

  const discard = () => {
    wasDiscarded.current = true;
    if (feedToken) clearCustomizeDraft(feedToken);
    withViewTransition(() => {
      setDraft(savedDraft);
      setOpenFor(undefined);
    });
  };

  const save = async () => {
    if (!saveOptions || isSaving || (feed && !isDirty)) return;
    const savedOptions = saveOptions;
    // eslint-disable-next-line unicorn/no-declarations-before-early-exit -- the draft the save started from, not the one after the await
    const savedFromDraft = draft;
    if (!(await onSave(savedOptions))) return;
    if (feedToken) clearCustomizeDraft(feedToken);
    setSavedKey(JSON.stringify(savedOptions));
    setSavedDraft(savedFromDraft);
    // Only replacing a feed this render showed leaves a previous link behind; a first save has none.
    setIsUpdated(feed !== undefined);
  };

  let submitLabel: string;
  if (isSaving) submitLabel = feed ? COPY.updating : COPY.creating;
  else if (feed) submitLabel = isRisky ? COPY.updateAnyway : COPY.updateFeedUrl;
  else submitLabel = isRisky ? COPY.customizeCreateAnyway : COPY.createFeed;

  const controls = (
    <form
      id="customize-form"
      class="customize-fields"
      aria-label={COPY.customizeControls}
      onSubmit={(event) => {
        event.preventDefault();
        void save();
      }}
    >
      <fieldset class="customize-group">
        <legend class="customize-group__title">{COPY.customizeFilterTitle}</legend>
        <ChipField
          id={CONTROL_IDS.hide}
          label={COPY.customizeHideTitleLabel}
          value={draft.hideTitle}
          hint={COPY.customizeHideHint}
          onChange={(hideTitle) => setDraft({ ...draft, hideTitle })}
        />
        <ChipField
          id="customize-hide-link"
          label={COPY.customizeHideLinkLabel}
          value={draft.hideLink}
          hint={COPY.customizeHideHint}
          onChange={(hideLink) => setDraft({ ...draft, hideLink })}
        />
        {!customize.isUsingSelectors && (
          <CheckField
            id="customize-keep-sponsored"
            label={COPY.customizeKeepSponsoredLabel(sponsoredHidden)}
            isChecked={draft.keepSponsored}
            onChange={(keepSponsored) => setDraft({ ...draft, keepSponsored })}
          />
        )}
      </fieldset>

      <details
        class="customize-group"
        open={isPickOpen}
        onToggle={(event) => {
          const isOpen = event.currentTarget.open;
          if (isOpen !== isPickOpen) openPick(isOpen);
        }}
      >
        <summary class="customize-group__summary">
          <span class="customize-group__title">{COPY.customizePickTitle}</span>
          <span class="customize-group__state">
            {customize.isUsingSelectors ? COPY.customizePickCustom(draft.items.trim()) : COPY.customizeNone}
          </span>
        </summary>
        <div class="customize-group__body">
          <p class="field-help customize-note">{COPY.customizePickHint}</p>
          {suggestion.status === 'loading' && (
            <Notice state="loading" title={COPY.customizeSuggesting} ariaLive="polite">
              <p>{COPY.customizeSuggestingBody}</p>
            </Notice>
          )}
          {hasNoCandidates && <p class="field-help customize-note">{COPY.customizeNoSuggestions}</p>}
          <CheckField
            id={CONTROL_IDS.pick}
            label={COPY.customizePickSwitch}
            isChecked={draft.pick}
            onChange={setPick}
          />
          {draft.pick && suggestion.status !== 'loading' && (
            <>
              <SelectField
                id={CONTROL_IDS.items}
                label={COPY.customizeItemsLabel}
                value={draft.items}
                candidates={candidates?.items ?? []}
                problems={problems('items')}
                onChange={(value, candidate) => setDraft(withItems(draft, value, candidate?.enhance))}
              />
              <TextField
                id="customize-items-exclude"
                label={COPY.customizeItemsExcludeLabel}
                value={draft.itemsExclude}
                isMono
                onInput={(itemsExclude) => setDraft({ ...draft, itemsExclude })}
              />
              <CheckField
                id={CONTROL_IDS.enhance}
                label={COPY.customizeEnhanceLabel}
                hint={
                  <>
                    {COPY.customizeEnhanceHint}
                    {gains && <span class="customize-gain">{gains}</span>}
                    {dateGain && <span class="customize-gain">{dateGain}</span>}
                  </>
                }
                isChecked={draft.enhance}
                onChange={(enhance) => setDraft({ ...draft, enhance })}
              />
              {CUSTOMIZE_FIELDS.map((field) => (
                <SelectField
                  key={field}
                  id={`customize-${field}`}
                  label={FIELD_LABELS[field]}
                  value={draft.fields[field]}
                  candidates={candidates?.fields[field] ?? []}
                  optional
                  problems={problems(field)}
                  onChange={(value) => setDraft(withField(draft, field, value))}
                />
              ))}
              <NativeSelectField
                id="customize-pages"
                label={COPY.customizePagesLabel}
                value={String(draft.pages)}
                options={PAGE_OPTIONS}
                onChange={(pages) => setDraft({ ...draft, pages: Number(pages) })}
              />
              {problems('other').map((problem) => (
                <span key={problem} class="field-error">
                  {problem}
                </span>
              ))}
            </>
          )}
        </div>
      </details>

      <fieldset class="customize-group">
        <legend class="customize-group__title">{COPY.customizeReadingTitle}</legend>
        {customize.browserAvailable && (
          <SegmentedField
            id="customize-fetch"
            label={COPY.customizeFetchLabel}
            value={draft.fetchMethod}
            options={FETCH_OPTIONS}
            onChange={(fetchMethod) => setDraft({ ...draft, fetchMethod })}
          />
        )}
        <p class="customize-group__state">
          {[draft.language || COPY.customizeAutoLanguage, draft.timeZone || COPY.customizeAutoTimeZone].join(
            ' · '
          )}
          {' · '}
          <button
            type="button"
            class="btn btn--quiet btn--linkish"
            aria-expanded={isLocaleOpen || hasChannelIssues}
            aria-controls="customize-locale"
            onClick={() => setIsLocaleOpen(!isLocaleOpen)}
          >
            {COPY.customizeChangeLocale}
          </button>
        </p>
        <div id="customize-locale" class="customize-group__body" hidden={!isLocaleOpen && !hasChannelIssues}>
          <ComboField
            id="customize-language"
            label={COPY.customizeLanguageLabel}
            value={draft.language}
            hint={COPY.customizeLanguageHint}
            options={languages}
            canonical={canonicalLanguage}
            errors={customize.channelIssues.language}
            onChange={(language) => setDraft({ ...draft, language })}
          />
          <ComboField
            id="customize-time-zone"
            label={COPY.customizeTimeZoneLabel}
            value={draft.timeZone}
            hint={COPY.customizeTimeZoneHint}
            options={timeZones}
            canonical={canonicalTimeZone}
            errors={customize.channelIssues.timeZone}
            onChange={(timeZone) => setDraft({ ...draft, timeZone })}
          />
        </div>
      </fieldset>
    </form>
  );

  const hidden = shown?.excludedCount ?? 0;
  let count: string | undefined;
  if (shown && !shown.failureKind) {
    count = [
      COPY.previewItemCount(shown.items.length, shown.itemCount + hidden),
      hidden > 0 && COPY.previewHidden(hidden),
    ]
      .filter(Boolean)
      .join(' · ');
  } else if (canFallBack && fallback.preview.status === 'ready') {
    count = COPY.previewItemCount(fallback.preview.items.length);
  }

  // On a phone the preview sits below the action bar; this line (hidden beside the preview) repeats its state
  // next to the controls, including why the preview, and so Update, is not ready.
  let feedback: string | undefined;
  if (preview.status === 'loading') feedback = COPY.previewChecking;
  else if (preview.status === 'invalid') feedback = COPY.customizePreviewWaitsForFix;
  else if (preview.status === 'failed') feedback = COPY.customizePreviewFailed;
  else if (shown?.failureKind) feedback = describeFailure(shown.failureKind);
  else feedback = count;

  const customizePane = (
    <div class="customize-pane">
      <div class="customize-pane__body">
        <PaneHeader eyebrow={COPY.customize} title={feed?.name ?? COPY.customizeTitle} source={url} />
        {!feed && <p class="field-help customize-note">{COPY.customizeHint}</p>}
        {controls}
      </div>
      <div class="workbench__actions">
        {saveError && (
          <Notice tone="error" title={COPY.customizeSaveFailed}>
            <p>{saveError}</p>
          </Notice>
        )}
        {feedback && (
          <p class="customize-feedback" aria-hidden="true">
            {feedback}
          </p>
        )}
        <div class="workbench__action-row">
          <button
            type="submit"
            form="customize-form"
            class={isRisky ? 'btn btn--ghost' : 'btn btn--primary'}
            disabled={!customize.canSave || isSaving || (feed !== undefined && !isDirty)}
          >
            {submitLabel}
          </button>
          <button
            type="button"
            class="btn btn--quiet btn--linkish"
            onClick={feed ? discard : onCancel}
            disabled={isSaving}
          >
            {feed ? COPY.discardChanges : COPY.back}
          </button>
          {feed && isDirty && <span class="field-help">{COPY.unsavedChanges}</span>}
        </div>
      </div>
    </div>
  );

  const side =
    isCustomizing || !feed ? (
      customizePane
    ) : (
      <FeedSummary
        feed={feed}
        notice={isUpdated && !isDirty ? COPY.feedUrlUpdated : undefined}
        customizeSummary={summary}
        onCustomize={openCustomize}
        footer={<CreateAnotherLink onCreateAnother={onCreateAnother} />}
      />
    );

  const previewPane = (
    <>
      <div role="status" aria-live="polite" class="preview-notices">
        {suggestion.status === 'failed' && !shared && (
          <FailureNotice
            title={COPY.customizeSuggestFailed}
            failure={suggestion.failure}
            onRetry={customize.retrySuggest}
          />
        )}
        {preview.status === 'loading' && (
          <Notice state="loading" title={COPY.previewChecking}>
            <p>{COPY.customizeReadingHint}</p>
          </Notice>
        )}
        {preview.status === 'invalid' && <Notice title={COPY.customizePreviewWaitsForFix} />}
        {preview.status === 'failed' && (
          <FailureNotice
            title={shared ? COPY.customizeSuggestFailed : COPY.customizePreviewFailed}
            failure={shared ?? preview.failure}
            onRetry={() => {
              if (shared) customize.retrySuggest();
              customize.recheck();
            }}
          />
        )}
        {shown?.failureKind && (
          <Notice
            tone="error"
            title={describeFailure(shown.failureKind)}
            actions={
              shown.failureKind === 'execution' ? undefined : (
                <button type="button" class="btn btn--ghost" onClick={customize.recheck}>
                  {COPY.tryAgain}
                </button>
              )
            }
          >
            {shown.failureMessage && <p>{shown.failureMessage}</p>}
          </Notice>
        )}
      </div>
      {feed?.preview?.looks_poor && !isDirty && <PoorFeedNotice />}
      {shown && !shown.failureKind && (
        <>
          <Diagnostics preview={shown} draft={draft} onApply={setDraft} onShow={show} />
          <ItemList items={shown.items} />
        </>
      )}
      {canFallBack && (
        <>
          <p class="field-help">{COPY.previewChecksUnavailable}</p>
          <JsonFeedItems preview={fallback.preview} onRetry={fallback.retry} />
        </>
      )}
    </>
  );

  return <Workbench side={side} count={count} preview={previewPane} />;
}
