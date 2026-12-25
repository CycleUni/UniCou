/**
 * Error-code export (SDD §16.9). Writes error-codes.json from src/lib/errors.ts ERROR_CODES; the
 * frontend CI compares it with its ARB files (`err_<domain>_err<Name>`).
 *   node scripts/export-error-codes.ts           # regenerate error-codes.json
 *   node scripts/export-error-codes.ts --check   # fail if the file is stale, or if src/ uses an unregistered code
 * Runs under Node's built-in TypeScript type stripping (Node ≥ 22.18).
 */
import { readdirSync, readFileSync, statSync, writeFileSync } from 'node:fs';
import { join, relative } from 'node:path';
import { fileURLToPath } from 'node:url';
import { ERROR_CODES } from '../src/lib/errors.ts';

const root = fileURLToPath(new URL('..', import.meta.url).href);
const outFile = join(root, 'error-codes.json');

export function render(): string {
  const codes = Object.entries(ERROR_CODES)
    .map(([code, status]) => ({ code, status }))
    .sort((a, b) => a.code.localeCompare(b.code));
  return JSON.stringify({ version: 1, codes }, null, 2) + '\n';
}

function* walk(dir: string): Generator<string> {
  for (const name of readdirSync(dir)) {
    const p = join(dir, name);
    if (statSync(p).isDirectory()) yield* walk(p);
    else if (p.endsWith('.ts')) yield p;
  }
}

/** Codes UniAuth answers that UniCou renames before they reach a client (services/accounts/uniauth.ts). */
const UNIAUTH_CODES = [
  'auth.errIdTokenInvalid',
  'auth.errInvalidCode',
  'auth.errAccountRestricted',
  'auth.errEmailUnverified',
  'auth.errStaffPasswordSignIn',
  'auth.errStaffPasskeyRequired',
];

/** Every quoted `<domain>.err<Name>` literal in src/ must be registered. */
function unregisteredCodes(): string[] {
  const known = new Set([...Object.keys(ERROR_CODES), ...UNIAUTH_CODES]);
  const found: string[] = [];
  for (const file of walk(join(root, 'src'))) {
    const text = readFileSync(file, 'utf8');
    for (const m of text.matchAll(/['"`]([a-z][a-zA-Z]*\.err[A-Z][A-Za-z0-9]*)['"`]/g)) {
      const code = m[1] ?? '';
      if (!known.has(code)) found.push(`${relative(root, file)}: ${code}`);
    }
  }
  return found;
}

const expected = render();
if (process.argv.includes('--check')) {
  const problems: string[] = [];
  let current = '';
  try {
    current = readFileSync(outFile, 'utf8');
  } catch {
    problems.push('error-codes.json is missing — run `npm run error-codes`');
  }
  if (current !== '' && current !== expected) problems.push('error-codes.json is stale — run `npm run error-codes`');
  for (const u of unregisteredCodes()) problems.push(`unregistered error code ${u} (add it to ERROR_CODES)`);
  if (problems.length > 0) {
    console.error(problems.join('\n'));
    process.exit(1);
  }
  console.log(`error-codes.json OK (${Object.keys(ERROR_CODES).length} codes)`);
} else {
  writeFileSync(outFile, expected);
  console.log(`wrote error-codes.json (${Object.keys(ERROR_CODES).length} codes)`);
}
