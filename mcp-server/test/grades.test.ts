import { describe, expect, it } from 'vitest';
import { ToolError } from '../src/tools/api';
import type { Row } from '../src/tools/shape';
import { classroomApi, ID, runTool, twice } from './fake';

const [A, B] = [ID(1), ID(2)];
const COURSE = ID(9);

describe('attendance summary', () => {
  it('gives the rate as the server works it out, not something to divide by closed_sessions', async () => {
    const counts = { on_time: 7, late: 0, absent: 1, leave: 0 };
    const { api } = classroomApi({
      [`GET /courses/${COURSE}/attendance/summary`]: {
        closed_sessions: 11,
        results: [{ user_id: A, display_name: 'S0', ...counts, attendance_rate: 0.875 }],
      },
    });
    const got = await runTool('get_attendance_summary', { course_id: COURSE }, api);
    expect(got).toMatchObject({ closed_sessions: 11, results: [{ user_id: A, ...counts, attendance_rate: 0.875 }] });
  });
});

describe('grades', () => {
  const activity = { title: 'Midterm', items: [{ id: ID(5), prompt: 'Why?', points: 10 }] };
  const answers = [A, B].map((user_id, i) => ({ user_id, display_name: `S${i}`, response_id: ID(20 + i), score: null, grade_rev: i }));
  const args = { activity_id: ID(4), item_id: ID(5), grades: [A, B].map((user_id, i) => ({ user_id, score: i + 1 })) };

  it('of an exam: shows each student first, then sends one request each with the revision read', async () => {
    const { api, writes } = classroomApi({
      [`GET /activities/${ID(4)}`]: activity,
      [`GET /activities/${ID(4)}/responses`]: (query) =>
        query.cursor === undefined ? { results: answers.slice(0, 1), next_cursor: 'n' } : { results: answers.slice(1), next_cursor: null },
      PATCH: { score: 1 },
    });
    const { will, result } = await twice('grade_exam_answers', args, api, () => {
      expect(writes()).toEqual([]);
    });
    expect(will.students).toEqual([
      { user_id: A, display_name: 'S0', score_now: null, new_score: 1 },
      { user_id: B, display_name: 'S1', score_now: null, new_score: 2 },
    ]);
    expect(writes()).toEqual([
      ['PATCH', `/responses/${ID(20)}/grade`, { score: 1, rev: 0 }],
      ['PATCH', `/responses/${ID(21)}/grade`, { score: 2, rev: 1 }],
    ]);
    expect(result.done).toHaveLength(2);
    const missing = { ...args, grades: [{ user_id: ID(3), score: 1 }] };
    await expect(runTool('grade_exam_answers', missing, api)).rejects.toThrow(ID(3));
  });

  it('one refusal does not stop the rest; a rate limit does, and says who is left', async () => {
    const answer = (status: number) => ({
      [`GET /activities/${ID(4)}`]: activity,
      [`GET /activities/${ID(4)}/responses`]: { results: answers },
      [`PATCH /responses/${ID(20)}/grade`]: new ToolError('no', status),
      PATCH: { score: 2 },
    });
    const refused = await twice('grade_exam_answers', args, classroomApi(answer(400)).api);
    expect(refused.result).toMatchObject({ done: [{ user_id: B, score: 2 }], failed: [{ user_id: A }] });
    const limited = await twice('grade_exam_answers', args, classroomApi(answer(429)).api);
    expect(limited.result).toMatchObject({ done: [], failed: [{ user_id: A }], not_tried: [{ user_id: B }] });
  });

  it('of an assignment: what is left out stays', async () => {
    const { api, writes } = classroomApi({
      [`GET /courses/${COURSE}/assignments`]: { results: [{ id: ID(6), title: 'HW', scores_released: true }] },
      [`GET /assignments/${ID(6)}/submissions`]: {
        results: [
          { user_id: A, submitted: true, score: 5, feedback: 'Fine' },
          { user_id: B, submitted: false },
        ],
      },
      PUT: {},
    });
    const base = { course_id: COURSE, assignment_id: ID(6) };
    await twice('grade_submissions', { ...base, grades: [{ user_id: A, score: 8 }] }, api);
    await twice('grade_submissions', { ...base, grades: [{ user_id: A, feedback: '' }] }, api);
    expect(writes().map(([, , body]) => body)).toEqual([
      { score: 8, feedback: 'Fine' },
      { score: 5, feedback: '' },
    ]);
    await expect(runTool('grade_submissions', { ...base, grades: [{ user_id: B, score: 8 }] }, api)).rejects.toThrow('Nothing handed in');
  });

  it('points out another student of the same name', async () => {
    const both = [A, B].map((user_id, i) => ({ user_id, display_name: 'Ming', seat_no: i + 1, submitted: true, score: 5 }));
    const { api } = classroomApi({
      [`GET /courses/${COURSE}/assignments`]: { results: [{ id: ID(6), title: 'Essay' }] },
      [`GET /assignments/${ID(6)}/submissions`]: { results: both },
    });
    const grade = (...ids: string[]) =>
      runTool('grade_submissions', { course_id: COURSE, assignment_id: ID(6), grades: ids.map((user_id) => ({ user_id, score: 8 })) }, api);
    expect((await grade(A)).will).toMatchObject({ same_name: { students: [{ user_id: B, seat_no: 2 }] } });
    expect((await grade(A, B)).will).not.toHaveProperty('same_name');
  });
});

