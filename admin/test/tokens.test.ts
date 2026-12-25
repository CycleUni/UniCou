// The console carries its own copy of the App's colours (src/styles/global.css): these hold it to the App's.
import { readFileSync } from 'node:fs';
import { describe, expect, it } from 'vitest';

// Read from disk (vitest runs in admin/): it empties a style sheet that is imported, also with ?raw.
const read = (path: string) => readFileSync(path, 'utf8');
const appColors = read('../app/lib/core/theme/app_colors.dart');
const appTokens = read('../app/lib/core/theme/tokens.dart');
const layout = read('src/layouts/Layout.astro');
const css = read('src/styles/global.css');

type Colours = Record<string, string>;
const THEMES = ['light', 'dark'] as const;

/** The custom properties of each `:root` block that are plain colours, as #rrggbb: the light ones, then the dark ones. */
const consoleColours: Colours[] = [...css.matchAll(/:root\s*\{([^}]*)\}/g)].map((rule) =>
  Object.fromEntries(
    [...(rule[1] ?? '').matchAll(/--([\w-]+):\s*#([0-9a-f]{6}|[0-9a-f]{3})\s*;/gi)].map(([, name = '', hex = '']) => [
      name,
      `#${hex.length === 3 ? hex.replace(/./g, '$&$&') : hex}`.toLowerCase(),
    ]),
  ),
);

/** The `Color(0xFF…)` arguments of `static const <theme> = <type>(…);`. */
function dartColours(source: string, type: string, theme: string): Colours {
  const body = new RegExp(`static const ${theme} = ${type}\\(([\\s\\S]*?)\\n  \\);`).exec(source)?.[1] ?? '';
  return Object.fromEntries([...body.matchAll(/(\w+): Color\(0xFF([0-9A-F]{6})\)/gi)].map(([, name = '', hex = '']) => [name, `#${hex.toLowerCase()}`]));
}

/** `--on-success-soft` is `onSuccessContainer` in the App; the palette's own names only change case. */
function appName(name: string): string {
  const semantic = /^(on-)?(success|danger)-soft$/.test(name);
  return (semantic ? name.replace(/-soft$/, '-container') : name).replace(/-(\w)/g, (_, c: string) => c.toUpperCase());
}

describe("the console's colours are the App's", () => {
  it('has a light and a dark set with the same names', () => {
    expect(consoleColours).toHaveLength(2);
    expect(Object.keys(consoleColours[0] ?? {}).length).toBeGreaterThanOrEqual(21);
    expect(Object.keys(consoleColours[1] ?? {})).toEqual(Object.keys(consoleColours[0] ?? {}));
  });

  it.each(THEMES)('%s', (theme) => {
    const app = { ...dartColours(appTokens, 'AppPalette', theme), ...dartColours(appColors, 'AppColors', theme) };
    const own = consoleColours[THEMES.indexOf(theme)] ?? {};
    expect(own).toEqual(Object.fromEntries(Object.keys(own).map((name) => [name, app[appName(name)] ?? `no ${appName(name)} in the App`])));
  });

  it.each(THEMES)("%s: the browser's bar has the paper colour", (theme) => {
    const meta = new RegExp(`name="theme-color" content="(#\\w{6})" media="\\(prefers-color-scheme: ${theme}\\)"`).exec(layout);
    expect(meta?.[1]?.toLowerCase()).toBe(consoleColours[THEMES.indexOf(theme)]?.['paper']);
  });
});
