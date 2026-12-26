// The test accounts of the local database (seed-local.mjs) and of staging (staging.mjs): one platform admin, one school admin, one
// teacher, one pending teacher and one student, all activated and verified, each having accepted the current terms.
import { pbkdf2Sync, randomBytes, randomUUID } from 'node:crypto';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

// Demo school (migration 0001); the name is the natural key, so re-running keeps one row.
const SCHOOL = '示範大學';
/** [e-mail, name, role, admin scope, belongs to the demo school] */
export const ACCOUNTS = [
  ['admin@unicou.test', '管理員', 'admin', 'platform', false],
  ['school@unicou.test', '校務人員', 'admin', 'school', true],
  ['teacher@unicou.test', '王老師', 'teacher', 'platform', true],
  ['pending@unicou.test', '待審老師', 'student', 'platform', false],
  ['student@unicou.test', '林同學', 'student', 'platform', false],
];

/**
 * The accounts' ids in staging, in the order of ACCOUNTS. A UniCou user has the id of the CycleUni account, so UniAuth's seed
 * (UniAuth api/scripts/staging-seed.mjs) gives the same people the same ids: change them in both.
 */
export const STAGING_IDS = ACCOUNTS.map((_, i) => `019b0000-0000-7000-8000-00000000000${i + 1}`);

const q = (s) => `'${String(s).replace(/'/g, "''")}'`;

/** @param {{ password?: string | null, ids?: string[] }} opts password null: the account signs in through UniAuth and has none here. */
export function accountsSql({ password = null, ids = ACCOUNTS.map(() => randomUUID()) } = {}) {
  const t = Date.now();
  // Same format as src/services/accounts/passwords.ts.
  const salt = randomBytes(16);
  const hash = password === null ? 'NULL' : q(pbkdf2Sync(password, salt, 100_000, 32, 'sha256').toString('base64url'));
  const params = password === null ? 'NULL' : q(JSON.stringify({ alg: 'pbkdf2-sha256', iter: 100_000, salt: salt.toString('base64url') }));
  // The terms every seeded account has accepted (else every call but GET /me answers 403 auth.errTermsRequired).
  const policy = readFileSync(join(dirname(fileURLToPath(import.meta.url)), '../src/lib/policy.ts'), 'utf8');
  const termsVersion = policy.match(/TERMS_VERSION:\s*'([^']+)'/)?.[1];
  if (!termsVersion) throw new Error('POLICY.TERMS_VERSION not found in src/lib/policy.ts');
  const schoolSql = `INSERT INTO schools (id, name, created_at, updated_at) VALUES (${q(randomUUID())}, ${q(SCHOOL)}, ${t}, ${t}) ON CONFLICT DO NOTHING;`;
  const schoolId = `(SELECT id FROM schools WHERE lower(name) = lower(${q(SCHOOL)}))`;
  return [
    schoolSql,
    ...ACCOUNTS.map(
      ([email, name, role, scope, inSchool], i) =>
        `INSERT INTO users (id, email, password_hash, password_params, display_name, role, admin_scope, school_id, activated_at, email_verified_at, created_at, updated_at)
     VALUES (${q(ids[i])}, ${q(email)}, ${hash}, ${params}, ${q(name)}, ${q(role)}, ${q(scope)}, ${inSchool ? schoolId : 'NULL'}, ${t}, ${t}, ${t}, ${t})
     ON CONFLICT (email) WHERE deleted_at IS NULL DO UPDATE SET password_hash = excluded.password_hash, password_params = excluded.password_params,
       role = excluded.role, admin_scope = excluded.admin_scope, school_id = excluded.school_id, is_banned = 0, is_active = 1, updated_at = excluded.updated_at;`,
    ),
    `INSERT INTO user_consents (user_id, version, accepted_at)
   SELECT id, ${q(termsVersion)}, ${t} FROM users
    WHERE email IN (${ACCOUNTS.map((a) => q(a[0])).join(', ')}) AND deleted_at IS NULL
   ON CONFLICT DO NOTHING;`,
    // pending@'s teacher application (migrations 0001_init.sql): one pending row, kept when re-run (the role is reset to student).
    `INSERT INTO teacher_applications (id, user_id, school_id, status, created_at, updated_at)
   SELECT ${q(randomUUID())}, u.id, ${schoolId}, 'pending', ${t}, ${t}
     FROM users u WHERE u.email = 'pending@unicou.test' AND u.deleted_at IS NULL
      AND NOT EXISTS (SELECT 1 FROM teacher_applications a WHERE a.user_id = u.id AND a.status = 'pending');`,
  ].join('\n');
}

/** Something to open in staging: a course of the teacher with the student in it, and one published assignment. */
export function sampleCourseSql() {
  const t = Date.now();
  const [, , teacher, , student] = STAGING_IDS;
  const course = '019b0000-0000-7000-8000-000000000101';
  return `
    INSERT INTO courses (id, owner_id, title, join_code, created_at, updated_at) VALUES (${q(course)}, ${q(teacher)}, '測試課程', 'STAGE2', ${t}, ${t});
    INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, created_at) VALUES
      (${q(course)}, ${q(teacher)}, 'owner', NULL, 'owner', ${t}),
      (${q(course)}, ${q(student)}, 'student', 1, 'manual', ${t});
    INSERT INTO assignments (id, course_id, title, body, due_at, status, max_score, created_by, created_at, updated_at) VALUES
      ('019b0000-0000-7000-8000-000000000201', ${q(course)}, '測試作業', '隨意繳交一個檔案。', ${t + 30 * 86_400_000}, 'published', 100, ${q(teacher)}, ${t}, ${t});`;
}
