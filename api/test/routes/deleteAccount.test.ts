import { d1 } from '../pg';
/** DELETE /me (SDD §22.15): personal data goes, sessions end, course records stay anonymised. */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';

describe('DELETE /me', () => {
  it('removes personal data and every session; the course keeps an anonymous seat', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher);
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    const h = await bearer(s);
    await call('PUT', '/me/timetable', { headers: h, body: { entries: [{ title: '社團', weekday: 1, period_from: 0, period_to: 0 }] } });
    expect((await call('DELETE', '/me', { headers: h })).status).toBe(204);
    expect((await call('GET', '/me', { headers: h })).status).toBe(401);
    const row = await d1
      .prepare('SELECT email, display_name, deleted_at FROM users WHERE id = ?')
      .bind(s.id)
      .first<{ email: string; display_name: string; deleted_at: number | null }>();
    expect(row).toMatchObject({ display_name: '已刪除的使用者' });
    expect(row?.email).toMatch(/^deleted\+/);
    expect(row?.deleted_at).not.toBeNull();
    const left = await d1
      .prepare('SELECT COUNT(*) AS n FROM personal_timetable_entries WHERE user_id = ?')
      .bind(s.id)
      .first<{ n: number }>();
    expect(left?.n).toBe(0);
    const seat = await d1
      .prepare('SELECT status FROM course_members WHERE course_id = ? AND user_id = ?')
      .bind(cid, s.id)
      .first<{ status: string }>();
    expect(seat?.status).toBe('removed');
  });

  it('removes passkeys, the notification inbox and the other sign-in rows, and only their own export layouts', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher);
    const s = await createUser();
    const t = Date.now();
    await d1.batch([
      d1
        .prepare(`INSERT INTO user_passkeys (id, user_id, public_key, counter, name, created_at) VALUES (?, ?, 'k', 0, 'Phone', ?)`)
        .bind(crypto.randomUUID(), s.id, t),
      d1
        .prepare(`INSERT INTO webauthn_challenges (id, user_id, kind, challenge, expires_at) VALUES (?, ?, 'register', 'c', ?)`)
        .bind(crypto.randomUUID(), s.id, t + 60_000),
      d1
        .prepare(`INSERT INTO session_second_factors (family_id, user_id, verified_at) VALUES (?, ?, ?)`)
        .bind(crypto.randomUUID(), s.id, t),
      d1
        .prepare(`INSERT INTO notifications (id, user_id, kind, course_id, title, created_at) VALUES (?, ?, 'announcement', ?, 'News', ?)`)
        .bind(crypto.randomUUID(), s.id, cid, t),
      d1.prepare(`INSERT INTO user_notification_prefs (user_id, push_enabled, updated_at) VALUES (?, 0, ?)`).bind(s.id, t),
      ...[s.id, ''].map((owner) =>
        d1
          .prepare(
            `INSERT INTO export_layouts (course_id, kind, user_id, config_json, updated_by, updated_at) VALUES (?, 'grade_summary', ?, '{}', ?, ?)`,
          )
          .bind(cid, owner, s.id, t),
      ),
    ]);
    expect((await call('DELETE', '/me', { headers: await bearer(s) })).status).toBe(204);
    for (const table of [
      'user_passkeys',
      'webauthn_challenges',
      'session_second_factors',
      'export_layouts',
      'notifications',
      'user_notification_prefs',
    ]) {
      const row = await d1.prepare(`SELECT COUNT(*) AS n FROM ${table} WHERE user_id = ?`).bind(s.id).first<{ n: number }>();
      expect(row?.n, table).toBe(0);
    }
    const shared = await d1.prepare(`SELECT COUNT(*) AS n FROM export_layouts WHERE course_id = ?`).bind(cid).first();
    expect(shared).toEqual({ n: 1 });
  });

  it('removes study data, and its e-mail from roster difference reports', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher);
    const s = await createUser();
    const t = Date.now();
    const diff = crypto.randomUUID();
    const someoneElse = { email: 'else@example.edu', student_no: 'B2' };
    await d1.batch([
      d1
        .prepare(`INSERT INTO study_exams (id, user_id, title, exam_at, created_at) VALUES (?, ?, 'x', ?, ?)`)
        .bind(crypto.randomUUID(), s.id, t, t),
      d1.prepare(`INSERT INTO study_reminders (user_id, hour, updated_at) VALUES (?, 8, ?)`).bind(s.id, t),
      d1
        .prepare(
          `INSERT INTO roster_diffs (id, course_id, source, applied, added_json, missing_json, created_by, created_at)
         VALUES (?, ?, 'import', 0, ?, ?, ?, ?)`,
        )
        .bind(
          diff,
          cid,
          JSON.stringify([{ email: s.email.toUpperCase(), student_no: 'B1' }, someoneElse]),
          JSON.stringify([{ user_id: teacher.id }]),
          teacher.id,
          t,
        ),
    ]);
    expect((await call('DELETE', '/me', { headers: await bearer(s) })).status).toBe(204);
    for (const table of ['study_exams', 'study_reminders']) {
      const row = await d1.prepare(`SELECT COUNT(*) AS n FROM ${table} WHERE user_id = ?`).bind(s.id).first<{ n: number }>();
      expect(row?.n, table).toBe(0);
    }
    const row = await d1
      .prepare(`SELECT added_json, removed_json, missing_json FROM roster_diffs WHERE id = ?`)
      .bind(diff)
      .first<{ added_json: string; removed_json: string; missing_json: string }>();
    expect(JSON.parse(row?.added_json ?? '')).toEqual([{ user_id: s.id }, someoneElse]);
    expect(JSON.parse(row?.removed_json ?? '')).toEqual([]);
    expect(JSON.parse(row?.missing_json ?? '')).toEqual([{ user_id: teacher.id }]);
  });

  it('a primary teacher must hand over or delete their courses first', async () => {
    const teacher = await createUser({ role: 'teacher' });
    await createCourse(teacher);
    expect(await errCode(await call('DELETE', '/me', { headers: await bearer(teacher) }))).toBe('auth.errDeleteOwnsCourses');
    expect((await call('DELETE', '/me')).status).toBe(401);
  });
});

