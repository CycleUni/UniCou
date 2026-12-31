/** The tools for what a teacher prepares: what they send, and what they say first. */
import { describe, expect, it } from 'vitest';
import { MCP_ALL_SCOPES, type McpCallInput, type McpGatewayRpc } from '../../api/src/mcp/contract';
import { TOOLS } from '../src/tools';
import { apiFor, Computing } from '../src/tools/api';
import type { Row } from '../src/tools/shape';

const ID = '3f0c1a52-6d6e-4b8a-9a53-0f3f5a0c7e11';
const [A, B, C, FILE] = [4, 5, 6, 7].map((n) => `${ID.slice(0, -1)}${n}`) as [string, string, string, string];

function fakeApi(answer: (input: McpCallInput) => unknown, status: (input: McpCallInput) => number = () => 200) {
  const calls: McpCallInput[] = [];
  const gateway = {
    call: (_ticket: string, input: McpCallInput) => {
      calls.push(input);
      return Promise.resolve({ ok: true, data: { status: status(input), body: answer(input) } });
    },
  } as unknown as McpGatewayRpc;
  return {
    calls,
    writes: () => calls.filter((c) => c.method !== 'GET'),
    api: apiFor(gateway, 'ticket', MCP_ALL_SCOPES, undefined, 'https://unicou.app', Promise.resolve(true)),
  };
}
type Api = ReturnType<typeof fakeApi>['api'];
const tool = (name: string) => {
  const found = TOOLS.find((t) => t.name === name);
  if (!found) throw new Error(`no tool ${name}`);
  return found;
};
const run = (name: string, args: Row, api: Api) => tool(name).run(tool(name).input.parse(args), api);
/** Asks first, then does it; answers with what was said. */
async function agreed(name: string, args: Row, api: Api) {
  const first = await run(name, args, api);
  expect(first.needs_confirmation, name).toBe(true);
  const result = await run(name, { ...args, confirm: first.confirm }, api);
  return { will: first.will as Row, result };
}

const single = { type: 'single', prompt: 'Is it?', options: [{ label: 'yes', is_correct: true }, { label: 'no' }] };
const stored = {
  id: ID,
  kind: 'exam',
  title: 'Midterm',
  status: 'draft',
  run_no: 1,
  rev: 7,
  exam: { shuffle_items: true, monitor: false },
  public_code: 'SECRET',
  items: [
    {
      ...{ id: A, type: 'single', prompt: 'One', max_chars: null, points: 2, media_file_id: FILE, cards: [] },
      options: [
        { id: A, label: 'yes', is_correct: true, media_file_id: FILE, misconception: null },
        { id: B, label: 'no', is_correct: false, media_file_id: null, misconception: 'mixes up' },
      ],
    },
    {
      id: B,
      type: 'text',
      prompt: 'Two',
      max_chars: 100,
      points: 3,
      correct_text: 'x',
      teacher_note: 'why',
      media_file_id: null,
      options: [],
    },
    { id: C, type: 'text', prompt: 'Three', max_chars: null, points: 1, media_file_id: null, options: [] },
  ],
};
const teaching = (body: Row = stored) => fakeApi(() => body);

