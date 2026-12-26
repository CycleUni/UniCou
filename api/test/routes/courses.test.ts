import { d1 } from '../pg';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { now } from '../../src/lib/time';
import { getVersion } from '../../src/lib/cache';
import { INTERNAL_CACHE_ORIGIN } from '../../src/lib/edgeCache';
import { courseNs, generateJoinCode } from '../../src/services/courses/courses';
import { schoolPeriodsRev } from '../../src/services/periods/periods';
import { selectableTerms } from '../../src/services/courses/terms';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

type Course = { id: string; title: string; role: string; rev: number; join_code: string | null; join_code_enabled: boolean };

async function teacherWithCourse(title = 'Calculus') {
  const t = await createUser({ role: 'teacher' });
  const res = await call('POST', '/courses', {
    body: { title, semester: selectableTerms('tw', now()).current.code },
    headers: await bearer(t),
  });
  expect(res.status).toBe(201);
  return { t, course: await res.json<Course>() };
}

describe('POST /courses (T-CRS-01)', () => {
  it('teachers create a course, become owner, and get a D-10 join code', async () => {
    const { t, course } = await teacherWithCourse();
    expect(course).toMatchObject({ title: 'Calculus', role: 'owner', rev: 0, join_code_enabled: true });
    expect(course.join_code).toMatch(/^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$/);
    const mine = await (await call('GET', '/courses', { headers: await bearer(t) })).json<{ results: { id: string; role: string }[] }>();
    expect(mine.results[0]).toMatchObject({ id: course.id, role: 'owner' });
  });

  it.each(['student', 'ta'] as const)('%s accounts cannot create courses', async (role) => {
    const u = await createUser({ role });
    expect((await call('POST', '/courses', { body: { title: 'x' }, headers: await bearer(u) })).status).toBe(403);
  });

  it('admin accounts can create and run a course like a teacher', async () => {
    const u = await createUser({ role: 'admin' });
    const res = await call('POST', '/courses', { body: { title: 'Admin course' }, headers: await bearer(u) });
    expect(res.status).toBe(201);
    const course = await res.json<{ id: string }>();
    expect((await call('GET', `/courses/${course.id}`, { headers: await bearer(u) })).status).toBe(200);
    expect((await call('PATCH', `/courses/${course.id}`, { body: { title: 'Renamed', rev: 0 }, headers: await bearer(u) })).status).toBe(
      200,
    );
  });

  it('validates the title', async () => {
    const t = await createUser({ role: 'teacher' });
    const res = await call('POST', '/courses', { body: { title: 'x'.repeat(101) }, headers: await bearer(t) });
    expect((await res.json<{ error: { fields: Record<string, string> } }>()).error.fields.title).toBe('courses.validation.titleTooLong');
  });
});

describe('GET/PATCH /courses/{cid} (T-CRS-02)', () => {
  it('students see the course without the join code; outsiders get 404', async () => {
    const { course } = await teacherWithCourse();
    const s = await createUser();
    await addMember(course.id, s, 'student', 1);
    const res = await call('GET', `/courses/${course.id}`, { headers: await bearer(s) });
    const body = await res.json<Record<string, unknown>>();
    expect(body.role).toBe('student');
    expect(body).not.toHaveProperty('join_code');
    const outsider = await createUser();
    expect((await call('GET', `/courses/${course.id}`, { headers: await bearer(outsider) })).status).toBe(404);
    expect((await call('GET', `/courses/not-a-uuid`, { headers: await bearer(outsider) })).status).toBe(404);
  });

  it('hidden courses are 404 for students', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t, { visible: false });
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    expect((await call('GET', `/courses/${cid}`, { headers: await bearer(s) })).status).toBe(404);
    expect((await (await call('GET', '/courses', { headers: await bearer(s) })).json<{ results: unknown[] }>()).results).toEqual([]);
  });

  it('staff edit with optimistic locking; stale rev is 409 with current_rev; students are 403', async () => {
    const { t, course } = await teacherWithCourse();
    const ta = await createUser({ role: 'ta' });
    await addMember(course.id, ta, 'ta');
    const ok = await call('PATCH', `/courses/${course.id}`, { body: { rev: 0, title: 'Calculus II' }, headers: await bearer(ta) });
    expect(ok.status).toBe(200);
    expect(await ok.json()).toMatchObject({ title: 'Calculus II', rev: 1 });
    const stale = await call('PATCH', `/courses/${course.id}`, { body: { rev: 0, title: 'Old' }, headers: await bearer(t) });
    expect(stale.status).toBe(409);
    expect(await stale.json()).toMatchObject({ error: { code: 'common.errConflict', current_rev: 1 } });
    // KV cache was invalidated: the next read sees the edit.
    expect(await (await call('GET', `/courses/${course.id}`, { headers: await bearer(t) })).json()).toMatchObject({ title: 'Calculus II' });

    const s = await createUser();
    await addMember(course.id, s, 'student', 1);
    expect((await call('PATCH', `/courses/${course.id}`, { body: { rev: 1, title: 'x' }, headers: await bearer(s) })).status).toBe(403);
  });
});

