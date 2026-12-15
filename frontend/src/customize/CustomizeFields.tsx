import type { ComponentChildren } from 'preact';
import { useEffect, useRef, useState } from 'preact/hooks';
import { COPY } from '../journey/copy';
import type { ComboOption } from './channelChoices';
import { terms } from './customizeDraft';
import type { CustomizeCandidate } from './customizeService';

const MAX_CHOICES = 5;
const MAX_SAMPLE_LENGTH = 60;
const CUSTOM = '__custom__';

interface FieldRowProperties {
  id: string;
  label: string;
  hint?: string;
  /**
  Keeps the hint's line in the flow (hidden until focus) and shows it regardless of focus, so a note that
  appears on blur never moves the rows below.
  */
  isHintPinned?: boolean;
  isHintReserved?: boolean;
  errors?: readonly string[];
  children: ComponentChildren;
}

/**
One control in the customize column: label left, control right (stacked in a narrow column). The hint shows
while the control has focus; errors always show.
*/
function FieldRow({
  id,
  label,
  hint,
  isHintPinned,
  isHintReserved,
  errors = [],
  children,
}: FieldRowProperties) {
  return (
    <div
      class="field-row"
      data-invalid={errors.length > 0 || undefined}
      data-hint-reserved={isHintReserved || undefined}
      data-hint-pinned={isHintPinned || undefined}
    >
      <label class="field-row__label" htmlFor={id}>
        {label}
      </label>
      <div class="field-row__control">
        {children}
        {hint && (
          <span id={`${id}-hint`} class="field-row__hint field-help">
            {hint}
          </span>
        )}
        {errors.length > 0 && (
          <span id={`${id}-errors`} class="layout-stack layout-stack--tight">
            {errors.map((error) => (
              <span key={error} class="field-error">
                {error}
              </span>
            ))}
          </span>
        )}
      </div>
    </div>
  );
}

const describedBy = (id: string, hint: string | undefined, errors: readonly string[]) =>
  [hint && `${id}-hint`, errors.length > 0 && `${id}-errors`].filter(Boolean).join(' ') || undefined;

interface SelectFieldProperties {
  id: string;
  label: string;
  value: string;
  candidates: readonly CustomizeCandidate[];
  /**
  Offers an empty choice that leaves the part to automatic extraction.
  */
  optional?: boolean;
  problems: readonly string[];
  onChange: (value: string, candidate?: CustomizeCandidate) => void;
}

function clip(text: string): string {
  return text.length > MAX_SAMPLE_LENGTH ? `${text.slice(0, MAX_SAMPLE_LENGTH)}…` : text;
}

