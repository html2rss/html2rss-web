import type { JSX, Ref } from 'preact';
import { ArrowIcon, CloseIcon, SpinnerIcon } from './icons';

type InputProperties = JSX.IntrinsicElements['input'];

interface DominantFieldProperties {
  className?: string;
  id: string;
  label: string;
  value: string;
  placeholder?: string;
  inputMode?: InputProperties['inputMode'];
  autoCapitalize?: InputProperties['autoCapitalize'];
  spellcheck?: boolean;
  autoFocus?: boolean;
  disabled?: boolean;
  /**
  The submit action is running: its icon turns into a spinner and Clear steps aside.
  */
  isBusy?: boolean;
  submitLabel: string;
  clearLabel: string;
  onClear: () => void;
  onInput?: InputProperties['onInput'];
  onKeyDown?: InputProperties['onKeyDown'];
  inputRef?: Ref<HTMLInputElement>;
  error?: string;
  'aria-controls'?: string;
  'aria-expanded'?: boolean | 'true' | 'false';
  'aria-activedescendant'?: string;
}

/**
The create URL field: a pill input with the submit circle inside it. Clear appears only while the field has
text and nothing is running.
*/
export function DominantField({
  className,
  id,
  label,
  value,
  placeholder,
  inputMode,
  autoCapitalize,
  spellcheck,
  autoFocus = false,
  disabled = false,
  isBusy = false,
  submitLabel,
  clearLabel,
  onClear,
  onInput,
  onKeyDown,
  inputRef,
  error,
  'aria-controls': ariaControls,
  'aria-expanded': ariaExpanded,
  'aria-activedescendant': ariaActivedescendant,
}: DominantFieldProperties) {
  const handleKeyDown: NonNullable<InputProperties['onKeyDown']> = (event) => {
    onKeyDown?.(event);
    if (event.defaultPrevented || event.key !== 'Enter' || event.isComposing || event.repeat) return;

    event.preventDefault();
    event.currentTarget.form?.requestSubmit();
  };
  const isClearable = value !== '' && !disabled;

  return (
    <div
      class={className ? `dominant-field ${className}` : 'dominant-field'}
      data-clearable={isClearable || undefined}
    >
      <label class="field-block" htmlFor={id}>
        <span class="ui-eyebrow ui-eyebrow--ghost">{label}</span>
        <input
          id={id}
          name={id}
          type="text"
          class="input input--mono input--lg"
          autoComplete="off"
          placeholder={placeholder}
          inputMode={inputMode}
          autoCapitalize={autoCapitalize}
          spellcheck={spellcheck}
          autoFocus={autoFocus}
          ref={inputRef}
          value={value}
          disabled={disabled}
          aria-controls={ariaControls}
          aria-expanded={ariaExpanded}
          aria-activedescendant={ariaActivedescendant}
          onInput={onInput}
          onKeyDown={handleKeyDown}
        />
        {error ? <span class="field-error">{error}</span> : undefined}
      </label>
      {isClearable && (
        <button type="button" class="dominant-field__clear" aria-label={clearLabel} onClick={onClear}>
          <CloseIcon />
        </button>
      )}
      <button
        type="submit"
        class="dominant-field__submit"
        disabled={disabled}
        aria-label={submitLabel}
        data-busy={isBusy || undefined}
      >
        {isBusy ? <SpinnerIcon /> : <ArrowIcon />}
      </button>
    </div>
  );
}
