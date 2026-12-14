import { describe, expect, it } from 'vitest';
import { fireEvent, render, screen } from '@testing-library/preact';
import { useState } from 'preact/hooks';
import { COPY } from '../journey/copy';
import { ChipField, ComboField } from '../customize/CustomizeFields';
import {
  canonicalLanguage,
  canonicalTimeZone,
  languageOptions,
  timeZoneOptions,
  type ComboOption,
} from '../customize/channelChoices';
import { emptyDraft, optionsFromDraft } from '../customize/customizeDraft';

const LABEL = 'Hide titles';

function renderChips(initial = '') {
  const seen = { value: initial };
  function Harness() {
    const [value, setValue] = useState(initial);
    seen.value = value;
    return <ChipField id="chips" label={LABEL} value={value} onChange={setValue} />;
  }
  render(<Harness />);
  const input = screen.getByLabelText(LABEL);
  const chips = () => screen.queryAllByRole('listitem').map((chip) => chip.firstChild?.textContent);
  const wire = () => optionsFromDraft({ ...emptyDraft(), hideTitle: seen.value });
  return { input, chips, wire, seen };
}

const typed = (words: string) => optionsFromDraft({ ...emptyDraft(), hideTitle: words });

describe('ChipField', () => {
  it('adds a word on Enter and on comma, and sends what the comma string sent', () => {
    const { input, chips, wire } = renderChips();

    fireEvent.input(input, { target: { value: 'Anzeige' } });
    fireEvent.keyDown(input, { key: 'Enter' });
    expect(chips()).toEqual(['Anzeige']);
    expect(input).toHaveValue('');

    fireEvent.input(input, { target: { value: 'heise+,' } });
    expect(chips()).toEqual(['Anzeige', 'heise+']);
    expect(wire()).toEqual(typed('Anzeige, heise+'));
  });

  it('splits a pasted comma list into chips', () => {
    const { input, chips, wire } = renderChips();

    fireEvent.paste(input, { clipboardData: { getData: () => 'Anzeige, heise+,  /plus/' } });
    expect(chips()).toEqual(['Anzeige', 'heise+', '/plus/']);
    expect(wire()).toEqual(typed('Anzeige,heise+,/plus/'));
  });

  it('removes a chip by its button and the last one by Backspace on an empty input', () => {
    const { input, chips, wire } = renderChips('Anzeige, heise+, Promo, ');

    fireEvent.click(screen.getByRole('button', { name: COPY.customizeRemoveWord('heise+') }));
    expect(chips()).toEqual(['Anzeige', 'Promo']);
    expect(input).toHaveFocus();

    fireEvent.keyDown(input, { key: 'Backspace' });
    expect(chips()).toEqual(['Anzeige']);
    expect(wire()).toEqual(typed('Anzeige'));

    fireEvent.keyDown(input, { key: 'Backspace' });
    expect(chips()).toEqual([]);
    expect(wire()).toEqual(optionsFromDraft(emptyDraft()));
  });

  it('counts the word being typed before it becomes a chip, as the comma field did', () => {
    const { input, chips, wire } = renderChips('Anzeige, ');
    fireEvent.input(input, { target: { value: 'heise' } });
    expect(chips()).toEqual(['Anzeige']);
    expect(wire()).toEqual(typed('Anzeige, heise'));
  });
});

function renderCombo(
  options: ComboOption[] = languageOptions('en'),
  canonical: (text: string) => string = canonicalLanguage
) {
  const seen = { value: 'unset' };
  function Harness() {
    const [value, setValue] = useState('');
    return (
      <ComboField
        id="lang"
        label="Language"
        value={value}
        options={options}
        canonical={canonical}
        problems={[]}
        onChange={(next) => {
          seen.value = next;
          setValue(next);
        }}
      />
    );
  }
  render(<Harness />);
  return { input: screen.getByRole('combobox', { name: 'Language' }), seen };
}

