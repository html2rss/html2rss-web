import type { ComponentChildren } from 'preact';
import { useRef, useState } from 'preact/hooks';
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
import type { RefineCandidate, RefineFailure, RefinePreview } from './refineService';
import { MAX_PAGES, REFINE_FIELDS, withField, withItems, type RefineFeedOptions } from './refineDraft';
import { useRefine } from './useRefine';

const MAX_CHOICES = 5;
const MAX_SAMPLE_LENGTH = 60;
const CUSTOM = '__custom__';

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

interface SelectFieldProperties {
  id: string;
  label: string;
  value: string;
  candidates: readonly RefineCandidate[];
  /**
  Offers an empty choice that leaves the part to automatic extraction.
  */
  optional?: boolean;
  problems: readonly string[];
  onChange: (value: string, candidate?: RefineCandidate) => void;
}

function clip(text: string): string {
  return text.length > MAX_SAMPLE_LENGTH ? `${text.slice(0, MAX_SAMPLE_LENGTH)}…` : text;
}

/**
Sample first so choices read as content; a sample shared by several candidates leads with the selector so
each option stays distinct.
*/
function optionLabels(choices: readonly RefineCandidate[]): string[] {
  return choices.map(({ sample, selector }) => {
    if (!sample) return selector;
    const isShared = choices.filter((choice) => choice.sample === sample).length > 1;
    return isShared ? `${selector} · ${clip(sample)}` : `${clip(sample)} · ${selector}`;
  });
}

/**
One part of an item: pick a suggestion, leave it automatic, or enter a custom selector. Every part uses the
same control.
*/
function SelectField({
  id,
  label,
  value,
  candidates,
  optional = false,
  problems,
  onChange,
}: SelectFieldProperties) {
  const [customOpen, setCustomOpen] = useState(false);
  const choices = candidates.slice(0, MAX_CHOICES);
  const labels = optionLabels(choices);
  const isCustom = customOpen || (value !== '' && choices.every((c) => c.selector !== value));
  const problemsId = `${id}-problems`;
  const problemList = problems.length > 0 && (
    <div id={problemsId} class="layout-stack layout-stack--tight">
      {problems.map((problem) => (
        <span key={problem} class="field-error">
          {problem}
        </span>
      ))}
    </div>
  );
  const customInput = (inputId: string, ariaLabel?: string) => (
    <input
      id={inputId}
      class="input input--mono"
      value={value}
      placeholder={COPY.refineSelectorPlaceholder}
      spellcheck={false}
      autoComplete="off"
      autoCapitalize="off"
      aria-label={ariaLabel}
      aria-invalid={problems.length > 0 || undefined}
      aria-describedby={problems.length > 0 ? problemsId : undefined}
      onInput={(event) => onChange(event.currentTarget.value)}
    />
  );

  // With nothing to choose from, the field is the selector input itself.
  if (!optional && choices.length === 0) {
    return (
      <div class="field-block">
        <label class="ui-eyebrow" htmlFor={id}>
          {label}
        </label>
        {customInput(id)}
        {problemList}
      </div>
    );
  }

  return (
    <div class="field-block">
      <label class="ui-eyebrow" htmlFor={id}>
        {label}
      </label>
      <select
        id={id}
        class="input"
        value={isCustom ? CUSTOM : value}
        onChange={(event) => {
          const next = event.currentTarget.value;
          setCustomOpen(next === CUSTOM);
          if (next !== CUSTOM)
            onChange(
              next,
              choices.find((c) => c.selector === next)
            );
        }}
      >
        {optional && <option value="">{COPY.refineNone}</option>}
        {choices.map((candidate, index) => (
          <option key={candidate.selector} value={candidate.selector}>
            {labels[index]}
          </option>
        ))}
        <option value={CUSTOM}>{COPY.refineCustom}</option>
      </select>
      {isCustom && customInput(`${id}-custom`, COPY.refineCustomSelector(label))}
      {problemList}
    </div>
  );
}

interface TextFieldProperties {
  id: string;
  label: string;
  value: string;
  hint?: string;
  isMono?: boolean;
  onInput: (value: string) => void;
}

function TextField({ id, label, value, hint, isMono = false, onInput }: TextFieldProperties) {
  return (
    <div class="field-block">
      <label class="ui-eyebrow" htmlFor={id}>
        {label}
      </label>
      <input
        id={id}
        class={isMono ? 'input input--mono' : 'input'}
        value={value}
        spellcheck={false}
        autoComplete="off"
        autoCapitalize="off"
        aria-describedby={hint ? `${id}-hint` : undefined}
        onInput={(event) => onInput(event.currentTarget.value)}
      />
      {hint && (
        <span id={`${id}-hint`} class="field-help refine-note">
          {hint}
        </span>
      )}
    </div>
  );
}

interface CheckFieldProperties {
  id?: string;
  label: string;
  hint?: ComponentChildren;
  isChecked: boolean;
  onChange: (isChecked: boolean) => void;
}

