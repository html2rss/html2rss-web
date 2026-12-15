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
  type CustomizeControl,
} from './customizeModel';
import type { CustomizeFailure, CustomizePreview } from './customizeService';
import {
  MAX_PAGES,
  CUSTOMIZE_FIELDS,
  withField,
  withItems,
  withPatch,
  type CustomizeDraft,
  type CustomizeFeedOptions,
} from './customizeDraft';
import {
  CheckField,
  ChipField,
  ComboField,
  NativeSelectField,
  SelectField,
  TextField,
} from './CustomizeFields';
import { canonicalLanguage, canonicalTimeZone, languageOptions, timeZoneOptions } from './channelChoices';
import { useCustomize } from './useCustomize';

const PULSE_MS = 1200;
const PAGE_OPTIONS = Array.from({ length: MAX_PAGES }, (_, index) => ({
  value: String(index + 1),
  label: String(index + 1),
}));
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
  const hidden = preview.excludedCount ?? 0;
  if (hidden === 0 && rows.length === 0) return;
  const notes = rows.filter((row) => row.isInfo).length;
  const problems = rows.length - notes;
  const isFolding = rows.length >= 2;
  const summary = [
    problems > 0 && COPY.customizeIssueCount(problems),
    notes > 0 && COPY.customizeNoteCount(notes),
    hidden > 0 && COPY.customizeHiddenCount(hidden),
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
      ) : (
        hidden > 0 && (
          <p class="customize-diagnostics__line field-help">{COPY.customizeHiddenCount(hidden)}</p>
        )
      )}
      {rows.length > 0 && (
        <ul id={listId} class="customize-diagnostics__list" role="list" hidden={isFolding && !isOpen}>
          {rows.map(({ code, text, control, isInfo, summary, applied }) => (
            <li key={code} class={isInfo ? 'customize-warning customize-warning--info' : 'customize-warning'}>
              <span class="customize-warning__text">{text}</span>
              {code === 'native_feed_present' && preview.nativeFeedUrl && (
                <a class="utility-link" href={preview.nativeFeedUrl} target="_blank" rel="noreferrer">
                  {COPY.customizeNativeFeedLink}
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
      )}
    </section>
  );
}

/**
The feed workspace: the created feed with its URL, the controls that customize it, and the preview beside them.
Edits re-preview live; the feed URL changes only on an explicit update.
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
  const customize = useCustomize({ url, token, onAuthFailure });
  const { draft, setDraft, setPick, suggestion, candidates, issues, preview, saveOptions } = customize;
  // The options the shown feed URL was created with; the landing feed is the empty draft.
  const [savedKey, setSavedKey] = useState(customize.key);
  const [isUpdated, setIsUpdated] = useState(false);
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
  const languages = useMemo(() => languageOptions(navigator.language), []);
  const timeZones = useMemo(() => timeZoneOptions(new Intl.DateTimeFormat().resolvedOptions().timeZone), []);
  // The option stands from the start; suggestions report the hidden count, which goes stale once they are kept.
  const sponsoredHidden = draft.keepSponsored ? 0 : (candidates?.sponsoredDropped ?? 0);
  const gains = shown && draft.enhance && customize.isUsingSelectors ? describeGains(shown) : '';
  const dateGain = shown && draft.enhance && customize.isUsingSelectors ? describeDateGain(shown) : '';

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
  else submitLabel = isRisky ? COPY.customizeCreateAnyway : COPY.createFeed;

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
            {COPY.customizeTitle}
          </h1>
          <p class="field-help customize-note">{COPY.customizeHint}</p>
        </header>
      )}
      <form
        id="customize-form"
        class="customize-fields field-stack"
        aria-label={COPY.customizeControls}
        onSubmit={(event) => {
          event.preventDefault();
          void save();
        }}
      >
        <section class="customize-group" aria-labelledby="customize-filter-title">
          <h2 id="customize-filter-title" class="customize-group__title">
            {COPY.customizeFilterTitle}
          </h2>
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
        </section>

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

        <details class="customize-group">
          <summary class="customize-group__summary">
            <span class="customize-group__title">{COPY.customizeReadingTitle}</span>
            <span class="customize-group__state">
              {[
                draft.fetchMethod ? COPY.customizeFetchBrowserSummary : COPY.customizeFetchDefaultSummary,
                draft.language || COPY.customizeAutoLanguage,
                draft.timeZone || COPY.customizeAutoTimeZone,
              ].join(' · ')}
            </span>
          </summary>
          <div class="customize-group__body">
            {customize.browserAvailable && (
              <NativeSelectField
                id="customize-fetch"
                label={COPY.customizeFetchLabel}
                value={draft.fetchMethod}
                options={FETCH_OPTIONS}
                onChange={(fetchMethod) => setDraft({ ...draft, fetchMethod })}
              />
            )}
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
        </details>
      </form>
    </>
  );

  const actions = (
    <>
      {saveError && (
        <Notice tone="error" title={COPY.customizeSaveFailed}>
          <p>{saveError}</p>
        </Notice>
      )}
      <div class="ui-actions">
        <button
          type="submit"
          form="customize-form"
          class={isRisky ? 'btn btn--ghost' : 'btn btn--primary'}
          disabled={!customize.canSave || isSaving || (feed !== undefined && !isDirty)}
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
      {shown && !shown.failureKind && (
        <>
          <Diagnostics preview={shown} draft={draft} onApply={setDraft} onShow={show} />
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
