import { d1 } from '../pg';
/** SDD §22.20: course-roster sync from the school (uploaded file, or the school's enrolment API). */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { freezeRoster } from '../../src/services/roster/enrolment';
import { MAX_PAGE_BYTES, rosterSourceJob } from '../../src/services/schools/rosterSource';
import { chunkByCourse, SYNC_MAX_COURSES, type SyncRow } from '../../src/services/schools/rosterSync';
import { uuidv7 } from '../../src/lib/ids';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { bumpVersion } from '../../src/lib/cache';
import { SCHOOL_LINKS_NS, SCHOOL_PERMISSIONS } from '../../src/services/admin/staff';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createSchool, createUser } from '../helpers/fixtures';
import { mockOutbound } from '../helpers/outbound';

let restore: (() => void) | null = null;
afterEach(() => {
  restore?.();
  restore = null;
});

const TERM = '1151';
const row = (code: string, role: SyncRow['role'], email: string, extra: Partial<SyncRow> = {}): SyncRow => ({
  course_code: code,
  course_title: `課程 ${code}`,
  role,
  email,
  ...extra,
});

async function schoolAdmin() {
  const schoolId = await createSchool();
  const admin = await createUser({ role: 'admin', adminScope: 'school', schoolId });
  return { schoolId, h: await bearer(admin) };
}

interface Summary {
  courses: number;
  courses_created: number;
  added: number;
  removed: number;
  errors: number;
  results: {
    course_code: string;
    course_id: string | null;
    created: boolean;
    added: number;
    removed: number;
    errors: { email: string; error: string }[];
  }[];
}

async function sync(schoolId: string, h: Record<string, string>, rows: SyncRow[], dryRun = false): Promise<Summary> {
  const res = await call('POST', `/admin/schools/${schoolId}/roster-sync`, {
    headers: h,
    body: { term: TERM, rows, ...(dryRun ? { dry_run: true } : {}) },
  });
  expect(res.status, await res.clone().text()).toBe(200);
  return res.json<Summary>();
}

async function rowCounts() {
  const one = async (table: string) => (await d1.prepare(`SELECT COUNT(*) AS n FROM ${table}`).first<{ n: number }>())?.n ?? 0;
  return {
    users: await one('users'),
    courses: await one('courses'),
    course_members: await one('course_members'),
    roster_imports: await one('roster_imports'),
    roster_diffs: await one('roster_diffs'),
    school_roster_syncs: await one('school_roster_syncs'),
  };
}

const members = (cid: string) =>
  d1
    .prepare(
      `SELECT u.email, m.course_role, m.status, m.student_no FROM course_members m JOIN users u ON u.id = m.user_id WHERE m.course_id = ? ORDER BY u.email`,
    )
    .bind(cid)
    .all<{ email: string; course_role: string; status: string; student_no: string | null }>()
    .then((r) => r.results);

