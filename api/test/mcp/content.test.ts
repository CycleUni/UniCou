/** What a teacher prepares, through an AI tool (docs/11-mcp-server.md §4): who may, what is written down, and taking it back. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { beforeAll, describe, expect, it } from 'vitest';
import type { AiChangeJson } from '../../src/mcp/changes';
import type { McpCallInput, McpScope } from '../../src/mcp/contract';
import { mcpGateway } from '../../src/mcp/gateway';
import { signTicket } from '../../src/mcp/ticket';
import { DAY, HOUR, nowSeconds } from '../../src/lib/time';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';
import { d1 } from '../pg';

type Json = Record<string, unknown>;
type Input = Omit<McpCallInput, 'scopes'>;
const CONTENT: McpScope[] = ['teacher:content'];

async function via(u: TestUser, input: Input, scopes = CONTENT) {
  const env = testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1' });
  const at = nowSeconds();
  const ua = { authTokenVersion: 0, authCheckedAt: Date.now() };
  const ticket = await signTicket(env, u.id, { gid: crypto.randomUUID(), scopes, tv: 0, at, st: at, ua }, at + 3600);
  const ctx = createExecutionContext();
  const r = await mcpGateway(env, ctx).call(ticket, { scopes, ...input });
  await waitOnExecutionContext(ctx);
  return r.ok ? { status: r.data.status, body: (r.data.body ?? {}) as Json } : { status: r.code, body: {} as Json };
}

let teacher: TestUser, ta: TestUser, student: TestUser, stranger: TestUser;
let cid: string;
beforeAll(async () => {
  teacher = await createUser({ role: 'teacher' });
  [ta, student, stranger] = await Promise.all([createUser(), createUser(), createUser({ role: 'teacher' })]);
  cid = await createCourse(teacher);
  await addMember(cid, ta, 'ta');
  await addMember(cid, student, 'student');
});

const as = async (u: TestUser, method: string, path: string, body?: Json) =>
  call(method, path, {
    headers: { ...(await bearer(u)), 'Idempotency-Key': crypto.randomUUID() },
    ...(body === undefined ? {} : { body }),
  });
const read = async (path: string) => (await as(teacher, 'GET', path)).json<Json>();
const make = async (path: string, body: Json) => (await as(teacher, 'POST', path, body)).json<Json & { id: string }>();
const newest = async (course = cid) =>
  (await (await as(teacher, 'GET', `/ai-changes?course_id=${course}`)).json<{ results: AiChangeJson[] }>()).results[0] as AiChangeJson;
const undo = async (change: AiChangeJson) => as(teacher, 'POST', `/ai-changes/${change.id}/undo`);
/** Makes the call, expects it to work, and answers with what was written down. */
async function done(input: Input, course = cid): Promise<AiChangeJson> {
  const before = (await newest(course)) as AiChangeJson | undefined;
  const r = await via(teacher, input);
  expect([200, 201, 204], JSON.stringify(r.body)).toContain(r.status);
  const change = await newest(course);
  expect(change.id).not.toBe(before?.id);
  return change;
}
async function undone(change: AiChangeJson) {
  expect(change.can_undo).toBe(true);
  const res = await undo(change);
  expect(res.status, await res.clone().text()).toBe(204);
}

const choice = (prompt: string) => ({
  type: 'single',
  prompt,
  options: [
    { label: 'yes', is_correct: true },
    { label: 'no', misconception: 'mixes them up' },
  ],
});
const question = (body: Json = {}) => make(`/courses/${cid}/activities`, { title: 'Q', items: [choice('Is it?')], ...body });
/** Items without what every save makes anew. */
const plain = (a: Json) =>
  JSON.parse(JSON.stringify(a.items, (k, v: unknown) => (['id', 'cards', 'shown'].includes(k) ? undefined : v))) as unknown;