describe('join codes (T-CRS-03, S-CRS-01)', () => {
  it('generator uses only the D-10 alphabet', () => {
    for (let i = 0; i < 500; i++) expect(generateJoinCode()).toMatch(/^[ABCDEFGHJKLMNPQRSTUVWXYZ23456789]{6}$/);
  });

  it('students join with a code (case-insensitive), joining twice is 200, seats increment, stats_rev bumps', async () => {
    const { course } = await teacherWithCourse();
    const a = await createUser();
    const b = await createUser();
    const r1 = await call('POST', '/courses/join', { body: { code: (course.join_code ?? '').toLowerCase() }, headers: await bearer(a) });
    expect(r1.status).toBe(201);
    expect(await r1.json()).toEqual({ course_id: course.id, already_member: false });
    expect((await call('POST', '/courses/join', { body: { code: course.join_code }, headers: await bearer(a) })).status).toBe(200);
    await call('POST', '/courses/join', { body: { code: course.join_code }, headers: await bearer(b) });
    const seats = await d1
      .prepare(`SELECT user_id, seat_no, joined_via FROM course_members WHERE course_id = ? AND course_role = 'student' ORDER BY seat_no`)
      .bind(course.id)
      .all();
    expect(seats.results).toEqual([
      { user_id: a.id, seat_no: 1, joined_via: 'join_code' },
      { user_id: b.id, seat_no: 2, joined_via: 'join_code' },
    ]);
    const rev = await d1.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(course.id).first<{ stats_rev: number }>();
    expect(rev?.stats_rev).toBe(2);
    const list = await (await call('GET', '/courses', { headers: await bearer(a) })).json<{ results: { id: string }[] }>();
    expect(list.results.map((c) => c.id)).toEqual([course.id]);
  });

  it('reset issues a new code and the old one stops working; disable turns joining off', async () => {
    const { t, course } = await teacherWithCourse();
    const reset = await call('POST', `/courses/${course.id}/join-code`, { headers: await bearer(t) });
    const { join_code } = await reset.json<{ join_code: string }>();
    expect(join_code).not.toBe(course.join_code);
    const s = await createUser();
    expect(await errCode(await call('POST', '/courses/join', { body: { code: course.join_code }, headers: await bearer(s) }))).toBe(
      'courses.errJoinCodeInvalid',
    );
    expect((await call('DELETE', `/courses/${course.id}/join-code`, { headers: await bearer(t) })).status).toBe(204);
    expect((await call('POST', '/courses/join', { body: { code: join_code }, headers: await bearer(s) })).status).toBe(404);
  });

  it('global ta accounts cannot join as students', async () => {
    const { course } = await teacherWithCourse();
    const u = await createUser({ role: 'ta' });
    expect(await errCode(await call('POST', '/courses/join', { body: { code: course.join_code }, headers: await bearer(u) }))).toBe(
      'courses.errNotStudentAccount',
    );
  });

  it.each(['teacher', 'admin'] as const)(
    "%s accounts can join another teacher's course as students, and are only that there",
    async (role) => {
      const { course } = await teacherWithCourse();
      const other = await createUser({ role });
      const res = await call('POST', '/courses/join', { body: { code: course.join_code }, headers: await bearer(other) });
      expect(res.status).toBe(201);
      expect(await res.json()).toMatchObject({ course_id: course.id, already_member: false });
      const m = await d1
        .prepare(`SELECT course_role, status FROM course_members WHERE course_id = ? AND user_id = ?`)
        .bind(course.id, other.id)
        .first();
      expect(m).toEqual({ course_role: 'student', status: 'active' });
      expect((await call('GET', `/courses/${course.id}`, { headers: await bearer(other) })).status).toBe(200);
      expect((await call('PATCH', `/courses/${course.id}`, { body: { rev: 0, title: 'X' }, headers: await bearer(other) })).status).toBe(
        403,
      );
    },
  );

  it('wrong codes count toward JOIN_CODE_FAIL_LIMIT', async () => {
    const s = await createUser();
    const e = testEnv({ RATE_LIMIT_IN_TEST: '1', UNICOU_LIMIT_10_PER_MIN: { limit: () => Promise.resolve({ success: true }) } });
    for (let i = 0; i < POLICY.JOIN_CODE_FAIL_LIMIT.limit; i++) {
      expect((await call('POST', '/courses/join', { body: { code: 'ZZZZZZ' }, headers: await bearer(s), env: e })).status).toBe(404);
    }
    expect((await call('POST', '/courses/join', { body: { code: 'ZZZZZZ' }, headers: await bearer(s), env: e })).status).toBe(429);
  });

  describe('the preview of a join', () => {
    const ask = async (u: { id: string }, path: string, code: unknown, env = testEnv()) =>
      call('POST', path, { body: { code }, headers: await bearer(u), env });
    const preview = (u: { id: string }, code: unknown, env?: ReturnType<typeof testEnv>) => ask(u, '/courses/join:preview', code, env);
    const join = (u: { id: string }, code: unknown, env?: ReturnType<typeof testEnv>) => ask(u, '/courses/join', code, env);
    /** Both refuse, with the same answer. */
    async function bothRefuse(u: { id: string }, code: unknown, error: string) {
      const [seen, joined] = [await preview(u, code), await join(u, code)];
      expect(seen.status).toBe(joined.status);
      expect(await errCode(seen.clone())).toBe(error);
      expect(await seen.json()).toEqual(await joined.json());
    }

    it('tells the title and the teacher, and nothing is written', async () => {
      const { t, course } = await teacherWithCourse();
      await d1.prepare(`UPDATE users SET display_name = 'Ms. Lin' WHERE id = ?`).bind(t.id).run();
      const s = await createUser();
      const state = async () => {
        const count = (sql: string, id: string) => d1.prepare(sql).bind(id).first();
        return [
          await count('SELECT COUNT(*)::int AS n FROM course_members WHERE course_id = ?', course.id),
          await count('SELECT stats_rev FROM courses WHERE id = ?', course.id),
          await count('SELECT COUNT(*)::int AS n FROM notifications WHERE user_id = ?', t.id),
          await count('SELECT COUNT(*)::int AS n FROM audit_events WHERE actor_id = ?', s.id),
        ];
      };
      const before = await state();
      const res = await preview(s, (course.join_code ?? '').toLowerCase());
      expect(res.status).toBe(200);
      expect(res.headers.get('Cache-Control')).toBe('private, no-store');
      expect(await res.json()).toEqual({ title: 'Calculus', owner_name: 'Ms. Lin' });
      expect(await state()).toEqual(before);
    });

    it('refuses what joining refuses', async () => {
      const { t, course } = await teacherWithCourse();
      const [s, member, assistant] = [await createUser(), await createUser(), await createUser({ role: 'ta' })];
      await addMember(course.id, member, 'student', 1);
      await bothRefuse(s, 'ZZZZZZ', 'courses.errJoinCodeInvalid');
      await bothRefuse(s, 'no code', 'common.errValidation');
      await bothRefuse(assistant, course.join_code, 'courses.errNotStudentAccount');

      const policy = POLICY as { ROSTER_MAX: number; JOINED_COURSES_MAX: number };
      const { ROSTER_MAX, JOINED_COURSES_MAX } = policy;
      try {
        policy.ROSTER_MAX = 1;
        await bothRefuse(s, course.join_code, 'courses.errRosterFull');
        policy.ROSTER_MAX = ROSTER_MAX;
        policy.JOINED_COURSES_MAX = 0;
        await bothRefuse(s, course.join_code, 'common.errLimitReached');
      } finally {
        Object.assign(policy, { ROSTER_MAX, JOINED_COURSES_MAX });
      }

      await d1.prepare('UPDATE courses SET archived_at = 1 WHERE id = ?').bind(course.id).run();
      await bothRefuse(s, course.join_code, 'courses.errArchived');
      // Joining lets somebody pass who is in it already.
      expect((await preview(member, course.join_code)).status).toBe(200);
      expect((await join(member, course.join_code)).status).toBe(200);
      await d1.prepare('UPDATE courses SET archived_at = NULL WHERE id = ?').bind(course.id).run();

      expect((await call('DELETE', `/courses/${course.id}/join-code`, { headers: await bearer(t) })).status).toBe(204);
      await bothRefuse(s, course.join_code, 'courses.errJoinCodeInvalid');
    });

    it('does not name a course that is hidden from its students', async () => {
      const code = generateJoinCode();
      await createCourse(await createUser({ role: 'teacher' }), { joinCode: code, visible: false, title: 'SECRET' });
      const s = await createUser();
      const res = await preview(s, code);
      expect(res.status).toBe(200);
      expect(await res.json()).toEqual({ title: null, owner_name: null });
      expect((await join(s, code)).status).toBe(201);
    });

    it('says nothing of an invitation for a student number: only joining tries one', async () => {
      const { course } = await teacherWithCourse();
      const invited = await createUser({ activated: false });
      await addMember(course.id, invited, 'student', 1);
      await d1.prepare(`UPDATE course_members SET student_no = 'B77' WHERE user_id = ?`).bind(invited.id).run();
      const s = await createUser();
      await d1.prepare(`UPDATE users SET default_student_no = 'B77' WHERE id = ?`).bind(s.id).run();
      const withNo = await call('POST', '/courses/join:preview', {
        body: { code: course.join_code, student_no: 'B77' },
        headers: await bearer(s),
      });
      expect(withNo.status).toBe(200);
      expect(await withNo.json()).toEqual(await (await preview(s, course.join_code)).json());
      expect(await errCode(await join(s, course.join_code))).toBe('courses.errClaimInvitation');
    });

    it('spends the same failed attempts and the same requests per minute as joining', async () => {
      const { course } = await teacherWithCourse();
      const s = await createUser();
      const keys: string[] = [];
      const binding = {
        limit: ({ key }: { key: string }) => {
          keys.push(key);
          return Promise.resolve({ success: true });
        },
      };
      const e = testEnv({ RATE_LIMIT_IN_TEST: '1', UNICOU_LIMIT_10_PER_MIN: binding });
      for (let i = 0; i < POLICY.JOIN_CODE_FAIL_LIMIT.limit; i++) {
        expect((await (i % 2 === 0 ? preview : join)(s, 'ZZZZZZ', e)).status).toBe(404);
      }
      // Used up for both, with a code that is right too.
      expect((await preview(s, course.join_code, e)).status).toBe(429);
      expect((await join(s, course.join_code, e)).status).toBe(429);
      expect(new Set(keys)).toEqual(new Set([`join:u:${s.id}`]));
    });
  });

  it('a removed student re-joins with history kept and a new seat', async () => {
    const { course } = await teacherWithCourse();
    const s = await createUser();
    await addMember(course.id, s, 'student', 1);
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(course.id, s.id)
      .run();
    expect((await call('POST', '/courses/join', { body: { code: course.join_code }, headers: await bearer(s) })).status).toBe(201);
    const row = await d1
      .prepare(`SELECT status, seat_no, removed_at FROM course_members WHERE course_id = ? AND user_id = ?`)
      .bind(course.id, s.id)
      .first();
    expect(row).toEqual({ status: 'active', seat_no: 2, removed_at: null });
  });

  it('a duplicate default student number joins without it', async () => {
    const { course } = await teacherWithCourse();
    const a = await createUser();
    const b = await createUser();
    await d1.prepare(`UPDATE users SET default_student_no = 'B1100' WHERE id IN (?, ?)`).bind(a.id, b.id).run();
    await call('POST', '/courses/join', { body: { code: course.join_code }, headers: await bearer(a) });
    expect((await call('POST', '/courses/join', { body: { code: course.join_code }, headers: await bearer(b) })).status).toBe(201);
    const nos = await d1
      .prepare(`SELECT user_id, student_no FROM course_members WHERE course_id = ? AND course_role = 'student' ORDER BY seat_no`)
      .bind(course.id)
      .all();
    expect(nos.results).toEqual([
      { user_id: a.id, student_no: 'B1100' },
      { user_id: b.id, student_no: null },
    ]);
  });
});

