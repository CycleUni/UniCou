import { describe, expect, it } from 'vitest';
import css from '../../site/shared/base.css?raw';
import logo from '../../site/shared/logo.svg?raw';
import { errorPage } from '../src/pages';

/** The colours of a style sheet: the light ones, then the dark ones. */
function colours(text: string): Record<string, string>[] {
  return [...text.matchAll(/:root\s*\{([^}]*)\}/g)].map((rule) => {
    const found: Record<string, string> = {};
    for (const [, name = '', value = ''] of (rule[1] ?? '').matchAll(/(--[\w-]+):\s*(#\w{6})/g)) found[name] = value;
    return found;
  });
}
const shapes = (text: string) => [...text.matchAll(/ d="([^"]+)"/g)].map(([, d]) => d);

describe('the look the pages share with the public pages (site/shared)', () => {
  it('has the same colours', async () => {
    const page = colours(await (await errorPage('en', 'terms_required', 400)).text());
    const shared = colours(css);
    expect(shared).toHaveLength(2);
    expect(Object.keys(shared[0] ?? {})).toHaveLength(4);
    expect(page).toMatchObject(shared);
  });

  it('has the same logo', async () => {
    const page = await (await errorPage('en', 'terms_required', 400)).text();
    expect(shapes(logo)).toHaveLength(3);
    expect(shapes(page)).toEqual(shapes(logo));
    expect(page).toContain('aria-label="UniCou"');
  });
});
