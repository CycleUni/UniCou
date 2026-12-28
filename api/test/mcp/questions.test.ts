/** Taking questions over from a document (docs/11-mcp-server.md §5): the MCP server's own tools against the real API. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { beforeAll, describe, expect, it } from 'vitest';
import { TOOLS } from '../../../mcp-server/src/tools';
import { apiFor } from '../../../mcp-server/src/tools/api';
import { app } from '../../src/app';
import type { AiChangeJson } from '../../src/mcp/changes';
import type { McpScope } from '../../src/mcp/contract';
import { mcpGateway } from '../../src/mcp/gateway';
import { signTicket } from '../../src/mcp/ticket';
import { nowSeconds } from '../../src/lib/time';
import { call, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import { d1 } from '../pg';
import { undo, via } from './helpers';

type Json = Record<string, unknown>;
const SITE = 'https://unicou.app';
const LIB: McpScope[] = ['me:library'];
const DRAFT: McpScope[] = ['teacher:draft'];
const CONTENT: McpScope[] = ['teacher:content', 'teacher:read'];
const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 13, 73, 72, 68, 82, 1, 2, 3, 4]);

/** One tool, run as the MCP server runs it; one that asks first is agreed to. */
async function run(u: TestUser, scopes: McpScope[], name: string, args: Json): Promise<Json> {
  const tool = TOOLS.find((t) => t.name === name);
  if (tool === undefined) throw new Error(`no tool ${name}`);
  const env = testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1' });
  const at = nowSeconds();
  const ua = { authTokenVersion: 0, authCheckedAt: at * 1000 };
  const ticket = await signTicket(env, u.id, { gid: crypto.randomUUID(), scopes, tv: 0, at, st: at, ua }, at + 3600);
  const ctx = createExecutionContext();
  const api = apiFor(mcpGateway(env, ctx), ticket, scopes, undefined, SITE, Promise.resolve(true));
  try {
    const first = await tool.run(tool.input.parse(args), api);
    if (first.needs_confirmation !== true) return first;
    return await tool.run(tool.input.parse({ ...args, confirm: first.confirm }), api);
  } finally {
    await waitOnExecutionContext(ctx);
  }
}
/** Sends the file as the answer of request_picture_upload says. */
async function send(ticket: Json, bytes = PNG): Promise<Response> {
  const headers = new Headers((ticket.headers as string[]).map((h) => h.split(': ') as [string, string]));
  headers.set('Content-Length', String(bytes.byteLength));
  const ctx = createExecutionContext();
  const res = await app.fetch(new Request(String(ticket.upload_url), { method: 'PUT', headers, body: bytes }), testEnv(), ctx);
  await waitOnExecutionContext(ctx);
  return res;
}
const png = { content_type: 'image/png', size: PNG.byteLength, name: 'figure.png' };
async function picture(u: TestUser, scopes: McpScope[], purpose: string, course_id?: string): Promise<string> {
  const ticket = await run(u, scopes, 'request_picture_upload', { purpose, ...png, ...(course_id === undefined ? {} : { course_id }) });
  const res = await send(ticket);
  expect(res.status, await res.clone().text()).toBe(201);
  return String(ticket.file_id);
}
const get = async (u: TestUser, path: string) => (await call('GET', path, { headers: await bearer(u) })).json<Json>();
const changes = async (u: TestUser, course?: string) =>
  ((await get(u, `/ai-changes${course === undefined ? '' : `?course_id=${course}`}`)) as { results: AiChangeJson[] }).results;
const sections = async (u: TestUser, id: unknown) =>
  ((await get(u, `/activities/${String(id)}`)).items as Json[]).map((i) => i.section ?? null);

let teacher: TestUser, student: TestUser, stranger: TestUser;
let cid: string;
beforeAll(async () => {
  [teacher, student, stranger] = await Promise.all([createUser({ role: 'teacher' }), createUser(), createUser({ role: 'teacher' })]);
  cid = await createCourse(teacher);
  await addMember(cid, student, 'student');
});

