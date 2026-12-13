import { useEffect, useMemo, useRef, useState } from 'preact/hooks';
import type { FeedRecord } from '../api/contracts';
import {
  CreateAnotherLink,
  FeedSummary,
  ItemList,
  JsonFeedItems,
  WORKSPACE_TITLE_ID,
  WorkspaceFrame,
} from '../components/FeedWorkspace';
import { Notice } from '../components/Notice';
import { useFeedPreview } from '../feed/useFeedPreview';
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
  type RefineControl,
} from './refineModel';
import type { RefineFailure, RefinePreview } from './refineService';
import {
  MAX_PAGES,
  REFINE_FIELDS,
  withField,
  withItems,
  type RefineDraft,
  type RefineFeedOptions,
} from './refineDraft';
import { CheckField, ChipField, ComboField, NativeSelectField, SelectField, TextField } from './RefineFields';
import {
  canonicalLanguage,
  canonicalTimeZone,
  languageOptions,
  timeZoneOptions,
  type ComboOption,
} from './channelChoices';
import { useRefine } from './useRefine';

const PULSE_MS = 1200;
const PAGE_OPTIONS = Array.from({ length: MAX_PAGES }, (_, index) => ({
  value: String(index + 1),
  label: String(index + 1),
}));
const FETCH_OPTIONS = [
  { value: '', label: COPY.refineFetchDefault },
  { value: 'botasaurus', label: COPY.refineFetchBrowser },
];

interface RefineWorkspaceProperties {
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
  onSave: (options: RefineFeedOptions) => Promise<boolean>;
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
  failure: RefineFailure;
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
  preview: RefinePreview;
  /**
  Whether a warning's own fix may apply; enhance fixes need the person's selectors on.
  */
  canFix: boolean;
  onFix: (fix: (draft: RefineDraft) => RefineDraft) => void;
  onShow: (control: RefineControl) => void;
}

/**
Quality checks atop the preview. Two or more rows fold behind one summary line; a single row shows inline.
Each problem offers Fix when one change clears it, else Show, which brings its control into view.
*/
function Diagnostics({ preview, canFix, onFix, onShow }: DiagnosticsProperties) {
  const [isOpen, setIsOpen] = useState(false);
  const rows = preview.warnings.map((code) => ({ code, ...describeWarning(code) }));
  const hidden = preview.excludedCount ?? 0;
  if (hidden === 0 && rows.length === 0) return;
  const notes = rows.filter((row) => row.isInfo).length;
  const problems = rows.length - notes;
  const isFolding = rows.length >= 2;
  const summary = [
    problems > 0 && COPY.refineIssueCount(problems),
    notes > 0 && COPY.refineNoteCount(notes),
    hidden > 0 && COPY.refineHiddenCount(hidden),
  ]
    .filter(Boolean)
    .join(' · ');
  const listId = 'refine-diagnostics-list';

  return (
    <section class="refine-diagnostics" aria-label={COPY.refineChecks}>
      {isFolding ? (
        <button
          type="button"
          class="refine-diagnostics__toggle"
          aria-expanded={isOpen}
          aria-controls={listId}
          onClick={() => setIsOpen(!isOpen)}
        >
          {problems > 0 && <span aria-hidden="true">⚠ </span>}
          {summary}
        </button>
      ) : (
        hidden > 0 && <p class="refine-diagnostics__line field-help">{COPY.refineHiddenCount(hidden)}</p>
      )}
      {rows.length > 0 && (
        <ul id={listId} class="refine-diagnostics__list" role="list" hidden={isFolding && !isOpen}>
          {rows.map(({ code, text, control, isInfo, fix }) => (
            <li key={code} class={isInfo ? 'refine-warning refine-warning--info' : 'refine-warning'}>
              <span class="refine-warning__text">{text}</span>
              {code === 'native_feed_present' && preview.nativeFeedUrl && (
                <a class="utility-link" href={preview.nativeFeedUrl} target="_blank" rel="noreferrer">
                  {COPY.refineNativeFeedLink}
                </a>
              )}
              {fix && canFix ? (
                <button
                  type="button"
                  class="btn btn--quiet btn--linkish"
                  aria-label={COPY.refineWarnFixLabel(text)}
                  onClick={() => onFix(fix)}
                >
                  {COPY.refineWarnFix}
                </button>
              ) : (
                control && (
                  <button
                    type="button"
                    class="btn btn--quiet btn--linkish"
                    aria-label={COPY.refineWarnShowLabel(text)}
                    onClick={() => onShow(control)}
                  >
                    {COPY.refineWarnShow}
                  </button>
                )
              )}
            </li>
          ))}
        </ul>
      )}
    </section>
  );
}

