/**
 * Server-generated text locale helpers. Stored user locales other than English fall back to
 * Traditional Chinese, matching the existing notification and push behavior. Callers keep the
 * Chinese and English variants paired in one table and select with `localized` instead of
 * scattering locale conditionals through the rendering code.
 */

export type UiLocale = 'en' | 'zh-TW';

/** Normalize a stored locale value: only an explicit English preference selects English. */
export function uiLocale(value: string | null | undefined): UiLocale {
  return value === 'en' ? 'en' : 'zh-TW';
}

/** Select the paired Chinese or English variant for `locale`. */
export function localized<T>(locale: UiLocale, zh: T, en: T): T {
  return locale === 'en' ? en : zh;
}

/**
 * The first supported language in an Accept-Language header, honoring quality values;
 * null when the header names neither English nor Chinese (or is absent).
 */
export function acceptLanguageLocale(header: string | null | undefined): UiLocale | null {
  if (!header) return null;
  const entries = header
    .split(',')
    .map((part, index) => {
      const [tag = '', ...params] = part.trim().split(';');
      const q = params.map((p) => /^q=([0-9.]+)$/.exec(p.trim())?.[1]).find((v) => v !== undefined);
      return { tag: tag.trim().toLowerCase(), quality: q === undefined ? 1 : Number(q), index };
    })
    .filter((e) => e.quality > 0)
    .sort((a, b) => b.quality - a.quality || a.index - b.index);
  for (const { tag } of entries) {
    if (tag === 'en' || tag.startsWith('en-')) return 'en';
    if (tag === 'zh' || tag.startsWith('zh-')) return 'zh-TW';
  }
  return null;
}

/**
 * A guest's language, who has no account locale: Chinese when the browser lists it anywhere (Chrome on a Chinese computer
 * or phone often puts English first; the web App decides alike), English when it asks for English first, else Chinese.
 */
export function guestLocale(acceptLanguage: string | null | undefined): UiLocale {
  const codes = (acceptLanguage ?? '').split(',').map((part) => part.trim().toLowerCase().split(/[-;]/)[0]);
  return codes[0] === 'en' && !codes.includes('zh') ? 'en' : 'zh-TW';
}

/**
 * Locale for a server-generated document: the account preference (users.locale) wins,
 * Accept-Language is only the fallback for a caller with no account preference
 * (signed out, or no stored value), and Traditional Chinese is the default.
 */
export function resolveUiLocale(accountLocale: string | null | undefined, acceptLanguage: string | null | undefined): UiLocale {
  if (accountLocale === 'en') return 'en';
  if (accountLocale === 'zh-TW' || accountLocale?.startsWith('zh')) return 'zh-TW';
  return acceptLanguageLocale(acceptLanguage) ?? 'zh-TW';
}