describe('pictures', () => {
  it('a ticket stores exactly one file, for each purpose, and is written down nowhere', async () => {
    const before = [(await changes(teacher)).length, (await changes(teacher, cid)).length];
    for (const [purpose, scopes, course, stored] of [
      ['question_set', LIB, undefined, 'set_media'],
      ['course_question', DRAFT, cid, 'item_media'],
      ['course_option', ['teacher:content'], cid, 'option_media'],
    ] as [string, McpScope[], string | undefined, string][]) {
      const ticket = await run(teacher, scopes, 'request_picture_upload', { purpose, course_id: course, ...png });
      expect(ticket.upload_url).toBe(`${SITE}/api/v1/uploads/${String(ticket.file_id)}`);
      // Another file's address, another type and a second use are refused.
      const other = await run(teacher, scopes, 'request_picture_upload', { purpose, course_id: course, ...png });
      expect((await send({ ...ticket, upload_url: other.upload_url })).status).toBeGreaterThanOrEqual(400);
      const retyped = (ticket.headers as string[]).map((h) => h.replace('image/png', 'image/webp'));
      expect((await send({ ...ticket, headers: retyped })).status).toBeGreaterThanOrEqual(400);
      expect((await send(ticket)).status).toBe(201);
      expect((await send(ticket)).status).toBeGreaterThanOrEqual(400);
      const row = await d1
        .prepare('SELECT owner_id, course_id, purpose, status FROM files WHERE id = ?')
        .bind(ticket.file_id)
        .first<Json>();
      expect(row).toEqual({ owner_id: teacher.id, course_id: course ?? null, purpose: stored, status: 'committed' });
    }
    expect([(await changes(teacher)).length, (await changes(teacher, cid)).length]).toEqual(before);
  });

  it('no other purpose, no scope of another kind, and nobody but staff of the course', async () => {
    const body = { content_type: 'image/png', size: 10 };
    const ask = (u: TestUser, scopes: McpScope[], more: Json) => via(u, scopes, 'POST', '/uploads', { ...body, ...more });
    const all: McpScope[] = ['me:library', 'student:work', 'student:read', 'teacher:draft', 'teacher:content', 'teacher:grades'];
    for (const purpose of ['answer_image', 'announcement', 'assignment_submission', 'assignment_brief', 'explanation'])
      for (const u of [teacher, student]) await expect(ask(u, all, { purpose, course_id: cid }), purpose).rejects.toThrow('forbidden');
    await expect(ask(teacher, LIB, { purpose: 'item_media', course_id: cid })).rejects.toThrow('forbidden');
    await expect(ask(teacher, [...DRAFT, ...CONTENT], { purpose: 'set_media' })).rejects.toThrow('forbidden');
    await expect(ask(teacher, ['teacher:read', 'teacher:live'], { purpose: 'item_media', course_id: cid })).rejects.toThrow('forbidden');
    await expect(ask(teacher, all, { purpose: 'set_media', course_id: cid })).rejects.toThrow('forbidden');
    for (const purpose of ['item_media', 'option_media']) {
      expect((await ask(student, all, { purpose, course_id: cid })).status).toBe(403);
      expect((await ask(stranger, all, { purpose, course_id: cid })).status).toBe(404);
    }
    expect((await ask(teacher, LIB, { purpose: 'set_media', content_type: 'application/pdf' })).status).toBeGreaterThanOrEqual(400);
  });

  it('are shown in a question set and in a draft of a course, and only there', async () => {
    const [onQuestion, onOption] = [await picture(teacher, LIB, 'question_set'), await picture(teacher, LIB, 'question_set')];
    const set = await run(teacher, LIB, 'create_question_set', { title: 'Figures' });
    const choice = (question: string, option: string) => ({
      ...{ type: 'single', prompt: 'Which?', media_file_id: question },
      options: [{ label: 'a', is_correct: true, media_file_id: option }, { label: 'b' }],
    });
    await run(teacher, LIB, 'add_questions_to_set', { set_id: set.id, questions: [choice(onQuestion, onOption)] });
    const read = (await run(teacher, LIB, 'get_question_set', { set_id: set.id })).results as (Json & { options: Json[] })[];
    expect(read).toMatchObject([{ media_file_id: onQuestion, options: [{ media_file_id: onOption }, { label: 'b' }] }]);

    // An option that is renamed keeps its picture, and taking the edit back brings back what it removed.
    const [question] = read;
    const change = { id: question?.id, media_file_id: null, options: [{ ...question?.options[0], label: 'A', media_file_id: undefined }] };
    change.options.push({ label: 'c', is_correct: false } as never);
    await run(teacher, LIB, 'update_question_set', { set_id: set.id, change_questions: [JSON.parse(JSON.stringify(change))] });
    const stored = async () => (await get(teacher, `/me/question-sets/${String(set.id)}`)).items;
    expect(await stored()).toMatchObject([{ media_file_id: null, options: [{ label: 'A', media_file_id: onOption }, { label: 'c' }] }]);
    expect((await undo(teacher, (await changes(teacher))[0]?.id)).status).toBe(204);
    expect(await stored()).toMatchObject([
      { media_file_id: onQuestion, options: [{ label: 'a', media_file_id: onOption }, { label: 'b' }] },
    ]);

    const item = await picture(teacher, DRAFT, 'course_question', cid);
    const option = await picture(teacher, DRAFT, 'course_option', cid);
    const draft = await run(teacher, DRAFT, 'create_question_draft', { course_id: cid, questions: [choice(item, option)] });
    const shown = await run(teacher, CONTENT, 'get_activity', { activity_id: draft.id });
    expect(shown.items).toMatchObject([{ has_image: true, media_file_id: item, options: [{ media_file_id: option }, { label: 'b' }] }]);

    // A picture of a set is not one of the course, nor the other way round; somebody else's is nobody's.
    await expect(run(teacher, DRAFT, 'create_question_draft', { course_id: cid, questions: [choice(onQuestion, option)] })).rejects.toThrow(
      'media_file_id',
    );
    await expect(run(teacher, LIB, 'add_questions_to_set', { set_id: set.id, questions: [choice(item, onOption)] })).rejects.toThrow(
      'items.0.media_file_id: mediaNotUsable',
    );
    const theirs = await run(stranger, LIB, 'create_question_set', { title: 'Mine' });
    await expect(
      run(stranger, LIB, 'add_questions_to_set', { set_id: theirs.id, questions: [choice(onQuestion, onOption)] }),
    ).rejects.toThrow('mediaNotUsable');
  });
});