describe('roster sync', () => {
  it('creates the course with its teachers, TA and students; pending invitations for new people', async () => {
    const { schoolId, h } = await schoolAdmin();
    const existing = await createUser({ email: 'old.student@example.edu' });
    const s = await sync(schoolId, h, [
      row('CS101', 'teacher', 'lee@example.edu', { name: '李老師' }),
      row('CS101', 'teacher', 'wang@example.edu', { name: '王老師' }),
      row('CS101', 'ta', 'ta1@example.edu'),
      row('CS101', 'student', 's1@example.edu', { name: '甲', student_no: 'B001' }),
      row('CS101', 'student', existing.email, { student_no: 'B002' }),
    ]);
    expect(s).toMatchObject({ courses: 1, courses_created: 1, added: 2, removed: 0, errors: 0 });
    const cid = s.results[0]?.course_id ?? '';

    const course = await d1
      .prepare(`SELECT title, semester, school_id, external_key, owner_id FROM courses WHERE id = ?`)
      .bind(cid)
      .first<Record<string, string>>();
    expect(course).toMatchObject({ title: '課程 CS101', semester: TERM, school_id: schoolId, external_key: `${TERM}|CS101` });
    expect(await members(cid)).toEqual([
      { email: 'lee@example.edu', course_role: 'owner', status: 'active', student_no: null },
      { email: 'old.student@example.edu', course_role: 'student', status: 'active', student_no: 'B002' },
      { email: 's1@example.edu', course_role: 'student', status: 'active', student_no: 'B001' },
      { email: 'ta1@example.edu', course_role: 'ta', status: 'active', student_no: null },
      { email: 'wang@example.edu', course_role: 'owner', status: 'active', student_no: null },
    ]);
    const lee = await d1.prepare(`SELECT id, role, activated_at, invite_expires_at FROM users WHERE email = 'lee@example.edu'`).first<{
      id: string;
      role: string;
      activated_at: number | null;
      invite_expires_at: number | null;
    }>();
    expect(lee).toMatchObject({ role: 'teacher', activated_at: null });
    expect(lee?.invite_expires_at).not.toBeNull();
    expect(course?.owner_id).toBe(lee?.id);
  });

  it('a dropped student leaves no conflict behind, and letter case makes no other number (SDD §22.69)', async () => {
    const { schoolId, h } = await schoolAdmin();
    const teacher = row('CN101', 'teacher', 't@example.edu');
    const cid = (await sync(schoolId, h, [teacher, row('CN101', 'student', 'a@example.edu')])).results[0]?.course_id ?? '';
    const walkIn = await createUser({ email: 'claims@example.edu' });
    await d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, student_no, student_no_state, joined_via, status, created_at) VALUES (?, ?, 'student', 99, 'n1', 'claimed', 'join_code', 'active', 0)`,
      )
      .bind(cid, walkIn.id)
      .run();
    const state = async (email: string) =>
      (
        await d1
          .prepare(
            `SELECT m.student_no_state AS s FROM course_members m JOIN users u ON u.id = m.user_id WHERE m.course_id = ? AND u.email = ?`,
          )
          .bind(cid, email)
          .first<{ s: string | null }>()
      )?.s;
    await sync(schoolId, h, [teacher, row('CN101', 'student', 'n@example.edu', { student_no: 'N1' })]);
    expect([await state('claims@example.edu'), await state('n@example.edu')]).toEqual(['conflict', 'conflict']);

    const next = [
      teacher,
      row('CN101', 'student', 'x@example.edu', { student_no: 'm2' }),
      row('CN101', 'student', 'y@example.edu', { student_no: 'M2' }),
    ];
    const twice = [{ email: 'y@example.edu', error: 'roster.validation.duplicateStudentNo' }];
    expect((await sync(schoolId, h, next, true)).results[0]?.errors).toEqual(twice);
    const done = await sync(schoolId, h, next);
    expect(done).toMatchObject({ added: 1, removed: 1 });
    expect(done.results[0]?.errors).toEqual(twice);
    expect(await state('claims@example.edu')).toBe('claimed');
  });

  it.each([true, false])(
    'a number on a member’s row and on a new person’s: the new one fails, dry run and real (member first: %s)',
    async (first) => {
      const { schoolId, h } = await schoolAdmin();
      const teacher = row('CN102', 'teacher', 't@example.edu');
      const member = (student_no?: string) => row('CN102', 'student', 'm@example.edu', student_no === undefined ? {} : { student_no });
      const cid = (await sync(schoolId, h, [teacher, member()])).results[0]?.course_id ?? '';
      await d1
        .prepare(
          `UPDATE course_members SET student_no = 'k1', student_no_state = 'claimed' WHERE course_id = ? AND course_role = 'student'`,
        )
        .bind(cid)
        .run();
      const both = [member('K1'), row('CN102', 'student', 'twin@example.edu', { student_no: 'k1' })];
      const next = [teacher, ...(first ? both : both.reverse()), row('CN102', 'student', 'o@example.edu', { student_no: 'K2' })];
      const errors = [{ email: 'twin@example.edu', error: 'roster.validation.duplicateStudentNo' }];
      const dry = await sync(schoolId, h, next, true);
      expect(dry).toMatchObject({ added: 1, removed: 0 });
      expect(dry.results[0]?.errors).toEqual(errors);
      const real = await sync(schoolId, h, next);
      expect(real).toMatchObject({ added: 1, removed: 0 });
      expect(real.results[0]?.errors).toEqual(errors);
      expect((await members(cid)).map((m) => [m.email, m.student_no])).toEqual([
        ['m@example.edu', 'K1'],
        ['o@example.edu', 'K2'],
        ['t@example.edu', null],
      ]);
    },
  );

  it('a second run adds the newly enrolled, removes the dropped, and leaves join-code students alone', async () => {
    const { schoolId, h } = await schoolAdmin();
    const first = await sync(schoolId, h, [
      row('MA201', 'teacher', 't@example.edu'),
      row('MA201', 'student', 'a@example.edu'),
      row('MA201', 'student', 'b@example.edu'),
    ]);
    const cid = first.results[0]?.course_id ?? '';
    // Someone who joined by code (not from the school's list).
    const walkIn = await createUser({ email: 'walkin@example.edu' });
    await d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, status, created_at) VALUES (?, ?, 'student', 99, 'join_code', 'active', 0)`,
      )
      .bind(cid, walkIn.id)
      .run();

    const second = await sync(schoolId, h, [
      row('MA201', 'teacher', 't@example.edu'),
      row('MA201', 'student', 'a@example.edu'),
      row('MA201', 'student', 'c@example.edu'),
    ]);
    expect(second).toMatchObject({ courses_created: 0, added: 1, removed: 1 });
    expect(second.results[0]?.course_id).toBe(cid);
    const status = Object.fromEntries((await members(cid)).map((m) => [m.email, m.status]));
    expect(status).toMatchObject({
      'a@example.edu': 'active',
      'b@example.edu': 'removed',
      'c@example.edu': 'active',
      'walkin@example.edu': 'active',
    });
  });

  it('reports row problems without stopping the batch', async () => {
    const { schoolId, h } = await schoolAdmin();
    const s = await sync(schoolId, h, [
      row('NOTEACH', 'student', 'x@example.edu'),
      row('OK1', 'teacher', 'ok1@example.edu'),
      row('OK1', 'student', 'dup1@example.edu', { student_no: 'S1' }),
      row('OK1', 'student', 'dup2@example.edu', { student_no: 'S1' }),
    ]);
    const byCode = Object.fromEntries(s.results.map((r) => [r.course_code, r]));
    expect(byCode.NOTEACH?.errors).toEqual([{ email: '', error: 'schools.validation.rosterNoTeacher' }]);
    expect(byCode.OK1?.errors).toEqual([{ email: 'dup2@example.edu', error: 'roster.validation.duplicateStudentNo' }]);
    expect(s.added).toBe(1);

    const history = await (
      await call('GET', `/admin/schools/${schoolId}/roster-syncs`, { headers: h })
    ).json<{ results: { source: string }[] }>();
    expect(history.results[0]?.source).toBe('upload');
  });

  it('is confined to the admin’s own school, and caps a batch', async () => {
    const { h } = await schoolAdmin();
    const otherSchool = await createSchool();
    const res = await call('POST', `/admin/schools/${otherSchool}/roster-sync`, {
      headers: h,
      body: { term: TERM, rows: [row('X', 'teacher', 'x@example.edu')] },
    });
    expect(res.status).toBe(403);

    const { schoolId, h: own } = await schoolAdmin();
    const many = Array.from({ length: SYNC_MAX_COURSES + 1 }, (_, i) => row(`C${i}`, 'teacher', `t${i}@example.edu`));
    const tooMany = await call('POST', `/admin/schools/${schoolId}/roster-sync`, { headers: own, body: { term: TERM, rows: many } });
    expect(await errCode(tooMany)).toBe('admin.errRosterInvalid');
  });

  it('dry_run matches the following real run for adds, removals and new courses, and writes nothing', async () => {
    const { schoolId, h } = await schoolAdmin();
    const first = await sync(schoolId, h, [
      row('MA201', 'teacher', 't@example.edu'),
      row('MA201', 'student', 'a@example.edu'),
      row('MA201', 'student', 'b@example.edu'),
    ]);
    const cid = first.results[0]?.course_id ?? '';
    const walkIn = await createUser({ email: 'dry-walkin@example.edu' });
    const auditor = await createUser({ email: 'dry-audit@example.edu' });
    await d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, status, created_at) VALUES (?, ?, 'student', 99, 'join_code', 'active', 0)`,
      )
      .bind(cid, walkIn.id)
      .run();
    await d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, status, auditing, created_at) VALUES (?, ?, 'student', 100, 'import', 'active', 1, 0)`,
      )
      .bind(cid, auditor.id)
      .run();

    const batch: SyncRow[] = [
      row('MA201', 'teacher', 't@example.edu'),
      row('MA201', 'student', 'a@example.edu'),
      row('MA201', 'student', 'c@example.edu'),
      row('CS102', 'teacher', 't2@example.edu'),
      row('CS102', 'student', 's1@example.edu'),
      row('CS102', 'student', 's2@example.edu'),
      row('NOTEACH', 'student', 'x@example.edu'),
    ];

    const before = await rowCounts();
    const preview = await sync(schoolId, h, batch, true);
    expect(await rowCounts()).toEqual(before);

    const real = await sync(schoolId, h, batch);
    const comparable = (s: Summary) => ({
      courses: s.courses,
      courses_created: s.courses_created,
      added: s.added,
      removed: s.removed,
      errors: s.errors,
      results: s.results.map(({ course_code, created, added, removed, errors }) => ({ course_code, created, added, removed, errors })),
    });
    expect(comparable(preview)).toEqual(comparable(real));
    expect(preview).toMatchObject({ courses: 3, courses_created: 1, added: 3, removed: 1, errors: 1 });
    expect(preview.results[0]?.course_id).toBe(cid);
    expect(preview.results[1]?.course_id).toBeNull();
    expect(real.results[1]?.course_id).not.toBeNull();
  });

  it('dry_run on a frozen roster adds and removes 0, reports roster.errFrozen, and writes nothing', async () => {
    const { schoolId, h } = await schoolAdmin();
    const first = await sync(schoolId, h, [
      row('FRZ1', 'teacher', 'tf@example.edu'),
      row('FRZ1', 'student', 'fa@example.edu'),
      row('FRZ1', 'student', 'fb@example.edu'),
    ]);
    const cid = first.results[0]?.course_id ?? '';
    const teacher = await d1.prepare(`SELECT id FROM users WHERE email = 'tf@example.edu'`).first<{ id: string }>();
    await freezeRoster(env, cid, teacher?.id ?? '', {});

    const batch: SyncRow[] = [
      row('FRZ1', 'teacher', 'tf@example.edu'),
      row('FRZ1', 'student', 'fa@example.edu'),
      row('FRZ1', 'student', 'fc@example.edu'),
    ];
    const before = await rowCounts();
    const preview = await sync(schoolId, h, batch, true);
    expect(await rowCounts()).toEqual(before);
    expect(preview).toMatchObject({ courses: 1, courses_created: 0, added: 0, removed: 0, errors: 1 });
    expect(preview.results[0]?.errors).toEqual([{ email: '', error: 'roster.errFrozen' }]);

    const real = await sync(schoolId, h, batch);
    expect(preview).toEqual(real);
  });

  it('dry_run still refuses another school and enforces batch limits', async () => {
    const { h } = await schoolAdmin();
    const otherSchool = await createSchool();
    const res = await call('POST', `/admin/schools/${otherSchool}/roster-sync`, {
      headers: h,
      body: { term: TERM, rows: [row('X', 'teacher', 'x@example.edu')], dry_run: true },
    });
    expect(res.status).toBe(403);

    const { schoolId, h: own } = await schoolAdmin();
    const many = Array.from({ length: SYNC_MAX_COURSES + 1 }, (_, i) => row(`C${i}`, 'teacher', `t${i}@example.edu`));
    const tooMany = await call('POST', `/admin/schools/${schoolId}/roster-sync`, {
      headers: own,
      body: { term: TERM, rows: many, dry_run: true },
    });
    expect(await errCode(tooMany)).toBe('admin.errRosterInvalid');
  });

  it('chunkByCourse keeps each course whole within the batch limits', () => {
    const rows = Array.from({ length: SYNC_MAX_COURSES * 2 + 3 }, (_, i) => row(`K${i}`, 'teacher', `k${i}@example.edu`));
    const chunks = chunkByCourse(rows);
    expect(chunks.map((c) => c.length)).toEqual([SYNC_MAX_COURSES, SYNC_MAX_COURSES, 3]);
  });

  it('the school API: pages until next_cursor is null, then not again until a day later', async () => {
    const { schoolId, h } = await schoolAdmin();
    const URL_ = 'https://registrar.example.edu/unicou/enrolments';
    const put = await call('PUT', `/admin/schools/${schoolId}/roster-source`, {
      headers: h,
      body: { enabled: true, url: URL_, token: 'school-token', term: TERM },
    });
    expect(put.status).toBe(200);
    expect(await put.json()).toMatchObject({ has_token: true, in_progress: false });

    const pages: Record<string, unknown> = {
      '': { rows: [row('API1', 'teacher', 'api.t@example.edu'), row('API1', 'student', 'api.s1@example.edu')], next_cursor: 'p2' },
      p2: { rows: [row('API2', 'teacher', 'api.t@example.edu'), row('API2', 'student', 'api.s2@example.edu')], next_cursor: null },
    };
    const m = mockOutbound({
      [URL_]: (req) => {
        const u = new URL(req.url);
        expect(u.searchParams.get('term')).toBe(TERM);
        expect((req.init?.headers as Record<string, string>).Authorization).toBe('Bearer school-token');
        return Response.json(pages[u.searchParams.get('cursor') ?? '']);
      },
    });
    restore = m.restore;

    await rosterSourceJob(env);
    expect(m.calls.length).toBe(2);
    const n = await d1.prepare(`SELECT COUNT(*) AS n FROM courses WHERE school_id = ?`).bind(schoolId).first<{ n: number }>();
    expect(n?.n).toBe(2);
    const src = await (
      await call('GET', `/admin/schools/${schoolId}/roster-source`, { headers: h })
    ).json<{ in_progress: boolean; last_run_at: number }>();
    expect(src.in_progress).toBe(false);
    expect(src.last_run_at).toBeGreaterThan(0);

    await rosterSourceJob(env);
    expect(m.calls.length).toBe(2); // done for today
  });

  it('a conflict the school API causes reaches every teacher, the first one too; an upload by the school admin does as well (SDD §22.69)', async () => {
    const { schoolId, h } = await schoolAdmin();
    const URL_ = 'https://registrar.example.edu/unicou/conflicts';
    const teachers = [row('NC1', 'teacher', 'nc.first@example.edu'), row('NC1', 'teacher', 'nc.second@example.edu')];
    const cid = (await sync(schoolId, h, teachers)).results[0]?.course_id ?? '';
    const claim = async (no: string) => {
      const u = await createUser();
      await d1
        .prepare(
          `INSERT INTO course_members (course_id, user_id, course_role, student_no, student_no_state, joined_via, status, created_at) VALUES (?, ?, 'student', ?, 'claimed', 'join_code', 'active', 0)`,
        )
        .bind(cid, u.id, no)
        .run();
    };
    const told = async () =>
      (
        await d1
          .prepare(
            `SELECT u.email, COUNT(*) AS n FROM notifications n JOIN users u ON u.id = n.user_id WHERE n.course_id = ? AND n.kind = 'student_no_conflict' GROUP BY u.email ORDER BY u.email`,
          )
          .bind(cid)
          .all<{ email: string; n: number }>()
      ).results.map((r) => [r.email, r.n]);

    await claim('NC01');
    const put = await call('PUT', `/admin/schools/${schoolId}/roster-source`, {
      headers: h,
      body: { enabled: true, url: URL_, token: 'school-token', term: TERM },
    });
    expect(put.status).toBe(200);
    const listed = row('NC1', 'student', 'nc.a@example.edu', { student_no: 'nc01' });
    restore = mockOutbound({ [URL_]: () => Response.json({ rows: [...teachers, listed], next_cursor: null }) }).restore;
    await rosterSourceJob(env);
    expect(await told()).toEqual([
      ['nc.first@example.edu', 1],
      ['nc.second@example.edu', 1],
    ]);
    // The audit trail still names the first teacher as who acted.
    const actor = await d1
      .prepare(`SELECT u.email FROM audit_events a JOIN users u ON u.id = a.actor_id WHERE a.course_id = ? AND a.action = 'roster.import'`)
      .bind(cid)
      .first<{ email: string }>();
    expect(actor?.email).toBe('nc.first@example.edu');

    await claim('NC02');
    await sync(schoolId, h, [...teachers, listed, row('NC1', 'student', 'nc.b@example.edu', { student_no: 'NC02' })]);
    expect(await told()).toEqual([
      ['nc.first@example.edu', 2],
      ['nc.second@example.edu', 2],
    ]);
  });

  it('the stored token never follows the URL to another host: it must be entered again (SDD §22.76)', async () => {
    const { schoolId, h } = await schoolAdmin();
    const save = (body: Record<string, unknown>) =>
      call('PUT', `/admin/schools/${schoolId}/roster-source`, { headers: h, body: { enabled: false, term: TERM, ...body } });
    expect((await save({ url: 'https://registrar.example.edu/a', token: 'school-token' })).status).toBe(200);
    // The same host, another path: the token stays.
    expect(await (await save({ url: 'https://registrar.example.edu/b' })).json()).toMatchObject({ has_token: true });
    const moved = await save({ url: 'https://elsewhere.example.net/b' });
    expect(moved.status).toBe(400);
    expect(await moved.json()).toMatchObject({ error: { fields: { token: 'schools.validation.secretAgain' } } });
    expect(await (await save({ url: 'https://elsewhere.example.net/b', token: null })).json()).toMatchObject({ has_token: false });
  });

  it('a failing school API is recorded and retried', async () => {
    const { schoolId, h } = await schoolAdmin();
    const URL_ = 'https://registrar.example.edu/broken';
    await call('PUT', `/admin/schools/${schoolId}/roster-source`, { headers: h, body: { enabled: true, url: URL_, term: TERM } });
    const m = mockOutbound({ [URL_]: () => new Response('nope', { status: 500 }) });
    restore = m.restore;
    expect(await rosterSourceJob(env)).toMatchObject({ failed: 1 });
    const history = await (
      await call('GET', `/admin/schools/${schoolId}/roster-syncs`, { headers: h })
    ).json<{
      results: { status: string; summary: { error: string } }[];
    }>();
    expect(history.results[0]).toMatchObject({ status: 'failed', summary: { error: 'admin.errRosterSourceFailed' } });
  });

  async function failedWith(url: string, respond: () => Response | Promise<Response>) {
    const { schoolId, h } = await schoolAdmin();
    await call('PUT', `/admin/schools/${schoolId}/roster-source`, { headers: h, body: { enabled: true, url, term: TERM } });
    const m = mockOutbound({ [url]: respond });
    restore = m.restore;
    await rosterSourceJob(env);
    const failed = await d1
      .prepare(`SELECT status, summary_json FROM school_roster_syncs WHERE school_id = ?`)
      .bind(schoolId)
      .all<{ status: string; summary_json: string }>();
    expect(failed.results.map((r) => r.status)).toEqual(['failed']);
    expect(JSON.parse(failed.results[0]?.summary_json ?? '{}')).toEqual({ error: 'admin.errRosterSourceFailed' });
    const n = await d1.prepare(`SELECT COUNT(*) AS n FROM courses WHERE school_id = ?`).bind(schoolId).first<{ n: number }>();
    expect(n?.n).toBe(0);
  }

  it('refuses a school API response over the size cap (declared length), without syncing anything', async () => {
    await failedWith(
      'https://registrar.example.edu/huge-declared',
      () => new Response('{"rows":[],"next_cursor":null}', { headers: { 'Content-Length': String(MAX_PAGE_BYTES + 1) } }),
    );
  });

  it('refuses a school API response that streams past the size cap with no Content-Length', async () => {
    const chunk = new TextEncoder().encode(' '.repeat(1024 * 1024));
    let sent = 0;
    await failedWith('https://registrar.example.edu/huge-stream', () => {
      const body = new ReadableStream<Uint8Array>({
        pull(ctrl) {
          if (sent++ > MAX_PAGE_BYTES / chunk.byteLength + 2) ctrl.close();
          else ctrl.enqueue(chunk);
        },
      });
      return new Response(body);
    });
    // The reader stopped early instead of draining an endless stream.
    expect(sent).toBeLessThan(MAX_PAGE_BYTES / chunk.byteLength + 3);
  });

  it('a school API that hangs past the timeout is a recorded failure', async () => {
    await failedWith('https://registrar.example.edu/hang', () => {
      throw new DOMException('The operation timed out.', 'TimeoutError');
    });
  });
});

