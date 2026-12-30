/**
 * UI language, shared with the App (app/lib/core/l10n/locale.dart). Both are served from the same origin, so the
 * preference lives in the same localStorage entry the App's shared_preferences uses on web: key `flutter.uc_language`,
 * a JSON string of 'system' | 'zhTw' | 'en'. The account's `locale` (PATCH /me) is kept in step by shell.ts, as the App does.
 *
 * Strings are written in Chinese at the call site and looked up in the English catalog (gettext style). Static
 * markup is translated once at load: every text node / attribute whose trimmed value is a catalog key.
 */
import { EN, type Msg } from './i18n-en';

export type { Msg };

export type Lang = 'zh-TW' | 'en';
export type LanguagePref = 'system' | 'zhTw' | 'en';

export const PREF_KEY = 'flutter.uc_language';

export function loadPref(): LanguagePref {
  try {
    const raw = localStorage.getItem(PREF_KEY);
    const v: unknown = raw ? JSON.parse(raw) : null;
    return v === 'zhTw' || v === 'en' ? v : 'system';
  } catch {
    return 'system';
  }
}

export function savePref(p: LanguagePref): void {
  try {
    localStorage.setItem(PREF_KEY, JSON.stringify(p));
  } catch {
    // Not persisted (private mode, blocked storage): the choice still applies until the next load.
  }
}

/**
 * Browser languages → supported language (as the web App, resolveBrowserLocale): Chinese when the list or the browser's own
 * menus (what Intl formats in by default) name Chinese anywhere, since Chrome on a Chinese computer or phone often puts
 * English first or lists only English; otherwise English when listed, else zh-TW.
 */
export function deviceLang(): Lang {
  const listed = navigator.languages?.length ? navigator.languages : [navigator.language];
  const codes = [...listed, Intl.DateTimeFormat().resolvedOptions().locale].map((l) => (l ?? '').toLowerCase().split('-')[0]);
  return !codes.includes('zh') && codes.includes('en') ? 'en' : 'zh-TW';
}

export const langOf = (p: LanguagePref): Lang => (p === 'en' ? 'en' : p === 'zhTw' ? 'zh-TW' : deviceLang());
export const prefFromWire = (w: string): LanguagePref => (w === 'en' ? 'en' : 'zhTw');

export const pref: LanguagePref = loadPref();
export const lang: Lang = langOf(pref);

type Params = Record<string, string | number>;
const fill = (s: string, p?: Params) => (p ? s.replace(/\{(\w+)\}/g, (m, k: string) => (k in p ? String(p[k]) : m)) : s);

/**
 * Translates a catalog string (Chinese source text), filling `{name}` placeholders. A `#context` suffix tells apart
 * keys whose Chinese is the same but whose English is not (學校 "School" vs 學校#nav "Schools"); it is never shown.
 */
export function t(zh: Msg, params?: Params): string {
  return fill(lang === 'en' ? EN[zh] : zh.split('#')[0]!, params);
}

/** Like t() for text known only at run time (error messages); unknown text is returned as is. */
export function tr(zh: string, params?: Params): string {
  return zh in EN ? t(zh as Msg, params) : fill(zh, params);
}

const ATTRS = ['placeholder', 'aria-label', 'title', 'alt'] as const;

/**
 * Translates the page's static markup in place: `[data-i18n]` elements by their key, every other text node and
 * attribute whose trimmed value is a key. Runs once, before any page script renders server data.
 */
function translateDom(): void {
  const html = document.documentElement;
  html.lang = lang === 'en' ? 'en' : 'zh-Hant';
  if (lang === 'en') {
    for (const el of document.querySelectorAll<HTMLElement>('[data-i18n]')) {
      const key = el.dataset.i18n ?? '';
      if (key in EN) el.textContent = EN[key as Msg];
    }
    const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
    for (let n = walker.nextNode(); n; n = walker.nextNode()) {
      const text = n as Text;
      const key = text.data.trim();
      if (key && key in EN && !text.parentElement?.closest('[data-i18n]')) text.data = text.data.replace(key, EN[key as Msg]);
    }
    for (const el of document.body.querySelectorAll(ATTRS.map((a) => `[${a}]`).join(','))) {
      for (const a of ATTRS) {
        const v = el.getAttribute(a)?.trim();
        if (v && v in EN) el.setAttribute(a, EN[v as Msg]);
      }
    }
    // "<page> · UniCou 管理後台", with the page part taken from the (already translated) heading.
    const h1 = document.querySelector('main h1')?.textContent?.trim();
    document.title = [h1 || tr(document.title.split(' · ')[0] ?? ''), t('UniCou 管理後台')].join(' · ');
  }
  delete html.dataset.langPending;
}

translateDom();

/** Number / date locale for toLocaleString. */
export const numLocale = lang === 'en' ? 'en-US' : 'zh-TW';