describe('activities', () => {
  it('an exam is a draft, with its settings and every kind of question', async () => {
    const { api, writes } = teaching();
    const questions = [
      { ...single, points: 2, draw_group: 'a' },
      { type: 'text', prompt: 'Why?', points: 1, accepted_answers: ['a', 'b'] },
      { type: 'numeric', prompt: '2+2', points: 1, numeric: { formula: '4' } },
    ];
    const args = { course_id: ID, title: 'Final', duration_minutes: 90, settings: { draw_groups: [{ key: 'a', pick: 1 }] }, questions };
    const made = await run('create_exam', { ...args, status: 'ready' }, api);
    expect(writes()[0]?.body).toMatchObject({
      ...{ kind: 'exam', status: 'draft', title: 'Final', duration_sec: 5400, exam: { draw_groups: [{ key: 'a', pick: 1 }] } },
      items: [
        { type: 'single', points: 2, draw_group: 'a' },
        { type: 'text', correct_text: 'a\nb' },
        { type: 'numeric', numeric: { formula: '4', variables: [], tolerance: { mode: 'abs', value: 0 } } },
      ],
    });
    expect(JSON.stringify(made)).not.toContain('SECRET');
    const { input } = tool('create_exam');
    for (const q of [
      { type: 'single', prompt: 'x' },
      { type: 'numeric', prompt: 'x' },
      { type: 'ordering', prompt: 'x' },
    ])
      expect(input.safeParse({ ...args, questions: [q] }).success, q.type).toBe(false);
  });

  it('only what is given changes; exam settings and criteria are completed from what is there', async () => {
    const { api, writes } = teaching();
    await run('update_activity', { activity_id: ID, title: 'New', duration_minutes: null, exam_settings: { monitor: true } }, api);
    expect(writes()[0]?.body).toEqual({ rev: 7, title: 'New', duration_sec: null, exam: { shuffle_items: true, monitor: true } });
    const peer = teaching({ rev: 1, peer: { mode: 'intra', criteria: [{ name: 'Old' }] } });
    await run('update_activity', { activity_id: ID, peer_mode: 'inter' }, peer.api);
    expect(peer.writes()[0]?.body).toEqual({ rev: 1, peer: { mode: 'inter', criteria: [{ name: 'Old' }] } });
  });

  it('questions are changed one by one, and the rest goes back with its pictures', async () => {
    const { api, writes } = teaching();
    const change = [
      { question_id: A, prompt: 'First', options: [{ label: 'no' }, { label: 'yes', is_correct: true }, { label: 'maybe' }] },
    ];
    const { will } = await agreed('edit_questions', { activity_id: ID, change, remove: [C], add: [single], order: [B, A] }, api);
    expect(writes()).toHaveLength(1);
    expect(writes()[0]?.body).toEqual({
      rev: 7,
      items: [
        { type: 'text', prompt: 'Two', max_chars: 100, points: 3, correct_text: 'x', teacher_note: 'why', section: null, options: [] },
        {
          ...{ type: 'single', prompt: 'First', points: 2, media_file_id: FILE, section: null },
          options: [
            { label: 'no', is_correct: false, media_file_id: null, misconception: 'mixes up' },
            { label: 'yes', is_correct: true, media_file_id: FILE, misconception: null },
            { label: 'maybe', is_correct: false, media_file_id: null, misconception: null },
          ],
        },
        {
          type: 'single',
          prompt: 'Is it?',
          section: null,
          options: [
            { label: 'yes', is_correct: true },
            { label: 'no', is_correct: false },
          ],
        },
      ],
    });
    expect(will).toMatchObject({ activity: 'Midterm', questions_now: 3, questions_after: 3 });
    expect((will.new_or_changed as Row[]).map((q) => q.prompt)).toEqual(['First', 'Is it?']);
    expect((will.removed_or_replaced as Row[]).map((q) => q.prompt)).toEqual(['One', 'Three']);
    expect(will.undo).toContain('30 days');
    expect(JSON.stringify(will)).not.toContain(FILE);
  });

  it('says when pictures go, when it is too large to be taken back, and that played questions stay', async () => {
    const lose = await run(
      'edit_questions',
      { activity_id: ID, change: [{ question_id: A, options: single.options.map((o) => ({ ...o, label: `${o.label}!` })) }] },
      teaching().api,
    );
    expect(lose.will).toMatchObject({ pictures_removed: 1 });
    const long = { ...stored, items: Array.from({ length: 20 }, () => ({ ...stored.items[1], prompt: '題'.repeat(1000) })) };
    const large = await run('edit_questions', { activity_id: ID, add: [single] }, teaching(long).api);
    expect((large.will as Row).undo).toContain('CANNOT');
    for (const now of [{ status: 'closed' }, { status: 'open' }, { status: 'ready', run_no: 2 }, { status: 'scheduled' }]) {
      const { api, writes } = teaching({ ...stored, ...now });
      await expect(run('edit_questions', { activity_id: ID, add: [single] }, api)).rejects.toThrow(/Duplicate|schedule/);
      expect(writes()).toEqual([]);
    }
    await expect(run('edit_questions', { activity_id: ID, remove: [ID] }, teaching().api)).rejects.toThrow('get_activity');
    await expect(run('edit_questions', { activity_id: ID, remove: [C], order: [A, B, C] }, teaching().api)).rejects.toThrow('order');
  });

  it('questions of another course are copied first, then put at the end', async () => {
    const picked = {
      items: [{ type: 'text', prompt: 'Taken', points: null, media_file_id: FILE, options: [], source: { course_id: ID } }],
    };
    const { api, writes } = fakeApi(({ path }) => (path.endsWith('/question-picks') ? picked : stored));
    const args = { course_id: ID, activity_id: ID, source_course_id: A, question_ids: [B], points: 4 };
    await agreed('add_questions_from_course', args, api);
    expect(writes().map((c) => c.method)).toEqual(['POST', 'PUT']);
    const items = writes()[1]?.body?.items as Row[];
    expect(items).toHaveLength(4);
    expect(items[3]).toEqual({ type: 'text', prompt: 'Taken', points: 4, media_file_id: FILE, section: null, options: [] });
  });

  it('the part is said of every question of an exam or a set, and a picture is given, kept or taken away', async () => {
    const heading = (items: unknown) => (items as Row[]).map((i) => i.section);
    const headed = { ...stored, items: stored.items.map((i, n) => (n === 0 ? i : { ...i, section: '第二部分' })) };
    const sent = async (args: Row, name = 'edit_questions') => {
      const { api, writes } = teaching(headed);
      const { will } = await agreed(name, { activity_id: ID, ...args }, api);
      return { will, items: writes().at(-1)?.body?.items as Row[] };
    };
    const add = [single, { ...single, section: null }, { ...single, section: '第三部分', media_file_id: FILE }];
    const added = await sent({ add });
    expect(heading(added.items)).toEqual([null, '第二部分', '第二部分', '第二部分', null, '第三部分']);
    expect(added.items[5]).toMatchObject({ media_file_id: FILE });
    expect((added.will.new_or_changed as Row[]).at(-1)).toMatchObject({ section: '第三部分', has_image: true });
    const next = await sent({ add: [{ ...single, section: '第三部分' }, single] });
    expect(heading(next.items)).toEqual([null, '第二部分', '第二部分', '第三部分', '第三部分']);
    const change = [B, C].map((question_id) => ({ question_id, section: null }));
    expect(heading((await sent({ change })).items)).toEqual([null, null, null]);

    const options = [
      { label: 'yes', is_correct: true, media_file_id: null },
      { label: 'no', media_file_id: FILE },
    ];
    const { items, will } = await sent({ change: [{ question_id: A, media_file_id: null, options }] });
    expect(items[0]).toMatchObject({ media_file_id: null, options: [{ media_file_id: null }, { media_file_id: FILE }] });
    expect(will.pictures_removed).toBe(1);

    const picks = { course_id: ID, source_course_id: A, question_ids: [B] };
    const from = async (args: Row) => {
      const { api, writes } = fakeApi(({ path }) => (path.endsWith('/question-picks') ? { items: [stored.items[1]] } : headed));
      await agreed('add_questions_from_course', { activity_id: ID, ...picks, ...args }, api);
      return heading(writes().at(-1)?.body?.items).at(-1);
    };
    expect([await from({}), await from({ section: null }), await from({ section: 'X' })]).toEqual(['第二部分', null, 'X']);

    // A single question has no parts, unless one is asked for.
    const plain = teaching({ ...stored, kind: 'question', items: [stored.items[1]] });
    await agreed('edit_questions', { activity_id: ID, change: [{ question_id: B, prompt: 'x' }] }, plain.api);
    expect((plain.writes()[0]?.body?.items as Row[])[0]).not.toHaveProperty('section');
    const draft = async (questions: Row[]) => {
      const { api, writes } = teaching();
      await run('create_question_draft', { course_id: ID, questions }, api);
      return [writes()[0]?.body?.kind, heading(writes()[0]?.body?.items)];
    };
    expect(await draft([single])).toEqual(['question', [undefined]]);
    expect(await draft([{ ...single, section: 'P' }])).toEqual(['set', ['P']]);
    expect(await draft([{ ...single, section: 'P' }, single])).toEqual(['set', ['P', null]]);
  });

  it('reading shows the picture and the part of a question', async () => {
    const { items } = await run(
      'get_activity',
      { activity_id: ID },
      teaching({ ...stored, items: [{ ...stored.items[0], section: 'P' }] }).api,
    );
    expect(items).toMatchObject([
      { section: 'P', has_image: true, media_file_id: FILE, options: [{ media_file_id: FILE }, { label: 'no' }] },
    ]);
    expect((items as { options: Row[] }[])[0]?.options[1]).not.toHaveProperty('media_file_id');
  });

  it('a schedule is set or removed after asking, and says when the class hears of it', async () => {
    const { api, writes } = teaching({ ...stored, status: 'scheduled', scheduled_open_at: 1 });
    const { will } = await agreed('schedule_activity', { activity_id: ID, open_at: '2026-09-14T09:00:00+08:00' }, api);
    expect(will.action).toContain('notification cannot be taken back');
    expect(writes()[0]).toMatchObject({ method: 'PUT', body: { open_at: Date.UTC(2026, 8, 14, 1), close_at: null } });
    await agreed('schedule_activity', { activity_id: ID, open_at: null }, api);
    expect(writes()[1]).toMatchObject({ method: 'DELETE', path: `/activities/${ID}/schedule` });
  });

  it('deleting names what never comes back, and refuses an open one', async () => {
    const played = teaching({ ...stored, status: 'closed', response_count: 12 });
    const { will } = await agreed('delete_activity', { activity_id: ID }, played.api);
    expect(will).toMatchObject({ title: 'Midterm', response_count: 12 });
    expect(will.never_comes_back).toContain('guests');
    expect(((await run('delete_activity', { activity_id: ID }, teaching().api)).will as Row).never_comes_back).toBeUndefined();
    await expect(run('delete_activity', { activity_id: ID }, teaching({ status: 'open' }).api)).rejects.toThrow('Close it');
  });

  it('learning settings go to the call they belong to', async () => {
    const { api, writes } = teaching({ status: 'open' });
    const { will } = await agreed('update_learning_settings', { activity_id: ID, ask_reason: true }, api);
    expect(will.action).toContain('answering it now');
    expect(writes().map((c) => [c.path, c.body])).toEqual([[`/activities/${ID}/reasons`, { enabled: true }]]);
    await agreed('update_learning_settings', { activity_id: ID, transfer_activity_id: null }, api);
    expect(writes()[1]).toMatchObject({ path: `/activities/${ID}/learning`, body: { transfer_activity_id: null } });
  });
});

