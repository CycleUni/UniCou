#!/usr/bin/env node
/**
 * Seeds load-test accounts (k6-*@loadtest.invalid) and writes loadtest/seed.json for the k6 scripts.
 * Accounts are inserted directly (pre-activated, known password) because activation e-mails cannot be
 * clicked by a load generator.
 *
 * Numbers only mean something against the real Worker, and there is one deployed environment (production),
 * so the intended run is once before launch, while production has no real users:
 *   node loadtest/seed.mjs --remote [--students 300] [--burst 20]   # refuses once real users exist
 *   (password logins need a Worker with local accounts: see loadtest/lib.js; production has none)
 *   k6 run loadtest/answer-300.js --env BASE_URL=https://<site> --env SEED=./seed.json
 *   node loadtest/seed.mjs --remote --cleanup                       # soft-deletes the k6 courses and accounts
 * Without --remote it targets the local D1 of `wrangler dev` (handy for trying the scripts).
 */
import { execFileSync } from 'node:child_process';
import { pbkdf2Sync, randomBytes, randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';

const arg = (name, dflt) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : dflt;
};
const remote = process.argv.includes('--remote');
const where = remote ? ['--remote'] : ['--local'];
const LOADTEST = "'%@loadtest.invalid'";
const d1 = (args, opts = {}) => execFileSync('npx', ['wrangler', 'd1', 'execute', 'UNICOU_DB', ...where, ...args], opts);

if (process.argv.includes('--cleanup')) {
  const now = Date.now();
  d1(
    [
      '--command',
      [
        `UPDATE courses SET deleted_at = ${now}, join_code_enabled = 0, updated_at = ${now} WHERE deleted_at IS NULL AND owner_id IN (SELECT id FROM users WHERE email LIKE ${LOADTEST});`,
        `UPDATE users SET deleted_at = ${now}, is_active = 0, updated_at = ${now} WHERE deleted_at IS NULL AND email LIKE ${LOADTEST};`,
      ].join(' '),
    ],
    { stdio: 'inherit' },
  );
  console.log(`soft-deleted load-test courses and accounts in ${remote ? 'remote' : 'local'} D1`);
  process.exit(0);
}

if (remote) {
  // Seeding is for before launch only: refuse once anyone but admins and earlier k6 accounts exists.
  const out = d1([
    '--json',
    '--command',
    `SELECT COUNT(*) AS n FROM users WHERE deleted_at IS NULL AND role <> 'admin' AND email NOT LIKE ${LOADTEST}`,
  ]);
  const n = JSON.parse(String(out))[0]?.results?.[0]?.n;
  if (n !== 0) throw new Error(`refusing to seed: production has ${n ?? 'an unknown number of'} real users`);
}

const nStudents = Number(arg('students', '300'));
const nBurst = Number(arg('burst', '20'));
const password = `k6-${randomBytes(6).toString('hex')}`;
const t = Date.now();

// Same format as src/services/accounts/passwords.ts.
const salt = randomBytes(16);
const hash = pbkdf2Sync(password, salt, 100_000, 32, 'sha256').toString('base64url');
const params = JSON.stringify({ alg: 'pbkdf2-sha256', iter: 100_000, salt: salt.toString('base64url') });
const q = (s) => `'${String(s).replace(/'/g, "''")}'`;

const sql = [];
const user = (role) => {
  const id = randomUUID();
  const email = `k6-${id.slice(0, 8)}@loadtest.invalid`;
  sql.push(
    `INSERT INTO users (id, email, password_hash, password_params, display_name, role, activated_at, email_verified_at, created_at, updated_at) VALUES (${q(id)}, ${q(email)}, ${q(hash)}, ${q(params)}, 'k6', ${q(role)}, ${t}, ${t}, ${t}, ${t});`,
  );
  return { id, email, password };
};
const course = (teacher, students) => {
  const id = randomUUID();
  sql.push(
    `INSERT INTO courses (id, owner_id, title, created_at, updated_at) VALUES (${q(id)}, ${q(teacher.id)}, 'k6 load test', ${t}, ${t});`,
  );
  sql.push(
    `INSERT INTO course_members (course_id, user_id, course_role, joined_via, created_at) VALUES (${q(id)}, ${q(teacher.id)}, 'owner', 'owner', ${t});`,
  );
  students.forEach((s, i) =>
    sql.push(
      `INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, created_at) VALUES (${q(id)}, ${q(s.id)}, 'student', ${i + 1}, 'import', ${t});`,
    ),
  );
  return id;
};

const teacher = user('teacher');
const students = Array.from({ length: nStudents }, () => user('student'));
const courseId = course(teacher, students);
const burst = Array.from({ length: nBurst }, () => {
  const bt = user('teacher');
  const bs = Array.from({ length: nStudents }, () => user('student'));
  return { course_id: course(bt, bs), teacher: bt, students: bs };
});

const file = new URL('./seed.sql', import.meta.url).pathname;
writeFileSync(file, sql.join('\n'));
d1(['--file', file], { stdio: 'inherit' });
const strip = (u) => ({ email: u.email, password: u.password });
writeFileSync(
  new URL('./seed.json', import.meta.url),
  JSON.stringify(
    {
      course_id: courseId,
      teacher: strip(teacher),
      students: students.map(strip),
      burst_courses: burst.map((b) => ({ course_id: b.course_id, teacher: strip(b.teacher), students: b.students.map(strip) })),
    },
    null,
    2,
  ),
);
console.log(
  `seeded ${1 + nBurst} courses, ${nStudents * (1 + nBurst)} students into ${remote ? 'remote' : 'local'} D1; wrote loadtest/seed.json`,
);
