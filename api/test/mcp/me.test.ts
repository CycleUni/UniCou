/** Someone's own things through an AI tool (docs/11-mcp-server.md §4.0, §8): what is allowed, written down and taken back. */
import { d1 } from '../pg';
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import type { AiChangeJson } from '../../src/mcp/changes';
import type { McpCallInput, McpScope } from '../../src/mcp/contract';
import { mcpGateway } from '../../src/mcp/gateway';
import { signTicket } from '../../src/mcp/ticket';
import { now, nowSeconds } from '../../src/lib/time';
import { call, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import { advance, answer, createQuestion, drainAlarms, liveCourse, opt, playQuestion } from '../helpers/live';

interface Item {
  id: string;
  prompt: string;
}
/** What the tests read of an answer. */
interface Answer {
  [key: string]: unknown;
  id: string;
  items: Item[];
  events: unknown[];
  results: unknown[];
  periods: unknown;
}

async function via(u: TestUser, scopes: McpScope[], method: McpCallInput['method'], path: string, body?: Record<string, unknown>) {
  const env = testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1' });
  const at = nowSeconds();
  const ua = { authTokenVersion: 0, authCheckedAt: Date.now() };
  const ticket = await signTicket(env, u.id, { gid: crypto.randomUUID(), scopes, tv: 0, at, st: at, ua }, at + 3600);
  const ctx = createExecutionContext();
  const r = await mcpGateway(env, ctx).call(ticket, { scopes, method, path, ...(body === undefined ? {} : { body }) });
  await waitOnExecutionContext(ctx);
  if (!r.ok) return { status: r.code, body: {} as Answer };
  return { status: r.data.status, body: r.data.body as Answer };
}

const changes = async (u: TestUser, course?: string) => {
  const res = await call('GET', `/ai-changes${course === undefined ? '' : `?course_id=${course}`}`, { headers: await bearer(u) });
  return (await res.json<{ results: AiChangeJson[] }>()).results;
};
const undo = async (u: TestUser, id: string | undefined) =>
  (await call('POST', `/ai-changes/${id}/undo`, { headers: await bearer(u) })).status;
const app = async (u: TestUser, path: string) => (await call('GET', path, { headers: await bearer(u) })).json<Answer>();

const LIB: McpScope[] = ['me:library'];
const SET: McpScope[] = ['me:settings'];
const SOC: McpScope[] = ['me:social'];
const question = { type: 'text', prompt: 'Why?' };

describe('question sets', () => {
  it('an edit, another and a deletion are taken back one after the other, under the same id', async () => {
    const u = await createUser();
    const made = await via(u, LIB, 'POST', '/me/question-sets', { title: 'One', items: [question] });
    expect(made.status).toBe(201);
    const path = `/me/question-sets/${made.body.id}`;
    // The addresses of its pictures open them without signing in.
    expect((await via(u, LIB, 'GET', path)).body).not.toHaveProperty('pictures');
    const before = await app(u, path);
    const [first] = before.items;
    const second = { ...first, prompt: 'How?' };
    expect((await via(u, LIB, 'PATCH', path, { rev: 0, items: [second] })).status).toBe(200);
    expect((await via(u, LIB, 'PATCH', path, { rev: 1, title: 'Two' })).status).toBe(200);
    expect((await via(u, LIB, 'DELETE', path)).status).toBe(204);
    const [deleted, renamed, edited, created] = await changes(u);
    expect([deleted, renamed, edited, created].map((c) => [c?.action, c?.target, c?.can_undo])).toEqual([
      ['delete', 'question_set', true],
      ['edit', 'question_set', true],
      ['edit', 'question_set', true],
      ['create', 'question_set', true],
    ]);
    // Nobody else gets the id, and only its owner gets the set back.
    const stranger = await createUser();
    const claim = await call('PUT', path, { headers: await bearer(stranger), body: { title: 'Mine now', items: [] } });
    expect(claim.status).toBe(404);
    expect(await undo(u, deleted?.id)).toBe(204);
    expect(await app(u, path)).toMatchObject({ title: 'Two', items: [{ id: first?.id, prompt: 'How?' }] });
    expect(await undo(u, renamed?.id)).toBe(204);
    expect(await undo(u, edited?.id)).toBe(204);
    expect(await app(u, path)).toMatchObject({ title: 'One', items: [{ prompt: 'Why?' }] });
    expect(await undo(u, created?.id)).toBe(204);
    expect((await call('GET', path, { headers: await bearer(u) })).status).toBe(404);
  });

  it('a change from before questions had pictures (SDD §22.95) is still taken back, but not over a picture added since', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const choice = { type: 'single', prompt: 'Which?', options: [{ label: 'a' }, { label: 'b' }] };
    const without = (column: string) =>
      `${column} = regexp_replace(${column}::text, '"media_file_id": null, |, "media_file_id": null', '', 'g')::jsonb`;
    /** A set an old release edited: neither its row nor the record has the field. */
    const edited = async () => {
      const made = await via(u, LIB, 'POST', '/me/question-sets', { title: 'One', items: [choice] });
      const path = `/me/question-sets/${made.body.id}`;
      const { items } = await app(u, path);
      expect((await via(u, LIB, 'PATCH', path, { rev: 0, items: [{ ...items[0], prompt: 'How?' }] })).status).toBe(200);
      await d1
        .prepare(`UPDATE question_sets SET ${without('items_json')} WHERE owner_id = ?`)
        .bind(u.id)
        .run();
      await d1
        .prepare(
          `UPDATE ai_changes SET ${without('before_json')}, ${without('after_json')}, ${without('undo_json')} WHERE actor_id = ? AND action = 'edit'`,
        )
        .bind(u.id)
        .run();
      const [change] = await changes(u);
      expect([change?.action, JSON.stringify(change)]).toEqual(['edit', expect.not.stringContaining('media_file_id')]);
      return { path, id: change?.id };
    };
    const plain = await edited();
    expect(await undo(u, plain.id)).toBe(204);
    expect(await app(u, plain.path)).toMatchObject({ items: [{ prompt: 'Which?', media_file_id: null }] });

    const illustrated = await edited();
    const file = crypto.randomUUID();
    await d1
      .prepare(
        `INSERT INTO files (id, owner_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at)
         VALUES (?, ?, 'set_media', ?, 'image/png', 1, 'committed', 1, 1)`,
      )
      .bind(file, u.id, `u/${u.id}/set_media/${file}`)
      .run();
    const { items } = await app(u, illustrated.path);
    const body = { rev: 1, items: [{ ...items[0], media_file_id: file }] };
    expect((await call('PATCH', illustrated.path, { headers: h, body })).status).toBe(200);
    expect(await undo(u, illustrated.id)).toBe(409);
  });

  it('progress goes back; the share token reaches neither the tool nor the record, and turning sharing off is listed', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const made = await via(u, LIB, 'POST', '/me/question-sets', { title: 'One', items: [question] });
    const path = `/me/question-sets/${made.body.id}`;
    const share = await (await call('POST', `${path}/share`, { headers: h, body: {} })).json<{ token: string }>();
    const seen = await via(u, LIB, 'GET', path);
    expect(seen.body).toMatchObject({ shared: true, share: null });
    const item = seen.body.items[0]?.id ?? '';
    const results = { [item]: { last_correct: false, wrong_count: 1, at: now() } };
    const round = { id: crypto.randomUUID(), at: now(), scored: 1, right: 0, only_wrong: false };
    expect((await via(u, LIB, 'PUT', `${path}/progress`, { items: results, sessions: [round] })).status).toBe(204);
    expect(await app(u, path)).toMatchObject({ progress: results, history: [{ ...round, via: 'mcp' }] });
    // A tool adds rounds; it cannot take any out.
    expect((await via(u, LIB, 'PUT', `${path}/progress`, { items: {}, forget_sessions: [round.id] })).status).toBe('forbidden');
    expect((await via(u, LIB, 'DELETE', `${path}/share`)).status).toBe(204);
    const [off, practised] = await changes(u);
    expect(off).toMatchObject({ action: 'edit', can_undo: false, fields: [{ field: 'shared', before: true, after: false }] });
    expect(JSON.stringify(await changes(u))).not.toContain(share.token);
    expect(await undo(u, practised?.id)).toBe(204);
    expect(await app(u, path)).toMatchObject({ progress: {}, history: [] });
  });

  it('are nobody else’s, need the scope, and take no file', async () => {
    const [u, other] = await Promise.all([createUser(), createUser()]);
    const made = await via(u, LIB, 'POST', '/me/question-sets', { title: 'Mine', items: [] });
    const path = `/me/question-sets/${made.body.id}`;
    expect((await via(other, LIB, 'GET', path)).status).toBe(404);
    expect((await via(u, SET, 'GET', path)).status).toBe('forbidden');
    expect((await via(u, LIB, 'POST', '/me/question-sets', { title: 'x', csv: 'a' })).status).toBe('forbidden');
    const put = await call('PUT', path, { headers: await bearer(other), body: { title: 'Theirs', items: [] } });
    expect(put.status).toBe(404);
    expect((await via(u, LIB, 'PUT', path, { title: 'x', items: [] })).status).toBe('forbidden');
  });

  it('go into a course one question a call, as drafts, only for its staff, and each is taken back', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const student = await createUser();
    const cid = await createCourse(teacher);
    await addMember(cid, student, 'student');
    const scopes: McpScope[] = ['me:library', 'teacher:draft'];
    const add = async (u: TestUser, ids: string[], with_: McpScope[] = scopes) => {
      const made = await via(u, LIB, 'POST', '/me/question-sets', { title: 'One', items: [question, question] });
      const { items } = (await via(u, LIB, 'GET', `/me/question-sets/${made.body.id}`)).body;
      const body = { course_id: cid, item_ids: ids.length ? ids : [items[0]?.id], status: 'ready' };
      return via(u, with_, 'POST', `/me/question-sets/${made.body.id}/add-to-course`, body);
    };
    expect((await add(student, [])).status).toBe(403);
    expect((await add(teacher, [], LIB)).status).toBe('forbidden');
    expect((await add(teacher, [crypto.randomUUID(), crypto.randomUUID()])).status).toBe('forbidden');
    const made = await add(teacher, []);
    expect(made.body).toMatchObject({ created: 1, status: 'draft' });
    const [change] = await changes(teacher, cid);
    const draft = (made.body as unknown as { activity_ids: string[] }).activity_ids[0];
    expect(change).toMatchObject({ target: 'activity', target_id: draft, action: 'create', title: 'Why?', can_undo: true });
    // Somebody worked on the draft since: it is not deleted under them.
    const rename = async (title: string) => {
      const { rev } = (await app(teacher, `/activities/${draft}`)) as unknown as { rev: number };
      const res = await call('PUT', `/activities/${draft}`, { headers: await bearer(teacher), body: { rev, title } });
      expect(res.status).toBe(200);
    };
    await rename('Better');
    expect(await undo(teacher, change?.id)).toBe(409);
    await rename((change?.fields.find((f) => f.field === 'title')?.after as string | undefined) ?? '');
    expect(await undo(teacher, change?.id)).toBe(204);
    expect((await app(teacher, `/courses/${cid}/activities`)).results).toEqual([]);
  });
});

