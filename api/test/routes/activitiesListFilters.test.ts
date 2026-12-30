import { describe, expect, it } from 'vitest';
import { d1 } from '../pg';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, clock, liveCourse, playQuestion, type Question } from '../helpers/live';

const ITEMS = [{ type: 'single', prompt: 'Q', points: 1, options: [{ label: 'A', is_correct: true }, { label: 'B' }] }];

describe('activity list filters: the exams on the live tab and the student’s exam list', () => {
  it('kind and opened_since narrow the list', async () => {
    const lc = await liveCourse(1);
    const make = async (kind: string, title: string) =>
      (
        await (
          await call('POST', `/courses/${lc.cid}/activities`, {
            body: kind === 'exam' ? { kind, title, items: ITEMS } : { kind, title, items: ITEMS },
            headers: lc.staffHeaders,
          })
        ).json<{ id: string }>()
      ).id;
    const early = await make('exam', 'Early');
    await playQuestion(lc, { id: early } as Question);
    advance(60_000);
    const since = clock();
    const today = await make('exam', 'Today');
    await playQuestion(lc, { id: today } as Question);
    const quiz = await make('question', 'Quiz');
    await playQuestion(lc, { id: quiz } as Question);

    const student = await bearer(lc.students[0] as { id: string });
    const ids = async (q: string) =>
      (
        await (await call('GET', `/courses/${lc.cid}/activities?${q}`, { headers: student })).json<{ results: { id: string }[] }>()
      ).results.map((a) => a.id);
    expect(new Set(await ids('kind=exam'))).toEqual(new Set([early, today]));
    expect(await ids(`kind=exam&opened_since=${since}`)).toEqual([today]);
    expect(await ids('kind=question')).toEqual([quiz]);
    expect((await call('GET', `/courses/${lc.cid}/activities?kind=nope`, { headers: student })).status).toBe(400);
  });

  it('the list is read before the role is known: a student gets no draft, and closed ones only with the history on', async () => {
    const lc = await liveCourse(2);
    const [student = lc.teacher, left = lc.teacher] = lc.students;
    const make = async (kind: string, title: string) =>
      (
        await (
          await call('POST', `/courses/${lc.cid}/activities`, { body: { kind, title, items: ITEMS }, headers: lc.staffHeaders })
        ).json<{
          id: string;
        }>()
      ).id;
    const draft = await make('question', 'Draft');
    const closed = await make('question', 'Closed');
    await playQuestion(lc, { id: closed } as Question);
    expect((await call('POST', `/activities/${closed}/close`, { headers: lc.staffHeaders })).status).toBeLessThan(300);
    const open = await make('question', 'Open');
    await playQuestion(lc, { id: open } as Question);
    await d1
      .prepare("UPDATE activities SET status = 'closed', closed_at = ?, flushed_at = ? WHERE id = ?")
      .bind(clock(), clock(), closed)
      .run();
    const history = (on: 0 | 1) => d1.prepare('UPDATE courses SET student_history_enabled = ? WHERE id = ?').bind(on, lc.cid).run();
    const get = async (headers: Record<string, string>, q = '') => {
      const res = await call('GET', `/courses/${lc.cid}/activities${q}`, { headers });
      const body = await res.json<{ results?: { id: string }[]; next_cursor?: string | null }>();
      return { status: res.status, ids: body.results?.map((a) => a.id), next: body.next_cursor };
    };
    const mine = await bearer(student);
    await history(0);
    expect(await get(mine)).toMatchObject({ status: 200, ids: [open] });
    expect((await get(mine, '?status=draft')).ids).toEqual([]);
    await history(1);
    expect((await get(mine)).ids).toEqual([open, closed]);
    expect((await get(lc.staffHeaders)).ids).toEqual([open, closed, draft]);
    // Pages, each with the same rules.
    const first = await get(mine, '?limit=1');
    expect(first.ids).toEqual([open]);
    expect((await get(mine, `?limit=1&cursor=${encodeURIComponent(first.next ?? '')}`)).ids).toEqual([closed]);
    // Someone who left the course reads nothing.
    await d1
      .prepare("UPDATE course_members SET status = 'removed', removed_at = ? WHERE course_id = ? AND user_id = ?")
      .bind(clock(), lc.cid, left.id)
      .run();
    expect(await get(await bearer(left))).toMatchObject({ status: 404, ids: undefined });
  });
});
