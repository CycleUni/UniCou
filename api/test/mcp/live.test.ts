/** teacher:live through the gateway (docs/11-mcp-server.md §4): running a class, attendance, what is recorded and taken back. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { McpCallInput, McpScope } from '../../src/mcp/contract';
import type { AiChangeJson } from '../../src/mcp/changes';
import { mcpGateway } from '../../src/mcp/gateway';
import { signTicket } from '../../src/mcp/ticket';
import { POLICY } from '../../src/lib/policy';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import { advance, answer, checkIn, clock, createQuestion, drainAlarms, liveCourse, openSheet, opt, type LiveCourse } from '../helpers/live';
import { d1 } from '../pg';

const LIVE: McpScope[] = ['teacher:live'];

async function via(u: TestUser, input: Omit<McpCallInput, 'scopes'>, scopes: McpScope[] = LIVE) {
  const env = testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1' });
  const at = Math.floor(clock() / 1000);
  const ua = { authTokenVersion: 0, authCheckedAt: clock() };
  const ticket = await signTicket(env, u.id, { gid: crypto.randomUUID(), scopes, tv: 0, at, st: at, ua }, at + 3600);
  const ctx = createExecutionContext();
  const r = await mcpGateway(env, ctx).call(ticket, { scopes, ...input });
  await waitOnExecutionContext(ctx);
  if (!r.ok) return { status: 403, body: { error: { code: r.code } } as Record<string, unknown> };
  return { status: r.data.status, body: (r.data.body ?? {}) as Record<string, unknown> };
}

const changes = async (lc: LiveCourse) => {
  const res = await call('GET', `/ai-changes?course_id=${lc.cid}`, { headers: lc.staffHeaders });
  return (await res.json<{ results: AiChangeJson[] }>()).results;
};
const latest = async (lc: LiveCourse) => (await changes(lc))[0] as AiChangeJson;
const undo = (lc: LiveCourse, id: string) => call('POST', `/ai-changes/${id}/undo`, { headers: lc.staffHeaders });
const sheetRow = (id: string) =>
  d1
    .prepare(`SELECT status, deleted_at, title, on_time_min, show_on_home FROM attendance_sessions WHERE id = ?`)
    .bind(id)
    .first<{ status: string; deleted_at: number | null; title: string; on_time_min: number; show_on_home: number }>();
/** No coordinates, device or code anywhere in what was written down. */
const private_ = /"(lat|lng|center[_a-z]*|gps|device_id|code|accuracy_m|distance_m)":/;

describe('who may', () => {
  it('needs the scope and a staff role in that very course', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0] as TestUser;
    const q = await createQuestion(lc);
    const open = { method: 'POST' as const, path: `/activities/${q.id}/open` };
    expect((await via(lc.teacher, open, ['teacher:read'])).status).toBe(403);
    expect((await via(student, open)).status).toBe(403);
    expect((await via(student, { method: 'GET', path: `/courses/${lc.cid}/live` })).status).toBe(403);
    const outsider = await createUser({ role: 'teacher' });
    expect((await via(outsider, open)).status).toBe(404);
    expect((await via(lc.teacher, open)).status).toBe(200);
    expect((await changes(lc)).length).toBe(1);
  });

  it('never gets the code, the places or a ticket, and cannot send a place or make a GPS sheet', async () => {
    const lc = await liveCourse(1);
    const sheet = await openSheet(lc, { code_required: true });
    for (const path of [`/attendance/${sheet.id}/code`, `/attendance/${sheet.id}/locations`]) {
      expect((await via(lc.teacher, { method: 'GET', path })).status, path).toBe(403);
    }
    expect((await via(lc.teacher, { method: 'POST', path: `/courses/${lc.cid}/live/ticket` })).status).toBe(403);
    const make = (body: Record<string, unknown>) => via(lc.teacher, { method: 'POST', path: `/courses/${lc.cid}/attendance`, body });
    const center = { lat: 25, lng: 121, accuracy_m: 5 };
    expect((await make({ mode: 'gps', open: false })).status).toBe(403);
    expect((await make({ mode: 'quick', center })).status).toBe(403);
    expect((await via(lc.teacher, { method: 'POST', path: `/attendance/${sheet.id}/open`, body: { center } })).status).toBe(403);
    const confirm = { method: 'PATCH' as const, path: `/attendance/${sheet.id}/records/${lc.students[0]?.id}` };
    expect((await via(lc.teacher, { ...confirm, body: { rev: 0, gps_flag: 'confirmed' } })).status).toBe(403);
  });
});