describe('activities', () => {
  it('an exam and a peer review are made as drafts, with teacher:content only', async () => {
    const path = `/courses/${cid}/activities`;
    const exam = {
      kind: 'exam',
      title: 'Midterm',
      status: 'ready',
      items: [{ ...choice('1+1?'), points: 5 }],
      exam: { shuffle_items: true },
    };
    expect((await via(teacher, { method: 'POST', path, body: exam }, ['teacher:draft'])).status).toBe('forbidden');
    const made = await done({ method: 'POST', path, body: exam });
    expect(made).toMatchObject({ target: 'activity', action: 'create', title: 'Midterm' });
    expect(await read(`/activities/${made.target_id}`)).toMatchObject({ kind: 'exam', status: 'draft', exam: { shuffle_items: true } });
    const peer = { kind: 'peer', title: 'Talks', peer: { mode: 'inter', criteria: [{ name: 'Clarity' }] } };
    expect((await via(ta, { method: 'POST', path, body: peer })).body).toMatchObject({ kind: 'peer', status: 'draft' });
    // Once it can be opened, the creation is not taken back by a click on an old notice.
    await as(teacher, 'PUT', `/activities/${made.target_id}`, { rev: 0, status: 'ready' });
    expect(await errCode(await undo(made))).toBe('aiChanges.errChangedSince');
  });

  it('nobody else may, whatever the scope', async () => {
    const a = await question();
    const path = `/activities/${a.id}`;
    for (const input of [
      { method: 'PUT', path, body: { rev: 0, title: 'x' } },
      { method: 'DELETE', path },
      { method: 'POST', path: `${path}/duplicate` },
      { method: 'PUT', path: `${path}/schedule`, body: { open_at: Date.now() + HOUR } },
      { method: 'PATCH', path: `/courses/${cid}`, body: { rev: 0, title: 'x' } },
      { method: 'POST', path: `/courses/${cid}/folders`, body: { name: 'x' } },
    ] as Input[]) {
      expect((await via(student, input)).status, input.path).toBe(403);
      expect((await via(stranger, input)).status, input.path).toBe(404);
      expect((await via(teacher, input, ['teacher:read', 'teacher:draft', 'teacher:students'])).status).toBe('forbidden');
    }
  });

  it('edits of every kind of question are taken back one after the other', async () => {
    const items = [
      choice('Pick'),
      {
        type: 'multi',
        prompt: 'Both',
        options: [
          { label: 'a', is_correct: true },
          { label: 'b', is_correct: true },
        ],
      },
      { type: 'text', prompt: 'Why?', max_chars: 200 },
      { type: 'image', prompt: 'Photo' },
      {
        type: 'ordering',
        prompt: 'Order',
        ordering: { steps: [{ text: 'one' }, { text: 'two' }, { text: 'three' }, { text: 'four' }], interchangeable: [0, 1] },
      },
      {
        type: 'numeric',
        prompt: 'Twice {{x}}',
        numeric: { variables: [{ name: 'x', min: 1, max: 9, step: 1, decimals: 0 }], formula: '2*x', tolerance: { mode: 'abs', value: 0 } },
      },
      { type: 'hotspot', prompt: 'Where?', hotspot: { aspect: 1.5, tolerance: 0, regions: [{ shape: 'circle', x: 0.5, y: 0.5, r: 0.1 }] } },
    ];
    const a = await question({ kind: 'set', status: 'draft', items });
    const path = `/activities/${a.id}`;
    const first = await done({ method: 'PUT', path, body: { rev: 0, items: [choice('Other')], title: 'New' } });
    expect(first.fields.map((f) => f.field).sort()).toEqual(['items', 'title']);
    const second = await done({ method: 'PUT', path, body: { rev: 1, items: [choice('Third')] } });
    // Something else was changed by hand meanwhile: no matter, and it stays.
    expect((await as(teacher, 'PUT', path, { rev: 2, tags: ['kept'] })).status).toBe(200);
    expect(await errCode(await undo(first))).toBe('aiChanges.errChangedSince');
    await undone(second);
    expect(await read(path)).toMatchObject({ title: 'New', items: [{ prompt: 'Other' }] });
    await undone(first);
    const now = await read(path);
    expect(now).toMatchObject({ title: 'Q', tags: ['kept'] });
    expect(plain(now)).toEqual(plain(a));
  });

  it('exam settings, peer criteria and the folder go back', async () => {
    const folder = await make(`/courses/${cid}/folders`, { name: 'Week 1' });
    const exam = await question({ kind: 'exam', items: [{ ...choice('1'), points: 2 }], exam: { multi_scoring: 'per_option' } });
    const e = await done({
      method: 'PUT',
      path: `/activities/${exam.id}`,
      body: { rev: 0, folder_id: folder.id, exam: { monitor: true }, duration_sec: 600 },
    });
    await undone(e);
    expect(await read(`/activities/${exam.id}`)).toMatchObject({
      ...{ folder_id: null, duration_sec: null },
      exam: { monitor: false, multi_scoring: 'per_option' },
    });
    const criteria = [{ name: 'Clarity', max_score: 3, descriptions: ['low', 'mid', 'high'] }];
    const peer = await make(`/courses/${cid}/activities`, { kind: 'peer', title: 'P', peer: { mode: 'intra', criteria } });
    const p = await done({
      method: 'PUT',
      path: `/activities/${peer.id}`,
      body: { rev: 0, peer: { mode: 'inter', criteria: [{ name: 'Other' }] } },
    });
    await undone(p);
    expect(await read(`/activities/${peer.id}`)).toMatchObject({ peer: { mode: 'intra', criteria } });
  });

  it('a schedule is set, moved and removed', async () => {
    const a = await question();
    const path = `/activities/${a.id}/schedule`;
    const [open, later] = [Date.now() + HOUR, Date.now() + 2 * HOUR];
    const times = async () => {
      const { status, scheduled_open_at, scheduled_close_at } = await read(`/activities/${a.id}`);
      return [status, scheduled_open_at, scheduled_close_at];
    };
    const set = await done({ method: 'PUT', path, body: { open_at: open } });
    expect(set).toMatchObject({ title: 'Q', target: 'activity' });
    const moved = await done({ method: 'PUT', path, body: { open_at: later, close_at: later + HOUR } });
    const removed = await done({ method: 'DELETE', path });
    expect(await times()).toEqual(['ready', null, null]);
    await undone(removed);
    expect(await times()).toEqual(['scheduled', later, later + HOUR]);
    await undone(moved);
    expect(await times()).toEqual(['scheduled', open, null]);
    await undone(set);
    expect(await times()).toEqual(['ready', null, null]);
  });

  it('tags of misconceptions, the learning settings and the question for reasons', async () => {
    const [a, b] = [await question(), await question({ title: 'Check' })];
    const path = `/activities/${a.id}`;
    const wrong = (a.items as { options: { id: string }[] }[])[0]?.options[1]?.id;
    const tagged = await done({
      method: 'PUT',
      path: `${path}/misconceptions`,
      body: { rev: 0, options: [{ option_id: wrong, misconception: null }] },
    });
    expect(await read(path)).toMatchObject({ items: [{ options: [{}, { misconception: null }] }] });
    await undone(tagged);
    expect(await read(path)).toMatchObject({ items: [{ options: [{}, { misconception: 'mixes them up' }] }] });

    const linked = await done({ method: 'PUT', path: `${path}/learning`, body: { confidence: true, transfer_activity_id: b.id } });
    // What happens to the linked question is not part of it.
    await as(teacher, 'PUT', `/activities/${b.id}`, { rev: 0, title: 'Renamed' });
    await undone(linked);
    expect(await read(`${path}/learning`)).toMatchObject({ settings: { confidence: false, transfer: null } });

    const asks = await done({ method: 'PUT', path: `${path}/reasons`, body: { enabled: true } });
    await undone(asks);
    expect(await read(`${path}/reasons`)).toMatchObject({ enabled: false });
  });

  it('copies: one is taken back by deleting it, several have to be deleted by hand', async () => {
    const a = await question();
    const twin = await done({ method: 'POST', path: `/activities/${a.id}/duplicate` });
    expect(twin.target_id).not.toBe(a.id);
    await undone(twin);
    expect((await as(teacher, 'GET', `/activities/${twin.target_id}`)).status).toBe(404);

    const other = await createCourse(teacher);
    const path = `/courses/${other}/copy-activities`;
    const one = await done({ method: 'POST', path, body: { source_course_id: cid, activity_ids: [a.id] } }, other);
    expect(one).toMatchObject({ title: 'Q', target: 'activity', action: 'create' });
    await undone(one);
    expect((await as(teacher, 'GET', `/activities/${one.target_id}`)).status).toBe(404);
    const b = await question();
    const two = await done({ method: 'POST', path, body: { source_course_id: cid, activity_ids: [a.id, b.id] } }, other);
    expect(two).toMatchObject({ can_undo: false, target_id: null });

    const id = (a.items as { id: string }[])[0]?.id;
    const picks = { method: 'POST', path: `/courses/${other}/question-picks`, body: { source_course_id: cid, item_ids: [id] } } as const;
    expect((await via(teacher, picks)).body).toMatchObject({ items: [{ prompt: 'Is it?' }] });
    expect((await newest(other)).id).toBe(two.id);
  });
});

