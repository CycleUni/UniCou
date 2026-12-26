/** What the person reads before agreeing: it names the target, and the change is never cut away behind what it replaces. */
import { describe, expect, it } from 'vitest';
import { ToolError } from '../src/tools/api';
import { question } from '../src/tools/person';
import type { Row } from '../src/tools/shape';
import { classroomApi, ID, runTool, twice } from './fake';

const forbidden = new ToolError('no', 'forbidden');

/** The question the person would get for this call. */
async function asked(name: string, args: Row, answers: Parameters<typeof classroomApi>[0]): Promise<string> {
  const { api, writes } = classroomApi(answers);
  const answer = await runTool(name, args, api);
  expect(writes().filter(([, path]) => !path.endsWith(':preview'))).toEqual([]);
  return question(name, answer.will as Row, 'en');
}

describe('a long confirmation', () => {
  const long = 'o'.repeat(3000);

  it('shows what it becomes first, and shortens the old value instead', () => {
    const text = question('t', { action: 'Change.', now: { body: long }, becomes: { body: 'NEW TEXT' }, undo: 'UNDO' }, 'en');
    expect(text.indexOf('NEW TEXT')).toBeLessThan(text.indexOf('now:'));
    expect(text).toContain('UNDO');
    expect(text).toContain('Too long to show in full');
    expect(text.length).toBeLessThan(1000);
  });

  it('does so in every row of a list', () => {
    const students = [1, 2, 3].map((n) => ({ person: `P${n}`, now: { feedback: long }, new: { feedback: `NEW${n}` } }));
    const text = question('t', { students }, 'en');
    for (const n of [1, 2, 3]) expect(text).toContain(`NEW${n}`);
  });

  it('keeps the new value when an old list is too long', () => {
    const now = Array.from({ length: 200 }, (_, i) => ({ label: `L${i}`, start_time: '08:00' }));
    const text = question('t', { school: 'S', now, periods_then: [{ label: 'NEWLABEL' }] }, 'en');
    expect(text).toContain('NEWLABEL');
  });

  it('says so when the new text itself does not fit', () => {
    const text = question('t', { now: { body: 'short' }, becomes: { body: 'n'.repeat(3000) } }, 'en');
    expect(text).toContain('n'.repeat(100));
    expect(text).toContain('Too long to show in full');
  });

  it('leaves the order alone when nothing replaces the old value', () => {
    const text = question('t', { now: { join_code: 'OLD' }, note: 'NOTE' }, 'en');
    expect(text.indexOf('OLD')).toBeLessThan(text.indexOf('NOTE'));
  });

  it.each([
    ['update_discussion', { discussion_id: ID(1) }, `GET /discussions/${ID(1)}`],
    ['update_announcement', { announcement_id: ID(1) }, `GET /announcements/${ID(1)}`],
  ])('%s still says which one', async (name, args, path) => {
    const text = await asked(name, { ...args, body: 'n'.repeat(4000) }, { [path]: { title: 'THE TITLE', body: long } });
    expect(text).toContain('THE TITLE');
  });

  it('update_course still says which one', async () => {
    const changes = { description: 'n'.repeat(2000) };
    const text = await asked('update_course', { course_id: ID(1), ...changes }, { [`GET /courses/${ID(1)}`]: { title: 'THE TITLE' } });
    expect(text).toContain('THE TITLE');
  });
});

