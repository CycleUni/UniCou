import { d1 } from '../pg';
/**
 * SDD §22.116: the import's check says in SQL what the roster sync's preview says course by course. Both get the same rows against the
 * same courses, for every rule of `previewCourse`, and then for many made-up ones.
 */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { uuidv7 } from '../../src/lib/ids';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { previewRosterSync, type SyncRole, type SyncRow } from '../../src/services/schools/rosterSync';
import { putRows, createRun, startCheck } from '../../src/services/schools/imports/runs';
import { createCourse, createSchool, createUser, type TestUser } from '../helpers/fixtures';
import { drive, quietRunner } from '../helpers/imports';

const TERM = '1151';
const { env } = quietRunner({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: {} as unknown as UniAuthRpc });

const row = (code: string, role: SyncRole, email: string, extra: Partial<SyncRow> = {}): SyncRow => ({
  course_code: code,
  course_title: `課程 ${code}`,
  role,
  email,
  ...extra,
});

async function school(): Promise<string> {
  const id = await createSchool();
  await d1
    .prepare(`UPDATE schools SET uniauth_domains_json = ?, uniauth_student_domain = ? WHERE id = ?`)
    .bind(JSON.stringify(['ours.edu']), 'stu.ours-students.edu', id)
    .run();
  return id;
}

interface MemberOpts {
  role?: 'owner' | 'ta' | 'student';
  status?: 'active' | 'removed';
  via?: 'import' | 'manual' | 'join_code' | 'owner';
  no?: string | null;
  state?: 'claimed' | 'confirmed' | 'conflict' | null;
  auditing?: boolean;
}

async function course(schoolId: string, code: string, frozen = false): Promise<string> {
  const owner = await createUser({ role: 'teacher', email: `${uuidv7()}@ours.edu` });
  const cid = await createCourse(owner);
  await d1.prepare(`UPDATE courses SET school_id = ?, external_key = ? WHERE id = ?`).bind(schoolId, `${TERM}|${code}`, cid).run();
  if (frozen)
    await d1
      .prepare(
        `INSERT INTO roster_freezes (id, course_id, frozen_by, frozen_at, student_count, student_ids_json) VALUES (?, ?, ?, 0, 0, '[]')`,
      )
      .bind(uuidv7(), cid, owner.id)
      .run();
  return cid;
}

async function member(cid: string, user: TestUser, o: MemberOpts = {}) {
  await d1
    .prepare(
      `INSERT INTO course_members (course_id, user_id, course_role, seat_no, student_no, student_no_state, joined_via, status, removed_at,
         auditing, created_at)
       VALUES (?, ?, ?, CASE WHEN ? = 'student' THEN (SELECT COALESCE(MAX(seat_no), 0) + 1 FROM course_members WHERE course_id = ?) END,
         ?, ?, ?, ?, CASE WHEN ? = 'removed' THEN 1 END, ?, 0)`,
    )
    .bind(
      cid,
      user.id,
      o.role ?? 'student',
      o.role ?? 'student',
      cid,
      o.no ?? null,
      o.state ?? (o.no ? 'confirmed' : null),
      o.via ?? 'import',
      o.status ?? 'active',
      o.status ?? 'active',
      o.auditing ? 1 : 0,
    )
    .run();
}

interface Seen {
  state: 'new' | 'refused' | 'old';
  added: number;
  removed: number;
  errors: string[];
}

async function previewed(schoolId: string, rows: SyncRow[]): Promise<Record<string, Seen>> {
  const s = await previewRosterSync(env, { schoolId, term: TERM, rows, anyTeacher: false });
  return Object.fromEntries(
    s.results.map((r) => [
      r.course_code,
      {
        state: r.created ? 'new' : r.course_id === null ? 'refused' : 'old',
        added: r.added,
        removed: r.removed,
        errors: r.errors.map((e) => `${e.email} ${e.error}`).sort(),
      } satisfies Seen,
    ]),
  );
}