describe('deleted and put back', () => {
  const kinds = {
    activities: () => question(),
    assignments: () => make(`/courses/${cid}/assignments`, { title: 'HW', status: 'published' }),
    folders: () => make(`/courses/${cid}/folders`, { name: 'Old' }),
  };
  it.each(Object.keys(kinds) as (keyof typeof kinds)[])('%s: by whoever may delete it, for 30 days', async (kind) => {
    const thing = await kinds[kind]();
    const path = `/${kind}/${thing.id}`;
    const restore = (u: TestUser) => as(u, 'POST', `${path}/restore`);
    expect((await restore(teacher)).status).toBe(404);
    const gone = await done({ method: 'DELETE', path });
    expect(gone).toMatchObject({ action: 'delete', title: thing.title ?? thing.name });
    expect((await restore(stranger)).status).toBe(404);
    expect((await restore(student)).status).toBe(403);
    expect((await via(ta, { method: 'POST', path: `${path}/restore` }, ['teacher:read', 'teacher:draft'])).status).toBe('forbidden');
    expect((await via(ta, { method: 'POST', path: `${path}/restore` })).status).toBe(200);
    // Written down for the course, although the path no longer led to it.
    const back = await newest();
    expect(back).toMatchObject({ action: 'create', title: gone.title, target_id: thing.id, by: { id: ta.id } });
    expect(await errCode(await undo(gone))).toBe('aiChanges.errChangedSince');
    await undone(back);
    await undone(gone);
    expect((await as(teacher, 'DELETE', path)).status).toBe(204);
    await d1
      .prepare(`UPDATE ${kind} SET deleted_at = ? WHERE id = ?`)
      .bind(Date.now() - 31 * DAY, thing.id)
      .run();
    expect((await restore(teacher)).status).toBe(404);
  });

  it.each(Object.keys(kinds) as (keyof typeof kinds)[])(
    '%s: its name is for whoever may put it back, as long as they may',
    async (kind) => {
      const thing = await kinds[kind]();
      const path = `/${kind}/${thing.id}`;
      const name = async (u: TestUser) => as(u, 'GET', `${path}/deleted`);
      expect((await name(teacher)).status).toBe(404);
      expect((await as(teacher, 'DELETE', path)).status).toBe(204);
      for (const u of [teacher, ta]) {
        const res = await name(u);
        expect(res.status).toBe(200);
        expect(res.headers.get('Cache-Control')).toBe('private, no-store');
        // The name and nothing else.
        expect(await res.json()).toEqual(kind === 'folders' ? { name: thing.name } : { title: thing.title });
      }
      expect((await name(stranger)).status).toBe(404);
      expect((await name(student)).status).toBe(403);
      expect((await as(teacher, 'GET', `/${kind}/${crypto.randomUUID()}/deleted`)).status).toBe(404);
      const tool = { method: 'GET', path: `${path}/deleted` } as const;
      expect((await via(ta, tool)).status).toBe(200);
      expect((await via(ta, tool, ['teacher:read', 'teacher:draft'])).status).toBe('forbidden');
      expect((await via(student, tool)).status).toBe(403);
      // Reading it put nothing back.
      expect((await as(teacher, 'POST', `${path}/restore`)).status).toBe(200);
      expect((await name(teacher)).status).toBe(404);
      await d1
        .prepare(`UPDATE ${kind} SET deleted_at = ? WHERE id = ?`)
        .bind(Date.now() - 31 * DAY, thing.id)
        .run();
      expect((await name(teacher)).status).toBe(404);
    },
  );

  it('a deleted activity without a title of its own is named in the language of who asks', async () => {
    const a = await question();
    await d1.prepare(`UPDATE activities SET title = '未命名題目', title_kind = 'untitled' WHERE id = ?`).bind(a.id).run();
    expect((await as(teacher, 'DELETE', `/activities/${a.id}`)).status).toBe(204);
    await d1.prepare(`UPDATE users SET locale = 'en' WHERE id = ?`).bind(ta.id).run();
    const name = async (u: TestUser) => (await as(u, 'GET', `/activities/${a.id}/deleted`)).json<Json>();
    expect(await name(teacher)).toEqual({ title: '未命名題目' });
    expect((await name(ta)).title).not.toBe('未命名題目');
  });

  it('a scheduled activity comes back unscheduled', async () => {
    const a = await question();
    const path = `/activities/${a.id}`;
    await as(teacher, 'PUT', `${path}/schedule`, { open_at: Date.now() + HOUR });
    await undone(await done({ method: 'DELETE', path }));
    expect(await read(path)).toMatchObject({ status: 'ready', scheduled_open_at: null, scheduled_close_at: null });
  });

  it('a closed one comes back with its answers and counts in the statistics again', async () => {
    const a = await question();
    const path = `/activities/${a.id}`;
    const { id: item, options } = (a.items as { id: string; options: { id: string }[] }[])[0] ?? { id: '', options: [] };
    expect((await as(teacher, 'POST', `${path}/open`, {})).status).toBe(200);
    expect((await as(student, 'POST', `${path}/responses`, { item_id: item, answer: { options: [options[0]?.id] } })).status).toBeLessThan(
      300,
    );
    expect((await as(teacher, 'POST', `${path}/close`, {})).status).toBeLessThan(300);
    await expect.poll(async () => (await read(path)).status, { timeout: 10_000 }).toBe('closed');
    const rev = async () => d1.prepare('SELECT stats_rev FROM courses WHERE id = ?').bind(cid).first<number>('stats_rev');
    const before = Number(await rev());
    await undone(await done({ method: 'DELETE', path }));
    expect(Number(await rev())).toBe(before + 2);
    expect(await read(path)).toMatchObject({ status: 'closed', response_count: 1 });
  });

  it('an assignment is newer than its deletion; a dated folder gives way to the one made since', async () => {
    const hw = await kinds.assignments();
    await undone(await done({ method: 'DELETE', path: `/assignments/${hw.id}` }));
    const listed = (await read(`/courses/${cid}/assignments`)).results as Json[];
    expect(listed.find((r) => r.id === hw.id)).toMatchObject({ rev: Number(hw.rev) + 2, stored_status: 'published' });

    const [old, since] = [await kinds.folders(), await kinds.folders()];
    const dated = (id: unknown) => d1.prepare(`UPDATE folders SET auto_date = '2026-09-01' WHERE id = ?`).bind(id).run();
    await dated(old.id);
    const gone = await done({ method: 'DELETE', path: `/folders/${old.id}` });
    await dated(since.id);
    await undone(gone);
    expect(await d1.prepare('SELECT auto_date FROM folders WHERE id = ?').bind(old.id).first('auto_date')).toBeNull();
  });
});