/**
The feed workspace: the created feed with its URL, the controls that refine it, and the preview beside them.
Edits re-preview live; the feed URL changes only on an explicit update.
*/
export function RefineWorkspace({
  url,
  token,
  feed,
  isSaving,
  saveError,
  onSave,
  onCancel,
  onCreateAnother,
  onAuthFailure,
}: RefineWorkspaceProperties) {
  const refine = useRefine({ url, token, onAuthFailure });
  const { draft, setDraft, setPick, suggestion, candidates, issues, preview, saveOptions } = refine;
  // The options the shown feed URL was created with; the landing feed is the empty draft.
  const [savedKey, setSavedKey] = useState(refine.key);
  const [isUpdated, setIsUpdated] = useState(false);
  const isDirty = refine.key !== savedKey;
  const grouped = groupIssues(issues);
  const problems = (place: keyof typeof grouped) => (grouped[place] ?? []).map((issue) => issue.message);
  const shown = preview.status === 'ready' ? preview.preview : undefined;
  // Suggest and preview read the same page; one cause gets one card.
  const shared =
    suggestion.status === 'failed' && preview.status === 'failed'
      ? sharedFailure(suggestion.failure, preview.failure)
      : undefined;
  const isRisky = shown !== undefined && isSevere(shown);
  // Without the refine preview, the created feed's own items keep the list on screen. Not after a rate limit:
  // the per-IP limiter throttles the feed read too, so the inline wait-and-retry stands alone.
  const canFallBack =
    feed !== undefined && preview.status === 'failed' && preview.failure.kind !== 'rate_limited';
  const fallback = useFeedPreview(feed?.json_public_url ?? '', canFallBack);
  const hasNoCandidates = candidates !== undefined && candidates.items.length === 0;
  // "Choose items" folds as plain UI state; only its switch changes the draft.
  const [isPickOpen, setIsPickOpen] = useState(false);
  // A Show waiting for its control to mount (Choose items renders its fields once suggestions settle).
  const [pendingShow, setPendingShow] = useState<RefineControl>();
  const pulseTimer = useRef<ReturnType<typeof setTimeout> | undefined>(undefined);
  const languages = useMemo(() => languageOptions(navigator.language), []);
  const timeZones = useMemo(() => timeZoneOptions(new Intl.DateTimeFormat().resolvedOptions().timeZone), []);
  // Core judges typed channel values; listed ones are known good, so a rejected preview belongs to a typed one.
  const rejection =
    preview.status === 'failed' && preview.failure.kind === 'message' ? preview.failure.message : undefined;
  const channelErrors = (listed: readonly ComboOption[], value: string) =>
    rejection && listed.every((option) => option.value !== value) ? [rejection] : [];
  const sponsoredDropped = candidates?.sponsoredDropped ?? 0;
  const gains = shown && draft.enhance && refine.isUsingSelectors ? describeGains(shown) : '';
  const dateGain = shown && draft.enhance && refine.isUsingSelectors ? describeDateGain(shown) : '';

  const openPick = (isOpen: boolean) => {
    setIsPickOpen(isOpen);
    if (isOpen) refine.requestSuggest();
  };

  // Show unfolds the control's group, then focuses and briefly highlights the control once it exists. On the
  // automatic feed a selector control does not exist yet, so Show lands on the switch and leaves the draft alone.
  const show = (control: RefineControl) => {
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
    const row = control.closest<HTMLElement>('.field-row, .refine-check');
    if (!row) return;
    row.dataset.pulse = '';
    clearTimeout(pulseTimer.current);
    pulseTimer.current = setTimeout(() => delete row.dataset.pulse, PULSE_MS);
  }, [pendingShow, isPickOpen, suggestion.status]);

  const save = async () => {
    if (!saveOptions || isSaving || (feed && !isDirty)) return;
    const savedOptions = saveOptions;
    if (!(await onSave(savedOptions))) return;
    setSavedKey(JSON.stringify(savedOptions));
    // Only replacing a feed this render showed leaves a previous link behind; a first save has none.
    setIsUpdated(feed !== undefined);
  };

  let submitLabel: string;
  if (isSaving) submitLabel = feed ? COPY.updating : COPY.creating;
  else if (feed) submitLabel = isRisky ? COPY.updateAnyway : COPY.updateFeedUrl;
  else submitLabel = isRisky ? COPY.refineCreateAnyway : COPY.createFeed;

  const side = (
    <>
      {feed ? (
        <FeedSummary
          feed={feed}
          isStale={isDirty}
          notice={isUpdated && !isDirty ? COPY.feedUrlUpdated : undefined}
        />
      ) : (
        <header class="layout-stack layout-stack--tight">
          <h1 id={WORKSPACE_TITLE_ID} class="feed-summary__title">
            {COPY.refineTitle}
          </h1>
          <p class="field-help refine-note">{COPY.refineHint}</p>
        </header>
      )}
      <form
        id="refine-form"
        class="refine-fields field-stack"
        aria-label={COPY.refineControls}
        onSubmit={(event) => {
          event.preventDefault();
          void save();
        }}
      >
        <section class="refine-group" aria-labelledby="refine-filter-title">
          <h2 id="refine-filter-title" class="refine-group__title">
            {COPY.refineFilterTitle}
          </h2>
          <ChipField
            id={CONTROL_IDS.hide}
            label={COPY.refineHideTitleLabel}
            value={draft.hideTitle}
            hint={COPY.refineHideHint}
            onChange={(hideTitle) => setDraft({ ...draft, hideTitle })}
          />
          <ChipField
            id="refine-hide-link"
            label={COPY.refineHideLinkLabel}
            value={draft.hideLink}
            hint={COPY.refineHideHint}
            onChange={(hideLink) => setDraft({ ...draft, hideLink })}
          />
          {sponsoredDropped > 0 && !refine.isUsingSelectors && (
            <CheckField
              id="refine-keep-sponsored"
              label={COPY.refineKeepSponsoredLabel}
              hint={COPY.refineSponsoredHidden(sponsoredDropped)}
              isChecked={draft.keepSponsored}
              onChange={(keepSponsored) => setDraft({ ...draft, keepSponsored })}
            />
          )}
        </section>

        <details
          class="refine-group"
          open={isPickOpen}
          onToggle={(event) => {
            const isOpen = event.currentTarget.open;
            if (isOpen !== isPickOpen) openPick(isOpen);
          }}
        >
          <summary class="refine-group__summary">
            <span class="refine-group__title">{COPY.refinePickTitle}</span>
            <span class="refine-group__state">
              {refine.isUsingSelectors ? COPY.refinePickCustom(draft.items.trim()) : COPY.refineNone}
            </span>
          </summary>
          <div class="refine-group__body">
            <p class="field-help refine-note">{COPY.refinePickHint}</p>
            {suggestion.status === 'loading' && (
              <Notice state="loading" title={COPY.refineSuggesting} ariaLive="polite">
                <p>{COPY.refineSuggestingBody}</p>
              </Notice>
            )}
            {hasNoCandidates && <p class="field-help refine-note">{COPY.refineNoSuggestions}</p>}
            <CheckField
              id={CONTROL_IDS.pick}
              label={COPY.refinePickSwitch}
              isChecked={draft.pick}
              onChange={setPick}
            />
            {draft.pick && suggestion.status !== 'loading' && (
              <>
                <SelectField
                  id={CONTROL_IDS.items}
                  label={COPY.refineItemsLabel}
                  value={draft.items}
                  candidates={candidates?.items ?? []}
                  problems={problems('items')}
                  onChange={(value, candidate) => setDraft(withItems(draft, value, candidate?.enhance))}
                />
                <TextField
                  id="refine-items-exclude"
                  label={COPY.refineItemsExcludeLabel}
                  value={draft.itemsExclude}
                  isMono
                  onInput={(itemsExclude) => setDraft({ ...draft, itemsExclude })}
                />
                <CheckField
                  id={CONTROL_IDS.enhance}
                  label={COPY.refineEnhanceLabel}
                  hint={
                    <>
                      {COPY.refineEnhanceHint}
                      {gains && <span class="refine-gain">{gains}</span>}
                      {dateGain && <span class="refine-gain">{dateGain}</span>}
                    </>
                  }
                  isChecked={draft.enhance}
                  onChange={(enhance) => setDraft({ ...draft, enhance })}
                />
                {REFINE_FIELDS.map((field) => (
                  <SelectField
                    key={field}
                    id={`refine-${field}`}
                    label={FIELD_LABELS[field]}
                    value={draft.fields[field]}
                    candidates={candidates?.fields[field] ?? []}
                    optional
                    problems={problems(field)}
                    onChange={(value) => setDraft(withField(draft, field, value))}
                  />
                ))}
                <NativeSelectField
                  id="refine-pages"
                  label={COPY.refinePagesLabel}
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

        <details class="refine-group">
          <summary class="refine-group__summary">
            <span class="refine-group__title">{COPY.refineReadingTitle}</span>
            <span class="refine-group__state">
              {[
                draft.fetchMethod ? COPY.refineFetchBrowserSummary : COPY.refineFetchDefaultSummary,
                draft.language || COPY.refineAutoLanguage,
                draft.timeZone || COPY.refineAutoTimeZone,
              ].join(' · ')}
            </span>
          </summary>
          <div class="refine-group__body">
            {refine.browserAvailable && (
              <NativeSelectField
                id="refine-fetch"
                label={COPY.refineFetchLabel}
                value={draft.fetchMethod}
                options={FETCH_OPTIONS}
                onChange={(fetchMethod) => setDraft({ ...draft, fetchMethod })}
              />
            )}
            <ComboField
              id="refine-language"
              label={COPY.refineLanguageLabel}
              value={draft.language}
              hint={COPY.refineLanguageHint}
              options={languages}
              canonical={canonicalLanguage}
              errors={channelErrors(languages, draft.language)}
              onChange={(language) => setDraft({ ...draft, language })}
            />
            <ComboField
              id="refine-time-zone"
              label={COPY.refineTimeZoneLabel}
              value={draft.timeZone}
              hint={COPY.refineTimeZoneHint}
              options={timeZones}
              canonical={canonicalTimeZone}
              errors={channelErrors(timeZones, draft.timeZone)}
              onChange={(timeZone) => setDraft({ ...draft, timeZone })}
            />
          </div>
        </details>
      </form>
    </>
  );

  const actions = (
    <>
      {saveError && (
        <Notice tone="error" title={COPY.refineSaveFailed}>
          <p>{saveError}</p>
        </Notice>
      )}
      <div class="ui-actions">
        <button
          type="submit"
          form="refine-form"
          class={isRisky ? 'btn btn--ghost' : 'btn btn--primary'}
          disabled={!refine.canSave || isSaving || (feed !== undefined && !isDirty)}
        >
          {submitLabel}
        </button>
        {feed && isDirty && <span class="field-help feed-workspace__unsaved">{COPY.unsavedChanges}</span>}
        {feed ? (
          <CreateAnotherLink onCreateAnother={onCreateAnother} />
        ) : (
          <button type="button" class="btn btn--quiet btn--linkish" onClick={onCancel} disabled={isSaving}>
            {COPY.back}
          </button>
        )}
      </div>
    </>
  );

  const previewPane = (
    <>
      <div role="status" aria-live="polite" class="layout-stack layout-stack--tight">
        {suggestion.status === 'failed' && !shared && (
          <FailureNotice
            title={COPY.refineSuggestFailed}
            failure={suggestion.failure}
            onRetry={refine.retrySuggest}
          />
        )}
        {preview.status === 'loading' && (
          <Notice state="loading" title={COPY.previewChecking}>
            <p>{COPY.refineReadingHint}</p>
          </Notice>
        )}
        {preview.status === 'invalid' && <Notice title={COPY.refinePreviewWaitsForFix} />}
        {preview.status === 'failed' && (
          <FailureNotice
            title={shared ? COPY.refineSuggestFailed : COPY.refinePreviewFailed}
            failure={shared ?? preview.failure}
            onRetry={() => {
              if (shared) refine.retrySuggest();
              refine.recheck();
            }}
          />
        )}
        {shown?.failureKind && (
          <Notice
            tone="error"
            title={describeFailure(shown.failureKind)}
            actions={
              shown.failureKind === 'execution' ? undefined : (
                <button type="button" class="btn btn--ghost" onClick={refine.recheck}>
                  {COPY.tryAgain}
                </button>
              )
            }
          >
            {shown.failureMessage && <p>{shown.failureMessage}</p>}
          </Notice>
        )}
      </div>
      {shown && !shown.failureKind && (
        <>
          <Diagnostics
            preview={shown}
            canFix={refine.isUsingSelectors}
            onFix={(fix) => setDraft(fix(draft))}
            onShow={show}
          />
          <ItemList items={shown.items} total={shown.itemCount} />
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

  return <WorkspaceFrame side={side} actions={actions} preview={previewPane} />;
}
