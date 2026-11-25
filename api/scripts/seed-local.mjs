#!/usr/bin/env node
/**
 * Seeds the LOCAL D1 database (`wrangler dev`) with one platform admin, one school admin, one teacher, one pending teacher and one student, all activated
 * and verified, so the App can be tried end to end without e-mail. Local only — never --remote.
 *
 *   npx wrangler d1 migrations apply DB --local
 *   node scripts/seed-local.mjs [--password <pw>]
 *
 * Accounts: admin@unicou.test (platform), school@unicou.test (school admin), teacher@unicou.test,
 * pending@unicou.test (awaiting teacher approval), student@unicou.test.
 * The default password below is a local development value, not a secret.
 */
import { execFileSync } from 'node:child_process';
import { pbkdf2Sync, randomBytes, randomUUID } from 'node:crypto';
import { mkdtempSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join } from 'node:path';

const i = process.argv.indexOf('--password');
const password = i > 0 ? process.argv[i + 1] : 'unicou-local-dev';
const t = Date.now();

// Same format as src/services/accounts/passwords.ts.
const salt = randomBytes(16);
const hash = pbkdf2Sync(password, salt, 100_000, 32, 'sha256').toString('base64url');
const params = JSON.stringify({ alg: 'pbkdf2-sha256', iter: 100_000, salt: salt.toString('base64url') });
const q = (s) => `'${String(s).replace(/'/g, "''")}'`;

const accounts = [
  ['admin@unicou.test', '管理員', 'admin', 'none', 'platform'],
  ['school@unicou.test', '校務人員', 'admin', 'none', 'school'],
  ['teacher@unicou.test', '王老師', 'teacher', 'approved', 'platform'],
  ['pending@unicou.test', '待審老師', 'student', 'pending', 'platform'],
  ['student@unicou.test', '林同學', 'student', 'none', 'platform'],
];
const sql = accounts.map(
  ([email, name, role, teacherStatus, scope]) =>
    `INSERT INTO users (id, email, password_hash, password_params, display_name, role, admin_scope, teacher_status, activated_at, email_verified_at, created_at, updated_at)
     VALUES (${q(randomUUID())}, ${q(email)}, ${q(hash)}, ${q(params)}, ${q(name)}, ${q(role)}, ${q(scope)}, ${q(teacherStatus)}, ${t}, ${t}, ${t}, ${t})
     ON CONFLICT (email) WHERE deleted_at IS NULL DO UPDATE SET password_hash = excluded.password_hash, password_params = excluded.password_params,
       role = excluded.role, admin_scope = excluded.admin_scope, teacher_status = excluded.teacher_status, is_banned = 0, is_active = 1, updated_at = excluded.updated_at;`,
);
const file = join(mkdtempSync(join(tmpdir(), 'unicou-seed-')), 'seed.sql');
writeFileSync(file, sql.join('\n'));
execFileSync('npx', ['wrangler', 'd1', 'execute', 'DB', '--local', `--file=${file}`], { stdio: 'inherit' });
console.log(`seeded ${accounts.map((a) => a[0]).join(', ')} (local)`);
