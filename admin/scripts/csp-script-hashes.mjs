// Prints the CSP 'sha256-…' sources of every inline <script> in the built admin (dist/admin), space-separated.
// scripts/build-site.sh puts them in the admin script-src instead of 'unsafe-inline' (an injected inline script
// cannot run). Astro bundles page <script>s into files; only `is:inline` ones stay inline.
import { createHash } from 'node:crypto';
import { readdirSync, readFileSync, statSync } from 'node:fs';
import { join } from 'node:path';

const root = new URL('../dist/admin', import.meta.url).pathname;
const hashes = new Set();
const walk = (dir) => {
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) walk(p);
    else if (p.endsWith('.html')) {
      const html = readFileSync(p, 'utf8');
      for (const m of html.matchAll(/<script(?![^>]*\bsrc=)[^>]*>([\s\S]*?)<\/script>/g)) {
        hashes.add(`'sha256-${createHash('sha256').update(m[1], 'utf8').digest('base64')}'`);
      }
      if (/\son[a-z]+="/i.test(html)) throw new Error(`inline event handler in ${p}: a hash CSP would block it`);
      // style-src has no 'unsafe-inline': an inline <style> or style="" would be dropped by the browser. Use a class in global.css.
      if (/<style[\s>]/i.test(html) || /\sstyle="/i.test(html)) throw new Error(`inline style in ${p}: style-src would block it`);
    }
  }
};
walk(root);
process.stdout.write([...hashes].sort().join(' '));