describe('owner_name (course JSON)', () => {
  const setName = (id: string, name: string) => d1.prepare(`UPDATE users SET display_name = ? WHERE id = ?`).bind(name, id).run();
  type Row = { id: string; owner_name: string | null };

  it('list and detail carry the owner display_name for owner, ta and student', async () => {
    const t = await createUser({ role: 'teacher' });
    await setName(t.id, 'Prof. Lin');
    const cid = await createCourse(t);
    const ta = await createUser({ role: 'ta' });
    const s = await createUser();
    await addMember(cid, ta, 'ta');
    await addMember(cid, s, 'student', 1);
    for (const u of [t, ta, s]) {
      const list = await (await call('GET', '/courses', { headers: await bearer(u) })).json<{ results: Row[] }>();
      expect(list.results.find((r) => r.id === cid)?.owner_name).toBe('Prof. Lin');
      const detail = await (await call('GET', `/courses/${cid}`, { headers: await bearer(u) })).json<Record<string, unknown>>();
      expect(detail.owner_name).toBe('Prof. Lin');
      expect(JSON.stringify(detail)).not.toContain(t.email);
    }
  });

  it('is null when the owner is deleted', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const ta = await createUser({ role: 'ta' });
    await addMember(cid, ta, 'ta');
    await d1.prepare(`UPDATE users SET deleted_at = 1 WHERE id = ?`).bind(t.id).run();
    const detail = await (await call('GET', `/courses/${cid}`, { headers: await bearer(ta) })).json<Record<string, unknown>>();
    expect(detail.owner_name).toBeNull();
    const list = await (await call('GET', '/courses', { headers: await bearer(ta) })).json<{ results: Row[] }>();
    expect(list.results.find((r) => r.id === cid)?.owner_name).toBeNull();
  });

  it('follows a display_name change via PATCH /me despite the cache', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    const read = async () =>
      (await (await call('GET', `/courses/${cid}`, { headers: await bearer(s) })).json<{ owner_name: string }>()).owner_name;
    await call('GET', '/courses', { headers: await bearer(s) });
    const before = await read();
    expect((await call('PATCH', '/me', { body: { display_name: 'Renamed Owner' }, headers: await bearer(t) })).status).toBe(200);
    expect(before).not.toBe('Renamed Owner');
    expect(await read()).toBe('Renamed Owner');
    const list = await (await call('GET', '/courses', { headers: await bearer(s) })).json<{ results: Row[] }>();
    expect(list.results.find((r) => r.id === cid)?.owner_name).toBe('Renamed Owner');
  });
});

