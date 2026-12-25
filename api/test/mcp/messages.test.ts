/** Announcements, discussions and private messages through the gateway (docs/11-mcp-server.md §4.3.5, §8). */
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
  if (!r.ok) return { status: 403, body: { error: { code: r.code } } as Record<string, unknown> };
  return { status: r.data.status, body: (r.data.body ?? {}) as Record<string, unknown> };
}
const TEACH: McpScope[] = ['teacher:read', 'teacher:messages'];
const LEARN: McpScope[] = ['student:read', 'student:messages'];

const changes = async (u: TestUser, course: string) =>
  (await (await call('GET', `/ai-changes?course_id=${course}`, { headers: await bearer(u) })).json<{ results: AiChangeJson[] }>()).results;
const undo = async (u: TestUser, id: string | undefined) => call('POST', `/ai-changes/${id}/undo`, { headers: await bearer(u) });
const post = async (u: TestUser, path: string, body?: unknown) =>
  call('POST', path, { headers: await bearer(u), ...(body === undefined ? {} : { body }) });
const get = async (u: TestUser, path: string) => (await call('GET', path, { headers: await bearer(u) })).json<Record<string, unknown>>();

async function classroom() {
  const teacher = await createUser({ role: 'teacher' });
  const [ta, student, other, outsider] = await Promise.all([createUser(), createUser(), createUser(), createUser({ role: 'teacher' })]);
  const cid = await createCourse(teacher);
  await addMember(cid, ta, 'ta');
  await addMember(cid, student, 'student');
  await addMember(cid, other, 'student');
  return { teacher, ta, student, other, outsider, cid };
}
const replyIds = async (u: TestUser, did: string) => ((await get(u, `/discussions/${did}`)).replies as { id: string }[]).map((r) => r.id);

describe('discussions', () => {
  it('a topic and replies are written, listed as changes, and taken back', async () => {
    const { teacher, student, other, outsider, cid } = await classroom();
    const topics = `/courses/${cid}/discussions`;
    expect((await via(student, LEARN, 'POST', topics, { title: 'Mine' })).status).toBe(403);
    const made = await via(teacher, TEACH, 'POST', topics, { title: 'Week 1', body: 'Ask here' });
    expect(made.status).toBe(201);
    const did = String(made.body.id);
    const path = `/discussions/${did}`;

    const mine = await via(student, LEARN, 'POST', `${path}/replies`, { body: 'A question' });
    expect(mine.status).toBe(201);
    const rid = String(mine.body.id);
    // Neither without the scope, nor somebody else's reply.
    expect((await via(student, ['student:read'], 'POST', `${path}/replies`, { body: 'x' })).status).toBe(403);
    expect((await via(other, LEARN, 'DELETE', `${path}/replies/${rid}`)).status).toBe(403);
    expect((await via(outsider, TEACH, 'GET', path)).status).toBe(404);
    expect((await via(student, ['teacher:messages'], 'GET', path)).status).toBe(403);

    expect((await via(student, LEARN, 'DELETE', `${path}/replies/${rid}`)).status).toBe(204);
    const [deleted, created] = await changes(student, cid);
    expect([deleted, created]).toMatchObject([
      { target: 'discussion', action: 'delete', title: 'A question', can_undo: true },
      { target: 'discussion', action: 'create', title: 'A question', can_undo: true },
    ]);
    // The author deleted it, so the author may put it back.
    expect((await undo(student, deleted?.id)).status).toBe(204);
    expect(await replyIds(student, did)).toEqual([rid]);

    // The teacher removes it: the author cannot bring it back, the teacher can.
    expect((await via(teacher, TEACH, 'DELETE', `${path}/replies/${rid}`)).status).toBe(204);
    expect((await post(student, `${path}/replies/${rid}/restore`)).status).toBe(403);
    expect((await via(student, LEARN, 'POST', `${path}/replies/${rid}/restore`)).status).toBe(403);
    expect((await post(other, `${path}/replies/${rid}/restore`)).status).toBe(403);
    expect((await post(outsider, `${path}/replies/${rid}/restore`)).status).toBe(404);
    expect((await via(teacher, TEACH, 'POST', `${path}/replies/${rid}/restore`)).status).toBe(200);
    expect(await replyIds(teacher, did)).toEqual([rid]);
    // Not deleted: nothing to put back.
    expect((await post(teacher, `${path}/replies/${rid}/restore`)).status).toBe(404);

    expect((await via(teacher, TEACH, 'PATCH', path, { title: 'Week one', replies_open: false })).status).toBe(200);
    const edit = (await changes(teacher, cid)).find((c) => c.action === 'edit');
    expect((await undo(teacher, edit?.id)).status).toBe(204);
    expect(await get(teacher, path)).toMatchObject({ title: 'Week 1', body: 'Ask here', replies_open: true });

    expect((await via(teacher, TEACH, 'DELETE', path)).status).toBe(204);
    expect((await post(student, `${path}/restore`)).status).toBe(403);
    expect((await post(outsider, `${path}/restore`)).status).toBe(404);
    const gone = (await changes(teacher, cid)).find((c) => c.action === 'delete' && c.title === 'Week 1');
    expect((await undo(teacher, gone?.id)).status).toBe(204);
    expect(await get(teacher, path)).toMatchObject({ title: 'Week 1', reply_count: 1 });
    // And it can be done by the tool itself, then recorded for the course.
    expect((await via(teacher, TEACH, 'DELETE', path)).status).toBe(204);
    expect((await via(teacher, TEACH, 'POST', `${path}/restore`)).status).toBe(200);
    expect((await changes(teacher, cid))[0]).toMatchObject({ target: 'discussion', action: 'create', title: 'Week 1' });
  });

  it('a deletion older than 30 days stays', async () => {
    const { teacher, cid } = await classroom();
    const made = await (await post(teacher, `/courses/${cid}/discussions`, { title: 'Old' })).json<{ id: string }>();
    await d1
      .prepare('UPDATE discussion_topics SET deleted_at = ? WHERE id = ?')
      .bind(Date.now() - 31 * 86_400_000, made.id)
      .run();
    expect((await post(teacher, `/discussions/${made.id}/restore`)).status).toBe(404);
  });
});

