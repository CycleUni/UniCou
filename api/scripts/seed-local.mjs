#!/usr/bin/env node
/**
 * Seeds the LOCAL Postgres database (`npm run dev`, DATABASE_URL in .dev.vars) with one platform admin, one school admin, one teacher, one pending
 * teacher (a student whose teacher application waits for the demo school's admins, SDD §22.33) and one student (plus
 * one demo school the school admin and the teacher belong to), all activated and verified, so the App can be tried end
 * to end without e-mail; each has accepted the current terms. Local only — never --remote.
 *
 *   npm run migrate   (or npm run dev once)
 *   node --env-file=.dev.vars scripts/seed-local.mjs [--password <pw>]
 *
 * Accounts: admin@unicou.test (platform), school@unicou.test (school admin), teacher@unicou.test,
 * pending@unicou.test (awaiting teacher approval), student@unicou.test.
 * The default password below is a local development value, not a secret.
 */
import postgres from 'postgres';
import { ACCOUNTS, accountsSql } from './seed-accounts.mjs';

const i = process.argv.indexOf('--password');
const password = i > 0 ? process.argv[i + 1] : 'unicou-local-dev';
const url = process.env.DATABASE_URL ?? 'postgres://dev:dev@127.0.0.1:5432/unicou_dev';
if (!['localhost', '127.0.0.1', '[::1]'].includes(new URL(url).hostname)) throw new Error('seed-local only seeds a local database');
const db = postgres(url, { max: 1, onnotice: () => {} });
try {
  await db.unsafe(accountsSql({ password }));
} finally {
  await db.end();
}
console.log(`seeded ${ACCOUNTS.map((a) => a[0]).join(', ')} (local)`);
