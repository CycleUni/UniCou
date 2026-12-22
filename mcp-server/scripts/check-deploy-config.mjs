// Run by `npm run deploy` (not by CI or `wrangler deploy --dry-run`): a real deploy must not ship the placeholder KV id.
import { readFileSync } from 'node:fs';

const config = readFileSync(new URL('../wrangler.jsonc', import.meta.url), 'utf8');
const id = /"binding":\s*"OAUTH_KV",\s*"id":\s*"([^"]*)"/.exec(config)?.[1] ?? '';

if (!/^[0-9a-f]{32}$/.test(id)) {
  console.error(
    'Not deploying: put the id of the OAUTH_KV namespace in mcp-server/wrangler.jsonc first (npx wrangler kv namespace create OAUTH_KV).',
  );
  process.exit(1);
}
console.log('deploy config: OAUTH_KV has an id');