describe('review', () => {
  it('an answer given through a tool is listed, without a way back', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    const q = await createQuestion(lc, {}, { prompt: 'Missed?' });
    await playQuestion(lc, q);
    expect((await answer(s, q, { options: [opt(q, 'A')] })).status).toBe(200);
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    lc.staffHeaders = await bearer(lc.teacher);
    const revealed = await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    expect(revealed.status).toBe(200);
    advance(86_400_000);
    const path = `/me/review/items/${q.items[0]?.id}`;
    expect((await via(s, LIB, 'POST', path, { options: [opt(q, 'B')] })).status).toBe(200);
    expect((await changes(s))[0]).toMatchObject({ target: 'review', action: 'edit', title: 'Missed?', can_undo: false });
  });
});

describe('the study plan', () => {
  it('a deleted exam and a changed reminder come back', async () => {
    const u = await createUser();
    const h = await bearer(u);
    // The app's clock: helpers/live moves it for the whole file.
    const exam_at = now() + 7 * 86_400_000;
    const made = await (await call('POST', '/me/study-exams', { headers: h, body: { title: 'Midterm', exam_at } })).json<{ id: string }>();
    expect((await via(u, LIB, 'DELETE', `/me/study-exams/${made.id}`)).status).toBe(204);
    expect((await via(u, LIB, 'PUT', '/me/study-reminder', { hour: 8 })).status).toBe(200);
    const [reminder, deleted] = await changes(u);
    expect(deleted).toMatchObject({ target: 'study_plan', action: 'delete', title: 'Midterm', can_undo: true });
    expect(await undo(u, reminder?.id)).toBe(204);
    expect((await app(u, '/me/study-reminder')).hour).toBe(19);
    expect(await undo(u, deleted?.id)).toBe(204);
    expect((await app(u, '/me/study-plan')).events).toMatchObject([{ title: 'Midterm', at: exam_at }]);
  });
});