describe('assignments and folders', () => {
  it('an edit, publishing and a new due date are taken back', async () => {
    const hw = await make(`/courses/${cid}/assignments`, { title: 'HW', body: 'p. 1' });
    const path = `/assignments/${hw.id}`;
    const now = async () => ((await read(`/courses/${cid}/assignments`)).results as Json[]).find((r) => r.id === hw.id);
    const edited = await done({ method: 'PATCH', path, body: { rev: 0, body: 'p. 2', max_score: 10 } });
    const shown = await done({ method: 'PATCH', path, body: { rev: 1, status: 'published', due_at: Date.now() + DAY } });
    expect(shown).toMatchObject({ title: 'HW', target_id: hw.id });
    // Being due closes it by itself, which is no change of anybody's.
    await undone(shown);
    expect(await now()).toMatchObject({ stored_status: 'draft', due_at: null, body: 'p. 2' });
    await undone(edited);
    expect(await now()).toMatchObject({ body: 'p. 1', max_score: null });
    expect((await via(teacher, { method: 'PATCH', path, body: { rev: 4, scores_released: true } })).status).toBe('forbidden');
  });

  it('feedback first: on, another deadline, off', async () => {
    const hw = await make(`/courses/${cid}/assignments`, { title: 'Essay', status: 'published', max_score: 10 });
    const path = `/assignments/${hw.id}/feedback-first`;
    const until = Date.now() + 3 * DAY;
    const t = Date.now();
    await d1
      .prepare('INSERT INTO assignment_reveals (assignment_id, until_at, allow_revision, enabled_by, created_at) VALUES (?, ?, 0, ?, ?)')
      .bind(hw.id, until, teacher.id, t)
      .run();
    const longer = await done({ method: 'PUT', path, body: { until: until + DAY, allow_revision: true } });
    await undone(longer);
    expect(await read(path)).toMatchObject({ enabled: true, until, allow_revision: false });
    expect((await done({ method: 'DELETE', path })).fields).toContainEqual({ field: 'enabled', before: true, after: false });
  });

  it('folders are made, renamed and moved', async () => {
    const made = await done({ method: 'POST', path: `/courses/${cid}/folders`, body: { name: 'Week 9' } });
    const path = `/folders/${made.target_id}`;
    const renamed = await done({ method: 'PATCH', path, body: { name: 'Week 10', sort: 3 } });
    expect(renamed).toMatchObject({ title: 'Week 10', target: 'folder' });
    await undone(renamed);
    await undone(made);
    const { results } = (await read(`/courses/${cid}/folders`)) as { results: Json[] };
    expect(results.some((f) => f.id === made.target_id)).toBe(false);
  });
});