/**
Sample first so choices read as content; a sample shared by several candidates leads with the selector so
each option stays distinct.
*/
function optionLabels(choices: readonly CustomizeCandidate[]): string[] {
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
export function SelectField({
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
  const customInput = (inputId: string, ariaLabel?: string) => (
    <input
      id={inputId}
      class="input input--mono"
      value={value}
      placeholder={COPY.customizeSelectorPlaceholder}
      spellcheck={false}
      autoComplete="off"
      autoCapitalize="off"
      aria-label={ariaLabel}
      aria-invalid={problems.length > 0 || undefined}
      aria-describedby={describedBy(id, undefined, problems)}
      onInput={(event) => onChange(event.currentTarget.value)}
    />
  );

  // With nothing to choose from, the field is the selector input itself.
  if (!optional && choices.length === 0) {
    return (
      <FieldRow id={id} label={label} errors={problems}>
        {customInput(id)}
      </FieldRow>
    );
  }

  return (
    <FieldRow id={id} label={label} errors={problems}>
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
        {optional && <option value="">{COPY.customizeNone}</option>}
        {choices.map((candidate, index) => (
          <option key={candidate.selector} value={candidate.selector}>
            {labels[index]}
          </option>
        ))}
        <option value={CUSTOM}>{COPY.customizeCustom}</option>
      </select>
      {isCustom && customInput(`${id}-custom`, COPY.customizeCustomSelector(label))}
    </FieldRow>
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

export function TextField({ id, label, value, hint, isMono = false, onInput }: TextFieldProperties) {
  return (
    <FieldRow id={id} label={label} hint={hint} isHintReserved>
      <input
        id={id}
        class={isMono ? 'input input--mono' : 'input'}
        value={value}
        spellcheck={false}
        autoComplete="off"
        autoCapitalize="off"
        aria-describedby={describedBy(id, hint, [])}
        onInput={(event) => onInput(event.currentTarget.value)}
      />
    </FieldRow>
  );
}

interface NativeSelectProperties {
  id: string;
  label: string;
  value: string;
  options: readonly ComboOption[];
  onChange: (value: string) => void;
}

export function NativeSelectField({ id, label, value, options, onChange }: NativeSelectProperties) {
  return (
    <FieldRow id={id} label={label}>
      <select id={id} class="input" value={value} onChange={(event) => onChange(event.currentTarget.value)}>
        {options.map((option) => (
          <option key={option.value} value={option.value}>
            {option.label}
          </option>
        ))}
      </select>
    </FieldRow>
  );
}

/**
Two or three exclusive choices as one segmented control; native radios keep the keyboard and roles.
*/
export function SegmentedField({ id, label, value, options, onChange }: NativeSelectProperties) {
  return (
    <div class="segmented" role="radiogroup" aria-label={label}>
      {options.map((option) => (
        <label key={option.value} class="segmented__option">
          <input
            type="radio"
            class="segmented__input"
            name={id}
            value={option.value}
            checked={option.value === value}
            onChange={() => onChange(option.value)}
          />
          <span class="segmented__label">{option.label}</span>
        </label>
      ))}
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

export function CheckField({ id, label, hint, isChecked, onChange }: CheckFieldProperties) {
  return (
    <label class="customize-check">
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

/**
The comma-separated draft as chips: every term before the last comma is a word; the text after it is what
the person is typing, and already counts.
*/
function chipView(text: string): { words: string[]; pending: string } {
  const cut = text.lastIndexOf(',');
  return { words: terms(text.slice(0, Math.max(cut, 0))), pending: text.slice(cut + 1).trimStart() };
}

function joinWords(words: readonly string[], pending = ''): string {
  return words.map((word) => `${word}, `).join('') + pending;
}

interface ChipFieldProperties {
  id: string;
  label: string;
  /**
  The comma-separated words, as the draft stores them.
  */
  value: string;
  hint?: string;
  onChange: (value: string) => void;
}

/**
Words as removable chips over a comma-separated value. Enter or comma adds the typed word, Backspace on an
empty input removes the last chip, and pasting a comma list adds each word.
*/
export function ChipField({ id, label, value, hint, onChange }: ChipFieldProperties) {
  const input = useRef<HTMLInputElement>(null);
  const { words, pending } = chipView(value);
  const normalize = (text: string) => {
    const view = chipView(text);
    onChange(joinWords(view.words, view.pending));
  };
  const commit = (extra = '') => {
    const typed = [...words, pending, extra].join(',');
    onChange(joinWords(terms(typed)));
  };

  return (
    <FieldRow id={id} label={label} hint={hint} isHintReserved>
      <div class="chip-field" onClick={() => input.current?.focus()}>
        {words.length > 0 && (
          <ul class="chip-field__chips" role="list">
            {words.map((word) => (
              <li key={word} class="chip">
                <span class="chip__text">{word}</span>
                <button
                  type="button"
                  class="chip__remove"
                  aria-label={COPY.customizeRemoveWord(word)}
                  onClick={(event) => {
                    event.stopPropagation();
                    onChange(
                      joinWords(
                        words.filter((other) => other !== word),
                        pending
                      )
                    );
                    input.current?.focus();
                  }}
                >
                  ×
                </button>
              </li>
            ))}
          </ul>
        )}
        <input
          ref={input}
          id={id}
          class="chip-field__input"
          value={pending}
          spellcheck={false}
          autoComplete="off"
          autoCapitalize="off"
          aria-describedby={describedBy(id, hint, [])}
          onInput={(event) => normalize(joinWords(words) + event.currentTarget.value)}
          onKeyDown={(event) => {
            if (event.key === 'Enter') {
              // Enter adds a word; it never submits the form from here.
              event.preventDefault();
              if (pending.trim()) commit();
            } else if (pending === '' && event.key === 'Backspace' && words.length > 0) {
              event.preventDefault();
              onChange(joinWords(words.slice(0, -1)));
            }
          }}
          onPaste={(event) => {
            const pasted = event.clipboardData?.getData('text') ?? '';
            if (!pasted.includes(',')) return;
            event.preventDefault();
            commit(pasted);
          }}
          onBlur={() => {
            if (pending.trim()) commit();
          }}
        />
      </div>
    </FieldRow>
  );
}

interface ComboFieldProperties {
  id: string;
  label: string;
  value: string;
  hint?: string;
  /**
  The first option is "Auto" (empty value).
  */
  options: readonly ComboOption[];
  /**
  Canonical casing for typed text that matches no option; core judges the value.
  */
  canonical: (text: string) => string;
  /**
  Core's rejection of the sent value, as the preview API named it for this field.
  */
  errors?: readonly string[];
  onChange: (value: string) => void;
}

const matches = (option: ComboOption, query: string) =>
  option.label.toLowerCase().includes(query) || option.value.toLowerCase().includes(query);

/**
Editable combobox with a filtered listbox (WAI-ARIA APG, list autocomplete). Typing filters; the draft changes
only on a pick or Enter, or on leaving the field with an exact match, so half-typed text never reaches the preview.
*/
export function ComboField({
  id,
  label,
  value,
  hint,
  options,
  canonical,
  errors = [],
  onChange,
}: ComboFieldProperties) {
  const [query, setQuery] = useState<string>();
  const [isOpen, setIsOpen] = useState(false);
  const [active, setActive] = useState(-1);
  // Set when the person left the field with text that is not an option and was not confirmed with Enter.
  const [isUnsent, setIsUnsent] = useState(false);
  const list = useRef<HTMLUListElement>(null);
  const listId = `${id}-listbox`;
  const needle = query?.trim().toLowerCase() ?? '';
  const shown = needle ? options.filter((option) => matches(option, needle)) : options;
  // An unapplied value takes the hint's reserved line, so the note never reflows the column.
  const shownHint = isUnsent ? COPY.customizeComboUnsent : hint;

  useEffect(() => {
    const option = list.current?.children[active] as HTMLElement | undefined;
    if (!option || !list.current) return;
    const { offsetTop, offsetHeight } = option;
    if (offsetTop < list.current.scrollTop) list.current.scrollTop = offsetTop;
    else if (offsetTop + offsetHeight > list.current.scrollTop + list.current.clientHeight)
      list.current.scrollTop = offsetTop + offsetHeight - list.current.clientHeight;
  }, [active, isOpen]);

  // The popup lives in a scrolling pane; bring it into view when it opens near the pane's bottom.
  useEffect(() => {
    if (isOpen && typeof list.current?.scrollIntoView === 'function')
      list.current.scrollIntoView({ block: 'nearest' });
  }, [isOpen]);

  const close = () => {
    setIsOpen(false);
    setActive(-1);
  };
  const choose = (option: ComboOption) => {
    onChange(option.value);
    setQuery(undefined);
    setIsUnsent(false);
    close();
  };
  const exactMatch = (text: string) => {
    const lower = text.toLowerCase();
    return options.find(
      (option) => option.value.toLowerCase() === lower || option.label.toLowerCase() === lower
    );
  };
  // Enter: the arrowed option wins, then an exact value or label, then the first match, then the typed text.
  const commit = (arrowed?: ComboOption) => {
    if (query === undefined) {
      if (arrowed) choose(arrowed);
      return;
    }
    const text = query.trim();
    const picked = arrowed ?? exactMatch(text) ?? shown[0];
    choose(picked ?? { value: canonical(text), label: text });
  };
  const move = (step: number) => {
    setIsOpen(true);
    if (shown.length === 0) return;
    if (isOpen) {
      setActive(Math.min(Math.max(active + step, 0), shown.length - 1));
    } else {
      setActive(step > 0 ? 0 : shown.length - 1);
    }
  };

  return (
    <FieldRow id={id} label={label} hint={shownHint} isHintReserved isHintPinned={isUnsent} errors={errors}>
      <div class="combo-field">
        <input
          id={id}
          class="input"
          role="combobox"
          value={query ?? value}
          placeholder={COPY.customizeAuto}
          spellcheck={false}
          autoComplete="off"
          autoCapitalize="off"
          aria-autocomplete="list"
          aria-expanded={isOpen}
          aria-controls={listId}
          aria-activedescendant={isOpen && active >= 0 ? `${id}-option-${active}` : undefined}
          aria-invalid={errors.length > 0 || undefined}
          aria-describedby={describedBy(id, shownHint, errors)}
          onInput={(event) => {
            setQuery(event.currentTarget.value);
            setIsUnsent(false);
            setIsOpen(true);
            setActive(-1);
          }}
          onClick={() => setIsOpen(true)}
          onKeyDown={(event) => {
            switch (event.key) {
              case 'ArrowDown': {
                event.preventDefault();
                move(1);
                break;
              }
              case 'ArrowUp': {
                event.preventDefault();
                move(-1);
                break;
              }
              case 'Enter': {
                const arrowed = isOpen && active >= 0 ? shown[active] : undefined;
                if (!arrowed && query === undefined) return;
                event.preventDefault();
                commit(arrowed);
                break;
              }
              case 'Escape': {
                if (!isOpen && query === undefined) return;
                event.preventDefault();
                if (isOpen) close();
                else {
                  setQuery(undefined);
                  setIsUnsent(false);
                }
                break;
              }
            }
          }}
          onBlur={() => {
            close();
            if (query === undefined) return;
            const exact = exactMatch(query.trim());
            if (exact) choose(exact);
            else setIsUnsent(true);
          }}
        />
        <ul
          ref={list}
          id={listId}
          class="combo-field__list"
          role="listbox"
          aria-label={COPY.customizeChoicesFor(label)}
          hidden={!isOpen}
        >
          {shown.map((option, index) => (
            <li
              key={option.value}
              id={`${id}-option-${index}`}
              role="option"
              class="combo-field__option"
              aria-selected={index === active}
              data-current={option.value === value || undefined}
              onMouseDown={(event) => event.preventDefault()}
              onClick={() => choose(option)}
            >
              {option.label}
            </li>
          ))}
        </ul>
        <span class="combo-field__empty field-help" aria-live="polite">
          {isOpen && shown.length === 0 ? COPY.customizeNoMatches : ''}
        </span>
      </div>
    </FieldRow>
  );
}