describe('assignments and folders', () => {
  const homework = (row: Row) =>
    fakeApi(({ method }) => (method === 'GET' ? { results: [{ id: ID, title: 'HW', rev: 3, ...row }] } : { id: ID }));
  const args = { course_id: ID, assignment_id: ID };
  it('say who will notice a change', async () => {
    const say = async (row: Row, changes: Row) =>
      ((await run('update_assignment', { ...args, ...changes }, homework(row).api)).will as Row).action;
    const due = { due_at: '2026-09-14T09:00:00+08:00' };
    expect(await say({ stored_status: 'draft' }, { status: 'published' })).toContain('whole class is notified');
    expect(await say({ stored_status: 'draft' }, due)).toContain('stays a draft');
    expect(await say({ stored_status: 'published', status: 'closed' }, due)).toContain('new due date');
    expect(await say({ stored_status: 'published' }, { title: 'x' })).toBe('Students see the change at once.');
    expect(await say({ stored_status: 'published' }, { status: 'draft' })).toContain('disappears');
  });

  it('send only what changes', async () => {
    const { api, writes } = homework({ stored_status: 'draft' });
    await agreed('update_assignment', { ...args, status: 'published', due_at: null, scores_released: true }, api);
    expect(writes()[0]?.body).toEqual({ rev: 3, status: 'published', due_at: null });
    await expect(run('update_assignment', { ...args, assignment_id: A, title: 'x' }, api)).rejects.toThrow('list_assignments');
  });

  it('feedback first never names students', async () => {
    const answer = { enabled: true, until: 1, counts: { students: 1 }, results: [{ display_name: 'WHO' }] };
    const { api, writes } = fakeApi(() => answer);
    expect(JSON.stringify(await run('get_feedback_first', { assignment_id: ID }, api))).not.toContain('WHO');
    const { will, result } = await agreed('set_feedback_first', { assignment_id: ID, until: '2026-09-14T09:00:00+08:00' }, api);
    expect(JSON.stringify([will, result])).not.toContain('WHO');
    await agreed('set_feedback_first', { assignment_id: ID, until: null }, api);
    expect(writes().map((c) => c.method)).toEqual(['PUT', 'DELETE']);
  });

  it('what was deleted is put back by its id', async () => {
    const { api, writes } = fakeApi(() => ({ id: ID }));
    for (const what of ['activity', 'assignment', 'folder']) await agreed('restore_deleted', { what, id: ID }, api);
    expect(writes().map((c) => c.path)).toEqual(['activities', 'assignments', 'folders'].map((k) => `/${k}/${ID}/restore`));
  });
});