describe('the course', () => {
  const PERIODS = [
    { label: 'A', start_time: '08:00', end_time: '08:50' },
    { label: 'B', start_time: '09:00', end_time: '09:50' },
  ];
  it('settings, meetings, periods and the archive go back; the dates do not', async () => {
    const id = await createCourse(teacher);
    const path = `/courses/${id}`;
    const was = await read(path);
    const edited = await done({ method: 'PATCH', path, body: { rev: was.rev, title: 'New name', visible_to_students: false } }, id);
    const met = await done(
      { method: 'PUT', path: `${path}/meetings`, body: { meetings: [{ weekday: 1, period_from: 0, period_to: 1 }] } },
      id,
    );
    const timed = await done({ method: 'PUT', path: `${path}/periods`, body: { periods: PERIODS } }, id);
    expect((await via(teacher, { method: 'PUT', path: `${path}/periods`, body: { periods: PERIODS, meetings: [] } })).status).toBe(
      'forbidden',
    );
    const none = await done({ method: 'PUT', path: `${path}/meetings`, body: { meetings: [] } }, id);
    await undone(none);
    await undone(timed);
    await undone(met);
    await undone(edited);
    const now = await read(path);
    expect(now).toMatchObject({ title: was.title, visible_to_students: true, meetings: [], periods: was.periods });

    const dated = await done({ method: 'PATCH', path, body: { rev: now.rev, date_mode: 'open' } }, id);
    expect(dated.can_undo).toBe(false);

    const archived = await done({ method: 'POST', path: `${path}/archive` }, id);
    await undone(archived);
    expect((await read(path)).archived_at).toBeNull();
  });

  it('a new course and a copy belong to the new course', async () => {
    const made = await via(teacher, { method: 'POST', path: '/courses', body: { title: 'Brand new' } });
    expect(made.status).toBe(201);
    expect(await newest(String(made.body.id))).toMatchObject({ title: 'Brand new', action: 'create', target: 'course', can_undo: false });
    expect((await via(student, { method: 'POST', path: '/courses', body: { title: 'x' } })).status).toBe(403);

    const idempotencyKey = crypto.randomUUID();
    const input = { method: 'POST', path: `/courses/${cid}/copy`, body: { title: 'Next year' }, idempotencyKey } as const;
    let copy = await via(teacher, input);
    while (copy.status === 202) copy = await via(teacher, input);
    const id = String((copy.body.course as Json).id);
    expect(await newest(id)).toMatchObject({ title: 'Next year', target_id: id, can_undo: false });
  });
});