describe('questions', () => {
  it('open, close and reset are recorded and cannot be taken back', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const at = `/activities/${q.id}`;
    expect((await via(lc.teacher, { method: 'POST', path: `${at}/open` })).status).toBe(200);
    expect(await latest(lc)).toMatchObject({ target: 'live', title: 'Q1', can_undo: false });
    await answer(lc.students[0] as TestUser, q, { options: [opt(q, 'B')] });
    expect((await via(lc.teacher, { method: 'POST', path: `${at}/close` })).status).toBe(200);
    await drainAlarms(lc.stub);
    const reset = await via(lc.teacher, { method: 'POST', path: `${at}/reset` });
    expect(reset.body).toMatchObject({ status: 'ready', run_no: 2 });
    const change = await latest(lc);
    expect(change).toMatchObject({ target: 'live', can_undo: false });
    expect(change.fields).toContainEqual({ field: 'run_no', before: 1, after: 2 });
    // The earlier run is still there.
    const old = await d1
      .prepare(`SELECT COUNT(*) AS n FROM responses WHERE activity_id = ? AND run_no = 1`)
      .bind(q.id)
      .first<{ n: number }>();
    expect(Number(old?.n)).toBe(1);
  });

  it('showing names is taken back, revealing is not', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    await via(lc.teacher, { method: 'POST', path: `/activities/${q.id}/open` });
    const patch = (body: Record<string, unknown>) => via(lc.teacher, { method: 'PATCH', path: `/activities/${q.id}/live`, body });
    expect((await patch({ show_names: true })).status).toBe(200);
    const shown = await latest(lc);
    expect(shown.can_undo).toBe(true);
    expect((await undo(lc, shown.id)).status).toBe(204);
    const row = await d1.prepare(`SELECT show_names FROM activities WHERE id = ?`).bind(q.id).first<{ show_names: number }>();
    expect(Number(row?.show_names)).toBe(0);
    await patch({ revealed: true });
    expect((await latest(lc)).can_undo).toBe(false);
  });

  it('a quick question is made and opened', async () => {
    const lc = await liveCourse(1);
    const made = await via(lc.teacher, { method: 'POST', path: `/courses/${lc.cid}/quick`, body: { prompt: 'Ready?' } });
    expect(made.status).toBe(201);
    expect(await latest(lc)).toMatchObject({ target: 'live', title: 'Ready?', can_undo: false, target_id: made.body.id });
  });
});

describe('individual exam time', () => {
  it('is set, changed and removed, and each is taken back', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students as [TestUser, TestUser];
    const exam = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'exam', title: 'Midterm', duration_sec: 600, items: [{ type: 'text', prompt: 'Why?', points: 10 }] },
      headers: lc.staffHeaders,
    });
    const { id } = await exam.json<{ id: string }>();
    const path = `/activities/${id}/windows/${a.id}`;
    const window = async () =>
      (await via(lc.teacher, { method: 'GET', path: `/activities/${id}/windows` })).body.results as Record<string, unknown>[];
    const set = async (extra_sec: number, rev?: number) =>
      via(lc.teacher, { method: 'PUT', path, body: { extra_sec, reason: 'accommodation', ...(rev === undefined ? {} : { rev }) } });

    expect((await set(300)).status).toBe(200);
    const made = await latest(lc);
    expect(made).toMatchObject({ target: 'live', can_undo: true });
    expect((await set(600, 1)).status).toBe(200);
    expect((await undo(lc, (await latest(lc)).id)).status).toBe(204);
    expect(await window()).toMatchObject([{ extra_sec: 300 }]);

    expect((await via(lc.teacher, { method: 'DELETE', path })).status).toBe(204);
    expect((await undo(lc, (await latest(lc)).id)).status).toBe(204);
    expect(await window()).toMatchObject([{ extra_sec: 300 }]);

    const bulk = await via(lc.teacher, {
      method: 'POST',
      path: `/activities/${id}/windows:bulk`,
      body: { user_ids: [a.id, b.id], extra_sec: 120, reason: 'other' },
    });
    expect(bulk.status).toBe(200);
    const several = await latest(lc);
    expect(several.can_undo).toBe(false);
    // There is no way back, so whom it reached has to be told.
    expect(several.fields.find((f) => f.field === 'students')?.after).toHaveLength(2);
    expect((await via(lc.teacher, { method: 'GET', path: `/activities/${id}/monitor` })).status).toBe(200);
  });
});