describe('the course', () => {
  const periods = {
    source: 'school',
    periods: ['1', '2', 'A'].map((label, i) => ({ label, start_time: `1${i}:00`, end_time: `1${i}:50` })),
  };
  const course = { id: ID, title: 'Calculus', rev: 5, join_code: 'ABC123', periods, meetings: [], student_count: 40 };

  it('class times go by names of days and labels of periods', async () => {
    const { api, writes } = fakeApi(() => course);
    const meetings = [{ weekday: 'Monday', from_period: '2', to_period: 'A', location: 'R1' }];
    const { will } = await agreed('set_course_meetings', { course_id: ID, meetings }, api);
    expect(will).toMatchObject({ course: 'Calculus', after: [{ start_time: '11:00', end_time: '12:50' }] });
    expect(writes()[0]?.body).toEqual({ meetings: [{ weekday: 1, period_from: 1, period_to: 2, location: 'R1' }] });
    const wrong = { course_id: ID, meetings: [{ weekday: 'Monday', from_period: '9' }] };
    await expect(run('set_course_meetings', wrong, api)).rejects.toThrow('The periods are: 1, 2, A.');
  });

  it('settings, periods and the archive say what it means and never show the join code', async () => {
    const { api, writes } = fakeApi(() => course);
    const hidden = await agreed('update_course', { course_id: ID, visible_to_students: false }, api);
    expect(hidden.will).toMatchObject({ undo: expect.stringContaining('30 days') as string, students: expect.any(String) as string });
    const dated = await agreed('update_course', { course_id: ID, date_mode: 'open' }, api);
    expect(dated.will.undo).toContain('CANNOT');
    await agreed('set_course_periods', { course_id: ID, periods: null }, api);
    const archived = await agreed('archive_course', { course_id: ID, archived: true }, api);
    expect(writes().map((c) => [c.method, c.path.split('/')[3] ?? '', c.body])).toEqual([
      ['PATCH', '', { rev: 5, visible_to_students: false }],
      ['PATCH', '', { rev: 5, date_mode: 'open' }],
      ['DELETE', 'periods', undefined],
      ['POST', 'archive', undefined],
    ]);
    expect(JSON.stringify([hidden, dated, archived])).not.toContain('ABC123');
  });

  it('a copy that takes several calls goes on with the same key, another copy gets its own', async () => {
    let posts = 0;
    const { api, writes } = fakeApi(
      () => ({ title: 'Calculus', course: { id: A, title: 'Next', join_code: 'ABC123' }, copied: { activities: 2 } }),
      ({ method }) => (method === 'POST' && ++posts === 1 ? 202 : 200),
    );
    const args = { course_id: ID, title: 'Next' };
    const { confirm } = await run('copy_course', args, api);
    await expect(run('copy_course', { ...args, confirm }, api)).rejects.toBeInstanceOf(Computing);
    expect(await run('copy_course', { ...args, confirm }, api)).toEqual({ course: { id: A, title: 'Next' }, copied: { activities: 2 } });
    await agreed('copy_course', { ...args, title: 'Other' }, api);
    const keys = writes().map((c) => c.idempotencyKey);
    expect(keys[0]).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-8[0-9a-f]{3}-[0-9a-f]{12}$/);
    expect(keys[1]).toBe(keys[0]);
    expect(keys[2]).not.toBe(keys[0]);
  });
});