describe('GET /courses/{cid} student_count', () => {
  it('staff see the live number of active students; students do not', async () => {
    const { t, course } = await teacherWithCourse();
    const get = async (u: { id: string }) =>
      (await call('GET', `/courses/${course.id}`, { headers: await bearer(u) })).json<Record<string, unknown>>();
    expect((await get(t)).student_count).toBe(0);
    const s = await createUser({ role: 'student' });
    await addMember(course.id, s, 'student');
    expect((await get(t)).student_count).toBe(1);
    expect(await get(s)).not.toHaveProperty('student_count');
  });
});

describe('GET /courses/{cid} cache contents', () => {
  it('the shared cache entry holds no staff-only fields; staff still get them live', async () => {
    const { t, course } = await teacherWithCourse();
    const s = await createUser();
    await addMember(course.id, s, 'student', 1);
    const get = async (u: { id: string }) =>
      (await call('GET', `/courses/${course.id}`, { headers: await bearer(u) })).json<Record<string, unknown>>();
    const staffOnly = ['join_code', 'join_code_enabled', 'rev', 'updated_at', 'student_count', 'school_managed'];
    // The student read populates the shared entry; the staff read then hits it.
    const studentBody = await get(s);
    for (const k of staffOnly) expect(studentBody).not.toHaveProperty(k);
    expect(Object.values(studentBody)).not.toContain(course.join_code);
    const staffBody = await get(t);
    expect(staffBody).toMatchObject({ join_code: course.join_code, join_code_enabled: true, rev: 0 });
    expect(typeof staffBody.updated_at).toBe('number');
    // The entry itself: no staff-only field, and none of the fields no JSON carries.
    const env = testEnv();
    const ns = courseNs(course.id);
    const key = `detail8:${await schoolPeriodsRev(env)}`;
    const entry = new Request(
      `${INTERNAL_CACHE_ORIGIN}/rt/${encodeURIComponent(ns)}/${await getVersion(env, ns)}/${encodeURIComponent(key)}`,
    );
    const hit = await caches.default.match(entry);
    if (hit === undefined) throw new Error('course detail cache entry missing');
    const cachedRow = (JSON.parse(await hit.text()) as { row: Record<string, unknown> }).row;
    for (const k of [...staffOnly, 'owner_id', 'school_id', 'periods_json', 'school_periods_json']) expect(cachedRow).not.toHaveProperty(k);
    expect(Object.values(cachedRow)).not.toContain(course.join_code);
    // Disabling the code is reflected for staff at once (read live, not from the cache).
    expect((await call('DELETE', `/courses/${course.id}/join-code`, { headers: await bearer(t) })).status).toBe(204);
    expect(await get(t)).toMatchObject({ join_code: null, join_code_enabled: false });
  });
});
