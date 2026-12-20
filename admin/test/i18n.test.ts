import { describe, expect, it } from 'vitest';
import { EN } from '../src/lib/i18n-en';
import { t, tr } from '../src/lib/i18n';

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
