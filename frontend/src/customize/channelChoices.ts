import { COPY } from '../journey/copy';

export interface ComboOption {
  /**
  What the draft holds; empty is "Auto".
  */
  readonly value: string;
  readonly label: string;
}

/**
Common tags in the shape core accepts (`ll`, `ll-RR`, `ll-Ssss-RR`); other text can still be typed.
*/
const LANGUAGE_TAGS = [
  'en',
  'en-US',
  'en-GB',
  'de',
  'de-DE',
  'de-AT',
  'de-CH',
  'fr',
  'fr-FR',
  'fr-CA',
  'es',
  'es-ES',
  'es-MX',
  'it',
  'pt',
  'pt-BR',
  'pt-PT',
  'nl',
  'sv',
  'da',
  'nb',
  'fi',
  'is',
  'pl',
  'cs',
  'sk',
  'hu',
  'ro',
  'bg',
  'el',
  'hr',
  'sr',
  'sl',
  'uk',
  'ru',
  'lt',
  'lv',
  'et',
  'tr',
  'ar',
  'he',
  'fa',
  'hi',
  'bn',
  'ur',
  'ta',
  'th',
  'vi',
  'id',
  'ms',
  'zh',
  'zh-CN',
  'zh-TW',
  'ja',
  'ko',
  'sw',
  'af',
  'ca',
  'eu',
  'gl',
  'cy',
] as const;

const AUTO: ComboOption = { value: '', label: COPY.customizeAuto };

/**
"German — de", named in the reader's own language.
*/
export function languageOptions(locale: string): ComboOption[] {
  const names = new Intl.DisplayNames([locale, 'en'], { type: 'language' });
  return [AUTO, ...LANGUAGE_TAGS.map((tag) => ({ value: tag, label: `${names.of(tag) ?? tag} — ${tag}` }))];
}

/**
Every zone the browser knows, with the reader's own zone pinned right after "Auto".
*/
export function timeZoneOptions(own: string): ComboOption[] {
  const zones = Intl.supportedValuesOf('timeZone').filter((zone) => zone !== own);
  return [
    AUTO,
    { value: own, label: COPY.customizeYourTimeZone(own) },
    ...zones.map((zone) => ({ value: zone, label: zone })),
  ];
}

/*
Free text only gets its casing canonicalized; core validates it, and a rejected value comes back on the field.
*/
export function canonicalLanguage(text: string): string {
  try {
    return Intl.getCanonicalLocales(text)[0] ?? text;
  } catch {
    return text;
  }
}

export function canonicalTimeZone(text: string): string {
  try {
    return new Intl.DateTimeFormat('en', { timeZone: text }).resolvedOptions().timeZone;
  } catch {
    return text;
  }
}
