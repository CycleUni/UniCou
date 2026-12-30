import { afterEach, describe, expect, it, vi } from 'vitest';
import { EN } from '../src/lib/i18n-en';
import { deviceLang, t, tr } from '../src/lib/i18n';
import layout from '../src/layouts/Layout.astro?raw';

const sources = import.meta.glob(['../src/**/*.ts', '../src/**/*.astro'], { query: '?raw', import: 'default', eager: true }) as Record<string, string>;

const params = (s: string) => [...s.matchAll(/\{(\w+)\}/g)].map((m) => m[1]).sort();

describe('English catalog', () => {
  const entries = Object.entries(EN) as [string, string][];

  it('has a non-empty English text for every key', () => {
    expect(entries.filter(([, v]) => v.trim() === '').map(([k]) => k)).toEqual([]);
  });

  it('keeps the {placeholders} of every key in its English text', () => {
    const bad = entries.filter(([k, v]) => params(k).join() !== params(v).join()).map(([k]) => k);
    expect(bad).toEqual([]);
  });

  it('every t(...) / tr(...) call with a literal in src is a catalog key', () => {
    const missing: string[] = [];
    for (const [file, text] of Object.entries(sources)) {
      if (file.endsWith('i18n-en.ts') || file.endsWith('lib/i18n.ts')) continue;
      for (const m of text.matchAll(/(?<![\w.$])t\(\s*'((?:[^'\\]|\\.)*)'/g)) {
        const key = (m[1] ?? '').replace(/\\'/g, "'");
        if (!(key in EN)) missing.push(`${file}: ${key}`);
      }
    }
    expect(missing).toEqual([]);
  });

  it('t() fills placeholders, drops a #context suffix, and tr() passes unknown text through', () => {
    expect(t('{n} 筆待審', { n: 3 })).toContain('3');
    expect(t('學校#nav')).toBe('學校');
    expect(tr('not in the catalog {x}', { x: 1 })).toBe('not in the catalog 1');
  });
});

describe('browser language', () => {
  afterEach(() => {
    vi.restoreAllMocks();
    localStorage.setItem('flutter.uc_language', JSON.stringify('zhTw'));
    document.documentElement.lang = '';
    delete document.documentElement.dataset.langPending;
  });

  /** The inline script of Layout.astro that sets <html lang> before the first paint. */
  const firstPaint = /<script is:inline>([\s\S]*?)<\/script>/.exec(layout)?.[1] ?? '';

  it.each([
    [['zh-TW'], 'zh-TW', 'zh-TW'],
    [['en-US', 'en'], 'en-US', 'en'],
    // A Chinese computer or phone whose list starts with English, or has nothing else.
    [['en-US', 'en', 'zh-TW', 'zh'], 'en-US', 'zh-TW'],
    [['en-US', 'en'], 'zh-TW', 'zh-TW'],
    [['ja', 'en-GB'], 'ja', 'en'],
    [['fr'], 'fr', 'zh-TW'],
  ])('%j with a %s browser gives %s, in the first paint too', (languages, ui, expected) => {
    vi.spyOn(navigator, 'languages', 'get').mockReturnValue(languages);
    vi.spyOn(Intl.DateTimeFormat.prototype, 'resolvedOptions').mockReturnValue({ locale: ui } as Intl.ResolvedDateTimeFormatOptions);
    expect(deviceLang()).toBe(expected);
    localStorage.removeItem('flutter.uc_language');
    expect(firstPaint).toContain('flutter.uc_language');
    new Function(firstPaint)();
    expect(document.documentElement.lang).toBe(expected === 'en' ? 'en' : 'zh-Hant');
  });
});