describe('whom a roster may make a teacher (SDD §22.20)', () => {
  const invited = (email: string) => ({ userId: uuidv7(), created: true, activated: false, email });
  /** UniAuth's grant for the school admin these tests sign in as: whoever it is administers the school their account is in. */
  const getStaffScopes = async ({ userId }: { userId: string }) => {
    const own = await d1.prepare('SELECT school_id FROM users WHERE id = ?').bind(userId).first<{ school_id: string }>();
    const grant = { global: false, regions: [], schools: [`ua-${own?.school_id}`] };
    const permissions = Object.fromEntries(SCHOOL_PERMISSIONS.map((p) => [p, grant]));
    return { ok: true, data: { dormant: false, roles: [], permissions } };
  };
  const uniauth = testEnv({
    AUTH_BACKEND: 'uniauth',
    UNICOU_AUTH: {
      getStaffScopes,
      createInvite: (i: { email: string }) => Promise.resolve({ ok: true, data: invited(i.email) }),
      createInvites: (i: { invites: { email: string }[] }) => Promise.resolve({ ok: true, data: i.invites.map((x) => invited(x.email)) }),
    } as unknown as UniAuthRpc,
  });
  const REFUSED = 'schools.validation.rosterStaffDomain';
  const roleOf = async (email: string) =>
    (await d1.prepare('SELECT role FROM users WHERE email = ?').bind(email).first<{ role: string }>())?.role ?? null;
  const selfMade = async (id: string) => (await d1.prepare('SELECT 1 AS x FROM self_teachers WHERE user_id = ?').bind(id).first()) !== null;

  /** A school of the registry on a domain of its own, and what its admin (or a platform admin) gets for some rows. */
  async function registrySchool() {
    const { schoolId, h } = await schoolAdmin();
    const domain = `d${schoolId.slice(-12)}.edu`;
    await d1
      .prepare('UPDATE schools SET uniauth_id = ?, uniauth_domains_json = ?, uniauth_student_domain = ?, uniauth_active = 1 WHERE id = ?')
      .bind(`ua-${schoolId}`, JSON.stringify([domain]), `stu.${domain}x`, schoolId)
      .run();
    await bumpVersion(uniauth, SCHOOL_LINKS_NS);
    const send = async (rows: SyncRow[], opts: { headers?: Record<string, string>; dry_run?: boolean; local?: boolean } = {}) => {
      const res = await call('POST', `/admin/schools/${schoolId}/roster-sync`, {
        headers: opts.headers ?? h,
        body: { term: TERM, rows, dry_run: opts.dry_run ?? false },
        ...(opts.local ? {} : { env: uniauth }),
      });
      expect(res.status, await res.clone().text()).toBe(200);
      return (await res.json<Summary>()).results;
    };
    /** The preview first: it must say what the run then does. */
    const run = async (rows: SyncRow[]) => {
      const preview = await send(rows, { dry_run: true });
      const done = await send(rows);
      expect(preview.map((r) => ({ ...r, course_id: null }))).toEqual(done.map((r) => ({ ...r, course_id: null })));
      return done;
    };
    return { schoolId, h, domain, send, run };
  }
  const outside = () => `t-${uuidv7().slice(-10)}@elsewhere.test`;

  it('makes nobody outside the school a teacher, and the rest of the course still syncs', async () => {
    const s = await registrySchool();
    const student = await createUser({ email: outside() });
    const nobody = outside();
    const [out] = await s.run([
      row('A', 'teacher', `Prof@CS.${s.domain.toUpperCase()}`),
      row('A', 'teacher', nobody),
      row('A', 'teacher', student.email),
      row('A', 'teacher', `prof@not${s.domain}`),
      row('A', 'teacher', `grad@stu.${s.domain}x`),
      row('A', 'ta', outside()),
      row('A', 'student', outside()),
    ]);
    expect(out).toMatchObject({ created: true, added: 1 });
    expect(out?.errors).toEqual([nobody, student.email, `prof@not${s.domain}`].map((email) => ({ email, error: REFUSED })));
    expect(await roleOf(`prof@cs.${s.domain}`)).toBe('teacher');
    expect(await roleOf(`grad@stu.${s.domain}x`)).toBe('teacher');
    expect(await roleOf(nobody)).toBeNull();
    expect(await roleOf(student.email)).toBe('student');
    expect((await members(out?.course_id ?? '')).map((m) => m.course_role).sort()).toEqual(['owner', 'owner', 'student', 'ta']);
  });

  it('adds an existing teacher from anywhere, confirming only its own people', async () => {
    const s = await registrySchool();
    const theirs = await createUser({ role: 'teacher', email: outside() });
    const ours = await createUser({ role: 'teacher', email: `me@${s.domain}` });
    for (const u of [theirs, ours]) await d1.prepare('INSERT INTO self_teachers (user_id, since) VALUES (?, 0)').bind(u.id).run();
    const [out] = await s.run([row('B', 'teacher', theirs.email), row('B', 'teacher', ours.email)]);
    expect(out).toMatchObject({ created: true, errors: [] });
    expect([await selfMade(theirs.id), await selfMade(ours.id)]).toEqual([true, false]);
  });

  it('gives a new course to the first teacher it may, and makes none without one', async () => {
    const s = await registrySchool();
    const [a, b] = [outside(), outside()];
    const out = await s.run([
      row('C', 'teacher', a),
      row('C', 'teacher', `second@${s.domain}`),
      row('D', 'teacher', b),
      row('D', 'student', outside()),
    ]);
    expect(out[0]).toMatchObject({ created: true, errors: [{ email: a, error: REFUSED }] });
    const owner = await d1
      .prepare('SELECT u.email FROM courses c JOIN users u ON u.id = c.owner_id WHERE c.id = ?')
      .bind(out[0]?.course_id)
      .first<{ email: string }>();
    expect(owner?.email).toBe(`second@${s.domain}`);
    expect(out[1]).toMatchObject({
      created: false,
      course_id: null,
      errors: [
        { email: b, error: REFUSED },
        { email: '', error: 'schools.validation.rosterNoTeacher' },
      ],
    });
  });

  it('holds for the school’s API too; a platform admin and a site without the registry may name anybody', async () => {
    const s = await registrySchool();
    const [viaApi, viaPlatform, viaLocal, kid] = [outside(), outside(), outside(), outside()];
    const [first] = await s.send([row('E', 'teacher', `head@${s.domain}`)]);
    await d1
      .prepare(`INSERT INTO school_roster_sources (school_id, enabled, url, term, updated_at) VALUES (?, 1, 'https://sis.test/rows', ?, 0)`)
      .bind(s.schoolId, TERM)
      .run();
    // The course's teacher is no longer listed: the students of a course it already has still sync.
    restore = mockOutbound({
      'https://sis.test/rows': () => Response.json({ rows: [row('E', 'teacher', viaApi), row('E', 'student', kid)], next_cursor: null }),
    }).restore;
    await rosterSourceJob(uniauth);
    expect(await roleOf(viaApi)).toBeNull();
    expect((await members(first?.course_id ?? '')).map((m) => m.email)).toContain(kid);

    const platform = await bearer(await createUser({ role: 'admin' }));
    expect((await s.send([row('F', 'teacher', viaPlatform)], { headers: platform }))[0]).toMatchObject({ created: true, errors: [] });
    expect((await s.send([row('G', 'teacher', viaLocal)], { local: true }))[0]).toMatchObject({ created: true, errors: [] });
    expect([await roleOf(viaPlatform), await roleOf(viaLocal)]).toEqual(['teacher', 'teacher']);
  });
});
