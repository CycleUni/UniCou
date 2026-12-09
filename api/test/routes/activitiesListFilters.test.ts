import { describe, expect, it } from 'vitest';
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
});