describe('ComboField', () => {
  it('filters by label or tag and picks with the arrows and Enter', () => {
    const { input, seen } = renderCombo();

    fireEvent.input(input, { target: { value: 'germ' } });
    expect(input).toHaveAttribute('aria-expanded', 'true');
    const options = screen.getAllByRole('option');
    expect(options.map((option) => option.textContent)).toContain('German — de');
    expect(options.every((option) => /German/.test(option.textContent ?? ''))).toBe(true);
    expect(seen.value).toBe('unset');

    fireEvent.keyDown(input, { key: 'ArrowDown' });
    fireEvent.keyDown(input, { key: 'ArrowDown' });
    fireEvent.keyDown(input, { key: 'ArrowUp' });
    expect(input).toHaveAttribute('aria-activedescendant', screen.getAllByRole('option')[0]!.id);
    expect(screen.getAllByRole('option')[0]).toHaveAttribute('aria-selected', 'true');
    fireEvent.keyDown(input, { key: 'Enter' });

    expect(seen.value).toBe('de');
    expect(input).toHaveValue('de');
    expect(input).toHaveAttribute('aria-expanded', 'false');
    expect(optionsFromDraft({ ...emptyDraft(), language: seen.value })).toEqual({
      channel: { language: 'de' },
    });
  });

  it('takes the first match for typed text on Enter, so a language name picks its tag', () => {
    const { input, seen } = renderCombo();
    fireEvent.input(input, { target: { value: 'german' } });
    fireEvent.keyDown(input, { key: 'Enter' });
    expect(seen.value).toBe('de');
  });

  it('closes on Escape without changing the value, then reverts the typed text', () => {
    const { input, seen } = renderCombo();
    fireEvent.input(input, { target: { value: 'fr' } });
    fireEvent.keyDown(input, { key: 'Escape' });
    expect(input).toHaveAttribute('aria-expanded', 'false');
    expect(input).toHaveValue('fr');
    fireEvent.keyDown(input, { key: 'Escape' });
    expect(input).toHaveValue('');
    expect(seen.value).toBe('unset');
  });

  it('offers Auto first, which sends no channel', () => {
    const { input, seen } = renderCombo();
    fireEvent.input(input, { target: { value: 'de' } });
    fireEvent.keyDown(input, { key: 'Enter' });
    expect(seen.value).toBe('de');

    fireEvent.keyDown(input, { key: 'ArrowDown' });
    expect(screen.getAllByRole('option')[0]).toHaveTextContent(COPY.customizeAuto);
    fireEvent.keyDown(input, { key: 'Enter' });
    expect(seen.value).toBe('');
    expect(optionsFromDraft({ ...emptyDraft(), language: seen.value })).not.toHaveProperty('channel');
  });

  it('sends typed text with its casing canonicalized and leaves judging it to core', () => {
    const { input, seen } = renderCombo();
    fireEvent.input(input, { target: { value: 'de-de' } });
    fireEvent.keyDown(input, { key: 'Enter' });
    expect(seen.value).toBe('de-DE');

    fireEvent.input(input, { target: { value: 'pt-ao' } });
    fireEvent.keyDown(input, { key: 'Enter' });
    expect(seen.value).toBe('pt-AO');
  });

  it('canonicalizes a typed time zone', () => {
    const { input, seen } = renderCombo(timeZoneOptions('Europe/Berlin'), canonicalTimeZone);
    fireEvent.input(input, { target: { value: 'us/pacific' } });
    fireEvent.keyDown(input, { key: 'Enter' });
    expect(seen.value).toMatch(/^(US\/Pacific|America\/Los_Angeles)$/);
  });

  it('commits only an exact match on blur, and keeps other text with a note', () => {
    const { input, seen } = renderCombo();
    fireEvent.input(input, { target: { value: 'germ' } });
    fireEvent.blur(input);
    expect(seen.value).toBe('unset');
    expect(input).toHaveValue('germ');
    expect(screen.getByText(COPY.customizeComboUnsent)).toBeInTheDocument();
    // The note takes the hint's reserved line, so the rows below never move.
    expect(input.closest('.field-row')).toHaveAttribute('data-hint-reserved');
    expect(input.closest('.field-row')).toHaveAttribute('data-hint-pinned');

    fireEvent.input(input, { target: { value: 'German — de' } });
    fireEvent.blur(input);
    expect(seen.value).toBe('de');

    fireEvent.input(input, { target: { value: 'auto' } });
    fireEvent.blur(input);
    expect(seen.value).toBe('');
  });

  it('announces an empty filter outside the listbox', () => {
    const { input } = renderCombo();
    fireEvent.input(input, { target: { value: 'zzzz' } });
    const empty = screen.getByText(COPY.customizeNoMatches);
    expect(empty.closest('[role="listbox"]')).toBeNull();
    expect(empty).toHaveAttribute('aria-live', 'polite');
  });
});

describe('channel choices', () => {
  // Core's rule (html2rss Config::Validator): the list may only offer tags it accepts.
  const CORE_LANGUAGE = /^[a-z]{2}(-[A-Z][a-z]{3})?(-[A-Z]{2})?$/;

  it('lists only languages core accepts, Auto first', () => {
    const [auto, ...tags] = languageOptions('en');
    expect(auto?.value).toBe('');
    for (const { value } of tags) expect(value).toMatch(CORE_LANGUAGE);
  });

  it("pins the reader's own zone right after Auto, once", () => {
    const zones = timeZoneOptions('Europe/Berlin');
    expect(zones[1]).toEqual({ value: 'Europe/Berlin', label: COPY.customizeYourTimeZone('Europe/Berlin') });
    expect(zones.filter((zone) => zone.value === 'Europe/Berlin')).toHaveLength(1);
  });
});