describe('a long question does not hide what is done with it', () => {
  const prompt = 'p'.repeat(3000);
  const item = { id: ID(5), type: 'text', prompt, points: 5, options: [] };
  const exam = { [`GET /activities/${ID(4)}`]: { course_id: ID(9), title: 'Midterm', kind: 'exam', status: 'draft', items: [item] } };

  it('correct_answer_key', async () => {
    const args = { activity_id: ID(4), item_id: ID(5), how: 'set_key', accepted_texts: ['x'], reason: 'Wrong' };
    const preview = { key_before: 'a', key_after: 'NEWKEY', students: [] };
    const answers = { ...exam, [`POST /activities/${ID(4)}/items/${ID(5)}/corrections:preview`]: preview };
    expect(await asked('correct_answer_key', args, answers)).toContain('NEWKEY');
  });

  it('grade_exam_answers', async () => {
    const answers = {
      ...exam,
      [`GET /activities/${ID(4)}/responses`]: {
        results: [{ id: ID(6), item_id: ID(5), user_id: ID(1), display_name: 'Amy', seat_no: 1, score: 1 }],
      },
    };
    const args = { activity_id: ID(4), item_id: ID(5), grades: [{ user_id: ID(1), score: 4 }] };
    expect(await asked('grade_exam_answers', args, answers)).toContain('new score: 4');
  });

  it('update_question_set', async () => {
    const set = { title: 'Set', items: [{ ...item, correct_text: 'a' }] };
    const args = { set_id: ID(2), change_questions: [{ id: ID(5), prompt: 'NEWPROMPT' }] };
    expect(await asked('update_question_set', args, { [`GET /me/question-sets/${ID(2)}`]: set })).toContain('NEWPROMPT');
  });

  it('answer_review_item', async () => {
    const queue = { items: [{ item_id: ID(5), prompt, options: [{ id: ID(6), label: 'CHOSEN' }] }] };
    const args = { item_id: ID(5), option_ids: [ID(6)] };
    expect(await asked('answer_review_item', args, { 'GET /me/review/queue': queue })).toContain('CHOSEN');
  });

  it('respond_to_feedback', async () => {
    const answers = { [`GET /courses/${ID(9)}/assignments`]: { results: [{ id: ID(3), title: 'Essay' }] } };
    const args = { course_id: ID(9), assignment_id: ID(3), point: 'p'.repeat(2000), note: 'MYNOTE that is long enough' };
    expect(await asked('respond_to_feedback', args, answers)).toContain('MYNOTE');
  });

  it('edit_questions: the new wording, and the warning after the old one', async () => {
    const args = { activity_id: ID(4), change: [{ question_id: ID(5), prompt: 'NEWPROMPT' }] };
    const text = await asked('edit_questions', args, exam);
    expect(text).toContain('NEWPROMPT');
    expect(text).toContain('undo:');
  });
});