describe('settings', () => {
  it('a profile change and a period table are taken back', async () => {
    const u = await createUser();
    const before = await app(u, '/me');
    expect((await via(u, SET, 'PATCH', '/me', { timetable_visibility: 'public', notify_prefs: { announcement: false } })).status).toBe(200);
    const periods = [{ label: 'X', start_time: '08:00', end_time: '09:00' }];
    expect((await via(u, SET, 'PUT', '/me/periods', { periods })).status).toBe(200);
    expect((await via(u, SET, 'DELETE', '/me/periods')).status).toBe(200);
    const [reset, set, profile] = await changes(u);
    expect([reset, set, profile].map((c) => [c?.target, c?.can_undo])).toEqual([
      ['periods', true],
      ['periods', true],
      ['profile', true],
    ]);
    expect(await undo(u, reset?.id)).toBe(204);
    expect((await app(u, '/me')).periods).toEqual({ source: 'user', periods });
    expect(await undo(u, set?.id)).toBe(204);
    expect((await app(u, '/me')).periods).toEqual(before.periods);
    expect(await undo(u, profile?.id)).toBe(204);
    const after = await app(u, '/me');
    expect([after.timetable_visibility, after.notify_prefs]).toEqual([before.timetable_visibility, before.notify_prefs]);
  });

  it('changes nothing about the name or sign-in, and needs the scope', async () => {
    const u = await createUser();
    for (const body of [{ display_name: 'x' }, { username: 'taken' }, { locale: 'en', dismiss_hint: 'a' }])
      expect((await via(u, SET, 'PATCH', '/me', body)).status).toBe('forbidden');
    expect((await via(u, LIB, 'GET', '/me')).status).toBe('forbidden');
    expect((await via(u, SET, 'DELETE', '/me')).status).toBe('forbidden');
    expect((await via(u, SET, 'GET', '/me/teacher-application')).status).toBe(200);
    expect((await via(u, SET, 'GET', '/notifications')).status).toBe(200);
    expect((await via(u, SET, 'POST', '/notifications/read-all')).status).toBe(200);
    expect((await via(u, SET, 'PUT', '/notifications/preferences', { push_enabled: false })).status).toBe(200);
    const [push] = await changes(u);
    expect(await undo(u, push?.id)).toBe(204);
    expect(await app(u, '/notifications/preferences')).toEqual({ push_enabled: true });
  });
});

