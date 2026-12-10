// Run by `npm run deploy` / `deploy:first` (not by CI or `wrangler deploy --dry-run`): a real deploy must not ship
// a placeholder or without the settings it cannot work without (deploy-config.mjs).
import { readFileSync } from 'node:fs';
import { deployProblems } from './deploy-config.mjs';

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
const problems = deployProblems(JSON.parse(stripJsonc(readFileSync(file, 'utf8'))));

if (problems.length) {
  console.error(`Not deploying: fill these in api/wrangler.jsonc first (docs/runbook-launch.md §1):\n  ${problems.join('\n  ')}`);
  process.exit(1);
}
console.log('deploy config: wrangler.jsonc has everything a deploy needs');
