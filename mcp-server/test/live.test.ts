import { describe, expect, it } from 'vitest';
import { MCP_ALL_SCOPES, type McpCallInput, type McpGatewayRpc } from '../../api/src/mcp/contract';
import { TOOLS } from '../src/tools';
import { apiFor } from '../src/tools/api';
import type { Row } from '../src/tools/shape';

const ID = '3f0c1a52-6d6e-4b8a-9a53-0f3f5a0c7e11';

/** The API, answered by path; `calls` is what the tools asked it. */
function fakeApi(answer: (path: string) => Row) {
  const calls: McpCallInput[] = [];
  const gateway = {
    call: (_ticket: string, input: McpCallInput) => {
      calls.push(input);
      return Promise.resolve({ ok: true, data: { status: 200, body: answer(input.path) } });
    },
  } as unknown as McpGatewayRpc;
  const api = apiFor(gateway, 'ticket', MCP_ALL_SCOPES, undefined, 'https://unicou.app', Promise.resolve(true));
  const tool = (name: string) => {
    const found = TOOLS.find((t) => t.name === name);
    if (!found) throw new Error(`no tool ${name}`);
    return found;
  };
  const run = (name: string, args: Row) => tool(name).run(tool(name).input.parse(args), api);
  const confirmed = async (name: string, args: Row) => {
    const first = await run(name, args);
    expect(first).toMatchObject({ needs_confirmation: true });
    expect(calls.every((c) => c.method === 'GET')).toBe(true);
    const done = await run(name, { ...args, confirm: first.confirm });
    return { will: first.will as Row, done, sent: calls.filter((c) => c.method !== 'GET').map((c) => c.body) };
  };
  return { calls, run, confirmed };
}

const course = { title: 'Calculus', student_count: 42 };
const center = { lat: 25.01, lng: 121.5, accuracy_m: 5 };
const sheet = { id: ID, course_id: ID, title: 'Week 1', mode: 'quick', status: 'scheduled', rev: 3, center };

describe('before anything reaches the class', () => {
  it('opening says which course, what and how many students', async () => {
    const { confirmed } = fakeApi((path) =>
      path === `/courses/${ID}` ? course : { course_id: ID, title: 'Quiz', kind: 'question', status: 'ready' },
    );
    const { will, sent } = await confirmed('open_activity', { activity_id: ID, duration_sec: 60 });
    expect(will).toMatchObject({ course: 'Calculus', students: 42, title: 'Quiz' });
    expect(sent).toEqual([{ duration_sec: 60 }]);
  });

  it('a reset says how many answers leave the statistics', async () => {
    const { confirmed } = fakeApi((path) =>
      path === `/courses/${ID}` ? course : { course_id: ID, title: 'Quiz', status: 'closed', response_count: 17 },
    );
    const { will, sent } = await confirmed('reset_activity', { activity_id: ID });
    expect(will.answers_leaving_the_statistics).toBe(17);
    expect(sent).toEqual([{}]);
  });
});

describe('what is sent', () => {
  it('a sheet is made closed to check-in; an edit carries its rev, the switch alone does not', async () => {
    const answer = (path: string) => (path === `/courses/${ID}` ? course : sheet);
    const made = await fakeApi(answer).confirmed('create_attendance', { course_id: ID });
    expect(made.sent).toEqual([{ mode: 'quick', open: false }]);
    expect((await fakeApi(answer).confirmed('update_attendance', { id: ID, title: 'W1' })).sent).toEqual([{ title: 'W1', rev: 3 }]);
    expect((await fakeApi(answer).confirmed('update_attendance', { id: ID, show_on_home: false })).sent).toEqual([{ show_on_home: false }]);
  });

  it('a record change takes the rev of the record', async () => {
    const record = { display_name: 'Ann', status: 'absent', rev: 2 };
    const { confirmed } = fakeApi((path) => (path.includes('/records/') ? record : path === `/courses/${ID}` ? course : sheet));
    const { will, sent } = await confirmed('set_attendance_record', {
      id: ID,
      student_id: ID,
      attendance_status: 'leave',
      leave_type: 'sick',
    });
    expect(will).toMatchObject({ student: 'Ann', now: { status: 'absent' } });
    expect(sent).toEqual([{ rev: 2, status: 'leave', leave_type: 'sick' }]);
  });

  it('exam time is in seconds and replaces the window there is', async () => {
    const answers: Record<string, Row> = {
      [`/courses/${ID}`]: course,
      [`/activities/${ID}`]: { course_id: ID, title: 'Midterm' },
      [`/activities/${ID}/windows`]: { results: [{ user_id: ID, extra_sec: 60, rev: 4 }] },
      [`/activities/${ID}/monitor`]: { students: [{ user_id: ID, display_name: 'Ann' }] },
    };
    const { confirmed } = fakeApi((path) => answers[path] ?? {});
    const { will, sent } = await confirmed('set_exam_window', {
      activity_id: ID,
      student_id: ID,
      extra_minutes: 5,
      window_reason: 'leave',
    });
    expect(will).toMatchObject({ student: 'Ann', now: { extra_sec: 60 } });
    expect(sent).toEqual([
      { extra_sec: 300, multiplier_pct: null, makeup_starts_at: null, makeup_ends_at: null, reason: 'leave', note: null, rev: 4 },
    ]);
  });

  it('a question on the wall is only changed where it differs', async () => {
    const { confirmed } = fakeApi((path) =>
      path.endsWith('/live') ? { qa: { questions: [{ id: ID, text: '?', answered: true, pinned: false }] } } : course,
    );
    const { sent } = await confirmed('moderate_class_question', { course_id: ID, question_id: ID, answered: true, pinned: true });
    expect(sent).toEqual([{ pinned: true }]);
  });
});

describe('what comes back', () => {
  it('never a place, a code or a device', async () => {
    const record = { user_id: ID, display_name: 'Ann', status: 'on_time', gps: center, device_id: 'd' };
    const bodies: Record<string, Row> = {
      [`/attendance/${ID}`]: sheet,
      [`/attendance/${ID}/records`]: { results: [record], next_cursor: null },
      [`/courses/${ID}/attendance-schedules`]: { results: [{ id: ID, weekdays: [1], center }] },
      [`/courses/${ID}/live`]: { attendance: [{ attendance_id: ID, center, code: '123456' }] },
    };
    const { run } = fakeApi((path) => bodies[path] ?? {});
    const answers = [
      await run('get_attendance', { id: ID }),
      await run('list_attendance_records', { id: ID }),
      await run('list_attendance_schedules', { course_id: ID }),
      await run('get_live_class', { course_id: ID }),
    ];
    expect(JSON.stringify(answers)).not.toMatch(/center|"lat"|"lng"|gps|device|123456/);
  });
});
