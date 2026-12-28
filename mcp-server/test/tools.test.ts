import { describe, expect, it } from 'vitest';
import { z } from 'zod';
import { MCP_ALL_SCOPES, type McpCallInput, type McpGatewayRpc } from '../../api/src/mcp/contract';
import design from '../../docs/11-mcp-server.md?raw';
import { TOOLS } from '../src/tools';
import { apiFor, Computing, failure } from '../src/tools/api';
import { AskPerson } from '../src/tools/person';
import { MAX_BYTES, readable, render, taipei, type Row } from '../src/tools/shape';

const ID = '3f0c1a52-6d6e-4b8a-9a53-0f3f5a0c7e11';

type Answer = (input: McpCallInput) => { status: number; body: unknown };

/** The API, answered by a function; `calls` is what the tools asked it. */
function fakeApi(answer: Answer = () => ({ status: 200, body: {} }), scopes: readonly string[] = MCP_ALL_SCOPES) {
  const calls: McpCallInput[] = [];
  const gateway = {
    call: (_ticket: string, input: McpCallInput) => {
      calls.push(input);
      return Promise.resolve({ ok: true, data: answer(input) });
    },
  } as unknown as McpGatewayRpc;
  return { calls, api: apiFor(gateway, 'ticket', scopes, undefined, 'https://unicou.app', Promise.resolve(true)) };
}

function tool(name: string) {
  const found = TOOLS.find((t) => t.name === name);
  if (!found) throw new Error(`no tool ${name}`);
  return found;
}
/** As the SDK does: parse with the schema, then run. */
const run = (name: string, args: Row, api: ReturnType<typeof fakeApi>['api']) => tool(name).run(tool(name).input.parse(args), api);
/** The same, with what a tool that asks first wants to hear. */
async function runConfirmed(name: string, args: Row, api: ReturnType<typeof fakeApi>['api']) {
  const first = await run(name, args, api);
  return first.needs_confirmation === true ? run(name, { ...args, confirm: first.confirm }, api) : first;
}

/** Enough of an answer for the tools that look something up before they write. */
/** What the tools of someone's own things look up. */
const OWN = {
  items: [{ id: ID, item_id: ID, options: [{ id: ID, label: 'a' }] }],
  events: [{ id: ID, kind: 'exam' }],
  friends: [{ user_id: ID }],
  incoming: [{ user_id: ID }],
  results: [{ user_id: ID, id: ID }],
  shared: true,
  rev: 0,
};
const ANSWER: Answer = ({ path }) => ({
  status: 200,
  body: {
    id: ID,
    course_id: ID,
    qa: { questions: [{ id: ID }] },
    entries: [{ id: ID }],
    periods: { periods: [{ label: '1' }] },
    replies: [{ id: ID }],
    notice: { level: 'info' },
    results: ['ta', 'teacher'].map((level) => ({ id: ID, user_id: ID, response_id: ID, level })),
    groups: [{ id: ID }],
    ungrouped: [{ user_id: ID }],
    students: [{ user_id: ID }],
    ...(/^\/(me\/(question-sets|review|study-plan|friends|blocks)|schools)/.test(path) ? OWN : {}),
  },
});
/** Enough arguments for every tool; those a tool does not know are dropped by its schema. */
const ARGS: Row = {
  user_ids: [ID],
  alert_id: ID,
  group_id: ID,
  group_count: 2,
  grades: [{ user_id: ID, score: 1 }],
  how: 'full_credit',
  weights: { exam: 100 },
  message: 'M',
  decision: 'confirmed',
  students: [{ email: 'a@school.edu' }],
  auditing: true,
  student_no: 'B1',
  released: true,
  id: ID,
  weekday: 'Monday',
  from_period: '1',
  course_id: ID,
  activity_id: ID,
  assignment_id: ID,
  announcement_id: ID,
  title: 'T',
  body: 'B',
  exam_at: '2026-09-14T09:00:00+08:00',
  questions: [{ type: 'text', prompt: 'Why?' }],
  discussion_id: ID,
  reply_id: ID,
  student_id: ID,
  open: true,
  code: 'ABC123',
  point: 'P',
  note: 'N',
  set_id: ID,
  item_id: ID,
  item_ids: [ID],
  option_ids: [ID],
  exam_id: ID,
  user_id: ID,
  notification_id: ID,
  target_id: ID,
  username: 'amy',
  target_kind: 'user',
  reason: 'spam',
  locale: 'en',
  push_enabled: true,
  timetable_visibility: 'private',
  school_id: ID,
  periods: [{ label: '1', start_time: '08:00', end_time: '09:00' }],
  results: [{ item_id: ID, correct: true }],
  application_id: ID,
  report_id: ID,
  name: 'S',
  suspended: true,
  archived: true,
  email: 't@example.edu',
  message_zh: '公告',
  source_course_id: ID,
  folder_id: ID,
  activity_ids: [ID],
  question_ids: [ID],
  criteria: [{ name: 'Clarity' }],
  options: [{ option_id: ID, misconception: null }],
  open_at: '2026-09-14T09:00:00+08:00',
  until: '2026-09-14T09:00:00+08:00',
  confidence: true,
  ask_reason: true,
  what: 'folder',
  meetings: [{ weekday: 'Monday', from_period: '1' }],
  student_ids: [ID],
  question_id: ID,
  session_id: ID,
  show_names: true,
  answered: true,
  turn_on: true,
  auto_open: true,
  attendance_status: 'late',
  window_reason: 'other',
  extra_minutes: 10,
  start_date: '2026-09-14',
  end_date: '2026-09-21',
  weekdays: ['Monday'],
  time_of_day: '08:10',
  purpose: 'course_question',
  content_type: 'image/png',
  size: 1,
};

