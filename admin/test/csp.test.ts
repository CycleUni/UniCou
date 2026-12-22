import { describe, expect, it } from 'vitest';
// @ts-expect-error plain .mjs build script, no types
import { scanHtml, scanSource, scriptHash } from '../scripts/csp-script-hashes.mjs';

const sources = import.meta.glob(['../src/**/*.ts', '../src/**/*.astro'], { query: '?raw', import: 'default', eager: true }) as Record<string, string>;
const headers = import.meta.glob('../edge/*', { query: '?raw', import: 'default', eager: true }) as Record<string, string>;

describe('csp-script-hashes: built HTML', () => {
  it('hashes every inline script and skips external ones', () => {
    const html = '<script>a()</script><script src="/x.js"></script><script type="module">b()</script>';
    expect(scanHtml(html, 'p.html')).toEqual([scriptHash('a()'), scriptHash('b()')]);
    expect(scriptHash('a()')).toMatch(/^'sha256-[A-Za-z0-9+/]+=*'$/);
  });

  it('fails on what the CSP would drop: inline handlers, <style>, style=""', () => {
    expect(() => scanHtml('<button onclick="x()">', 'p.html')).toThrow(/inline event handler/);
    expect(() => scanHtml('<style>p{}</style>', 'p.html')).toThrow(/inline style/);
    expect(() => scanHtml('<p style="margin:0">', 'p.html')).toThrow(/inline style/);
  });
});

describe('csp-script-hashes: sources', () => {
  it('fails on a style attribute set from script', () => {
    expect(() => scanSource("h('p', { style: 'margin:0' })", 'x.ts')).toThrow(/style attribute/);
    expect(() => scanSource('h("p", { style: `margin:0` })', 'x.ts')).toThrow(/style attribute/);
  });

  it('allows what is not a style attribute', () => {
    expect(() => scanSource("cell.style.setProperty('--heat', '1'); const fontStyle: string = 'x';", 'x.ts')).not.toThrow();
  });

  it('src itself is clean', () => {
    for (const [file, text] of Object.entries(sources)) expect(() => scanSource(text, file)).not.toThrow();
  });
});

describe('edge/_headers', () => {
  const text = (Object.values(headers)[0] ?? '')
    .split('\n')
    .filter((l) => !l.startsWith('#'))
    .join('\n');
  it('keeps style-src free of unsafe-inline and caches the hashed assets for a year', () => {
    expect(text).toMatch(/style-src 'self'/);
    expect(text).not.toMatch(/style-src[^;]*unsafe-inline/);
    expect(text).toMatch(/\/admin\/_astro\/\*\s+(! Cache-Control\s+)?Cache-Control: public, max-age=31536000, immutable/);
  });
});