describe('correct_answer_key', () => {
  const at = `/activities/${ID(4)}/items/${ID(5)}/corrections`;
  const args = { activity_id: ID(4), item_id: ID(5), how: 'set_key', accepted_texts: ['a', 'b'], reason: 'Wrong' };
  const preview = {
    digest: 'D',
    revealed: true,
    counts: { changed: 1 },
    students: [{ user_id: A, total_before: 1, total_after: 2, manual: { response_id: ID(20), score: 1, corrected: 2, replace: false } }],
  };
  const sent = (calls: readonly [string, string, unknown][]) => calls.filter(([, path]) => path === at).map(([, , body]) => body);

  it('shows who changes, then applies exactly what was previewed', async () => {
    const { api, writes } = classroomApi({
      [`GET /activities/${ID(4)}`]: { title: 'Midterm', items: [] },
      [`POST ${at}:preview`]: preview,
      [`POST ${at}`]: { correction: { id: ID(7), changes: [{}] } },
    });
    const { will, result } = await twice('correct_answer_key', args, api, () => {
      expect(sent(writes())).toEqual([]);
    });
    expect(will).toMatchObject({ counts: { changed: 1 }, students: [{ user_id: A, total_before: 1, total_after: 2 }] });
    expect(will.note).toContain('cannot be taken back');
    expect(result.students_changed).toBe(1);
    const change = { op: 'set_key', correct_text: 'a\nb' };
    expect(sent(writes())).toEqual([{ change, override_manual: [], reason: 'Wrong', digest: 'D' }]);
    await twice('correct_answer_key', { ...args, replace_hand_grades: true }, api);
    expect(sent(writes())[1]).toMatchObject({ override_manual: [ID(20)] });
  });

  it('needs an explicit yes for a frozen roster', async () => {
    const { api, writes } = classroomApi({
      [`GET /activities/${ID(4)}`]: { title: 'Midterm', items: [] },
      [`POST ${at}:preview`]: { ...preview, roster_frozen: true },
      [`POST ${at}`]: {},
    });
    await expect(runTool('correct_answer_key', args, api)).rejects.toThrow('acknowledge_frozen');
    await twice('correct_answer_key', { ...args, acknowledge_frozen: true }, api);
    expect(sent(writes())).toMatchObject([{ acknowledge_frozen: true }]);
  });
});

describe('scheme, rules and alerts', () => {
  it('keep what is not named, with the revision read', async () => {
    const weights = { attendance: 40, answer_rate: 30, correct_rate: 0, exam: 30, homework: 0, peer: 0 };
    const now: Row = { weights, attendance: { late_credit: 50, leave_credit: 0 }, visible_to_students: false, rev: 3 };
    const { api, writes } = classroomApi({
      [`GET /courses/${COURSE}`]: { title: 'Calculus' },
      [`GET /courses/${COURSE}/grade-scheme`]: now,
      [`GET /courses/${COURSE}/alert-settings`]: { enabled: true, grade: { enabled: true, below: 60 }, department: 'CS', rev: 1 },
      PUT: {},
    });
    const change = (over: Row) => ({ course_id: COURSE, ...over });
    await expect(runTool('update_grade_scheme', change({ weights: { exam: 50 } }), api)).rejects.toThrow('120');
    const { will } = await twice('update_grade_scheme', change({ leave_credit: null, visible_to_students: true }), api);
    expect(will.note).toContain('The class is notified');
    await runTool('update_alert_settings', change({ grade: { below: 50 } }), api);
    expect(writes().map(([, , body]) => body)).toMatchObject([
      { weights, attendance: { late_credit: 50, leave_credit: null }, visible_to_students: true, rev: 3 },
      { enabled: true, grade: { enabled: true, below: 50 }, department: 'CS', rev: 1 },
    ]);
  });

  it('a care message goes out once, after it was shown', async () => {
    const alert: Row = { id: ID(8), user_id: A, display_name: 'S', rev: 2 };
    const answers = { [`GET /courses/${COURSE}/alerts`]: { results: [alert] }, POST: { status: 'cared' }, PATCH: alert };
    const { api, writes } = classroomApi(answers);
    const args = { course_id: COURSE, alert_id: ID(8) };
    const { will } = await twice('send_care_message', { ...args, message: 'Hi' }, api, () => {
      expect(writes()).toEqual([]);
    });
    expect(will).toMatchObject({ to: { display_name: 'S' }, message: 'Hi' });
    await runTool('update_learning_alert', { ...args, note: '' }, api);
    expect(writes()[1]?.[2]).toEqual({ rev: 2, note: null });
    alert.care_sent_at = 1;
    await expect(runTool('send_care_message', { ...args, message: 'Hi' }, api)).rejects.toThrow('already');
  });
});