async function checkedIn(schoolId: string, rows: SyncRow[]): Promise<{ seen: Record<string, Seen>; runId: string }> {
  const actor = uuidv7();
  const run = await createRun(env, schoolId, actor, { term: TERM, file_name: 'f.csv', rows: rows.length });
  for (let i = 0; i < rows.length; i += 500)
    await putRows(
      env,
      schoolId,
      run.id,
      actor,
      rows.slice(i, i + 500).map((r, at) => ({ n: i + at + 1, ...r })),
    );
  await startCheck(env, schoolId, run.id, actor, false);
  await drive(env, run.id);
  const courses = (
    await d1
      .prepare(`SELECT code, state, added, removed, errors_json FROM import_courses WHERE run_id = ? AND state <> 'missing'`)
      .bind(run.id)
      .all<{ code: string; state: string; added: number; removed: number; errors_json: string }>()
  ).results;
  const errors = (
    await d1
      .prepare(`SELECT course_code, email, error FROM import_rows WHERE run_id = ? AND action = 'error'`)
      .bind(run.id)
      .all<{ course_code: string; email: string; error: string }>()
  ).results;
  const seen = Object.fromEntries(
    courses.map((c) => [
      c.code,
      {
        state: c.state === 'new' || c.state === 'refused' ? c.state : 'old',
        added: c.added,
        removed: c.removed,
        errors: [
          ...(JSON.parse(c.errors_json) as string[]).map((e) => ` ${e}`),
          ...errors.filter((e) => e.course_code === c.code).map((e) => `${e.email} ${e.error}`),
        ].sort(),
      } satisfies Seen,
    ]),
  );
  return { seen, runId: run.id };
}

async function same(schoolId: string, rows: SyncRow[]): Promise<Record<string, Seen>> {
  const want = await previewed(schoolId, rows);
  const { seen, runId } = await checkedIn(schoolId, rows);
  expect(seen, JSON.stringify(rows)).toEqual(want);
  await d1.prepare(`UPDATE import_runs SET status = 'cancelled' WHERE id = ?`).bind(runId).run();
  return want;
}

const has = (seen: Record<string, Seen>, code: string, ...errors: string[]) => {
  const got = (seen[code]?.errors ?? []).map((e) => e.split(' ')[1]);
  for (const e of errors) expect(got, `${code}: ${e}`).toContain(e);
};

