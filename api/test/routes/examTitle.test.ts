/** Exam titles must not quote the paper (SDD §22.48): new exams need a title, old automatic ones are hidden from students. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { HIDDEN_EXAM_TITLE, isAutoTitle } from '../../src/services/activities/titles';
import { call } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { connect, createQuestion, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

const PROMPT = 'SECRET-PROMPT: which year did the treaty take effect, and who signed it?';
const item = { type: 'single', prompt: PROMPT, points: 1, options: [{ label: 'A', is_correct: true }, { label: 'B' }] };

const create = (lc: LiveCourse, body: Record<string, unknown>) =>
  call('POST', `/courses/${lc.cid}/activities`, { body: { items: [item], ...body }, headers: lc.staffHeaders });

describe('isAutoTitle', () => {
  it('knows a title cut from a question, however it was cut', () => {
    expect(isAutoTitle(PROMPT.slice(0, 50), [PROMPT])).toBe(true);
    expect(isAutoTitle('2 + 2?', ['other', '  2 + 2?  '])).toBe(true);
    const emoji = `${'a'.repeat(49)}😀 tail`;
    expect(isAutoTitle(Array.from(emoji).slice(0, 50).join(''), [emoji])).toBe(true);
    // What the database keeps of a UTF-16 cut through the emoji.
    expect(isAutoTitle(`${'a'.repeat(49)}�`, [emoji])).toBe(true);
    expect(isAutoTitle('Midterm', [PROMPT, ''])).toBe(false);
    expect(isAutoTitle('SECRET', [PROMPT])).toBe(false);
  });
});

describe('creating', () => {
  it('an exam needs a title, draft or ready; other kinds are still named after the question', async () => {
    const lc = await liveCourse(0);
    for (const body of [{ kind: 'exam' }, { kind: 'exam', status: 'draft' }]) {
      const res = await create(lc, body);
      expect(res.status).toBe(400);
      expect((await res.json<{ error: { fields: unknown } }>()).error.fields).toEqual({ title: 'exam.validation.titleRequired' });
    }
    expect((await create(lc, { kind: 'exam', title: '   ' })).status).toBe(400);
    expect((await create(lc, { kind: 'exam', title: 'Midterm' })).status).toBe(201);
    expect(await (await create(lc, {})).json()).toMatchObject({ title: PROMPT.slice(0, 50) });
  });
});

describe('Safe Exam Browser', () => {
  it('cannot be required while the title quotes a question', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc, { title: undefined }, { prompt: PROMPT });
    const put = (body: Record<string, unknown>) => call('PUT', `/activities/${q.id}/seb/settings`, { body, headers: lc.staffHeaders });
    for (const body of [{ mode: 'required' }, { mode: 'off', take_a_test: { mode: 'required' } }]) {
      const res = await put(body);
      expect(res.status).toBe(400);
      expect((await res.json<{ error: { reason: string } }>()).error.reason).toBe('seb.needTitle');
    }
    // Recording only, or switching off, locks nothing.
    expect((await put({ mode: 'record' })).status).toBe(200);
    expect((await put({ mode: 'off' })).status).toBe(200);
    const named = await call('PUT', `/activities/${q.id}`, { body: { rev: 0, title: 'Locked quiz' }, headers: lc.staffHeaders });
    expect(named.status).toBe(200);
    expect((await put({ mode: 'required' })).status).toBe(200);
  });
});

/** An exam saved before titles were required: its title is the start of the first question. */
async function oldExam() {
  const lc = await liveCourse(1);
  const exam = await (await create(lc, { kind: 'exam', title: 'x' })).json<Question>();
  await env.UNICOU_DB.prepare('UPDATE activities SET title = ? WHERE id = ?').bind(PROMPT.slice(0, 50), exam.id).run();
  return { lc, exam, student: lc.students[0] as TestUser };
}

describe('an old automatic title', () => {
  it('is hidden from students in the list, the activity, Home and the live channel; staff still see it', async () => {
    const { lc, exam, student } = await oldExam();
    const sh = await bearer(student);
    const { socket } = await connect(lc, student);
    await playQuestion(lc, exam);
    const opened = await socket?.next('activity.opened');
    expect(JSON.stringify(opened)).toContain(HIDDEN_EXAM_TITLE);

    const text = async (path: string, headers = sh) => {
      const res = await call('GET', path, { headers });
      expect(res.status).toBe(200);
      return res.text();
    };
    const title = PROMPT.slice(0, 50);
    for (const path of [`/courses/${lc.cid}/activities`, `/activities/${exam.id}`, '/me/home', `/courses/${lc.cid}/live`]) {
      const body = await text(path);
      expect(body, path).toContain(`"title":"${HIDDEN_EXAM_TITLE}"`);
      expect(body, path).not.toContain(`"title":"${title}`);
    }
    for (const path of [`/courses/${lc.cid}/activities`, `/activities/${exam.id}`, `/courses/${lc.cid}/live`]) {
      expect(await text(path, lc.staffHeaders), path).toContain(`"title":"${title}`);
    }
    socket?.ws.close();
  });

  it('a title the teacher wrote is shown', async () => {
    const lc = await liveCourse(1);
    const exam = await (await create(lc, { kind: 'exam', title: 'Midterm' })).json<Question>();
    await playQuestion(lc, exam);
    const headers = await bearer(lc.students[0] as TestUser);
    for (const path of [`/courses/${lc.cid}/activities`, `/activities/${exam.id}`, '/me/home', `/courses/${lc.cid}/live`]) {
      expect(await (await call('GET', path, { headers })).text(), path).toContain('"title":"Midterm"');
    }
  });
});
