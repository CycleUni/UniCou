#!/usr/bin/env node
/**
 * API contract fixtures for the Flutter app (app/test/contract/contract_test.dart).
 *
 * The app's models are tested against JSON fixtures of the main responses (courses, activities, exam submit, live
 * snapshot, me, home) kept in `app/test/fixtures/contract/`, listed in that folder's `manifest.json`. This script is
 * where those fixtures are documented, checked against the API source, and regenerated.
 *
 * Where the fixtures come from (read this before regenerating):
 *   The zod schemas in `src/schemas/*.ts` describe REQUEST bodies and queries only. Responses are built by plain
 *   TypeScript serialisers (`toMe`, `toActivityJson`, the courses row mapper, `CourseLive.buildSnapshot`,
 *   `SubmitSetResult`, the home summary), so there is no zod schema to generate a response from. A fixture is therefore
 *   a hand-kept snapshot of one serialiser's output, and this script keeps it honest in two ways:
 *
 *   node scripts/export-contract-fixtures.mjs            # check (default; also `--check`)
 *       - every manifest entry has its fixture file, valid JSON, and its `source` file with the `anchor` text;
 *       - every key the fixture carries (any depth) is spelled in `source` or in one of its `alsoIn` files, so an
 *         API-side rename that leaves the fixture behind is reported (the Dart test then fails the other way:
 *         a key the app stopped reading shows up as a default);
 *       - every fixture file is in the manifest.
 *   node scripts/export-contract-fixtures.mjs --format   # rewrite the fixtures in canonical form (2 spaces, final newline)
 *
 * Regenerating a fixture after a response changes:
 *   1. `npm run dev` with the seed (`node scripts/seed-local.mjs`), sign in as the seeded teacher / student and call the
 *      endpoint in the manifest (`curl -b … http://localhost:8787/api/v1/...`); for the live snapshot open the course
 *      socket and keep the `snapshot` envelope's `data`.
 *   2. Paste the response over the fixture and replace every value the Dart model could default (booleans, counts,
 *      enums, nullable fields) with a DISTINCTIVE non-default one: the test compares each parsed field to it.
 *   3. Update the Dart expectations in contract_test.dart for the fields that moved, run this script and
 *      `flutter test test/contract`.
 *
 * Read-only on `src/`; writes only the fixtures (and only with --format). Node >= 22. CI: .github/workflows/ci.yml, job `app`.
 */
import { readdirSync, readFileSync, writeFileSync } from 'node:fs';
import { join } from 'node:path';
import { fileURLToPath } from 'node:url';

const apiRoot = fileURLToPath(new URL('..', import.meta.url));
const dir = join(apiRoot, '..', 'app', 'test', 'fixtures', 'contract');
const mode = process.argv.includes('--format') ? 'format' : 'check';

const manifest = JSON.parse(readFileSync(join(dir, 'manifest.json'), 'utf8'));
const problems = [];

/** Every object key in a JSON value, at any depth. */
function keysOf(v, out = new Set()) {
  if (Array.isArray(v)) v.forEach((x) => keysOf(x, out));
  else if (v !== null && typeof v === 'object') {
    for (const [k, x] of Object.entries(v)) {
      out.add(k);
      keysOf(x, out);
    }
  }
  return out;
}

const listed = new Set();
for (const entry of manifest.fixtures) {
  listed.add(entry.file);
  const path = join(dir, entry.file);
  let json;
  try {
    json = JSON.parse(readFileSync(path, 'utf8'));
  } catch (e) {
    problems.push(`${entry.file}: unreadable (${e.message})`);
    continue;
  }
  if (mode === 'format') {
    writeFileSync(path, JSON.stringify(json, null, 2) + '\n');
    continue;
  }
  const sources = [entry.source, ...(entry.alsoIn ?? [])];
  const text = [];
  for (const s of sources) {
    try {
      text.push(readFileSync(join(apiRoot, '..', s), 'utf8'));
    } catch {
      problems.push(`${entry.file}: source ${s} does not exist`);
    }
  }
  const all = text.join('\n');
  if (!all.includes(entry.anchor)) problems.push(`${entry.file}: anchor "${entry.anchor}" is not in ${sources.join(', ')}`);
  const missing = [...keysOf(json)].filter((k) => !new RegExp(`\\b${k}\\b`).test(all));
  if (missing.length > 0) problems.push(`${entry.file}: keys not found in ${sources.join(', ')}: ${missing.join(', ')}`);
}

if (mode === 'check') {
  for (const f of readdirSync(dir)) {
    if (f !== 'manifest.json' && f.endsWith('.json') && !listed.has(f)) problems.push(`${f}: not in manifest.json`);
  }
}

if (problems.length > 0) {
  console.error(problems.join('\n'));
  process.exit(1);
}
console.log(mode === 'format' ? `formatted ${listed.size} fixtures` : `${listed.size} contract fixtures match the API source`);