describe('the check says what the preview says', () => {
  it('new courses: who becomes their teacher, and what is refused', async () => {
    const s = await school();
    const banned = await createUser({ role: 'teacher', banned: true, email: 'banned@ours.edu' });
    const admin = await createUser({ role: 'admin', email: 'admin@ours.edu' });
    const outside = await createUser({ role: 'student', email: 'student@else.org' });
    const known = await createUser({ role: 'teacher', email: 'known@else.org' });
    const seen = await same(s, [
      row('NONE', 'student', 'a@ours.edu'),
      row('OUT', 'teacher', 'x@else.org'),
      row('OUT', 'teacher', outside.email),
      row('OUT', 'ta', 'y@ours.edu'),
      row('OUT', 'student', 'z@ours.edu'),
      row('LATE', 'teacher', 'x@else.org'),
      row('LATE', 'teacher', 't@ours.edu'),
      row('LATE', 'teacher', 'w@else.org'),
      row('LATE', 'teacher', known.email),
      row('LATE', 'student', 't@ours.edu'),
      row('LATE', 'ta', 't@ours.edu'),
      row('BAN', 'teacher', banned.email),
      row('ADM', 'teacher', admin.email),
      row('ADM', 'ta', admin.email),
      // y was in a refused course only: no account was made for them.
      row('AFTER', 'teacher', 'u@stu.ours-students.edu'),
      row('AFTER', 'student', 'y@ours.edu'),
    ]);
    has(seen, 'NONE', 'schools.validation.rosterNoTeacher');
    has(seen, 'OUT', 'schools.validation.rosterStaffDomain', 'schools.validation.rosterNoTeacher');
    has(seen, 'BAN', 'teachers.errNoAccount');
    has(seen, 'ADM', 'teachers.errNotTeacher', 'tas.errNotEligible');
    has(seen, 'LATE', 'roster.validation.isStaff');
  });

  it('staff of a course that exists', async () => {
    const s = await school();
    const cid = await course(s, 'OLD');
    const u = async (role: 'student' | 'teacher' | 'ta' | 'admin', email: string) => createUser({ role, email });
    const studentNow = await u('student', 'was@ours.edu');
    const studentGone = await u('student', 'left@ours.edu');
    const taNow = await u('ta', 'ta@ours.edu');
    const taGone = await u('ta', 'taleft@ours.edu');
    const plain = await u('student', 'plain@ours.edu');
    const admin = await u('admin', 'boss@ours.edu');
    await member(cid, studentNow);
    await member(cid, studentGone, { status: 'removed' });
    await member(cid, taNow, { role: 'ta', via: 'manual' });
    await member(cid, taGone, { role: 'ta', via: 'manual', status: 'removed' });
    const rows = [
      row('OLD', 'teacher', studentNow.email),
      row('OLD', 'teacher', studentGone.email),
      row('OLD', 'teacher', taNow.email),
      row('OLD', 'ta', taNow.email),
      row('OLD', 'ta', taGone.email),
      row('OLD', 'ta', studentNow.email),
      row('OLD', 'ta', studentGone.email),
      row('OLD', 'ta', plain.email),
      row('OLD', 'ta', admin.email),
      row('OLD', 'teacher', 'new1@ours.edu'),
      row('OLD', 'teacher', 'new1@ours.edu'),
      // More than the course's staff limit, a TA and a teacher of the same address among them.
      ...Array.from({ length: POLICY.COURSE_STAFF_MAX }, (_, i) => row('OLD', 'ta', `extra${i}@ours.edu`)),
      row('OLD', 'teacher', 'both@ours.edu'),
      row('OLD', 'ta', 'both@ours.edu'),
      row('OLD', 'student', 'both@ours.edu'),
      row('OLD', 'student', 'extra7@ours.edu'),
      row('OLD', 'student', 'extra0@ours.edu'),
      row('OLD', 'student', admin.email),
    ];
    const seen = await same(s, rows);
    has(seen, 'OLD', 'tas.errNotEligible', 'courses.errStaffLimit', 'roster.validation.isStaff', 'roster.validation.notStudentAccount');
  });

  it('students: each row, the numbers, and who is no longer listed', async () => {
    const s = await school();
    const cid = await course(s, 'ST');
    const u = async (email: string, role: 'student' | 'teacher' | 'ta' | 'admin' = 'student') => createUser({ role, email });
    await member(cid, await u('in@ours.edu'), { no: 'A1' });
    await member(cid, await u('gone@ours.edu'), { no: 'A2' });
    await member(cid, await u('hand@ours.edu'), { via: 'manual', no: 'M1' });
    await member(cid, await u('code@ours.edu'), { via: 'join_code', no: 'c1', state: 'claimed' });
    await member(cid, await u('clash@ours.edu'), { via: 'join_code', no: 'c2', state: 'conflict' });
    await member(cid, await u('audit@ours.edu'), { auditing: true });
    await member(cid, await u('audit2@ours.edu'), { auditing: true });
    await member(cid, await u('old@ours.edu'), { status: 'removed', no: 'R1' });
    await member(cid, await u('bad@ours.edu'));
    await u('teaches@ours.edu', 'teacher');
    await u('helps@ours.edu', 'ta');
    await u('account@ours.edu');
    const seen = await same(s, [
      row('ST', 'student', 'in@ours.edu', { student_no: 'A1' }),
      row('ST', 'student', 'bad@ours.edu', { name: 'n'.repeat(51), student_no: 'N9' }),
      row('ST', 'student', 'long@ours.edu', { student_no: '1'.repeat(21) }),
      row('ST', 'student', 'astral@ours.edu', { name: '\u{20000}'.repeat(26) }),
      row('ST', 'student', 'twice@ours.edu', { student_no: 'T1' }),
      row('ST', 'student', 'twice@ours.edu', { student_no: 'T1' }),
      row('ST', 'student', 'audit@ours.edu'),
      row('ST', 'student', 'teaches@ours.edu', { student_no: 'H1' }),
      row('ST', 'student', 'helps@ours.edu'),
      row('ST', 'student', 'account@ours.edu', { student_no: 'h1' }),
      row('ST', 'student', 'n1@ours.edu', { student_no: 'N9' }),
      row('ST', 'student', 'n2@ours.edu', { student_no: ' m1 ' }),
      row('ST', 'student', 'n3@ours.edu', { student_no: 'C1' }),
      row('ST', 'student', 'n4@ours.edu', { student_no: 'c2' }),
      row('ST', 'student', 'n5@ours.edu', { student_no: 'Q1' }),
      row('ST', 'student', 'n6@ours.edu', { student_no: 'q1' }),
      row('ST', 'student', 'n7@ours.edu', { student_no: 'R1' }),
      row('ST', 'student', 'old@ours.edu', { student_no: 'R2' }),
    ]);
    has(
      seen,
      'ST',
      'roster.validation.nameTooLong',
      'roster.validation.studentNoInvalid',
      'roster.validation.duplicateEmail',
      'roster.validation.duplicateStudentNo',
      'roster.validation.notStudentAccount',
    );
    expect(seen.ST?.removed).toBe(1);
  });

  it('frozen rosters, full rosters and too many rows', async () => {
    const s = await school();
    const add = await course(s, 'FA', true);
    const drop = await course(s, 'FD', true);
    const still = await course(s, 'FS', true);
    const audit = await course(s, 'FU', true);
    await member(add, await createUser({ email: 'a1@ours.edu' }));
    await member(drop, await createUser({ email: 'd1@ours.edu' }));
    await member(drop, await createUser({ email: 'd2@ours.edu' }));
    await member(still, await createUser({ email: 's1@ours.edu' }));
    await member(audit, await createUser({ email: 'u1@ours.edu' }), { auditing: true });
    const full = await course(s, 'FULL');
    await d1
      .prepare(
        `WITH n AS (SELECT gen_random_uuid()::text AS id, i FROM generate_series(1, ${POLICY.ROSTER_MAX - 1}) i),
         u AS (INSERT INTO users (id, email, display_name, created_at, updated_at) SELECT id, 'full' || i || '@ours.edu', 'F', 0, 0 FROM n RETURNING id)
         INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, status, created_at)
         SELECT ?, id, 'student', i, 'manual', 'active', 0 FROM n`,
      )
      .bind(full)
      .run();
    const many = await course(s, 'MANY');
    await member(many, await createUser({ email: 'm1@ours.edu' }));
    const seen = await same(s, [
      row('FA', 'student', 'a1@ours.edu'),
      row('FA', 'student', 'a2@ours.edu'),
      row('FD', 'student', 'd1@ours.edu'),
      row('FS', 'student', 's1@ours.edu'),
      row('FU', 'student', 'u1@ours.edu'),
      // No account is made by a frozen roster, so the address may still help out in another course.
      row('LATER', 'teacher', 'lt@ours.edu'),
      row('LATER', 'ta', 'a2@ours.edu'),
      row('FULL', 'student', 'f1@ours.edu'),
      row('FULL', 'student', 'f2@ours.edu'),
      ...Array.from({ length: POLICY.ROSTER_MAX + 1 }, (_, i) => row('MANY', 'student', `many${i}@ours.edu`)),
    ]);
    has(seen, 'FA', 'roster.errFrozen');
    has(seen, 'FD', 'roster.errFrozen');
    expect(seen.FS?.errors).toEqual([]);
    has(seen, 'FU', 'roster.errFrozen');
    has(seen, 'FULL', 'courses.errRosterFull');
    has(seen, 'MANY', 'common.errValidation');
    expect(seen.MANY?.removed).toBe(1);
  }, 60_000);

  it('an account made or promoted by an earlier row of the run', async () => {
    const s = await school();
    await createUser({ role: 'student', email: 'promo@ours.edu' });
    const seen = await same(s, [
      row('A', 'teacher', 't@ours.edu'),
      row('A', 'ta', 'helper@ours.edu'),
      row('A', 'student', 'pupil@ours.edu'),
      row('A', 'student', 'promo@ours.edu'),
      row('A', 'student', 'named@ours.edu', { name: 'n'.repeat(60) }),
      row('B', 'teacher', 't@ours.edu'),
      row('B', 'student', 'helper@ours.edu'),
      row('B', 'ta', 'pupil@ours.edu'),
      row('B', 'ta', 'promo@ours.edu'),
      row('B', 'ta', 'named@ours.edu'),
      row('C', 'teacher', 'pupil@ours.edu'),
      row('C', 'teacher', 'promo@ours.edu'),
      row('C', 'student', 't@ours.edu'),
      row('D', 'teacher', 't@ours.edu'),
      row('D', 'ta', 'pupil@ours.edu'),
      row('D', 'student', 'promo@ours.edu'),
      row('D', 'student', 'named@ours.edu'),
    ]);
    has(seen, 'B', 'roster.validation.notStudentAccount', 'tas.errNotEligible');
    expect(seen.D?.errors).toEqual(
      ['promo@ours.edu roster.validation.notStudentAccount', 'named@ours.edu roster.validation.notStudentAccount'].sort(),
    );
  });

  // A fixed generator, so a failure can be run again.
  const random = (seed: number) => () => {
    seed = (seed * 48_271) % 2_147_483_647;
    return seed / 2_147_483_647;
  };

  it.each([1, 2, 3, 4])(
    'made-up rows and courses (set %i)',
    async (set) => {
      const next = random(set * 7919);
      const pick = <T>(from: readonly T[]): T => from[Math.floor(next() * from.length)] as T;
      for (let round = 0; round < 12; round++) {
        const s = await school();
        const tag = `${set}-${round}`;
        const people: TestUser[] = [];
        for (let i = 0; i < 8; i++) {
          const email = `p${i}-${tag}@${pick(['ours.edu', 'ours.edu', 'else.org'])}`;
          people.push(await createUser({ email, role: pick(['student', 'student', 'teacher', 'ta', 'admin']), banned: next() < 0.15 }));
        }
        const emails = [
          ...people.map((p) => p.email),
          ...[0, 1, 2, 3].map((i) => `n${i}-${tag}@${pick(['ours.edu', 'ours.edu', 'else.org'])}`),
        ];
        for (const code of ['K1', 'K2']) {
          if (next() < 0.3) continue;
          const cid = await course(s, code, next() < 0.25);
          for (const p of people) {
            if (next() < 0.5) continue;
            const role = pick(['student', 'student', 'student', 'ta', 'owner'] as const);
            const no = role === 'student' && next() < 0.4 ? `${pick(['a', 'b', 'c', 'd'])}${code}${people.indexOf(p)}` : null;
            await member(cid, p, {
              role,
              status: next() < 0.2 ? 'removed' : 'active',
              via: pick(['import', 'import', 'manual', 'join_code']),
              no: no === null ? null : next() < 0.5 ? `${pick(['a', 'b'])}${people.indexOf(p)}` : no,
              state: no === null ? null : pick(['claimed', 'confirmed']),
              auditing: role === 'student' && next() < 0.2,
            }).catch(() => undefined);
          }
        }
        const rows = Array.from({ length: 6 + Math.floor(next() * 30) }, () =>
          row(pick(['K1', 'K2', 'K3', 'K4']), pick(['teacher', 'ta', 'student', 'student', 'student']), pick(emails), {
            ...(next() < 0.5 ? { student_no: pick(['a1', 'A1', 'b2', 'c3', 'a0', 'b1']) } : {}),
            ...(next() < 0.08 ? { name: 'x'.repeat(51) } : {}),
          }),
        );
        await same(s, rows);
      }
    },
    90_000,
  );
});