function CheckField({ id, label, hint, isChecked, onChange }: CheckFieldProperties) {
  return (
    <label class="refine-check">
      <input
        id={id}
        type="checkbox"
        checked={isChecked}
        onChange={(event) => onChange(event.currentTarget.checked)}
      />
      <span>
        {label}
        {hint && <span class="field-help">{hint}</span>}
      </span>
    </label>
  );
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

/**
Quality warnings above the preview, each with a way to the control that fixes it.
*/
function Warnings({ preview, onFix }: { preview: RefinePreview; onFix: (control: RefineControl) => void }) {
  if (preview.warnings.length === 0 && !preview.excludedCount) return;
  return (
    <ul class="refine-warnings layout-stack layout-stack--tight" role="list">
      {preview.warnings.map((code) => {
        const { text, control, isInfo } = describeWarning(code);
        return (
          <li key={code} class={isInfo ? 'refine-warning refine-warning--info' : 'refine-warning'}>
            <span>{text}</span>
            {code === 'native_feed_present' && preview.nativeFeedUrl && (
              <a class="utility-link" href={preview.nativeFeedUrl} target="_blank" rel="noreferrer">
                {COPY.refineNativeFeedLink}
              </a>
            )}
            {control && (
              <button type="button" class="btn btn--quiet btn--linkish" onClick={() => onFix(control)}>
                {COPY.refineWarnFix}
              </button>
            )}
          </li>
        );
      })}
      {preview.excludedCount ? (
        <li class="refine-warning refine-warning--info">{COPY.refineExcludedCount(preview.excludedCount)}</li>
      ) : undefined}
    </ul>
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
  const pickSummary = useRef<HTMLElement>(null);
  const sponsoredDropped = candidates?.sponsoredDropped ?? 0;
  const gains = shown && draft.enhance && refine.isUsingSelectors ? describeGains(shown) : '';
  const dateGain = shown && draft.enhance && refine.isUsingSelectors ? describeDateGain(shown) : '';

  // A selector-level fix on the automatic feed points at "Pick items yourself"; opening it stays the person's choice.
  const focusControl = (control: RefineControl) => {
    if (!draft.pick && SELECTOR_CONTROLS.has(control)) {
      pickSummary.current?.focus();
      return;
    }
    document.querySelector<HTMLElement>(`#${CONTROL_IDS[control]}`)?.focus();
  };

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
        <TextField
          id={CONTROL_IDS.hide}
          label={COPY.refineHideTitleLabel}
          value={draft.hideTitle}
          hint={COPY.refineHideHint}
          onInput={(hideTitle) => setDraft({ ...draft, hideTitle })}
        />
        <TextField
          id="refine-hide-link"
          label={COPY.refineHideLinkLabel}
          value={draft.hideLink}
          onInput={(hideLink) => setDraft({ ...draft, hideLink })}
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

        <details class="refine-more">
          <summary class="ui-eyebrow">{COPY.refineMoreOptions}</summary>
          <div class="field-stack">
            <TextField
              id="refine-language"
              label={COPY.refineLanguageLabel}
              value={draft.language}
              hint={COPY.refineLanguageHint}
              onInput={(language) => setDraft({ ...draft, language })}
            />
            <TextField
              id="refine-time-zone"
              label={COPY.refineTimeZoneLabel}
              value={draft.timeZone}
              hint={COPY.refineTimeZoneHint}
              onInput={(timeZone) => setDraft({ ...draft, timeZone })}
            />
            {refine.browserAvailable && (
              <div class="field-block">
                <label class="ui-eyebrow" htmlFor="refine-fetch">
                  {COPY.refineFetchLabel}
                </label>
                <select
                  id="refine-fetch"
                  class="input"
                  value={draft.fetchMethod}
                  onChange={(event) => setDraft({ ...draft, fetchMethod: event.currentTarget.value })}
                >
                  <option value="">{COPY.refineFetchDefault}</option>
                  <option value="botasaurus">{COPY.refineFetchBrowser}</option>
                </select>
              </div>
            )}
          </div>
        </details>

        <details
          class="refine-more"
          open={draft.pick}
          onToggle={(event) => {
            const isOpen = event.currentTarget.open;
            if (isOpen !== draft.pick) setPick(isOpen);
          }}
        >
          <summary ref={pickSummary} class="ui-eyebrow">
            {COPY.refinePickTitle}
          </summary>
          <div class="field-stack">
            <p class="field-help refine-note">{COPY.refinePickHint}</p>
            {suggestion.status === 'loading' && (
              <Notice state="loading" title={COPY.refineSuggesting} ariaLive="polite">
                <p>{COPY.refineSuggestingBody}</p>
              </Notice>
            )}
            {hasNoCandidates && <p class="field-help refine-note">{COPY.refineNoSuggestions}</p>}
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
                <TextField
                  id="refine-items-exclude"
                  label={COPY.refineItemsExcludeLabel}
                  value={draft.itemsExclude}
                  isMono
                  onInput={(itemsExclude) => setDraft({ ...draft, itemsExclude })}
                />
                <div class="field-block">
                  <label class="ui-eyebrow" htmlFor="refine-pages">
                    {COPY.refinePagesLabel}
                  </label>
                  <select
                    id="refine-pages"
                    class="input"
                    value={String(draft.pages)}
                    onChange={(event) => setDraft({ ...draft, pages: Number(event.currentTarget.value) })}
                  >
                    {Array.from({ length: MAX_PAGES }, (_, index) => (
                      <option key={index} value={String(index + 1)}>
                        {index + 1}
                      </option>
                    ))}
                  </select>
                </div>
                {problems('other').map((problem) => (
                  <span key={problem} class="field-error">
                    {problem}
                  </span>
                ))}
              </>
            )}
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
          <Warnings preview={shown} onFix={focusControl} />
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
