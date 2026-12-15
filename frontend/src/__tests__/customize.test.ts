import { describe, expect, it } from 'vitest';
import { COPY } from '../journey/copy';
import {
  describeDateGain,
  describeFailure,
  describeGains,
  describeRequestFailure,
  describeWarning,
  groupIssues,
  isSevere,
} from '../customize/customizeModel';
import {
  emptyDraft,
  issueField,
  optionsFromDraft,
  isUsingSelectors,
  withField,
  withItems,
  withPatch,
  type CustomizeDraft,
} from '../customize/customizeDraft';
import type { CustomizePreview } from '../customize/customizeService';

const picked = (patch: Partial<CustomizeDraft> = {}): CustomizeDraft => ({
  ...withItems(emptyDraft(), ' article ', true),
  pick: true,
  ...patch,
});

describe('customizeDraft', () => {
  it('sends nothing for an untouched draft, so the automatic feed stays automatic', () => {
    expect(optionsFromDraft(emptyDraft())).toEqual({});
  });

  it('uses selectors only when "Pick items yourself" is open and names an item', () => {
    const closed = withItems(emptyDraft(), 'article');
    const blank = picked({ items: ' '.repeat(3) });
    expect(isUsingSelectors(closed)).toBe(false);
    expect(isUsingSelectors(blank)).toBe(false);
    expect(isUsingSelectors(picked())).toBe(true);
  });

  it("deep-merges a core suggestion's patch into the draft, and refuses keys it has no control for", () => {
    const patched = withPatch(picked(), { selectors: { items: { enhance: false } } });
    expect(patched).toEqual(picked({ enhance: false }));
    expect(optionsFromDraft(patched ?? picked()).selectors?.items.enhance).toBe(false);
    expect(withPatch(picked(), { selectors: { items: { enhance: false, selector: 'li' } } })).toBeUndefined();
    expect(withPatch(picked(), { selectors: { items: { enhance: 'no' } } })).toBeUndefined();
    expect(withPatch(picked(), { channel: { ttl: 5 } })).toBeUndefined();
  });

  it('offers no Apply for a patch that changes nothing', () => {
    expect(withPatch(picked(), {})).toBeUndefined();
    expect(withPatch(picked(), { selectors: {} })).toBeUndefined();
    expect(
      withPatch(picked({ enhance: false }), { selectors: { items: { enhance: false } } })
    ).toBeUndefined();
  });

  it('maps every toggle to the wire options', () => {
    const base = picked({ itemsExclude: ' .ad ', pages: 3, language: ' de ', timeZone: 'Europe/Berlin' });
    const draft = withField(withField(base, 'title', ' h2 '), 'link', 'a');

    expect(
      optionsFromDraft({
        ...draft,
        hideTitle: 'Anzeige, heise+ ,Anzeige',
        hideLink: '/plus/',
        fetchMethod: 'botasaurus',
      })
    ).toEqual({
      selectors: {
        items: { selector: 'article', enhance: true, exclude: '.ad', pagination: 3 },
        title: { selector: 'h2', extractor: 'text' },
        url: { selector: 'a', extractor: 'href' },
      },
      filters: {
        exclude: [
          { field: 'title', contains: 'Anzeige' },
          { field: 'title', contains: 'heise+' },
          { field: 'url', contains: '/plus/' },
        ],
      },
      channel: { language: 'de', time_zone: 'Europe/Berlin' },
      strategy: 'botasaurus',
    });
  });

  it('keeps sponsored items only on the automatic path', () => {
    expect(optionsFromDraft({ ...emptyDraft(), keepSponsored: true })).toEqual({
      auto_source: { cleanup: { keep_sponsored: true } },
    });
    expect(optionsFromDraft(picked({ keepSponsored: true }))).not.toHaveProperty('auto_source');
  });

  it('maps the date field to published_at', () => {
    const draft = withField(picked(), 'published', 'time');
    expect(optionsFromDraft(draft).selectors?.published_at).toEqual({
      selector: 'time',
      extractor: 'text',
    });
  });

  it.each([
    [['selectors', 'items', 'selector'], 'items'],
    [['selectors', 'title', 'selector'], 'title'],
    [['selectors', 'url', 'selector'], 'link'],
    [['selectors', 'published_at'], 'published'],
    [['selectors', 'summary'], undefined],
    [[], undefined],
  ] as const)('places issue path %j on %s', (path, field) => {
    expect(issueField(path)).toBe(field);
  });
});

