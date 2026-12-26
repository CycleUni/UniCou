// Run by `npm run deploy` / `deploy:first` (not by CI or `wrangler deploy --dry-run`): a real deploy must not ship
// a placeholder or without the settings it cannot work without (deploy-config.mjs).
import { readFileSync } from 'node:fs';
import { deployProblems, stripJsonc } from './deploy-config.mjs';

const file = new URL('../wrangler.jsonc', import.meta.url);
const problems = deployProblems(JSON.parse(stripJsonc(readFileSync(file, 'utf8'))));

if (problems.length) {
  console.error(`Not deploying: fill these in api/wrangler.jsonc first (docs/runbook-launch.md §1):\n  ${problems.join('\n  ')}`);
  process.exit(1);
}
console.log('deploy config: wrangler.jsonc has everything a deploy needs');