describe('friends and blocking', () => {
  it('a request, an acceptance and a block are listed; a block and an unblock are taken back', async () => {
    const [a, b] = await Promise.all([createUser(), createUser()]);
    const name = `amy_${a.id.slice(-8)}`.toLowerCase();
    expect((await call('PATCH', '/me', { headers: await bearer(a), body: { username: name } })).status).toBe(200);
    expect((await via(b, SOC, 'GET', `/users/@${name}`)).status).toBe(200);
    expect((await via(b, LIB, 'GET', `/users/@${name}`)).status).toBe('forbidden');
    expect((await via(b, SOC, 'POST', '/me/friends/requests', { pass: 'x' })).status).toBe('forbidden');
    expect((await via(b, SOC, 'POST', '/me/friends/requests', { username: name })).status).toBe(200);
    expect((await changes(b))[0]).toMatchObject({ target: 'friend', action: 'create', can_undo: false });
    expect((await via(a, SOC, 'POST', `/me/friends/${b.id}/accept`)).status).toBe(204);
    expect((await via(a, SOC, 'GET', `/me/friends/${b.id}/timetable`)).status).toBe(200);
    expect((await changes(a))[0]).toMatchObject({ target: 'friend', action: 'create', can_undo: true });
    expect((await via(a, SOC, 'DELETE', `/me/friends/${b.id}`)).status).toBe(204);
    expect((await changes(a))[0]).toMatchObject({ target: 'friend', action: 'delete', can_undo: false });

    expect((await via(a, SOC, 'POST', '/me/blocks', { user_id: b.id })).status).toBe(204);
    const [blocked] = await changes(a);
    expect(blocked).toMatchObject({ target: 'block', can_undo: true });
    expect(blocked?.title).not.toBe('');
    expect((await via(a, SOC, 'DELETE', `/me/blocks/${b.id}`)).status).toBe(204);
    const [unblocked] = await changes(a);
    expect(await undo(a, unblocked?.id)).toBe(204);
    expect((await app(a, '/me/blocks')).results).toHaveLength(1);
    expect(await undo(a, blocked?.id)).toBe(204);
    expect((await app(a, '/me/blocks')).results).toEqual([]);
    expect((await via(a, SOC, 'POST', '/reports', { kind: 'user', target_id: b.id, reason: 'spam' })).status).toBe(204);
  });
});