describe('private messages', () => {
  it('a student writes under me, staff under the student, and neither can be taken back', async () => {
    const { teacher, student, other, cid } = await classroom();
    const base = `/courses/${cid}/messages`;
    expect((await via(student, LEARN, 'POST', `${base}/me`, { body: 'Hi' })).status).toBe(409);
    expect((await via(student, LEARN, 'PUT', `${base}/open`, { open: true })).status).toBe(403);
    expect((await via(teacher, TEACH, 'PUT', `${base}/open`, { open: true })).status).toBe(200);
    const opened = (await changes(teacher, cid))[0];
    expect(opened).toMatchObject({ target: 'message', action: 'edit', can_undo: true });
    expect((await via(student, LEARN, 'POST', `${base}/me`, { body: 'Hi' })).status).toBe(201);
    expect((await via(teacher, TEACH, 'POST', `${base}/${student.id}`, { body: 'Hello' })).status).toBe(201);
    expect((await via(teacher, TEACH, 'GET', base)).body.threads).toHaveLength(1);
    expect((await via(student, LEARN, 'GET', `${base}/me`)).body.messages).toMatchObject([{ body: 'Hi', mine: true }, { body: 'Hello' }]);
    // A student reaches no other thread, by id or otherwise.
    expect((await via(other, LEARN, 'GET', `${base}/${student.id}`)).status).toBe(403);
    expect((await via(other, LEARN, 'GET', `${base}/me`)).body.messages).toEqual([]);
    expect((await via(teacher, TEACH, 'GET', `${base}/me`)).status).toBe(403);
    const sent = (await changes(teacher, cid)).filter((c) => c.action === 'create');
    expect(sent.map((c) => [c.title, c.can_undo])).toEqual([
      ['Hello', false],
      ['Hi', false],
    ]);
    expect((await undo(teacher, opened?.id)).status).toBe(204);
    expect((await get(teacher, base)).open).toBe(false);
  });
});

describe('announcements', () => {
  it('an edit and a deletion are taken back; attachments do not return', async () => {
    const { teacher, student, outsider, cid } = await classroom();
    const made = await (await post(teacher, `/courses/${cid}/announcements`, { title: 'Exam', body: 'Monday' })).json<{ id: string }>();
    const path = `/announcements/${made.id}`;
    const fid = crypto.randomUUID();
    await d1.batch([
      d1
        .prepare(
          `INSERT INTO files (id, owner_id, course_id, r2_key, original_name, content_type, size_bytes, purpose, status, created_at, committed_at)
           VALUES (?, ?, ?, ?, 'a.pdf', 'application/pdf', 1, 'announcement', 'committed', ?, 1)`,
        )
        .bind(fid, teacher.id, cid, `k/${fid}`, Date.now()),
      d1.prepare(`INSERT INTO attachments (owner_type, owner_id, file_id, sort) VALUES ('announcement', ?, ?, 0)`).bind(made.id, fid),
    ]);
    expect((await via(student, LEARN, 'PATCH', path, { rev: 0, title: 'x' })).status).toBe(403);
    expect((await via(teacher, ['teacher:read'], 'DELETE', path)).status).toBe(403);
    expect((await via(teacher, TEACH, 'PATCH', path, { rev: 0, attachment_ids: [] })).status).toBe(403);
    expect((await via(teacher, TEACH, 'PATCH', path, { rev: 0, body: 'Tuesday' })).status).toBe(200);
    const [edit] = await changes(teacher, cid);
    expect(edit).toMatchObject({ target: 'announcement', action: 'edit', fields: [{ field: 'body', before: 'Monday', after: 'Tuesday' }] });
    expect((await undo(teacher, edit?.id)).status).toBe(204);
    expect(await get(teacher, path)).toMatchObject({ body: 'Monday', attachments: [{ file_id: fid }] });

    expect((await via(teacher, TEACH, 'DELETE', path)).status).toBe(204);
    expect((await post(student, `${path}/restore`)).status).toBe(403);
    expect((await post(outsider, `${path}/restore`)).status).toBe(404);
    const gone = (await changes(teacher, cid)).find((c) => c.action === 'delete');
    expect((await undo(teacher, gone?.id)).status).toBe(204);
    expect(await get(student, path)).toMatchObject({ title: 'Exam', body: 'Monday', attachments: [] });
  });
});
