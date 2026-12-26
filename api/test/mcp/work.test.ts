/** A student's published questions, feedback, joining and leaving (docs/11-mcp-server.md §4.2). */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { AiChangeJson } from '../../src/mcp/changes';
import type { McpCallInput, McpScope } from '../../src/mcp/contract';
import { mcpGateway } from '../../src/mcp/gateway';
import { signTicket } from '../../src/mcp/ticket';
import { nowSeconds } from '../../src/lib/time';
import { call, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import { d1 } from '../pg';

async function via(u: TestUser, scopes: McpScope[], method: McpCallInput['method'], path: string, body?: Record<string, unknown>) {
  const env = testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1' });
  const at = nowSeconds();
  const ua = { authTokenVersion: 0, authCheckedAt: Date.now() };
  const ticket = await signTicket(env, u.id, { gid: crypto.randomUUID(), scopes, tv: 0, at, st: at, ua }, at + 3600);
  const ctx = createExecutionContext();
  const r = await mcpGateway(env, ctx).call(ticket, { scopes, method, path, ...(body === undefined ? {} : { body }) });
  await waitOnExecutionContext(ctx);
  if (!r.ok) return { status: 403, body: {} as Record<string, unknown> };
  return { status: r.data.status, body: (r.data.body ?? {}) as Record<string, unknown> };
}
const WORK: McpScope[] = ['student:read', 'student:work'];
const changes = async (u: TestUser, course?: string) =>
  (
    await (
      await call('GET', `/ai-changes${course === undefined ? '' : `?course_id=${course}`}`, { headers: await bearer(u) })
    ).json<{ results: AiChangeJson[] }>()
  ).results;
const undo = async (u: TestUser, id: string | undefined) => call('POST', `/ai-changes/${id}/undo`, { headers: await bearer(u) });

const code = () => Array.from(crypto.getRandomValues(new Uint8Array(6)), (b) => 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'[b % 32]).join('');

async function classroom() {
  const teacher = await createUser({ role: 'teacher' });
  const [student, other] = await Promise.all([createUser(), createUser()]);
  const cid = await createCourse(teacher, { joinCode: code() });
  await addMember(cid, student, 'student');
  await addMember(cid, other, 'student');
  await d1.prepare('UPDATE courses SET student_history_enabled = 1 WHERE id = ?').bind(cid).run();
  return { teacher, student, other, cid };
}

const items = [{ type: 'single', prompt: 'SECRET-PROMPT', options: [{ label: '2', is_correct: true }, { label: '3' }] }];
async function activity(teacher: TestUser, cid: string, exam = false) {
  const res = await call('POST', `/courses/${cid}/activities`, {
    headers: await bearer(teacher),
    body: exam ? { kind: 'exam', title: 'SECRET-TITLE', items: items.map((i) => ({ ...i, points: 10 })) } : { items },
  });
  expect(res.status, await res.clone().text()).toBe(201);
  return (await res.json<{ id: string }>()).id;
}
const set = (aid: string, columns: string, ...values: unknown[]) =>
  d1
    .prepare(`UPDATE activities SET hard_close_at = 1, flushed_at = 1, ${columns} WHERE id = ?`)
    .bind(...values, aid)
    .run();

/** Whether the list, the activity and the own answers are there for the student's tool; nothing of the question otherwise. */
async function reachable(u: TestUser, cid: string, aid: string): Promise<boolean> {
  const list = await via(u, WORK, 'GET', `/courses/${cid}/activities`);
  const one = await via(u, WORK, 'GET', `/activities/${aid}`);
  const mine = await via(u, WORK, 'GET', `/activities/${aid}/my-response`);
  expect(list.status).toBe(200);
  const listed = (list.body.results as { id: string }[]).some((a) => a.id === aid);
  if (!listed) {
    expect([one.status, mine.status]).toEqual([404, 404]);
    expect(JSON.stringify([list, one, mine])).not.toContain('SECRET');
  } else expect([one.status, mine.status]).toEqual([200, 200]);
  return listed;
}

describe('published questions', () => {
  it.each(['question', 'exam'])('a %s is there only once it is closed and released', async (kind) => {
    const { teacher, student, cid } = await classroom();
    const aid = await activity(teacher, cid, kind === 'exam');
    for (const status of ['draft', 'ready', 'scheduled', 'open', 'closing', 'flushing', 'flush_failed']) {
      await set(aid, 'status = ?, revealed = 1', status);
      expect(await reachable(student, cid, aid), status).toBe(false);
    }
    await set(aid, "status = 'closed', revealed = 0");
    expect(await reachable(student, cid, aid)).toBe(false);
    await set(aid, 'revealed = 1');
    expect(await reachable(student, cid, aid)).toBe(true);
    // A make-up being written, or a peer review.
    await set(aid, "makeup_base_json = '{}'");
    expect(await reachable(student, cid, aid)).toBe(false);
    await set(aid, "makeup_base_json = NULL, kind = 'peer'");
    expect(await reachable(student, cid, aid)).toBe(false);
    await set(aid, 'kind = ?', kind);
    await d1.prepare('UPDATE courses SET student_history_enabled = 0 WHERE id = ?').bind(cid).run();
    expect(await reachable(student, cid, aid)).toBe(false);
    // Nothing was started by asking.
    const papers = await d1.prepare('SELECT COUNT(*) AS n FROM submissions WHERE activity_id = ?').bind(aid).first<{ n: number }>();
    expect(Number(papers?.n)).toBe(0);
  });

  it('a released exam stays away while anybody’s make-up is still to come', async () => {
    const { teacher, student, other, cid } = await classroom();
    const aid = await activity(teacher, cid, true);
    await set(aid, "status = 'closed', revealed = 1");
    const window = (user: string, ends: number) =>
      d1
        .prepare(
          `INSERT INTO exam_windows (id, activity_id, run_no, user_id, makeup_starts_at, makeup_ends_at, reason, created_by, created_at, updated_at)
           VALUES (?, ?, 1, ?, ?, ?, 'leave', ?, 1, 1)`,
        )
        .bind(crypto.randomUUID(), aid, user, ends - 1000, ends, teacher.id)
        .run();
    await window(student.id, Date.now() - 86_400_000);
    expect(await reachable(student, cid, aid)).toBe(true);
    await window(other.id, Date.now() + 3_600_000);
    expect(await reachable(student, cid, aid)).toBe(false);
    // The App is not narrowed by any of it, and staff read their own course as before.
    expect((await call('GET', `/activities/${aid}`, { headers: await bearer(teacher) })).status).toBe(200);
    expect((await via(teacher, ['teacher:read'], 'GET', `/activities/${aid}`)).status).toBe(200);
  });

  it('teaching one course opens nothing early in a course taken', async () => {
    const mine = await classroom();
    const other = await classroom();
    await addMember(mine.cid, other.teacher, 'student');
    const aid = await activity(mine.teacher, mine.cid);
    const both: McpScope[] = ['student:read', 'student:work', 'teacher:read'];
    expect((await via(other.teacher, both, 'GET', `/activities/${aid}`)).status).toBe(404);
    expect((await via(other.teacher, ['teacher:read'], 'GET', `/activities/${aid}`)).status).toBe(403);
  });
});

describe('joining and leaving', () => {
  it('a join is recorded without the code and taken back; being there already is not', async () => {
    const { teacher, cid } = await classroom();
    const u = await createUser();
    const typed = (await d1.prepare('SELECT join_code FROM courses WHERE id = ?').bind(cid).first<{ join_code: string }>())?.join_code;
    expect((await via(u, ['student:read'], 'POST', '/courses/join', { code: typed })).status).toBe(403);
    const joined = await via(u, WORK, 'POST', '/courses/join', { code: typed, student_no: 'B001' });
    expect(joined.status).toBe(201);
    const [change] = await changes(u, cid);
    expect(change).toMatchObject({ target: 'membership', action: 'create', fields: [], can_undo: true });
    expect(JSON.stringify(await changes(teacher, cid))).not.toContain(String(typed));
    expect((await via(u, WORK, 'POST', '/courses/join', { code: typed })).body).toMatchObject({ already_member: true });
    expect((await changes(u, cid))[0]?.can_undo).toBe(false);
    expect((await undo(u, change?.id)).status).toBe(204);
    expect((await via(u, WORK, 'GET', `/courses/${cid}`)).status).toBe(404);
  });

  it('the preview needs the scope joining needs, and leaves no record', async () => {
    const { teacher, cid } = await classroom();
    const u = await createUser();
    const { join_code: typed } =
      (await d1.prepare('SELECT join_code FROM courses WHERE id = ?').bind(cid).first<{ join_code: string }>()) ?? {};
    const path = '/courses/join:preview';
    expect((await via(u, ['student:read'], 'POST', path, { code: typed })).status).toBe(403);
    const seen = await via(u, WORK, 'POST', path, { code: typed });
    expect(seen).toMatchObject({ status: 200, body: { title: 'Course' } });
    expect(await changes(u)).toEqual([]);
    expect(await changes(teacher, cid)).toEqual([]);
    expect((await via(u, WORK, 'GET', `/courses/${cid}`)).status).toBe(404);
  });

  it('leaving is for students, and stays', async () => {
    const { teacher, student, cid } = await classroom();
    expect((await via(teacher, WORK, 'POST', `/courses/${cid}/leave`)).status).toBe(403);
    expect((await via(student, WORK, 'POST', `/courses/${cid}/leave`)).status).toBe(204);
    const [change] = await changes(student);
    expect(change).toMatchObject({ target: 'membership', action: 'delete', title: 'Course', can_undo: false });
    expect((await via(student, WORK, 'GET', `/courses/${cid}`)).status).toBe(404);
  });
});

describe('feedback', () => {
  it('is opened and answered once, without files, by the student', async () => {
    const { teacher, student, cid } = await classroom();
    const hw = await call('POST', `/courses/${cid}/assignments`, {
      headers: await bearer(teacher),
      body: { title: 'Essay', status: 'published', max_score: 100 },
    });
    const { id: hid } = await hw.json<{ id: string }>();
    const fid = crypto.randomUUID();
    await d1.batch([
      d1
        .prepare(
          `INSERT INTO files (id, owner_id, course_id, r2_key, original_name, content_type, size_bytes, purpose, status, created_at, committed_at)
           VALUES (?, ?, ?, ?, 'a.pdf', 'application/pdf', 1, 'assignment_submission', 'committed', ?, 1)`,
        )
        .bind(fid, student.id, cid, `k/${fid}`, Date.now()),
      d1
        .prepare(
          `INSERT INTO assignment_submissions (assignment_id, user_id, file_id, submitted_at, score, feedback, graded_at, graded_by)
           VALUES (?, ?, ?, ?, 80, 'Tighten the structure', ?, ?)`,
        )
        .bind(hid, student.id, fid, Date.now(), Date.now(), teacher.id),
    ]);
    await d1.prepare("UPDATE assignments SET status = 'closed' WHERE id = ?").bind(hid).run();
    const on = await call('PUT', `/assignments/${hid}/feedback-first`, {
      headers: await bearer(teacher),
      body: { until: Date.now() + 86_400_000 },
    });
    expect(on.status, await on.clone().text()).toBe(200);
    const base = `/assignments/${hid}/my-feedback`;
    expect((await via(teacher, WORK, 'PUT', `${base}/open`)).status).toBe(403);
    const opened = await via(student, WORK, 'PUT', `${base}/open`);
    expect(opened.body).toMatchObject({ revealed: false, points: ['Tighten the structure'] });
    const reply = { point: 'Tighten the structure', note: 'I will write an outline before the next essay.' };
    expect((await via(student, WORK, 'PUT', `${base}/response`, { ...reply, file_id: fid })).status).toBe(403);
    expect((await via(student, WORK, 'PUT', `${base}/response`, reply)).status).toBe(200);
    const [change] = await changes(student, cid);
    expect(change).toMatchObject({ target: 'submission', title: 'Tighten the structure', can_undo: false });
    expect(await changes(student, cid)).toHaveLength(1);
  });
});
