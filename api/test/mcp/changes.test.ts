/** What an AI tool changed (docs/11-mcp-server.md §8): recorded by the gateway, shown in the app, taken back from there. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { McpCallInput, McpScope } from '../../src/mcp/contract';
import { mcpGateway } from '../../src/mcp/gateway';
import { signTicket } from '../../src/mcp/ticket';
import type { AiChangeJson } from '../../src/mcp/changes';
import { nowSeconds } from '../../src/lib/time';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import { d1 } from '../pg';

async function via(u: TestUser, scopes: McpScope[], input: Omit<McpCallInput, 'scopes'>) {
  const env = testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1' });
  const at = nowSeconds();
  const ua = { authTokenVersion: 0, authCheckedAt: Date.now() };
  const ticket = await signTicket(env, u.id, { gid: crypto.randomUUID(), scopes, tv: 0, at, st: at, ua }, at + 3600);
  const ctx = createExecutionContext();
  const r = await mcpGateway(env, ctx).call(ticket, { scopes, ...input });
  await waitOnExecutionContext(ctx);
  if (!r.ok) throw new Error(r.code);
  return { status: r.data.status, body: r.data.body as Record<string, unknown> };
}

const changes = async (u: TestUser, course?: string) => {
  const res = await call('GET', `/ai-changes${course === undefined ? '' : `?course_id=${course}`}`, { headers: await bearer(u) });
  return (await res.json<{ results: AiChangeJson[] }>()).results;
};
const undo = async (u: TestUser, id: string | undefined) => call('POST', `/ai-changes/${id}/undo`, { headers: await bearer(u) });
const timetable = async (u: TestUser) =>
  (await (await call('GET', '/me/timetable', { headers: await bearer(u) })).json<{ entries: { id: string; title: string }[] }>()).entries;

const piano = { title: 'Piano', weekday: 1, period_from: 0, period_to: 1, location: 'B2', teacher: null };
const ME: McpScope[] = ['me:timetable'];

describe('someone’s own things', () => {
  it('an addition, an edit and a deletion are listed for them alone, and taken back one after the other', async () => {
    const u = await createUser();
    const { body } = await via(u, ME, { method: 'POST', path: '/me/timetable/entries', body: piano });
    const path = `/me/timetable/entries/${String(body.id)}`;
    expect((await via(u, ME, { method: 'PUT', path, body: { ...piano, title: 'Cello', location: null } })).status).toBe(200);
    // Nothing different, nothing to tell; refused, neither.
    expect((await via(u, ME, { method: 'PUT', path, body: { ...piano, title: 'Cello', location: null } })).status).toBe(200);
    expect((await via(u, ME, { method: 'PUT', path, body: { ...piano, period_to: 19 } })).status).toBe(400);
    expect((await via(u, ME, { method: 'DELETE', path })).status).toBe(204);

    const list = await changes(u);
    expect(list.map((c) => [c.action, c.target, c.title, c.can_undo, c.dismissed])).toEqual([
      ['delete', 'timetable', 'Cello', true, false],
      ['edit', 'timetable', 'Cello', true, false],
      ['create', 'timetable', 'Piano', true, false],
    ]);
    expect(list[1]?.fields).toEqual([
      { field: 'title', before: 'Piano', after: 'Cello' },
      { field: 'location', before: 'B2', after: null },
    ]);
    const [deleted, edited, created] = list;

    // Not as the tool left it: the edit cannot be taken back while the class is deleted.
    expect(await errCode(await undo(u, edited?.id))).toBe('aiChanges.errChangedSince');
    const other = await createUser();
    expect(await changes(other)).toEqual([]);
    expect((await undo(other, deleted?.id)).status).toBe(404);

    expect((await undo(u, deleted?.id)).status).toBe(204);
    expect(await timetable(u)).toMatchObject([{ id: body.id, title: 'Cello' }]);
    expect(await errCode(await undo(u, deleted?.id))).toBe('aiChanges.errAlreadyUndone');
    expect((await undo(u, edited?.id)).status).toBe(204);
    expect(await timetable(u)).toMatchObject([{ id: body.id, title: 'Piano', location: 'B2' }]);
    expect((await undo(u, created?.id)).status).toBe(204);
    expect(await timetable(u)).toEqual([]);
    expect((await changes(u)).every((c) => c.undone_at !== null && !c.can_undo)).toBe(true);
  });

  it('two presses take it back once; one that cannot be done now can be tried again', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const { body } = await via(u, ME, { method: 'POST', path: '/me/timetable/entries', body: piano });
    await via(u, ME, { method: 'DELETE', path: `/me/timetable/entries/${String(body.id)}` });
    const id = (await changes(u))[0]?.id;
    const taken = await (
      await call('POST', '/me/timetable/entries', { headers: h, body: { ...piano, title: 'Choir' } })
    ).json<{ id: string }>();
    const refused = await undo(u, id);
    expect(refused.status).toBe(409);
    expect(await refused.json()).toMatchObject({ error: { code: 'aiChanges.errUndoFailed', reason: 'common.errValidation' } });
    await call('DELETE', `/me/timetable/entries/${taken.id}`, { headers: h });
    expect((await Promise.all([undo(u, id), undo(u, id)])).map((r) => r.status).sort()).toEqual([204, 409]);
    expect((await timetable(u)).map((e) => e.title)).toEqual(['Piano']);
  });

  it('a closed notice stays closed for that person until there is something new', async () => {
    const u = await createUser();
    await via(u, ME, { method: 'POST', path: '/me/timetable/entries', body: piano });
    const [first] = await changes(u);
    const close = async (until: number) =>
      call('PUT', '/ai-changes/dismissals', { headers: await bearer(u), body: { target: 'timetable', until } });
    expect((await close(first?.created_at ?? 0)).status).toBe(204);
    expect((await changes(u)).map((c) => c.dismissed)).toEqual([true]);
    await via(u, ME, { method: 'POST', path: '/me/timetable/entries', body: { ...piano, weekday: 2 } });
    // An earlier moment does not open it again.
    expect((await close(1)).status).toBe(204);
    expect((await changes(u)).map((c) => c.dismissed)).toEqual([false, true]);
    expect((await call('PUT', '/ai-changes/dismissals', { headers: await bearer(u), body: { target: 'x', until: 1 } })).status).toBe(400);
  });
});

describe('a course', () => {
  it('its staff see and take back each other’s, students and outsiders do not', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const [ta, student, outsider] = await Promise.all([createUser(), createUser(), createUser({ role: 'teacher' })]);
    const cid = await createCourse(teacher);
    await addMember(cid, ta, 'ta');
    await addMember(cid, student, 'student');
    const made = await via(ta, ['teacher:draft'], { method: 'POST', path: `/courses/${cid}/assignments`, body: { title: 'HW' } });
    expect(made.status).toBe(201);
    const [change] = await changes(teacher, cid);
    expect(change).toMatchObject({ target: 'assignment', target_id: made.body.id, title: 'HW', by: { id: ta.id }, can_undo: true });
    expect(await changes(student, cid)).toEqual([]);
    expect(await changes(ta)).toEqual([]);
    expect((await call('GET', `/ai-changes?course_id=${cid}`, { headers: await bearer(outsider) })).status).toBe(404);
    expect((await undo(student, change?.id)).status).toBe(404);
    expect((await undo(teacher, change?.id)).status).toBe(204);
    const left = await d1
      .prepare('SELECT deleted_at FROM assignments WHERE id = ?')
      .bind(made.body.id)
      .first<{ deleted_at: number | null }>();
    expect(left?.deleted_at).not.toBeNull();
  });

  it('an announcement that went out is listed, and cannot be taken back', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher);
    const path = `/courses/${cid}/announcements`;
    expect((await via(teacher, ['teacher:announce'], { method: 'POST', path, body: { title: 'Hi', body: 'All' } })).status).toBe(201);
    const [change] = await changes(teacher, cid);
    expect(change).toMatchObject({ target: 'announcement', action: 'create', title: 'Hi', can_undo: false });
    expect(await errCode(await undo(teacher, change?.id))).toBe('aiChanges.errCannotUndo');
  });
});
