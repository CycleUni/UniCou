#!/usr/bin/env node
/**
 * Prepares an isolated local site for the browser tests: writes api/.dev.vars (every outside service off), creates and
 * migrates the database, seeds the test accounts and writes them to scripts/e2e/.accounts.json (git-ignored).
 *
 *   node scripts/e2e/prepare.mjs [--reset]     # --reset drops the test database and the local state first (stop serve.sh before)
 *
 * E2E_DATABASE_URL (default postgres://dev:dev@127.0.0.1:5432/unicou_dev_qa), E2E_PORT (default 8791).
 * It never overwrites an api/.dev.vars it did not write, and only ever talks to a local database whose name has "qa" or "e2e".
 */
import { execFileSync } from 'node:child_process';
import { pbkdf2Sync, randomBytes, randomUUID } from 'node:crypto';
import { existsSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { createRequire } from 'node:module';
import { ACCOUNTS_FILE, API, DATABASE_URL, PORT, STATE_DIR } from './lib/env.mjs';

// An ES module since postgres 4: `require` answers with its namespace.
const { default: postgres } = createRequire(`${API}/package.json`)('postgres');
const url = new URL(DATABASE_URL);
const dbName = url.pathname.slice(1);
if (!['localhost', '127.0.0.1', '[::1]'].includes(url.hostname) || !/^[a-z0-9_]*(qa|e2e)[a-z0-9_]*$/.test(dbName)) {
  throw new Error(`refusing ${url.hostname}/${dbName}: a local database whose name contains "qa" or "e2e" is needed`);
}

// 1. .dev.vars: the example, with this port and database and nothing that reaches an outside service.
const MARK = '# written by scripts/e2e/prepare.mjs';
const varsFile = `${API}/.dev.vars`;
if (existsSync(varsFile) && !readFileSync(varsFile, 'utf8').startsWith(MARK)) {
  throw new Error('api/.dev.vars exists and was not written by this script; move it away first (or use another worktree)');
}
const ours = {
  SITE_ORIGIN: `http://localhost:${PORT}`,
  ABOUT_BASE: `http://localhost:${PORT}/about`,
  APP_ORIGINS: '',
  AUTH_BACKEND: 'local',
  ACCOUNT_CENTER_URL: '',
  GOOGLE_CLIENT_ID: '',
  GOOGLE_IOS_CLIENT_ID: '',
  APPLE_CLIENT_IDS: '',
  APPLE_SERVICES_ID: '',
  GA_MEASUREMENT_ID: '',
  CLARITY_PROJECT_ID: '',
  CF_WEB_ANALYTICS: '',
  FCM_PROJECT_ID: '',
  FCM_WEB_API_KEY: '',
  FCM_WEB_APP_ID: '',
  FCM_WEB_SENDER_ID: '',
  FCM_WEB_VAPID_KEY: '',
  FCM_SERVICE_ACCOUNT: '',
  SENTRY_DSN: '',
  PRIVACY_URL: '',
  TERMS_URL: '',
  SECRET_KEY: (existsSync(varsFile) && readFileSync(varsFile, 'utf8').match(/^SECRET_KEY=(.+)$/m)?.[1]) || randomBytes(32).toString('hex'),
  DATABASE_URL,
};
const example = readFileSync(`${API}/.dev.vars.example`, 'utf8')
  .split('\n')
  .filter((l) => !Object.hasOwn(ours, l.split('=')[0]));
writeFileSync(varsFile, [MARK, ...example, ...Object.entries(ours).map(([k, v]) => `${k}=${v}`), ''].join('\n'));

// 2. Database.
const server = new URL(url);
server.pathname = '/postgres';
const admin = postgres(server.href, { max: 1, onnotice: () => {} });
if (process.argv.includes('--reset')) await admin.unsafe(`DROP DATABASE IF EXISTS ${dbName} WITH (FORCE)`);
// KV, R2 and Durable Objects belong to the database that was dropped.
if (process.argv.includes('--reset')) rmSync(STATE_DIR, { recursive: true, force: true });
const [exists] = await admin`SELECT 1 FROM pg_database WHERE datname = ${dbName}`;
if (!exists) await admin.unsafe(`CREATE DATABASE ${dbName}`);
await admin.end();
const env = { ...process.env, DATABASE_URL };
execFileSync('node', ['scripts/migrate.mjs'], { cwd: API, env, stdio: 'inherit' });

// 3. Accounts: seed-local's (admin, teacher, student) plus a TA and more students, one generated password.
const password = existsSync(ACCOUNTS_FILE) ? JSON.parse(readFileSync(ACCOUNTS_FILE, 'utf8')).password : randomBytes(12).toString('base64url');
execFileSync('node', ['scripts/seed-local.mjs', '--password', password], { cwd: API, env, stdio: 'inherit' });
const extra = [
  ['ta@unicou.test', '陳助教', 'ta'],
  ['student2@unicou.test', '張同學', 'student'],
  ['student3@unicou.test', 'Alexandria Montgomery-Featherstone', 'student'],
];
const salt = randomBytes(16);
const hash = pbkdf2Sync(password, salt, 100_000, 32, 'sha256').toString('base64url');
const params = JSON.stringify({ alg: 'pbkdf2-sha256', iter: 100_000, salt: salt.toString('base64url') });
const sql = postgres(DATABASE_URL, { max: 1, onnotice: () => {} });
const t = Date.now();
for (const [email, name, role] of extra) {
  await sql`INSERT INTO users (id, email, password_hash, password_params, display_name, role, activated_at, email_verified_at, created_at, updated_at)
    VALUES (${randomUUID()}, ${email}, ${hash}, ${params}, ${name}, ${role}, ${t}, ${t}, ${t}, ${t})
    ON CONFLICT (email) WHERE deleted_at IS NULL DO UPDATE SET password_hash = excluded.password_hash, password_params = excluded.password_params, role = excluded.role`;
}
await sql`INSERT INTO user_consents (user_id, version, accepted_at)
  SELECT u.id, c.version, ${t} FROM users u, (SELECT version FROM user_consents LIMIT 1) c WHERE u.email = ANY(${extra.map((e) => e[0])}) ON CONFLICT DO NOTHING`;
await sql.end();
const accounts = {
  admin: 'admin@unicou.test',
  teacher: 'teacher@unicou.test',
  ta: 'ta@unicou.test',
  student: 'student@unicou.test',
  student2: 'student2@unicou.test',
  student3: 'student3@unicou.test',
};
writeFileSync(ACCOUNTS_FILE, `${JSON.stringify({ password, accounts }, null, 2)}\n`, { mode: 0o600 });
console.log(`ready: ${dbName}, accounts in ${ACCOUNTS_FILE}`);