describe('a large question set', () => {
  /** About 600 bytes, as in a certification test. */
  const question = (n: number) => ({
    type: n % 5 === 0 ? 'multi' : 'single',
    chapter: n <= 150 ? '第一部分' : '第二部分',
    prompt: `${n}. 下列關於網路管理協定的敘述，何者正確？`.padEnd(70, '題'),
    options: ['甲', '乙', '丙', '丁'].map((o, i) => ({ label: `${o}${'選項'.repeat(12)}`, is_correct: i === n % 4 })),
  });
  const all = Array.from({ length: 309 }, (_, i) => question(i + 1));

  it('takes 309 questions in batches; one batch is taken back and the others stay, each still to be taken back', async () => {
    const u = await createUser();
    const set = await run(u, LIB, 'create_question_set', { title: 'TQC' });
    const batches = [all.slice(0, 100), all.slice(100, 200), all.slice(200, 300), all.slice(300)];
    const counts = [];
    for (const questions of batches) counts.push((await run(u, LIB, 'add_questions_to_set', { set_id: set.id, questions })).item_count);
    expect(counts).toEqual([100, 200, 300, 309]);

    // Read to the end in pages.
    const seen: unknown[] = [];
    let cursor: unknown;
    do {
      const page = await run(u, LIB, 'get_question_set', { set_id: set.id, limit: 50, ...(cursor ? { cursor } : {}) });
      seen.push(...(page.results as Json[]).map((q) => [q.chapter, q.prompt]));
      cursor = page.next_cursor;
    } while (cursor);
    expect(seen).toEqual(all.map((q) => [q.chapter, q.prompt]));

    const added = (await changes(u)).slice(0, 4);
    expect(added.map((c) => [c.action, c.target, c.target_id, c.title, c.can_undo])).toEqual(
      Array.from({ length: 4 }, () => ['edit', 'question_set', set.id, 'TQC', true]),
    );
    expect(added[2]?.fields).toEqual([{ field: 'item_count', before: 100, after: 200 }]);
    const kept = await d1
      .prepare('SELECT concat(before_json, after_json, undo_json, check_json) AS record FROM ai_changes WHERE id = ?')
      .bind(added[2]?.id)
      .first<{ record: string }>();
    expect(kept?.record).not.toContain('網路');
    expect(kept?.record.length).toBeLessThan(6000);

    const prompts = async () => ((await get(u, `/me/question-sets/${String(set.id)}`)).items as Json[]).map((i) => i.prompt);
    const of = (...lists: (typeof all)[]) => lists.flat().map((q) => q.prompt);
    const [first, second, third, last] = batches as [typeof all, typeof all, typeof all, typeof all];
    // A new name and practice since then are no obstacle.
    await run(u, LIB, 'update_question_set', { set_id: set.id, title: 'TQC 2' });
    expect((await undo(u, added[2]?.id)).status).toBe(204);
    expect(await prompts()).toEqual(of(first, third, last));
    expect((await undo(u, added[2]?.id)).status).toBe(409);
    expect((await undo(u, added[0]?.id)).status).toBe(204);
    expect(await prompts()).toEqual(of(first, third));
    expect(second).toHaveLength(100);
  });

  it('a full set is still read, and refuses one more', async () => {
    const u = await createUser();
    const long = (n: number) => ({ type: 'text', prompt: `${n} ${'題'.repeat(290)}` });
    const set = await run(u, LIB, 'create_question_set', { title: 'Full', questions: Array.from({ length: 200 }, (_, i) => long(i)) });
    for (const n of [200, 100])
      await run(u, LIB, 'add_questions_to_set', { set_id: set.id, questions: Array.from({ length: n }, (_, i) => long(i)) });
    const { items, bytes } = (await get(u, `/me/question-sets/${String(set.id)}`)) as { items: Json[]; bytes: number };
    const results = items.slice(0, 200).map((i) => ({ item_id: i.id, correct: true }));
    await run(u, LIB, 'save_question_set_progress', { set_id: set.id, results });
    // With the results it is more than the 512 KB a set may have.
    expect(bytes).toBeGreaterThan(512 * 1024 - 15_000);
    expect(await run(u, LIB, 'get_question_set', { set_id: set.id, cursor: '499' })).toMatchObject({ total: 500, next_cursor: null });
    await expect(run(u, LIB, 'add_questions_to_set', { set_id: set.id, questions: [long(1)] })).rejects.toThrow('tooManyItems');
  });

  it('is nobody else’s', async () => {
    const [u, other] = [await createUser(), await createUser()];
    const set = await run(u, LIB, 'create_question_set', { title: 'Mine' });
    const path = `/me/question-sets/${String(set.id)}/items`;
    expect((await via(other, LIB, 'POST', path, { items: [question(1)] })).status).toBe(404);
    await expect(via(u, CONTENT, 'POST', path, { items: [question(1)] })).rejects.toThrow('forbidden');
    await expect(via(u, LIB, 'DELETE', path, { item_ids: [crypto.randomUUID()] })).rejects.toThrow('forbidden');
  });
});

