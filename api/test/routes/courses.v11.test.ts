/** T-CRS-05 delete course (teardown + 4010), T-CRS-06 visibility, T-CRS-07 copy activities, T-CRS-08 history switch. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';
import {
  answer,
  clock,
  connect,
  createQuestion,
  d1Activity,
  d1Sheet,
  drainAlarms,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
  unitPhase,
} from '../helpers/live';

async function courseJson(cid: string, headers: Record<string, string>) {
  return (await call('GET', `/courses/${cid}`, { headers })).json<{
    rev: number;
    visible_to_students: boolean;
    student_history_enabled: boolean;
  }>();
}

describe('PATCH /courses/{cid}: visibility and history switches (T-CRS-06, T-CRS-08)', () => {
  it('hiding a course removes it from students (404, not listed) but staff still see it, marked', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const sh = await bearer(st);
    expect((await (await call('GET', '/courses', { headers: sh })).json<{ results: unknown[] }>()).results).toHaveLength(1);

    const { rev } = await courseJson(lc.cid, lc.staffHeaders);
    const res = await call('PATCH', `/courses/${lc.cid}`, { headers: lc.staffHeaders, body: { rev, visible_to_students: false } });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ visible_to_students: false, student_history_enabled: true });

    expect((await call('GET', `/courses/${lc.cid}`, { headers: sh })).status).toBe(404);
    expect((await (await call('GET', '/courses', { headers: sh })).json<{ results: unknown[] }>()).results).toHaveLength(0);
    const staffList = await (await call('GET', '/courses', { headers: lc.staffHeaders })).json<{ results: unknown[] }>();
    expect(staffList.results).toEqual([expect.objectContaining({ id: lc.cid, visible_to_students: false, role: 'owner' })]);

    const back = await call('PATCH', `/courses/${lc.cid}`, { headers: lc.staffHeaders, body: { rev: rev + 1, visible_to_students: true } });
    expect(back.status).toBe(200);
    expect((await call('GET', `/courses/${lc.cid}`, { headers: sh })).status).toBe(200);
    const audit = await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE course_id = ? AND action = 'course.settings'`)
      .bind(lc.cid)
      .first<{ n: number }>();
    expect(audit?.n).toBe(2);
  });

  it('student_history_enabled toggles; TAs may change settings; students may not; bad types are rejected', async () => {
    const lc = await liveCourse(1);
    const ta = await createUser({ role: 'ta' });
    await addMember(lc.cid, ta, 'ta');
    const { rev } = await courseJson(lc.cid, lc.staffHeaders);
    const res = await call('PATCH', `/courses/${lc.cid}`, { headers: await bearer(ta), body: { rev, student_history_enabled: false } });
    expect(await res.json()).toMatchObject({ student_history_enabled: false });
    const st = await call('PATCH', `/courses/${lc.cid}`, {
      headers: await bearer(lc.students[0] ?? ta),
      body: { rev: rev + 1, student_history_enabled: true },
    });
    expect(st.status).toBe(403);
    const bad = await call('PATCH', `/courses/${lc.cid}`, { headers: lc.staffHeaders, body: { rev: rev + 1, visible_to_students: 'no' } });
    expect(bad.status).toBe(400);
  });
});

describe('DELETE /courses/{cid} (T-CRS-05)', () => {
  it('owner only, with a recent sign-in', async () => {
    const lc = await liveCourse(1);
    const ta = await createUser({ role: 'ta' });
    await addMember(lc.cid, ta, 'ta');
    expect((await call('DELETE', `/courses/${lc.cid}`, { headers: await bearer(ta) })).status).toBe(403);
    expect((await call('DELETE', `/courses/${lc.cid}`, { headers: await bearer(lc.students[0] ?? ta) })).status).toBe(403);
    const stale = await call('DELETE', `/courses/${lc.cid}`, {
      headers: await bearer(lc.teacher, { authTime: Math.floor(clock() / 1000) - 16 * 60 }),
    });
    expect(await errCode(stale)).toBe('auth.errRecentSignInRequired');
    expect((await call('GET', `/courses/${lc.cid}`, { headers: lc.staffHeaders })).status).toBe(200);
  });

  it('soft-deletes: gone for everyone, scheduled sheets cancelled, audit written', async () => {
    const owner = await createUser({ role: 'teacher' });
    const cid = await createCourse(owner);
    const headers = await bearer(owner);
    const sheetId = crypto.randomUUID();
    const t = Date.now();
    await env.UNICOU_DB.prepare(
      `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, scheduled_open_at, status_changed_at, created_by, created_at)
       VALUES (?, ?, 'S', 'quick', 'scheduled', 3, 5, ?, ?, ?, ?)`,
    )
      .bind(sheetId, cid, t + 86_400_000, t, owner.id, t)
      .run();

    expect((await call('DELETE', `/courses/${cid}`, { headers })).status).toBe(204);
    expect((await call('GET', `/courses/${cid}`, { headers })).status).toBe(404);
    expect((await (await call('GET', '/courses', { headers })).json<{ results: unknown[] }>()).results).toEqual([]);
    expect((await call('DELETE', `/courses/${cid}`, { headers })).status).toBe(404);
    const row = await env.UNICOU_DB.prepare(`SELECT deleted_at, join_code_enabled FROM courses WHERE id = ?`)
      .bind(cid)
      .first<{ deleted_at: number | null; join_code_enabled: number }>();
    expect(row?.deleted_at).toBeGreaterThan(0);
    expect(row?.join_code_enabled).toBe(0);
    expect((await d1Sheet(sheetId))?.status).toBe('cancelled');
    const audit = await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE course_id = ? AND action = 'course.delete'`)
      .bind(cid)
      .first<{ n: number }>();
    expect(audit?.n).toBe(1);
  });

  it('tears down live units (settled with close_reason course_deleted, no answer lost) and kicks sockets with 4010', async () => {
    const lc = await liveCourse(2);
    const [s1, s2] = lc.students;
    if (!s1 || !s2) throw new Error('fixture');
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    expect((await answer(s1, q, { options: [opt(q, 'B')] })).status).toBe(200);
    const sheet = await openSheet(lc);
    const sock = (await connect(lc, s2)).socket;
    const staffSock = (await connect(lc, lc.teacher)).socket;

    const res = await call('DELETE', `/courses/${lc.cid}`, { headers: lc.staffHeaders });
    expect(res.status).toBe(204);
    expect((await sock?.closed)?.code).toBe(4010);
    expect((await staffSock?.closed)?.code).toBe(4010);
    expect(await unitPhase(lc.stub, q.id)).not.toBe('open');
    expect(await unitPhase(lc.stub, sheet.id)).not.toBe('open');

    // no more writes through the API
    expect((await answer(s2, q, { options: [opt(q, 'A')] })).status).toBe(404);

    await drainAlarms(lc.stub);
    const act = await d1Activity(q.id);
    expect(act).toMatchObject({ status: 'closed', close_reason: 'course_deleted', response_count: 1 });
    expect(await d1Sheet(sheet.id)).toMatchObject({ status: 'closed', close_reason: 'course_deleted' });

    // the DO refuses to open anything for a deleted course
    const reopen = await lc.stub.openActivity({ courseId: lc.cid, activityId: q.id } as never);
    expect(reopen).toMatchObject({ ok: false, code: 'common.errNotFound' });
  });
});

describe('POST /courses/{cid}/copy-activities (T-CRS-07)', () => {
  async function twoCourses() {
    const owner = await createUser({ role: 'teacher' });
    const src = await createCourse(owner, { title: 'Source' });
    const dst = await createCourse(owner, { title: 'Target' });
    return { owner, src, dst, headers: await bearer(owner) };
  }

  it('copies content (items, options, correct answers) as fresh ready/draft activities', async () => {
    const { src, dst, headers } = await twoCourses();
    const lc = { cid: src, staffHeaders: headers } as Parameters<typeof createQuestion>[0];
    const q1 = await createQuestion(lc, { title: 'Single', anonymous: true });
    const q2 = await createQuestion(lc, { title: 'Draft', status: 'draft' }, { type: 'text', prompt: 'Explain', options: [] });
    const folder = await (await call('POST', `/courses/${dst}/folders`, { headers, body: { name: 'Imported' } })).json<{ id: string }>();

    const res = await call('POST', `/courses/${dst}/copy-activities`, {
      headers,
      body: { source_course_id: src, activity_ids: [q1.id, q2.id], folder_id: folder.id },
    });
    expect(res.status).toBe(201);
    const { results } = await res.json<{
      results: { id: string; source_id: string; status: string; folder_id: string; title: string }[];
    }>();
    expect(results).toHaveLength(2);
    const c1 = results.find((r) => r.source_id === q1.id);
    const c2 = results.find((r) => r.source_id === q2.id);
    expect(c1).toMatchObject({ title: 'Single', status: 'ready', folder_id: folder.id, anonymous: true });
    expect(c2).toMatchObject({ title: 'Draft', status: 'draft' });
    expect(c1?.id).not.toBe(q1.id);

    const full = await (
      await call('GET', `/activities/${c1?.id ?? ''}`, { headers })
    ).json<{
      course_id: string;
      run_no: number;
      items: { id: string; prompt: string; options: { id: string; label: string; is_correct: boolean }[] }[];
    }>();
    expect(full.course_id).toBe(dst);
    expect(full.run_no).toBe(1);
    expect(full.items[0]?.id).not.toBe(q1.items[0]?.id);
    expect(full.items[0]?.options.map((o) => [o.label, o.is_correct])).toEqual([
      ['A', false],
      ['B', true],
      ['C', false],
      ['D', false],
    ]);
    expect(new Set(full.items[0]?.options.map((o) => o.id))).not.toContain(q1.items[0]?.options[0]?.id);
    const listed = await (await call('GET', `/courses/${dst}/activities`, { headers })).json<{ results: unknown[] }>();
    expect(listed.results).toHaveLength(2);
    // source untouched
    expect((await (await call('GET', `/courses/${src}/activities`, { headers })).json<{ results: unknown[] }>()).results).toHaveLength(2);
  });

  it('a played (closed) activity copies as ready with no responses', async () => {
    const lc = await liveCourse(1);
    const dst = await createCourse(lc.teacher);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await answer(lc.students[0] ?? lc.teacher, q, { options: [opt(q, 'B')] });
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const res = await call('POST', `/courses/${dst}/copy-activities`, {
      headers: lc.staffHeaders,
      body: { source_course_id: lc.cid, activity_ids: [q.id] },
    });
    const copy = (await res.json<{ results: { id: string; status: string }[] }>()).results[0];
    expect(copy?.status).toBe('ready');
    const resp = await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM responses WHERE activity_id = ?`)
      .bind(copy?.id)
      .first<{ n: number }>();
    expect(resp?.n).toBe(0);
  });

  it('requires staff of both courses; validates ids and folder', async () => {
    const { owner, src, dst, headers } = await twoCourses();
    const q = await createQuestion({ cid: src, staffHeaders: headers } as Parameters<typeof createQuestion>[0]);

    // TA of the target only → source looks nonexistent
    const ta = await createUser({ role: 'ta' });
    await addMember(dst, ta, 'ta');
    const taRes = await call('POST', `/courses/${dst}/copy-activities`, {
      headers: await bearer(ta),
      body: { source_course_id: src, activity_ids: [q.id] },
    });
    expect(taRes.status).toBe(404);

    // activity not in the source course
    const other = await createCourse(owner);
    const q3 = await createQuestion({ cid: other, staffHeaders: headers } as Parameters<typeof createQuestion>[0]);
    const wrong = await call('POST', `/courses/${dst}/copy-activities`, {
      headers,
      body: { source_course_id: src, activity_ids: [q3.id] },
    });
    expect(await wrong.json()).toMatchObject({
      error: { code: 'common.errValidation', fields: { activity_ids: 'courses.validation.copyActivityNotFound' } },
    });

    // folder of another course
    const f = await (await call('POST', `/courses/${src}/folders`, { headers, body: { name: 'X' } })).json<{ id: string }>();
    const badFolder = await call('POST', `/courses/${dst}/copy-activities`, {
      headers,
      body: { source_course_id: src, activity_ids: [q.id], folder_id: f.id },
    });
    expect(await badFolder.json()).toMatchObject({ error: { fields: { folder_id: 'activities.validation.folderNotFound' } } });

    const empty = await call('POST', `/courses/${dst}/copy-activities`, { headers, body: { source_course_id: src, activity_ids: [] } });
    expect(await empty.json()).toMatchObject({ error: { fields: { activity_ids: 'courses.validation.copyNothingSelected' } } });
    const dup = await call('POST', `/courses/${dst}/copy-activities`, {
      headers,
      body: { source_course_id: src, activity_ids: [q.id, q.id] },
    });
    expect(await dup.json()).toMatchObject({ error: { fields: { activity_ids: 'courses.validation.copyDuplicateIds' } } });
  });
});
