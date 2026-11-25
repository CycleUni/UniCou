#!/usr/bin/env node
/**
 * Seeds a STAGING D1 database with load-test accounts and writes loadtest/seed.json for the k6 scripts.
 * Accounts are inserted directly (pre-activated, known password) because activation e-mails cannot be
 * clicked by a load generator. Never point this at production.
 *
 *   node loadtest/seed.mjs --env staging [--students 300] [--burst 20]
 *   node loadtest/seed.mjs --local [--students 300] [--burst 20]   # local D1 of `wrangler dev`
 */
import { execFileSync } from 'node:child_process';
import { pbkdf2Sync, randomBytes, randomUUID } from 'node:crypto';
import { writeFileSync } from 'node:fs';

const arg = (name, dflt) => {
  const i = process.argv.indexOf(`--${name}`);
  return i > 0 ? process.argv[i + 1] : dflt;
};
const local = process.argv.includes('--local');
const env = arg('env', 'staging');
if (env.startsWith('production')) throw new Error('refusing to seed production');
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
    `INSERT INTO users (id, email, password_hash, password_params, display_name, role, teacher_status, activated_at, email_verified_at, created_at, updated_at) VALUES (${q(id)}, ${q(email)}, ${q(hash)}, ${q(params)}, 'k6', ${q(role)}, ${q(role === 'teacher' ? 'approved' : 'none')}, ${t}, ${t}, ${t}, ${t});`,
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
execFileSync('npx', ['wrangler', 'd1', 'execute', 'DB', ...(local ? ['--local'] : ['--remote', '--env', env]), '--file', file], {
  stdio: 'inherit',
});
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
  `seeded ${1 + nBurst} courses, ${nStudents * (1 + nBurst)} students into ${local ? 'local D1' : env}; wrote loadtest/seed.json`,
);