describe('the parts of an exam and a set', () => {
  const ask = (prompt: string, section?: string | null) => ({
    type: 'text',
    prompt,
    points: 1,
    ...(section === undefined ? {} : { section }),
  });
  const edit = (id: unknown, args: Json) => run(teacher, CONTENT, 'edit_questions', { activity_id: id, ...args });
  const ids = async (id: unknown) => ((await get(teacher, `/activities/${String(id)}`)).items as Json[]).map((i) => i.id);
  const takeBack = async () => {
    const res = await undo(teacher, (await changes(teacher, cid))[0]?.id);
    expect(res.status, await res.clone().text()).toBe(204);
  };

  it.each(['create_exam', 'create_question_draft'])('%s: are made, read, changed and taken back', async (name) => {
    const questions = [ask('1', '第一部分'), ask('2', '第一部分'), ask('3', '第二部分'), ask('4', null)].map((q) =>
      name === 'create_exam' ? q : { type: q.type, prompt: q.prompt, section: q.section },
    );
    const scopes = name === 'create_exam' ? CONTENT : DRAFT;
    const { id } = await run(teacher, scopes, name, { course_id: cid, title: 'Parts', questions });
    const made = ['第一部分', '第一部分', '第二部分', null];
    expect(await sections(teacher, id)).toEqual(made);
    const shown = (await run(teacher, CONTENT, 'get_activity', { activity_id: id })).items as Json[];
    expect(shown.map((i) => i.section ?? null)).toEqual(made);

    // Every heading taken away at once: nothing may put them back but taking it back.
    await edit(id, { change: (await ids(id)).map((question_id) => ({ question_id, section: null })) });
    expect(await sections(teacher, id)).toEqual([null, null, null, null]);
    await takeBack();
    expect(await sections(teacher, id)).toEqual(made);

    // Another change leaves the parts alone.
    await edit(id, { change: [{ question_id: (await ids(id))[2], prompt: 'Three' }] });
    expect(await sections(teacher, id)).toEqual(made);
  });

  it('the first heading is taken back too, and new questions join the last part', async () => {
    const questions = [ask('1'), ask('2')];
    const { id } = await run(teacher, CONTENT, 'create_exam', { course_id: cid, title: 'Plain', questions });
    const [, second] = await ids(id);
    await edit(id, { change: [{ question_id: second, section: 'B' }] });
    expect(await sections(teacher, id)).toEqual([null, 'B']);
    await takeBack();
    expect(await sections(teacher, id)).toEqual([null, null]);

    await edit(id, { change: [{ question_id: (await ids(id))[1], section: 'B' }], add: [ask('3'), ask('4', null)] });
    expect(await sections(teacher, id)).toEqual([null, 'B', 'B', null]);
  });

  it('50 ordinary questions make an exam, and more can be told apart from a fault', async () => {
    const long = (n: number) => ({
      ...{ type: 'single', points: 2, section: '第一部分', prompt: `${n}. `.padEnd(70, '題') },
      options: [0, 1, 2, 3].map((i) => ({ label: '選項'.repeat(12), is_correct: i === 0 })),
    });
    const of = (n: number) => Array.from({ length: n }, (_, i) => long(i));
    const { id } = await run(teacher, CONTENT, 'create_exam', { course_id: cid, title: 'Long', questions: of(50) });
    expect((await changes(teacher, cid))[0]).toMatchObject({ target_id: id, can_undo: true });
    await takeBack();
    await expect(run(teacher, CONTENT, 'create_exam', { course_id: cid, title: 'Longer', questions: of(100) })).rejects.toThrow(
      'Send fewer questions',
    );
  });
});