describe('a confirmation names what it is about', () => {
  const person = { user_id: ID(1), username: 'amy', display_name: 'Amy Chen' };
  const nobody = { 'GET /me/friends': { friends: [], incoming: [], outgoing: [] }, 'GET /me/blocks': { results: [] } };
  const report = (more: Row) => ({ reason: 'spam', ...more });

  it('block_user: a friend by name, a stranger by a checked username or else by id', async () => {
    const friends = { ...nobody, 'GET /me/friends': { friends: [person] } };
    expect(await asked('block_user', { user_id: ID(1) }, friends)).toContain('Amy Chen');
    const profile = { ...nobody, 'GET /users/@amy': person };
    expect(await asked('block_user', { user_id: ID(1), username: 'amy' }, profile)).toContain('Amy Chen');
    const other = await asked('block_user', { user_id: ID(2), username: 'amy' }, profile);
    expect(other).not.toContain('Amy Chen');
    expect(other).toContain(ID(2));
    expect(await asked('block_user', { user_id: ID(2) }, nobody)).toContain(ID(2));
  });

  it('report_content: a person', async () => {
    const args = report({ target_kind: 'user', target_id: ID(1), username: 'amy' });
    expect(await asked('report_content', args, { ...nobody, 'GET /users/@amy': person })).toContain('Amy Chen');
    expect(await asked('report_content', report({ target_kind: 'user', target_id: ID(2) }), nobody)).toContain(ID(2));
  });

  it('report_content: a reply by its topic, author and the start of its text', async () => {
    const topic = { title: 'Homework 1', replies: [{ id: ID(2), body: `BAD ${'x'.repeat(900)}`, author: { display_name: 'Bob' } }] };
    const args = report({ target_kind: 'reply', target_id: ID(2), discussion_id: ID(3) });
    const text = await asked('report_content', args, { [`GET /discussions/${ID(3)}`]: topic });
    expect(text).toContain('Homework 1');
    expect(text).toContain('Bob');
    expect(text).toContain('BAD xxx');
    expect(text.length).toBeLessThan(700);
    expect(await asked('report_content', args, { [`GET /discussions/${ID(3)}`]: forbidden })).toContain(ID(2));
  });

  it('report_content: a class question by course and text', async () => {
    const args = report({ target_kind: 'question', target_id: ID(2), course_id: ID(3) });
    const course = { [`GET /courses/${ID(3)}`]: { title: 'Calculus' } };
    const live = { [`GET /courses/${ID(3)}/live`]: { qa: { questions: [{ id: ID(2), text: 'RUDE' }] } } };
    const text = await asked('report_content', args, { ...course, ...live });
    expect(text).toContain('Calculus');
    expect(text).toContain('RUDE');
    const hidden = await asked('report_content', args, { ...course, [`GET /courses/${ID(3)}/live`]: forbidden });
    expect(hidden).toContain('Calculus');
    expect(hidden).toContain(ID(2));
  });

  it('report_content: a question set by id', async () => {
    expect(await asked('report_content', report({ target_kind: 'question_set', target_id: ID(2) }), {})).toContain(ID(2));
  });

  it('report_content sends only what the report takes', async () => {
    const { api, writes } = classroomApi({ ...nobody, 'GET /users/@amy': person, POST: {} });
    const args = report({ target_kind: 'user', target_id: ID(1), username: 'amy' });
    await twice('report_content', args, api);
    expect(writes()).toEqual([['POST', '/reports', { kind: 'user', target_id: ID(1), reason: 'spam' }]]);
  });

  it('a failure that is not about access is not hidden behind the id', async () => {
    const { api } = classroomApi({ ...nobody, 'GET /users/@amy': new ToolError('later', 429) });
    await expect(runTool('block_user', { user_id: ID(1), username: 'amy' }, api)).rejects.toThrow('later');
  });

  it.each([
    ['restore_discussion', { discussion_id: ID(1) }],
    ['restore_announcement', { announcement_id: ID(1) }],
    ['restore_deleted', { what: 'folder', id: ID(1) }],
    ['set_feedback_first', { assignment_id: ID(1), until: null }],
  ])('%s shows the id of what cannot be read', async (name, args) => {
    const text = await asked(name, args, { [`GET /assignments/${ID(1)}/feedback-first`]: {} });
    expect(text).toContain(ID(1));
  });

  it('restore_reply: the topic and the id of the reply', async () => {
    const args = { discussion_id: ID(3), reply_id: ID(2) };
    const text = await asked('restore_reply', args, { [`GET /discussions/${ID(3)}`]: { title: 'Homework 1' } });
    expect(text).toContain('Homework 1');
    expect(text).toContain(ID(2));
  });

  const course = { [`GET /courses/${ID(9)}`]: { title: 'Calculus', join_code: 'OLD' } };
  const groups = { [`GET /courses/${ID(9)}/groups`]: { groups: [], ungrouped: [] } };
  it.each([
    ['freeze_roster', {}, { [`GET /courses/${ID(9)}/roster-freeze`]: { frozen: null } }],
    ['unfreeze_roster', {}, { [`GET /courses/${ID(9)}/roster-freeze`]: { frozen: {} } }],
    ['renew_invitations', {}, { [`GET /courses/${ID(9)}/members`]: { invites: { pending: 1 } } }],
    ['create_join_code', {}, {}],
    ['disable_join_code', {}, {}],
    ['create_group', { user_ids: [] }, groups],
    ['create_random_groups', { group_count: 2 }, groups],
    ['delete_all_groups', {}, groups],
  ])('%s: the course', async (name, args, more) => {
    expect(await asked(name, { course_id: ID(9), ...args }, { ...course, ...more })).toContain('Calculus');
  });

  it('update_grade_scheme: the course', async () => {
    const scheme = { weights: {}, attendance: {}, visible_to_students: false };
    const answers = { ...course, [`GET /courses/${ID(9)}/grade-scheme`]: scheme };
    expect(await asked('update_grade_scheme', { course_id: ID(9), visible_to_students: true }, answers)).toContain('Calculus');
  });

  it('correct_answer_key: the exam and the question', async () => {
    const args = { activity_id: ID(4), item_id: ID(5), how: 'full_credit', reason: 'Wrong' };
    const text = await asked('correct_answer_key', args, {
      [`GET /activities/${ID(4)}`]: { title: 'Midterm', items: [{ id: ID(5), prompt: 'What is 2+2?' }] },
      [`POST /activities/${ID(4)}/items/${ID(5)}/corrections:preview`]: { students: [] },
    });
    expect(text).toContain('Midterm');
    expect(text).toContain('What is 2+2?');
  });

  it('delete_exam_window: the student, even without a window', async () => {
    const text = await asked(
      'delete_exam_window',
      { activity_id: ID(4), student_id: ID(1) },
      {
        [`GET /activities/${ID(4)}`]: { course_id: ID(9), title: 'Midterm' },
        ...course,
        [`GET /activities/${ID(4)}/windows`]: { results: [] },
        [`GET /activities/${ID(4)}/monitor`]: { students: [person] },
      },
    );
    expect(text).toContain('Amy Chen');
  });
});