type ListRow = { student_no: string; name: string; group: string | null };

async function saveList(cid: string, rows: ListRow[]) {
  await d1
    .prepare(
      `INSERT INTO course_rosters (course_id, rows, saved_at) VALUES (?, ?::jsonb, now())
       ON CONFLICT (course_id) DO UPDATE SET rows = excluded.rows`,
    )
    .bind(cid, JSON.stringify(rows))
    .run();
}
const setNumber = (cid: string, uid: string, no: string, state: string) =>
  d1
    .prepare('UPDATE course_members SET student_no = ?, student_no_state = ? WHERE course_id = ? AND user_id = ?')
    .bind(no, state, cid, uid)
    .run();
const deleteMe = async (u: { id: string }) => (await call('DELETE', '/me', { headers: await bearer(u) })).status;

describe('DELETE /me and copies outside the account', () => {
  it("leaves the class list staff kept, which is the course's (SDD §22.89)", async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher);
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    await setNumber(cid, s.id, 'A1', 'confirmed');
    await saveList(cid, [{ student_no: 'A1', name: '甲', group: null }]);
    expect(await deleteMe(s)).toBe(204);
    const list = await d1.prepare('SELECT rows::text AS rows FROM course_rosters WHERE course_id = ?').bind(cid).first<{ rows: string }>();
    expect(JSON.parse(list?.rows ?? 'null')).toEqual([{ student_no: 'A1', name: '甲', group: null }]);
  });

  it("forgets the tokens of their Live Activities, and nobody else's", async () => {
    const [s, other] = [await createUser(), await createUser()];
    const aid = crypto.randomUUID();
    for (const u of [s, other]) {
      await d1
        .prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'ios', 1, ?)`)
        .bind(`device-${u.id}`, u.id, Date.now())
        .run();
      await d1
        .prepare(
          'INSERT INTO live_activity_devices (device_token, activity_id, run_no, user_id, apns_token, created_at) VALUES (?, ?, 1, ?, ?, ?)',
        )
        .bind(`device-${u.id}`, aid, u.id, 'ab12', Date.now())
        .run();
    }
    expect(await deleteMe(s)).toBe(204);
    const { results } = await d1.prepare('SELECT user_id FROM live_activity_devices WHERE activity_id = ?').bind(aid).all();
    expect(results).toEqual([{ user_id: other.id }]);
  });
});

describe('DELETE /me and what a school synchronisation could not take in', () => {
  it('forgets the address in the stored errors; the entry, its error and everyone else stay', async () => {
    const school = await createSchool();
    const s = await createUser();
    const other = { email: 'else@example.edu', error: 'roster.validation.emailInvalid' };
    const course = { course_code: 'X1', course_id: null, created: false, added: 0, removed: 0 };
    const summary = {
      ...{ courses: 2, courses_created: 0, added: 0, removed: 0, errors: 3 },
      results: [
        { ...course, errors: [{ email: s.email.toUpperCase(), error: 'common.errInternal' }, other] },
        { ...course, course_code: 'X2', errors: [{ email: '', error: 'schools.validation.rosterNoTeacher' }] },
      ],
    };
    const run = crypto.randomUUID();
    await d1
      .prepare(
        `INSERT INTO school_roster_syncs (id, school_id, source, term, status, summary_json, created_at) VALUES (?, ?, 'api', '1151', 'done', ?, ?)`,
      )
      .bind(run, school, JSON.stringify(summary), Date.now())
      .run();
    expect(await deleteMe(s)).toBe(204);
    const stored = await d1.prepare('SELECT summary_json AS j FROM school_roster_syncs WHERE id = ?').bind(run).first<{ j: string }>();
    const [first, second] = summary.results;
    expect(JSON.parse(stored?.j ?? '')).toEqual({
      ...summary,
      results: [{ ...first, errors: [{ email: '', error: 'common.errInternal' }, other] }, second],
    });
  });
});

describe('a roster preview made before the account was deleted', () => {
  const state = async (cid: string, uid: string) => ({
    account: await d1.prepare('SELECT email, display_name, default_student_no FROM users WHERE id = ?').bind(uid).first(),
    seat: await d1
      .prepare('SELECT status, student_no, student_no_state FROM course_members WHERE course_id = ? AND user_id = ?')
      .bind(cid, uid)
      .first(),
    groups: (await d1.prepare('SELECT group_id FROM group_members WHERE user_id = ?').bind(uid).all()).results,
  });
  const forgotten = (uid: string) => ({
    email: `deleted+${uid}@invalid.unicou`,
    display_name: '已刪除的使用者',
    default_student_no: null,
  });

  it('by e-mail: committing it gives the deleted account nothing back', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const [cid, h] = [await createCourse(teacher), await bearer(teacher)];
    const [member, outsider] = [await createUser(), await createUser()];
    await addMember(cid, member, 'student', 1);
    const csv = `email,name,student_no,group\n${member.email},甲,A1,G1\n${outsider.email},乙,B2,G1`;
    const preview = await call('POST', `/courses/${cid}/roster-imports`, { headers: h, body: { csv } });
    expect(preview.status, await preview.clone().text()).toBe(201);
    const p = await preview.json<{ import_id: string; rows: { status: string }[] }>();
    expect(p.rows.map((r) => r.status)).toEqual(['already_member', 'existing_account']);
    expect([await deleteMe(member), await deleteMe(outsider)]).toEqual([204, 204]);
    const commit = await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h });
    expect(commit.status, await commit.clone().text()).toBe(200);
    expect(await state(cid, member.id)).toEqual({
      account: forgotten(member.id),
      seat: { status: 'removed', student_no: null, student_no_state: null },
      groups: [],
    });
    expect(await state(cid, outsider.id)).toEqual({ account: forgotten(outsider.id), seat: null, groups: [] });
  });

  it('by student number: confirming it gives the deleted account nothing back', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const [cid, h] = [await createCourse(teacher), await bearer(teacher)];
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    await setNumber(cid, s.id, 'A1', 'claimed');
    await d1.prepare('UPDATE users SET display_name = ? WHERE id = ?').bind('甲', s.id).run();
    await saveList(cid, [{ student_no: 'A1', name: '甲', group: 'G1' }]);
    const preview = await call('POST', `/courses/${cid}/roster-imports`, { headers: h, body: { saved: true } });
    const p = await preview.json<{ import_id: string; rows: { status: string }[] }>();
    expect(p.rows.map((r) => r.status)).toEqual(['confirm']);
    expect(await deleteMe(s)).toBe(204);
    const commit = await call('POST', `/roster-imports/${p.import_id}/confirm-numbers`, { headers: h, body: { user_ids: [s.id] } });
    expect(await commit.json()).toMatchObject({ confirmed: 0, changed: 1 });
    expect(await state(cid, s.id)).toEqual({
      account: forgotten(s.id),
      seat: { status: 'removed', student_no: null, student_no_state: null },
      groups: [],
    });
  });
});
