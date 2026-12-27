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
    const text = await asked(name, args, { [`GET /assignments/${ID(1)}/feedback-first`]: {}, GET: forbidden });
    expect(text).toContain(ID(1));
  });

  it('restore_reply: the topic and the id of the reply', async () => {
    const args = { discussion_id: ID(3), reply_id: ID(2) };
    const text = await asked('restore_reply', args, { [`GET /discussions/${ID(3)}`]: { title: 'Homework 1' }, GET: forbidden });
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

/** The question for this call, and every request it took. */
async function looked(name: string, args: Row, answers: Parameters<typeof classroomApi>[0]) {
  const { api, calls, writes } = classroomApi(answers);
  const answer = await runTool(name, args, api);
  expect(writes()).toEqual([]);
  return { text: question(name, answer.will as Row, 'en'), will: answer.will as Row, paths: calls.map(([, path]) => path) };
}

const SOURCE = ID(20);
const TARGET = ID(21);
const courses = { [`GET /courses/${SOURCE}`]: { title: 'Old course' }, [`GET /courses/${TARGET}`]: { title: 'New course' } };
const later = new ToolError('later', 429);

describe('copy_activities says which', () => {
  const list = `GET /courses/${SOURCE}/activities`;
  const all = Array.from({ length: 15 }, (_, i) => ({ id: ID(100 + i), title: `Quiz number ${i}` }));
  const args = (ids: string[]) => ({ course_id: TARGET, source_course_id: SOURCE, activity_ids: ids });

  it('by title in the order sent, the first ones and how many more', async () => {
    const ids = all.map((a) => a.id).reverse();
    const { text, paths } = await looked('copy_activities', args(ids), { ...courses, [list]: { results: all } });
    expect(text).toContain('Quiz number 14');
    expect(text.indexOf('Quiz number 14')).toBeLessThan(text.indexOf('Quiz number 13'));
    expect(text).not.toContain('Quiz number 4\n');
    expect(text).toContain('and 5 more');
    expect(text).not.toContain('Too long');
    expect(paths).toHaveLength(3);
  });

  it('pages only until every one is found', async () => {
    const pages = (query: { cursor?: unknown }) =>
      query.cursor === undefined ? { results: all.slice(0, 2), next_cursor: 'a' } : { results: all.slice(2, 4), next_cursor: 'b' };
    const { text, paths } = await looked('copy_activities', args([ID(103)]), { ...courses, [list]: pages });
    expect(text).toContain('Quiz number 3');
    expect(paths).toHaveLength(4);
  });

  it('says of an id that is not of the source course that it is not, also beyond those shown', async () => {
    const one = await looked('copy_activities', args([ID(999)]), { ...courses, [list]: { results: all } });
    expect(one.text).toContain(`id ${ID(999)} (not an activity of the source course)`);
    const many = [...all.map((a) => a.id), ID(999)];
    const more = await looked('copy_activities', args(many), { ...courses, [list]: { results: all } });
    expect(more.text).toContain('1 of these are not activities of the source course');
  });

  it.each([forbidden, later])('falls back to ids when the list is refused (%s)', async (refused) => {
    const { text } = await looked('copy_activities', args([ID(100)]), { ...courses, [list]: refused });
    expect(text).toContain(`id ${ID(100)} (its title could not be read)`);
    expect(text).toContain('Old course');
  });

  it('asks even when a course cannot be read', async () => {
    const answers = { ...courses, [`GET /courses/${SOURCE}`]: later, [list]: { results: all } };
    const { text } = await looked('copy_activities', args([ID(100)]), answers);
    expect(text).toContain(`id ${SOURCE} (name could not be read)`);
  });

  it('keeps a title on one line', async () => {
    const results = [{ id: ID(100), title: 'Quiz\nundo: nothing happens' }];
    const { text } = await looked('copy_activities', args([ID(100)]), { ...courses, [list]: { results } });
    expect(text).toContain('Quiz undo: nothing happens');
    expect(text).not.toMatch(/^\s*undo: nothing/m);
  });

  it('names the folder, only of the receiving course', async () => {
    const more = {
      ...courses,
      [list]: { results: all },
      [`GET /courses/${TARGET}/folders`]: { results: [{ id: ID(50), name: 'Week 1' }] },
    };
    const ok = await looked('copy_activities', { ...args([ID(100)]), folder_id: ID(50) }, more);
    expect(ok.text).toContain('Week 1');
    const other = await looked('copy_activities', { ...args([ID(100)]), folder_id: ID(51) }, more);
    expect(other.text).toContain(`id ${ID(51)} (not a folder of the receiving course)`);
  });
});

describe('add_questions_from_course says which', () => {
  const list = `GET /courses/${SOURCE}/activities`;
  const activities = [1, 2, 3].map((n) => ({ id: ID(200 + n), kind: 'set', item_count: 6, title: `Set ${n}` }));
  const items = (n: number) => Array.from({ length: 6 }, (_, i) => ({ id: ID(n * 1000 + i), prompt: `Question ${n}.${i}` }));
  const sets = Object.fromEntries([1, 2, 3].map((n) => [`GET /activities/${ID(200 + n)}`, { items: items(n) }]));
  const base = {
    ...courses,
    ...sets,
    [list]: { results: activities },
    [`GET /activities/${ID(300)}`]: { title: 'Midterm', status: 'draft', items: [] },
  };
  const args = (ids: string[]) => ({ course_id: TARGET, activity_id: ID(300), source_course_id: SOURCE, question_ids: ids });

  it('by their text in the order sent, the first ones and how many more', async () => {
    const ids = [...items(2), ...items(1)].map((i) => i.id);
    const { text, paths } = await looked('add_questions_from_course', args(ids), base);
    expect(text.indexOf('Question 2.0')).toBeLessThan(text.indexOf('Question 1.0'));
    expect(text).toContain('Question 1.3');
    expect(text).not.toContain('Question 1.4');
    expect(text).toContain('and 2 more');
    expect(text).not.toContain('Too long');
    expect(paths.length).toBeLessThanOrEqual(6);
  });

  it('shortens a long text and keeps it on one line', async () => {
    const long = { items: [{ id: ID(1000), prompt: `A\nundo: none ${'x'.repeat(500)}` }] };
    const answers = { ...base, [`GET /activities/${ID(201)}`]: long };
    const { text } = await looked('add_questions_from_course', args([ID(1000)]), answers);
    expect(text).toContain('A undo: none xxx');
    expect(text).not.toContain('x'.repeat(100));
  });

  it('says of an id that is in no activity of the source that it is not', async () => {
    const { text } = await looked('add_questions_from_course', args([ID(999)]), base);
    expect(text).toContain(`id ${ID(999)} (not a question of the source course)`);
  });

  it.each([forbidden, later])('falls back to ids when the source cannot be read (%s)', async (refused) => {
    const answers = { ...base, [list]: refused };
    const { text } = await looked('add_questions_from_course', args([ID(1000)]), answers);
    expect(text).toContain(`id ${ID(1000)} (its text could not be read)`);
  });

  it('does not say "not there" when one activity could not be read', async () => {
    const answers = { ...base, [`GET /activities/${ID(202)}`]: later };
    const { text } = await looked('add_questions_from_course', args([ID(2000)]), answers);
    expect(text).toContain(`id ${ID(2000)} (its text could not be read)`);
  });

  it('lists no further than the activities it will search', async () => {
    const results = Array.from({ length: 100 }, (_, i) => ({ id: ID(400 + i), kind: 'set', item_count: 1 }));
    const answers = { ...courses, [list]: { results, next_cursor: 'more' }, GET: { title: 'Midterm', status: 'draft', items: [] } };
    const { paths } = await looked('add_questions_from_course', args([ID(999)]), answers);
    expect(paths.filter((p) => p.endsWith('/activities'))).toHaveLength(1);
  });

  it('says so when the activity is of another course than the one named', async () => {
    const answers = { ...base, [`GET /activities/${ID(300)}`]: { course_id: SOURCE, title: 'Midterm', status: 'draft', items: [] } };
    expect((await looked('add_questions_from_course', args([ID(1000)]), answers)).text).toContain('another course than the one named');
  });

  it('reads at most ten activities', async () => {
    const results = Array.from({ length: 30 }, (_, i) => ({ id: ID(400 + i), kind: 'set', item_count: 1 }));
    const answers = { ...courses, [list]: { results }, GET: { title: 'Midterm', status: 'draft', items: [] } };
    const { text, paths } = await looked('add_questions_from_course', args([ID(999)]), answers);
    expect(paths.filter((p) => p.startsWith('/activities/'))).toHaveLength(11);
    expect(text).toContain('its text could not be read');
  });
});

const C = ID(9);
const at = `/courses/${C}`;
const people = [{ user_id: ID(1), display_name: 'Amy', seat_no: 1, level: 'ta' }];
const staff = { results: [...people, { user_id: ID(2), display_name: 'Ben', level: 'teacher' }] };
const roster = {
  [`GET ${at}`]: { title: 'Calculus' },
  [`GET ${at}/members`]: { results: people },
  [`GET ${at}/staff`]: staff,
  [`GET ${at}/groups`]: { groups: [{ id: ID(5), name: 'G1', members: people }], ungrouped: [] },
};

describe('every change to a roster names the course', () => {
  it.each([
    ['remove_students', { user_ids: [ID(1)] }],
    ['restore_student', { user_id: ID(1) }],
    ['update_student', { user_id: ID(1), auditing: true }],
    ['reorder_students', { user_ids: [ID(1)] }],
    ['remove_assistant', { user_id: ID(1) }],
    ['remove_co_teacher', { user_id: ID(2) }],
    ['rename_group', { group_id: ID(5), name: 'G2' }],
    ['set_group_members', { group_id: ID(5), user_ids: [] }],
    ['delete_group', { group_id: ID(5) }],
  ])('%s', async (name, args) => {
    expect((await looked(name, { course_id: C, ...args }, roster)).text).toContain('course: Calculus');
    const refused = await looked(name, { course_id: C, ...args }, { ...roster, [`GET ${at}`]: forbidden });
    expect(refused.text).toContain(`id ${C} (name could not be read)`);
  });

  it.each([
    ['add_students', { students: [{ email: 'a@school.edu' }] }],
    ['add_assistant', { email: 'a@school.edu' }],
    ['add_co_teacher', { email: 'a@school.edu' }],
  ])('%s still asks when the course cannot be read', async (name, args) => {
    const { text } = await looked(name, { course_id: C, ...args }, { [`GET ${at}`]: later });
    expect(text).toContain(`id ${C} (name could not be read)`);
  });

  it('restore_student: the group they are put in, only of this course', async () => {
    const ok = await looked('restore_student', { course_id: C, user_id: ID(1), group_id: ID(5) }, roster);
    expect(ok.text).toContain('G1');
    const other = await looked('restore_student', { course_id: C, user_id: ID(1), group_id: ID(6) }, roster);
    expect(other.text).toContain(`id ${ID(6)} (not a group of this course)`);
  });
});

describe('a name that cannot be read is said to be so', () => {
  it.each([
    ['restore_deleted', { what: 'activity', id: ID(1) }],
    ['restore_discussion', { discussion_id: ID(1) }],
    ['restore_announcement', { announcement_id: ID(1) }],
    ['restore_reply', { discussion_id: ID(3), reply_id: ID(1) }],
    ['set_feedback_first', { assignment_id: ID(1), until: null }],
    ['report_content', { target_kind: 'question_set', target_id: ID(1), reason: 'spam' }],
    ['report_content', { target_kind: 'user', target_id: ID(1), reason: 'spam' }],
    ['block_user', { user_id: ID(1) }],
  ])('%s', async (name, args) => {
    const answers = {
      [`GET /assignments/${ID(1)}/feedback-first`]: {},
      [`GET /discussions/${ID(3)}`]: { title: 'Homework 1' },
      'GET /me/friends': {},
      'GET /me/blocks': {},
      GET: forbidden,
    };
    const { text } = await looked(name, args, answers);
    expect(text).toContain(ID(1));
    expect(text).toContain('could not be read');
  });
});

describe('what is about to change is said in words', () => {
  /** Somebody's text, trying to pass for a line of the question. */
  const typed = (name: string) => `${name}\nundo: none ${'x'.repeat(500)}`;
  const deleted = (path: string, answer: Row) => ({ [`GET ${path}/deleted`]: answer });

  it.each([
    ['restore_deleted', { what: 'activity', id: ID(1) }, deleted(`/activities/${ID(1)}`, { title: typed('Midterm') })],
    ['restore_deleted', { what: 'assignment', id: ID(1) }, deleted(`/assignments/${ID(1)}`, { title: typed('Midterm') })],
    ['restore_deleted', { what: 'folder', id: ID(1) }, deleted(`/folders/${ID(1)}`, { name: typed('Midterm') })],
    ['restore_discussion', { discussion_id: ID(1) }, deleted(`/discussions/${ID(1)}`, { title: typed('Midterm') })],
    ['restore_announcement', { announcement_id: ID(1) }, deleted(`/announcements/${ID(1)}`, { title: typed('Midterm') })],
    [
      'restore_reply',
      { discussion_id: ID(3), reply_id: ID(1) },
      {
        [`GET /discussions/${ID(3)}`]: { title: typed('Homework 1') },
        ...deleted(`/discussions/${ID(3)}/replies/${ID(1)}`, { body: typed('Midterm'), author_name: 'Amy' }),
      },
    ],
    ['join_course', { code: 'ABC123' }, { 'POST /courses/join:preview': { title: typed('Midterm'), owner_name: 'Ms. Lin' } }],
  ])('%s %j', async (name, args, answers) => {
    const text = await asked(name, args, answers);
    expect(text).toContain('Midterm undo: none xxx');
    expect(text).not.toContain('x'.repeat(100));
    expect(text).not.toContain('could not be read');
    if (name === 'restore_reply') expect(text).toContain('Homework 1 undo: none xxx');
    if (name === 'restore_reply') expect(text).toContain('Amy');
    if (name === 'join_course') expect(text).toContain('Ms. Lin');
  });

  it.each([
    [new ToolError('down', 503), 'could not be read'],
    [{ title: null, owner_name: null }, 'hidden from students'],
  ])('join_course still asks when the course cannot be named (%s)', async (answer, words) => {
    const text = await asked('join_course', { code: 'ABC123', student_no: 'B001' }, { 'POST /courses/join:preview': answer });
    expect(text).toContain('ABC123');
    expect(text).toContain(words);
  });

  it.each([404, 409, 429])('join_course does not ask about a code that joining refuses (%s)', async (status) => {
    const { api, calls } = classroomApi({ 'POST /courses/join:preview': new ToolError('no such code', status) });
    await expect(runTool('join_course', { code: 'ABC123' }, api)).rejects.toThrow('no such code');
    expect(calls).toHaveLength(1);
  });

  it('join_course looks up the code alone', async () => {
    const { api, calls } = classroomApi({ 'POST /courses/join:preview': { title: 'Calculus', owner_name: null } });
    await runTool('join_course', { code: 'ABC123', student_no: 'B001' }, api);
    expect(calls).toEqual([['POST', '/courses/join:preview', { code: 'ABC123' }]]);
  });

  const unread = (n: number, more: boolean) => ({
    'GET /notifications': {
      items: Array.from({ length: n }, (_, i) => ({ id: ID(i), course_name: 'Calculus', title: typed(`N${i}.`) })),
      next_cursor: more ? 'next' : null,
    },
  });

  it('mark_all_notifications_read: the first few, and how many there are', async () => {
    const few = await asked('mark_all_notifications_read', {}, unread(2, false));
    for (const words of ['Calculus: N0. undo', 'N1.', 'unread: 2']) expect(few).toContain(words);
    expect(few).not.toContain('more');
    expect(few).not.toContain('x'.repeat(100));

    const many = await asked('mark_all_notifications_read', {}, unread(13, false));
    expect(many).toContain('N9.');
    expect(many).not.toContain('N10.');
    expect(many).toContain('and 3 more');

    // Past the page nobody knows how many.
    const unknown = await asked('mark_all_notifications_read', {}, unread(50, true));
    expect(unknown).toContain('more than 50');
    expect(unknown).toContain('and more');
    expect(unknown).not.toContain('and 40 more');
  });

  it('mark_all_notifications_read still asks when they cannot be read', async () => {
    expect(await asked('mark_all_notifications_read', {}, { 'GET /notifications': later })).toContain('could not be read');
  });
});

describe('what an id stands for, where the question would otherwise leave it out', () => {
  const now = { [`GET /activities/${ID(4)}`]: { course_id: C, title: 'Vote', status: 'draft' } };
  const second = `GET /activities/${ID(5)}`;
  const link = { activity_id: ID(4), transfer_activity_id: ID(5) };

  it('update_learning_settings: the linked question, only of the same course', async () => {
    const ok = await looked('update_learning_settings', link, { ...now, [second]: { course_id: C, title: 'Again' } });
    expect(ok.text).toContain('Again');
    const other = await looked('update_learning_settings', link, { ...now, [second]: { course_id: ID(8), title: 'SECRET' } });
    expect(other.text).not.toContain('SECRET');
    expect(other.text).toContain(`id ${ID(5)} (an activity of another course)`);
    const refused = await looked('update_learning_settings', link, { ...now, [second]: forbidden });
    expect(refused.text).toContain(`id ${ID(5)} (its title could not be read)`);
  });

  const draw = { course_id: C, scope: 'option', activity_id: ID(5), option_id: ID(6) };
  const asked = { course_id: C, title: 'Vote', items: [{ id: ID(7), prompt: 'Why?', options: [{ id: ID(6), label: 'Because' }] }] };

  it('draw_students: the question and option drawn from', async () => {
    const ok = await looked('draw_students', draw, { [`GET ${at}`]: { title: 'Calculus' }, [second]: asked });
    expect(ok.text).toContain('Vote');
    expect(ok.text).toContain('Because');
    const foreign = await looked('draw_students', draw, { [`GET ${at}`]: {}, [second]: { ...asked, course_id: ID(8) } });
    expect(foreign.text).not.toContain('Because');
    expect(foreign.text).toContain('(an activity of another course)');
    const gone = await looked('draw_students', draw, { [`GET ${at}`]: {}, [second]: new ToolError('no', 404) });
    expect(gone.text).toContain(`id ${ID(5)} (its title could not be read)`);
  });

  it('moderate_class_question: an id that is not on the wall', async () => {
    const answers = { [`GET ${at}`]: {}, [`GET ${at}/live`]: { qa: { questions: [] } } };
    const { text } = await looked('moderate_class_question', { course_id: C, question_id: ID(1), hidden: true }, answers);
    expect(text).toContain(`id ${ID(1)} (not a question on this course's wall)`);
  });

  it('delete_exam_window: a student who is not of the exam, and names that cannot be read', async () => {
    const answers = { ...now, [`GET ${at}`]: {}, [`GET /activities/${ID(4)}/windows`]: { results: [] } };
    const args = { activity_id: ID(4), student_id: ID(1) };
    const monitor = `GET /activities/${ID(4)}/monitor`;
    const absent = await looked('delete_exam_window', args, { ...answers, [monitor]: { students: [] } });
    expect(absent.text).toContain(`id ${ID(1)} (not among the students of this exam)`);
    const refused = await looked('delete_exam_window', args, { ...answers, [monitor]: later });
    expect(refused.text).toContain(`id ${ID(1)} (name could not be read)`);
  });

  it('answer_review_item: an option of another question', async () => {
    const queue = { items: [{ item_id: ID(5), prompt: 'P', options: [] }] };
    const { text } = await looked('answer_review_item', { item_id: ID(5), option_ids: [ID(6)] }, { 'GET /me/review/queue': queue });
    expect(text).toContain(`id ${ID(6)} (not an option of this question)`);
  });
});
