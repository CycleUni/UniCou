// Run by `npm run deploy` / `deploy:first` (not by CI or `wrangler deploy --dry-run`): a real deploy must not ship
// a placeholder. Fails when any `vars` value in wrangler.jsonc (top level or per-env) starts with "TODO_".
import { readFileSync } from 'node:fs';

/** wrangler.jsonc -> JSON: drop // and /* *\/ comments and trailing commas, leaving string contents alone. */
function stripJsonc(src) {
  let out = '';
  for (let i = 0; i < src.length; i++) {
    const c = src[i];
    if (c === '"') {
      let j = i + 1;
      while (j < src.length && src[j] !== '"') j += src[j] === '\\' ? 2 : 1;
      out += src.slice(i, j + 1);
      i = j;
    } else if (c === '/' && src[i + 1] === '/') {
      while (i < src.length && src[i] !== '\n') i++;
      out += '\n';
    } else if (c === '/' && src[i + 1] === '*') {
      i = src.indexOf('*/', i + 2) + 1 || src.length;
    } else out += c;
  }
  return out.replace(/,(\s*[}\]])/g, '$1');
}

const file = new URL('../wrangler.jsonc', import.meta.url);
const cfg = JSON.parse(stripJsonc(readFileSync(file, 'utf8')));
const scopes = [['vars', cfg.vars], ...Object.entries(cfg.env ?? {}).map(([name, e]) => [`env.${name}.vars`, e?.vars])];
const bad = [];
for (const [scope, vars] of scopes)
  for (const [k, v] of Object.entries(vars ?? {})) if (typeof v === 'string' && v.startsWith('TODO_')) bad.push(`${scope}.${k} = ${v}`);

if (bad.length) {
  console.error(
    `wrangler.jsonc still has placeholders; fill them in before a real deploy (docs/runbook-launch.md):\n  ${bad.join('\n  ')}`,
  );
  process.exit(1);
}
console.log('deploy config: no TODO_ placeholders in wrangler.jsonc vars');