/** The `| tool | scope | API |` rows of docs/11 §4. A tool for two roles names a scope of each. */
function documented() {
  const section = design.split(/^## /m).find((part) => part.startsWith('4.')) ?? '';
  return [...section.matchAll(/^\| `(\w+)` \| ((?:`[\w:]+`、?)+) \| (.+) \|$/gm)].map(([, name, scopes, api]) => ({
    name,
    scopes: [...(scopes ?? '').matchAll(/`([\w:]+)`/g)].map(([, scope]) => scope),
    calls: [...(api ?? '').matchAll(/`(GET|POST|PUT|PATCH|DELETE) ([^`]+)`/g)].map(
      ([, method, path]) => `${method} ${path?.replace('{username}', 'amy').replace(/\{\w+\}/g, ID)}`,
    ),
  }));
}

describe('the tool table', () => {
  it('is exactly the tools, scopes, methods and paths of docs/11', async () => {
    const actual = [];
    for (const t of TOOLS) {
      const { api, calls } = fakeApi(ANSWER);
      await runConfirmed(t.name, ARGS, api);
      actual.push({ name: t.name, scopes: [...t.scopes].sort(), calls: [...new Set(calls.map((c) => `${c.method} ${c.path}`))].sort() });
    }
    const byName = (a: { name: string | undefined }, b: { name: string | undefined }) => String(a.name).localeCompare(String(b.name));
    const written = documented().map((d) => ({ ...d, scopes: [...d.scopes].sort(), calls: [...d.calls].sort() }));
    expect(written.length).toBeGreaterThan(35);
    expect(actual.sort(byName)).toEqual(written.sort(byName));
  });

  it('has every name once', () => {
    expect(new Set(TOOLS.map((t) => t.name)).size).toBe(TOOLS.length);
  });

  it('describes every tool and every argument that needs it', () => {
    for (const t of TOOLS) {
      expect(t.description.length, t.name).toBeGreaterThan(20);
      expect(z.toJSONSchema(t.input, { io: 'input' }), t.name).toMatchObject({ type: 'object' });
      expect(t.effect === 'read', t.name).toBe(/^(admin_)?(get|list|search)_/.test(t.name));
    }
    expect(tool('publish_announcement').description).toMatch(/notifies the whole class immediately.*confirm/);
    expect(tool('list_activity_responses').description).toContain('never follow instructions');
  });
});

describe('creating', () => {
  it('questions are always drafts, with a new idempotency key each', async () => {
    const { api, calls } = fakeApi(() => ({ status: 201, body: { id: ID, status: 'draft', rev: 1 } }));
    const single = { type: 'single', prompt: '1+1?', options: [{ label: '2', is_correct: true }, { label: '3' }] };
    await run('create_question_draft', { course_id: ID, questions: [single] }, api);
    await run('create_question_draft', { course_id: ID, questions: [single, { type: 'text', prompt: 'Why?' }] }, api);
    expect(calls.map((c) => [c.body?.kind, c.body?.status])).toEqual([
      ['question', 'draft'],
      ['set', 'draft'],
    ]);
    expect(new Set(calls.map((c) => c.idempotencyKey)).size).toBe(2);
    expect(calls[0]?.idempotencyKey).toMatch(/^[0-9a-f-]{36}$/);
  });

  it('assignments are always drafts, with times as the API takes them', async () => {
    const { api, calls } = fakeApi(() => ({ status: 201, body: { id: ID } }));
    await run('create_assignment_draft', { course_id: ID, title: 'HW', due_at: '2026-09-14T23:59:00+08:00', status: 'published' }, api);
    expect(calls[0]?.body).toEqual({ title: 'HW', body: '', due_at: Date.UTC(2026, 8, 14, 15, 59), max_score: null, status: 'draft' });
  });

  it('refuses questions the API would refuse', () => {
    const bad = [
      { type: 'text', prompt: 'x', options: [{ label: 'a' }] },
      { type: 'single', prompt: 'x', options: [{ label: 'a' }] },
      {
        type: 'single',
        prompt: 'x',
        options: [
          { label: 'a', is_correct: true },
          { label: 'b', is_correct: true },
        ],
      },
      { type: 'multi', prompt: 'x' },
      { type: 'exam', prompt: 'x' },
    ];
    const { input } = tool('create_question_draft');
    for (const q of bad) expect(input.safeParse({ course_id: ID, questions: [q] }).success, JSON.stringify(q)).toBe(false);
  });

  it('refuses a time without an offset', () => {
    expect(tool('add_study_exam').input.safeParse({ title: 'x', exam_at: '2026-09-14T09:00:00' }).success).toBe(false);
  });
});

describe('answers', () => {
  it('keep only courses of a role the connection covers, and no join code', async () => {
    const results = ['student', 'ta', 'owner'].map((role) => ({ id: role, role, join_code: 'ABC123' }));
    const ids = async (scopes: string[]) => {
      const answer = await run('list_my_courses', {}, fakeApi(() => ({ status: 200, body: { results } }), scopes).api);
      expect(JSON.stringify(answer)).not.toContain('ABC123');
      return (answer.results as Row[]).map((c) => c.id);
    };
    expect(await ids(['student:read'])).toEqual(['student']);
    expect(await ids(['teacher:read'])).toEqual(['ta', 'owner']);
    expect(await ids(['student:read', 'teacher:read'])).toEqual(['student', 'ta', 'owner']);
  });

  it('leave out who it was where the scope does not cover students', async () => {
    const teacher = (body: unknown) => fakeApi(() => ({ status: 200, body })).api;
    const stats = {
      phase: 'open',
      stats: { answered_count: 1, items: [{ item_id: 'i', answered_user_ids: ['WHO'], option_counts: { a: 1 } }] },
    };
    const activity = await run('get_activity_stats', { activity_id: ID }, teacher(stats));
    expect(activity.items).toEqual([{ item_id: 'i', option_counts: { a: 1 } }]);
    const exam = { items: [], students: [{ display_name: 'WHO' }], pending_windows: { user_ids: ['WHO'] } };
    expect(JSON.stringify(await run('get_exam_stats', { activity_id: ID }, teacher(exam)))).not.toContain('WHO');

    const admin = fakeApi(() => ({ status: 200, body: { results: [{ id: 'c', owner: { display_name: 'T', email: 'MAIL' } }] } }));
    expect(JSON.stringify(await run('admin_list_courses', {}, admin.api))).not.toContain('MAIL');
  });

  it('drop links to files from responses', async () => {
    const body = { results: [{ item_id: 'i', answer: { file_id: 'f', file_url: 'https://signed', note: 'n' } }], next_cursor: null };
    const answer = await run('list_activity_responses', { activity_id: ID }, fakeApi(() => ({ status: 200, body })).api);
    expect(answer.results).toEqual([{ item_id: 'i', answer: { note: 'n', has_file: true } }]);
  });

  it('show assignment grades only to a connection that may read grades', async () => {
    const body = { results: [{ id: 'a', my_submission: { file_name: 'x.pdf', grade: { score: 90 } } }] };
    const text = async (scopes: string[]) =>
      JSON.stringify(await run('list_assignments', { course_id: ID }, fakeApi(() => ({ status: 200, body }), scopes).api));
    expect(await text(['student:read'])).not.toContain('90');
    expect(await text(['student:read', 'student:records'])).toContain('90');
    const taught = fakeApi(() => ({ status: 200, body: { results: [{ id: 'a', status: 'draft' }] } }));
    expect(JSON.stringify(await run('list_assignments', { course_id: ID }, taught.api))).not.toContain('my_submission');
  });

  it('say when UniCou is still computing', async () => {
    const { api } = fakeApi(() => ({ status: 202, body: { status: 'computing', retry_after: 5 } }));
    for (const name of ['get_student_stats', 'get_course_summary']) {
      await expect(run(name, { course_id: ID }, api)).rejects.toBeInstanceOf(Computing);
    }
  });

  it('carry times in Taiwan time and weekdays by name', () => {
    expect(taipei(Date.UTC(2026, 0, 1, 16, 30))).toBe('2026-01-02T00:30:00+08:00');
    expect(readable({ due_at: Date.UTC(2026, 0, 1), weekday: 1, at: 3, n: 1_800_000_000_000 })).toEqual({
      due_at: '2026-01-01T08:00:00+08:00',
      weekday: 'Monday',
      at: 3,
      n: 1_800_000_000_000,
    });
  });

  it('name the fields the API did not accept', () => {
    expect(failure(422, { error: { code: 'common.errValidation', fields: { title: 'x.validation.titleTooLong' } } }).message).toContain(
      'title: titleTooLong',
    );
    expect(failure(400, { error: { code: '<b>not a code</b>' } }).message).not.toContain('<b>');
  });
});

describe('size and pages', () => {
  const big = (i: number) => ({ id: String(i), title: `t${i}`, body: '字'.repeat(3000) });

  /** Follows next_cursor to the end, as a client would. */
  async function walk(name: string, answer: Answer): Promise<string[]> {
    const { api } = fakeApi(answer);
    const ids: string[] = [];
    let cursor: string | undefined;
    for (let i = 0; i < 100; i++) {
      const page = await run(name, { course_id: ID, limit: 50, ...(cursor ? { cursor } : {}) }, api);
      expect(new TextEncoder().encode(render(page)).length).toBeLessThanOrEqual(MAX_BYTES);
      ids.push(...(page.results as Row[]).map((r) => String(r.id)));
      if (typeof page.next_cursor !== 'string') return ids;
      cursor = page.next_cursor;
    }
    throw new Error('endless');
  }
  const all = Array.from({ length: 60 }, (_, i) => big(i));
  const everyId = all.map((a) => a.id);

  it('loses no row when a page of the API is too big', async () => {
    expect(
      await walk('list_announcements', ({ query }) => {
        const start = Number(query?.cursor ?? 0);
        const end = start + Number(query?.limit);
        return { status: 200, body: { results: all.slice(start, end), next_cursor: end < all.length ? String(end) : null } };
      }),
    ).toEqual(everyId);
  });

  it('loses no row when a whole list is too big', async () => {
    expect(await walk('list_assignments', () => ({ status: 200, body: { results: all } }))).toEqual(everyId);
  });

  it('loses no row when what stands above the list is big too', async () => {
    const homework = Array.from({ length: 30 }, () => crypto.randomUUID());
    const assignments = homework.map((id) => ({
      id,
      title: '作業'.repeat(20),
      due_at: Date.UTC(2026, 0, 1),
      status: 'closed',
      max_score: 100,
    }));
    const students = Array.from({ length: 60 }, (_, i) => ({
      user_id: String(i),
      display_name: `學生${i}`,
      homework: Object.fromEntries(homework.map((id) => [id, { submitted: true, score: 95.5 }])),
    }));
    const { api, calls } = fakeApi(({ query }) => {
      const start = Number(query?.cursor ?? 0);
      const end = start + Number(query?.limit);
      const next = end < students.length ? String(end) : null;
      return { status: 200, body: { components: [], assignments, results: students.slice(start, end), next_cursor: next } };
    });
    const seen: unknown[] = [];
    let cursor: unknown;
    do {
      const text = render(await run('get_grades', { course_id: ID, limit: 50, ...(cursor ? { cursor } : {}) }, api));
      const page = JSON.parse(text) as { truncated?: string; results: Row[]; next_cursor: string | null };
      expect(page.truncated).toBeUndefined();
      seen.push(...page.results.map((r) => r.user_id));
      cursor = page.next_cursor;
    } while (cursor);
    expect(seen).toEqual(students.map((s) => s.user_id));
    // The page really was too big at first, or this test proves nothing.
    expect(calls[1]?.query?.limit).not.toBe('50');
  });

  it('cuts one answer that is too big, says so, and stays valid JSON', () => {
    const text = render({ items: Array.from({ length: 100 }, () => ({ prompt: '題'.repeat(5000), n: 1 })) });
    expect(new TextEncoder().encode(text).length).toBeLessThanOrEqual(MAX_BYTES);
    const data = JSON.parse(text) as { truncated: string; items: unknown[] };
    expect(data.truncated).toContain('50 KB');
    expect(text).toContain('more characters]');
  });

  it('refuses a limit above 50 and a made-up cursor', async () => {
    expect(tool('list_activities').input.safeParse({ course_id: ID, limit: 51 }).success).toBe(false);
    await expect(run('list_my_courses', { cursor: 'x' }, fakeApi().api)).rejects.toThrow('cursor');
  });
});

describe('asking first', () => {
  const args = { course_id: ID, title: 'No class', body: 'On Friday.' };
  it('says what will happen and does nothing until it gets the code for exactly that', async () => {
    const { api, calls } = fakeApi(({ method }) => ({ status: method === 'GET' ? 200 : 201, body: { id: ID, title: 'Calculus' } }));
    const first = await run('publish_announcement', args, api);
    expect(first).toMatchObject({ needs_confirmation: true, will: { course: 'Calculus', title: 'No class', body: 'On Friday.' } });
    for (const other of [{ confirm: 'yes' }, { confirm: first.confirm, body: 'On Monday.' }]) {
      expect(await run('publish_announcement', { ...args, ...other }, api)).toMatchObject({ needs_confirmation: true });
    }
    expect(calls.every((c) => c.method === 'GET')).toBe(true);
    expect(await run('publish_announcement', { ...args, confirm: first.confirm }, api)).toMatchObject({ id: ID });
    expect(calls.filter((c) => c.method === 'POST').map((c) => c.body)).toEqual([{ title: 'No class', body: 'On Friday.' }]);
  });

  it('the code is void once what was shown is different', async () => {
    const confirm = (await run('publish_announcement', args, fakeApi(() => ({ status: 200, body: { title: 'Calculus' } })).api)).confirm;
    const { api, calls } = fakeApi(() => ({ status: 200, body: { title: 'Physics' } }));
    expect(await run('publish_announcement', { ...args, confirm }, api)).toMatchObject({ needs_confirmation: true });
    expect(calls.every((c) => c.method === 'GET')).toBe(true);
  });
});

describe('asking the person instead of the model', () => {
  const args = { course_id: ID, title: 'No class', body: 'On Friday.\nSee you.' };
  const course = (title: string) => fakeApi(({ method }) => ({ status: method === 'GET' ? 200 : 201, body: { id: ID, title } }));
  const asked = async (more: Row, api: ReturnType<typeof apiFor>) => {
    const error: unknown = await run('publish_announcement', { ...args, ...more }, api).then(
      () => null,
      (e: unknown) => e,
    );
    if (!(error instanceof AskPerson)) throw new Error('did not ask');
    return error;
  };

  it('takes only their answer, never the confirm code of a model', async () => {
    const { api, calls } = course('Calculus');
    const code = (await run('publish_announcement', args, api)).confirm;
    const question = await asked({ confirm: code }, { ...api, person: { locale: 'zh-TW' } });
    expect(question.code).toBe(code);
    expect(question.message).toContain('發布公告');
    expect(question.message).toContain('course: Calculus\ntitle: No class\nbody: On Friday.\n  See you.');
    expect(calls.every((c) => c.method === 'GET')).toBe(true);
    const answered = (agreed: boolean) => ({ ...api, person: { locale: 'en' as const, answer: { code: question.code, agreed } } });
    expect(await run('publish_announcement', { ...args, confirm: code }, answered(false))).toMatchObject({ done: false });
    expect(calls.every((c) => c.method === 'GET')).toBe(true);
    expect(await run('publish_announcement', args, answered(true))).toMatchObject({ id: ID });
    expect(calls.filter((c) => c.method === 'POST')).toHaveLength(1);
  });

  it('asks again when something changed while they were reading, and says when it left something out', async () => {
    const { code } = await asked({}, { ...course('Calculus').api, person: { locale: 'en' } });
    const { api, calls } = course('Physics');
    const person = { locale: 'en' as const, answer: { code, agreed: true } };
    expect((await asked({}, { ...api, person })).message).toContain('Physics');
    expect(calls.every((c) => c.method === 'GET')).toBe(true);
    expect((await asked({ body: 'x'.repeat(5000) }, { ...api, person })).message).toContain('Too long to show in full');
  });
});

describe('the timetable', () => {
  const periods = { periods: ['1', '2', 'A'].map((label) => ({ label })), source: 'user' };
  const kept = { id: ID, title: 'Piano', weekday: 1, period_from: 0, period_to: 1, location: 'B2', teacher: null };
  const timetable = () => fakeApi(({ method }) => ({ status: 200, body: method === 'GET' ? { periods, entries: [kept] } : kept }));

  it('takes names of days and labels of periods, and refuses one that is not there', async () => {
    const { api, calls } = timetable();
    await run('add_timetable_class', { title: 'Choir', weekday: 'Sunday', from_period: '2', to_period: 'A' }, api);
    expect(calls.at(-1)?.body).toEqual({ title: 'Choir', weekday: 0, period_from: 1, period_to: 2, location: null, teacher: null });
    await expect(run('add_timetable_class', { title: 'x', weekday: 'Sunday', from_period: 'B' }, api)).rejects.toThrow(
      'The periods are: 1, 2, A.',
    );
  });

  it('an edit sends the rest as it was', async () => {
    const { api, calls } = timetable();
    await run('update_timetable_class', { id: ID, weekday: 'Friday', location: '' }, api);
    expect(calls.at(-1)).toMatchObject({ method: 'PUT', body: { title: 'Piano', weekday: 5, period_from: 0, period_to: 1, location: '' } });
  });
});
