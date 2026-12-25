// Prints the CSP 'sha256-…' sources of every inline <script> in the built admin (dist/admin), space-separated.
// scripts/build-site.sh puts them in the admin script-src instead of 'unsafe-inline' (an injected inline script
// cannot run). Astro bundles page <script>s into files; only `is:inline` ones stay inline.
// It also fails the build on what that CSP would drop silently: inline event handlers, inline <style> / style="" in the
// built HTML, and `style:` attributes set from script in src (the h() helper uses setAttribute, which style-src blocks).
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

/** The CSP source of one inline script body. */
export const scriptHash = (body) => `'sha256-${createHash('sha256').update(body, 'utf8').digest('base64')}'`;

/** Hashes of the inline scripts of [html]; throws when it holds something the CSP would block. */
export function scanHtml(html, path) {
  const hashes = [];
  for (const m of html.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/g)) hashes.push(scriptHash(m[1]));
  if (/\son[a-z]+="/i.test(html)) throw new Error(`inline event handler in ${path}: a hash CSP would block it`);
  // style-src has no 'unsafe-inline': an inline <style> or style="" would be dropped by the browser. Use a class in global.css.
  if (/<style[\s>]/i.test(html) || /\sstyle="/i.test(html)) throw new Error(`inline style in ${path}: style-src would block it`);
  return hashes;
}

/** Throws when [text] (a source file) sets a style attribute from script, e.g. h('p', { style: '…' }). */
export function scanSource(text, path) {
  if (/(?<![\w.$-])style\s*:\s*['"`]/.test(text)) {
    throw new Error(`style attribute set from script in ${path}: style-src would drop it; use a class in src/styles/global.css`);
  }
}

function walk(dir, visit) {
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p, visit);
    else visit(p);
  }
}

if (process.argv[1] === fileURLToPath(import.meta.url)) {
  const root = fileURLToPath(new URL('../dist/admin', import.meta.url));
  const hashes = new Set();
  walk(root, (p) => {
    if (p.endsWith('.html')) for (const h of scanHtml(readFileSync(p, 'utf8'), p)) hashes.add(h);
  });
  walk(fileURLToPath(new URL('../src', import.meta.url)), (p) => {
    if (/\.(ts|astro)$/.test(p)) scanSource(readFileSync(p, 'utf8'), p);
  });
  process.stdout.write([...hashes].sort().join(' '));
}
