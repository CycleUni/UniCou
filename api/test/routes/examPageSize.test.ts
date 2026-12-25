/**
 * The exam setting `page_size` (SDD §22.93): how many questions a page of the paper shows; null = all on one page.
 * The server only stores and sends it; the App cuts the pages from the student's own paper.
 */
import { describe, expect, it } from 'vitest';
import { examSettingsOf } from '../../src/durable-objects/live/policies/exam';
import { call } from '../helpers/app';
import { bearer, createCourse, type TestUser } from '../helpers/fixtures';
import { liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';
import { d1 } from '../pg';

const ITEMS = [{ type: 'single', prompt: 'Q', points: 1, options: [{ label: 'a', is_correct: true }, { label: 'b' }] }];

interface Exam {
  id: string;
  rev: number;
  exam: { page_size: number | null };
}

const create = (lc: LiveCourse, exam?: Record<string, unknown>) =>
  call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Quiz', items: ITEMS, ...(exam ? { exam } : {}) },
    headers: lc.staffHeaders,
  });

async function createExam(lc: LiveCourse, exam?: Record<string, unknown>): Promise<Exam> {
  const res = await create(lc, exam);
  expect(res.status).toBe(201);
  return res.json();
}

const read = async (lc: LiveCourse, id: string) => (await call('GET', `/activities/${id}`, { headers: lc.staffHeaders })).json<Exam>();

describe('exam page_size', () => {
  it('defaults to null; staff write it on create and edit and read it back', async () => {
    const lc = await liveCourse(0);
    expect((await createExam(lc)).exam.page_size).toBeNull();
    expect((await createExam(lc, { page_size: null })).exam.page_size).toBeNull();
    expect((await createExam(lc, { page_size: 1 })).exam.page_size).toBe(1);
    const q = await createExam(lc, { page_size: 50 });
    expect((await read(lc, q.id)).exam.page_size).toBe(50);
    const res = await call('PUT', `/activities/${q.id}`, { body: { rev: q.rev, exam: { page_size: 5 } }, headers: lc.staffHeaders });
    expect(res.status).toBe(200);
    expect((await read(lc, q.id)).exam.page_size).toBe(5);
  });

  it('refuses anything that is not an integer from 1 to 50', async () => {
    const lc = await liveCourse(0);
    for (const page_size of [0, 51, 1.5, '5']) {
      const res = await create(lc, { page_size });
      expect(res.status, JSON.stringify(page_size)).toBe(400);
      expect((await res.json<{ error: { fields: unknown } }>()).error.fields).toMatchObject({
        'exam.page_size': 'exam.validation.pageSize',
      });
    }
  });

  it('the paper of a student carries it', async () => {
    const lc = await liveCourse(1);
    const s = lc.students[0] as TestUser;
    const q = await createExam(lc, { page_size: 2 });
    await playQuestion(lc, q as unknown as Question);
    const res = await call('GET', `/activities/${q.id}`, { headers: await bearer(s) });
    expect(res.status).toBe(200);
    expect((await res.json<Exam>()).exam.page_size).toBe(2);
  });

  it('a duplicate and a course copy keep it', async () => {
    const lc = await liveCourse(0);
    const q = await createExam(lc, { page_size: 10 });
    const dup = await (await call('POST', `/activities/${q.id}/duplicate`, { headers: lc.staffHeaders })).json<Exam>();
    expect(dup.exam.page_size).toBe(10);
    const other = await createCourse(lc.teacher, { title: 'Other' });
    const copied = await call('POST', `/courses/${other}/copy-activities`, {
      headers: lc.staffHeaders,
      body: { source_course_id: lc.cid, activity_ids: [q.id] },
    });
    expect(copied.status).toBe(201);
    const [c] = (await copied.json<{ results: { id: string }[] }>()).results;
    expect((await read(lc, c?.id ?? '')).exam.page_size).toBe(10);
  });

  it('changing the monitor through the SEB settings keeps it', async () => {
    const lc = await liveCourse(0);
    const q = await createExam(lc, { page_size: 5 });
    const res = await call('PUT', `/activities/${q.id}/seb/settings`, {
      body: { mode: 'off', monitor: { enabled: true } },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(200);
    expect((await read(lc, q.id)).exam).toMatchObject({ monitor: true, page_size: 5 });
  });

  it('a malformed stored value reads as null', async () => {
    for (const bad of [0, 51, 1.5, -1, '5', true, {}, null]) {
      expect(examSettingsOf(JSON.stringify({ page_size: bad })).page_size, JSON.stringify(bad)).toBeNull();
    }
    expect(examSettingsOf('{"page_size":1}').page_size).toBe(1);
    expect(examSettingsOf('{"page_size":50}').page_size).toBe(50);
    const lc = await liveCourse(0);
    const q = await createExam(lc);
    await d1.prepare(`UPDATE activities SET settings_json = ? WHERE id = ?`).bind('{"page_size":"all"}', q.id).run();
    expect((await read(lc, q.id)).exam.page_size).toBeNull();
  });
});