function preview(patch: Partial<CustomizePreview> = {}): CustomizePreview {
  return { itemCount: 4, items: [], warnings: [], lowWordCount: 0, suggestions: {}, ...patch };
}

describe('customizeModel', () => {
  it.each(['schema', 'execution', 'min_items', 'quality'] as const)(
    'gives a human next step for %s without schema jargon',
    (kind) => {
      expect(describeFailure(kind)).not.toMatch(/schema_|_items|invalid_value/);
      expect(describeFailure(kind).length).toBeGreaterThan(20);
    }
  );

  it('names the wait for a rate limit and keeps the server message otherwise', () => {
    expect(describeRequestFailure({ kind: 'rate_limited', retryAfter: 12 })).toBe(
      COPY.customizeRateLimited(12)
    );
    expect(describeRequestFailure({ kind: 'message', message: 'URL is not allowed' })).toBe(
      'URL is not allowed'
    );
  });

  it('owns copy per warning code, ties it to a control, and never shows a raw code', () => {
    expect(describeWarning('items_without_url')).toEqual({ text: COPY.customizeWarnNoUrl, control: 'link' });
    expect(describeWarning('low_word_count').control).toBe('hide');
    expect(describeWarning('something_new').text).toBe(COPY.customizeWarnUnknown);
  });

  it('words the fix for each enhance warning in product terms, and none for other codes', () => {
    expect(describeWarning('enhance_no_op').fixText).toBe(COPY.customizeFixEnhanceNoOp);
    expect(describeWarning('enhance_category_only_description').fixText).toBe(COPY.customizeFixEnhanceThin);
    expect(describeWarning('enhance_image_only_description').fixText).toBe(COPY.customizeFixEnhanceThin);
    expect(describeWarning('something_new').fixText).toBeUndefined();
    for (const text of [COPY.customizeFixEnhanceNoOp, COPY.customizeFixEnhanceThin]) {
      expect(text).not.toMatch(/enhance|config|guid/i);
    }
  });

  it('treats link-less items and mostly label-like titles as severe', () => {
    expect(isSevere(preview({ warnings: ['items_without_url'] }))).toBe(true);
    expect(isSevere(preview({ warnings: ['low_word_count'], lowWordCount: 3 }))).toBe(true);
    expect(isSevere(preview({ warnings: ['low_word_count'], lowWordCount: 2 }))).toBe(false);
    expect(isSevere(preview({ warnings: ['short_titles'] }))).toBe(false);
  });

  it('summarises enhance gains and a reconciled date before/after', () => {
    const dated = { title: 'x', url: '', publishedLabel: 'Dec 1, 2026' };
    const undated = { ...dated, publishedLabel: '' };
    const shown = preview({
      items: [dated, dated, dated, undated],
      enhanceGains: { title: 0, description: 4, published_at: 2 },
    });

    expect(describeGains(shown)).toBe(COPY.customizeGainsAdded('4 descriptions, 2 dates'));
    expect(describeDateGain(shown)).toBe(COPY.customizeDateGain(3, 3));
    expect(describeDateGain({ ...shown, itemCount: 40 })).toBe('');
    expect(describeGains(preview())).toBe('');
  });

  it('groups issues by the control they belong to', () => {
    const items = { path: ['selectors', 'items', 'selector'], message: 'is blank' };
    const title = { path: ['selectors', 'title', 'selector'], message: 'is blank' };
    const other = { path: ['channel'], message: 'odd' };

    expect(groupIssues([items, title, other])).toEqual({ items: [items], title: [title], other: [other] });
  });
});
