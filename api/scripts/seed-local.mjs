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
import { pbkdf2Sync, randomBytes, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import postgres from 'postgres';

const i = process.argv.indexOf('--password');
const password = i > 0 ? process.argv[i + 1] : 'unicou-local-dev';
const t = Date.now();

// Same format as src/services/accounts/passwords.ts.
const salt = randomBytes(16);
const hash = pbkdf2Sync(password, salt, 100_000, 32, 'sha256').toString('base64url');
const params = JSON.stringify({ alg: 'pbkdf2-sha256', iter: 100_000, salt: salt.toString('base64url') });
// The terms every seeded account has accepted (else every call but GET /me answers 403 auth.errTermsRequired).
const policy = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../src/lib/policy.ts'), 'utf8');
const termsVersion = policy.match(/TERMS_VERSION:\s*'([^']+)'/)?.[1];
if (!termsVersion) throw new Error('POLICY.TERMS_VERSION not found in src/lib/policy.ts');
const q = (s) => `'${String(s).replace(/'/g, "''")}'`;

// Demo school (migration 0001); the name is the natural key, so re-running keeps one row.
const SCHOOL = '示範大學';
const accounts = [
  ['admin@unicou.test', '管理員', 'admin', 'platform', false],
  ['school@unicou.test', '校務人員', 'admin', 'school', true],
  ['teacher@unicou.test', '王老師', 'teacher', 'platform', true],
  ['pending@unicou.test', '待審老師', 'student', 'platform', false],
  ['student@unicou.test', '林同學', 'student', 'platform', false],
];
const schoolSql = `INSERT INTO schools (id, name, created_at, updated_at) VALUES (${q(randomUUID())}, ${q(SCHOOL)}, ${t}, ${t}) ON CONFLICT DO NOTHING;`;
const schoolId = `(SELECT id FROM schools WHERE lower(name) = lower(${q(SCHOOL)}))`;
const sql = [
  schoolSql,
  ...accounts.map(
    ([email, name, role, scope, inSchool]) =>
      `INSERT INTO users (id, email, password_hash, password_params, display_name, role, admin_scope, school_id, activated_at, email_verified_at, created_at, updated_at)
     VALUES (${q(randomUUID())}, ${q(email)}, ${q(hash)}, ${q(params)}, ${q(name)}, ${q(role)}, ${q(scope)}, ${inSchool ? schoolId : 'NULL'}, ${t}, ${t}, ${t}, ${t})
     ON CONFLICT (email) WHERE deleted_at IS NULL DO UPDATE SET password_hash = excluded.password_hash, password_params = excluded.password_params,
       role = excluded.role, admin_scope = excluded.admin_scope, school_id = excluded.school_id, is_banned = 0, is_active = 1, updated_at = excluded.updated_at;`,
  ),
  `INSERT INTO user_consents (user_id, version, accepted_at)
   SELECT id, ${q(termsVersion)}, ${t} FROM users
    WHERE email IN (${accounts.map((a) => q(a[0])).join(', ')}) AND deleted_at IS NULL
   ON CONFLICT DO NOTHING;`,
  // pending@'s teacher application (migrations 0001_init.sql): one pending row, kept when re-run (the role is reset to student).
  `INSERT INTO teacher_applications (id, user_id, school_id, status, created_at, updated_at)
   SELECT ${q(randomUUID())}, u.id, ${schoolId}, 'pending', ${t}, ${t}
     FROM users u WHERE u.email = 'pending@unicou.test' AND u.deleted_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM teacher_applications a WHERE a.user_id = u.id AND a.status = 'pending');`,
];
const url = process.env.DATABASE_URL ?? 'postgres://dev:dev@127.0.0.1:5432/unicou_dev';
if (!['localhost', '127.0.0.1', '[::1]'].includes(new URL(url).hostname)) throw new Error('seed-local only seeds a local database');
const db = postgres(url, { max: 1, onnotice: () => {} });
try {
  await db.unsafe(sql.join('\n'));
} finally {
  await db.end();
}
console.log(`seeded ${accounts.map((a) => a[0]).join(', ')} (local)`);