describe('attendance', () => {
  it('a sheet is made without opening, edited, deleted and put back', async () => {
    const lc = await liveCourse(1);
    const path = `/courses/${lc.cid}/attendance`;
    const made = await via(lc.teacher, { method: 'POST', path, body: { mode: 'quick', title: 'Week 1', on_time_min: 3, late_min: 5 } });
    expect(made.body).toMatchObject({ status: 'scheduled' });
    const id = String(made.body.id);
    const created = await latest(lc);
    expect(created).toMatchObject({ target: 'attendance', action: 'create', title: 'Week 1', can_undo: true });

    const edit = await via(lc.teacher, {
      method: 'PATCH',
      path: `/attendance/${id}`,
      body: { rev: 0, title: 'Week one', on_time_min: 10 },
    });
    expect(edit.status).toBe(200);
    expect((await undo(lc, (await latest(lc)).id)).status).toBe(204);
    expect(await sheetRow(id)).toMatchObject({ title: 'Week 1', on_time_min: 3 });

    expect((await via(lc.teacher, { method: 'DELETE', path: `/attendance/${id}` })).status).toBe(204);
    expect(await sheetRow(id)).toMatchObject({ status: 'cancelled' });
    expect((await undo(lc, (await latest(lc)).id)).status).toBe(204);
    expect(await sheetRow(id)).toMatchObject({ status: 'scheduled', deleted_at: null });

    expect((await undo(lc, created.id)).status).toBe(204);
    expect((await sheetRow(id))?.deleted_at).not.toBeNull();
    expect(JSON.stringify(await changes(lc))).not.toMatch(private_);
  });

  it('open and close reach the class and are not taken back', async () => {
    const lc = await liveCourse(1);
    const made = await via(lc.teacher, { method: 'POST', path: `/courses/${lc.cid}/attendance`, body: { mode: 'quick' } });
    const id = String(made.body.id);
    expect((await via(lc.teacher, { method: 'POST', path: `/attendance/${id}/open` })).status).toBe(200);
    expect(await latest(lc)).toMatchObject({ target: 'live', can_undo: false });
    // What was made is no longer as it was: taking it back would delete check-ins.
    const [, created] = await changes(lc);
    expect(await errCode(await undo(lc, created?.id ?? ''))).toBe('aiChanges.errChangedSince');
    expect((await via(lc.teacher, { method: 'POST', path: `/attendance/${id}/close` })).status).toBe(200);
    expect(await latest(lc)).toMatchObject({ target: 'live', can_undo: false });
  });

  it('a record is changed and taken back, open or closed, without its place', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0] as TestUser;
    const sheet = await openSheet(lc);
    await checkIn(lc, student, sheet.id, { lat: 25.01, lng: 121.5, accuracy_m: 5, device_id: 'phone' });
    const path = `/attendance/${sheet.id}/records/${student.id}`;
    for (const phase of ['open', 'closed']) {
      if (phase === 'closed') {
        await call('POST', `/attendance/${sheet.id}/close`, { headers: lc.staffHeaders });
        await drainAlarms(lc.stub);
      }
      const read = await via(lc.teacher, { method: 'GET', path });
      expect(read.body).toMatchObject({ status: 'on_time' });
      expect(JSON.stringify(read.body)).not.toMatch(private_);
      const body = { rev: read.body.rev, status: 'leave', leave_type: 'sick' };
      expect((await via(lc.teacher, { method: 'PATCH', path, body })).status, phase).toBe(200);
      const change = await latest(lc);
      expect(change).toMatchObject({ target: 'attendance', action: 'edit', can_undo: true });
      expect(change.fields).toEqual([
        { field: 'status', before: 'on_time', after: 'leave' },
        { field: 'leave_type', before: null, after: 'sick' },
      ]);
      expect((await undo(lc, change.id)).status, phase).toBe(204);
      expect((await via(lc.teacher, { method: 'GET', path })).body).toMatchObject({ status: 'on_time', leave_type: null });
    }
    expect(JSON.stringify(await changes(lc))).not.toMatch(private_);
  });

  it('a schedule is made, switched, deleted and put back with the sheets still ahead', async () => {
    const lc = await liveCourse(0);
    const day = (ms: number) => new Date(clock() + ms).toISOString().slice(0, 10);
    const body = {
      mode: 'quick',
      start_date: day(86_400_000),
      end_date: day(14 * 86_400_000),
      weekdays: [0, 1, 2, 3, 4, 5, 6],
      time_of_day: '08:10',
    };
    const made = await via(lc.teacher, { method: 'POST', path: `/courses/${lc.cid}/attendance-schedules`, body });
    expect(made.status).toBe(201);
    const id = String(made.body.id);
    const sheets = async () =>
      (
        await d1
          .prepare(`SELECT COUNT(*) AS n FROM attendance_sessions WHERE schedule_id = ? AND deleted_at IS NULL`)
          .bind(id)
          .first<{ n: number }>()
      )?.n;
    const all = Number(await sheets());
    expect((await latest(lc)).title).toContain('08:10');

    await via(lc.teacher, { method: 'PATCH', path: `/attendance-schedules/${id}`, body: { auto_open: true } });
    expect((await undo(lc, (await latest(lc)).id)).status).toBe(204);
    expect((await via(lc.teacher, { method: 'GET', path: `/attendance-schedules/${id}` })).body).toMatchObject({ auto_open: false });

    // One deleted by itself stays deleted.
    const one = await d1.prepare(`SELECT id FROM attendance_sessions WHERE schedule_id = ? LIMIT 1`).bind(id).first<{ id: string }>();
    await call('DELETE', `/attendance/${one?.id}`, { headers: lc.staffHeaders });
    advance(1000);
    expect((await via(lc.teacher, { method: 'DELETE', path: `/attendance-schedules/${id}` })).status).toBe(200);
    expect(Number(await sheets())).toBe(0);
    expect((await undo(lc, (await latest(lc)).id)).status).toBe(204);
    expect(Number(await sheets())).toBe(all - 1);
    expect(JSON.stringify(await changes(lc))).not.toMatch(private_);
  });

  it('restore is for staff of the course, within the time, and only for what is deleted', async () => {
    const lc = await liveCourse(1);
    const sheet = await openSheet(lc);
    const restore = async (u: TestUser) => call('POST', `/attendance/${sheet.id}/restore`, { headers: await bearer(u) });
    expect((await restore(lc.teacher)).status).toBe(404);
    await call('POST', `/attendance/${sheet.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    await call('DELETE', `/attendance/${sheet.id}`, { headers: lc.staffHeaders });
    const stranger = await createUser({ role: 'teacher' });
    const other = await createCourse(stranger);
    await addMember(other, lc.students[0] as TestUser, 'ta');
    expect((await restore(stranger)).status).toBe(404);
    expect((await restore(lc.students[0] as TestUser)).status).toBe(403);
    advance(POLICY.DELETED_RESTORE_WINDOW + 1000);
    expect((await restore(lc.teacher)).status).toBe(404);
    advance(-2000);
    const fresh = await bearer(lc.teacher);
    expect((await call('POST', `/attendance/${sheet.id}/restore`, { headers: fresh })).status).toBe(200);
    expect(await sheetRow(sheet.id)).toMatchObject({ status: 'closed', deleted_at: null });
  });
});

describe('the class channel', () => {
  it('moderating is recorded with the flags only, and taken back', async () => {
    const lc = await liveCourse(1);
    const qa = `/courses/${lc.cid}/live-qa`;
    expect((await via(lc.teacher, { method: 'PUT', path: qa, body: { open: true } })).status).toBe(200);
    const asked = await call('POST', `${qa}/questions`, {
      body: { text: 'secret question' },
      headers: await bearer(lc.students[0] as TestUser),
    });
    const { id } = await asked.json<{ id: string }>();
    expect((await via(lc.teacher, { method: 'PATCH', path: `${qa}/questions/${id}`, body: { hidden: true } })).status).toBe(200);
    const change = await latest(lc);
    const fields = [
      { field: 'did', after: 'qa_question' },
      { field: 'hidden', after: true },
    ];
    expect(change).toMatchObject({ target: 'live', title: '', can_undo: true });
    expect([...change.fields].sort((a, b) => a.field.localeCompare(b.field))).toEqual(fields);
    expect(JSON.stringify(await changes(lc))).not.toContain('secret question');
    expect((await undo(lc, change.id)).status).toBe(204);
    const live = await via(lc.teacher, { method: 'GET', path: `/courses/${lc.cid}/live` });
    expect((live.body.qa as { questions: { hidden: boolean }[] }).questions[0]?.hidden).toBe(false);
    expect((await via(lc.teacher, { method: 'POST', path: `${qa}/clear` })).status).toBe(200);
    expect((await latest(lc)).can_undo).toBe(false);
  });

  it('feedback, draws and ending the class are recorded', async () => {
    const lc = await liveCourse(2);
    const course = `/courses/${lc.cid}`;
    const post = (path: string, body?: Record<string, unknown>) =>
      via(lc.teacher, { method: 'POST', path: `${course}${path}`, ...(body === undefined ? {} : { body }) });
    expect((await via(lc.teacher, { method: 'PUT', path: `${course}/live-feedback`, body: { open: true } })).status).toBe(200);
    expect((await post('/live-feedback/pulse')).status).toBe(200);
    expect((await post('/live-feedback/pulse/end')).status).toBe(200);
    expect((await post('/live-feedback/reset')).status).toBe(200);
    expect((await post('/draws', { scope: 'all', count: 1 })).status).toBe(200);
    expect((await post('/class-sessions/current/end')).status).toBe(200);
    const list = await changes(lc);
    expect(list.map((c) => [c.target, c.can_undo])).toEqual(Array.from({ length: 6 }, () => ['live', false]));
    // They are told apart, though nothing of it can be read afterwards.
    const did = list.map((c) => c.fields.find((f) => f.field === 'did')?.after);
    expect(did).toEqual(['class_end', 'draw', 'feedback_reset', 'pulse_end', 'pulse', 'feedback']);
    expect((await via(lc.teacher, { method: 'GET', path: `${course}/class-sessions` })).status).toBe(200);
  });
});
