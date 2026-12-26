/**
 * A revealed question's marks and its settled state reach each student in the class's own events, so a class does
 * not re-read its answers, the question or the counts over REST the moment a teacher reveals or ends it.
 */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { answer, connect, createQuestion, drainAlarms, hello, liveCourse, opt, playQuestion, type TestSocket } from '../helpers/live';

type Opt = { is_correct?: boolean };

const sockets = async (lc: Awaited<ReturnType<typeof liveCourse>>) => {
  const out: TestSocket[] = [];
  for (const s of lc.students) {
    const w = (await connect(lc, s)).socket;
    await hello(w);
    if (!w) throw new Error('socket');
    out.push(w);
  }
  return out;
};

describe('marks and settled state in the push', () => {
  it('reveal: each student who answered gets their own mark with the key; one who did not gets neither', async () => {
    const lc = await liveCourse(3);
    const q = await createQuestion(lc);
    const item = q.items[0]?.id ?? '';
    const [w1, w2, w3] = await sockets(lc);
    if (!w1 || !w2 || !w3) throw new Error('three sockets');
    await playQuestion(lc, q);
    const [s1, s2] = lc.students;
    if (!s1 || !s2) throw new Error('students');
    expect((await answer(s1, q, { options: [opt(q, 'B')] })).status).toBe(200);
    expect((await answer(s2, q, { options: [opt(q, 'A')] })).status).toBe(200);
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });

    expect((await w1.next('activity.updated')).data.my_correct).toEqual({ [item]: true });
    expect((await w2.next('activity.updated')).data.my_correct).toEqual({ [item]: false });
    const unanswered = (await w3.next('activity.updated')).data;
    expect(unanswered.my_correct).toBeUndefined();
    expect(((unanswered.items ?? []) as { options: Opt[] }[]).every((i) => i.options.every((o) => !('is_correct' in o)))).toBe(true);
  });

  it('settled: the key, the final counts and each student’s mark; unrevealed, only that it was not revealed', async () => {
    const lc = await liveCourse(2);
    const q = await createQuestion(lc);
    const hidden = await createQuestion(lc, { title: 'Q2' });
    const item = q.items[0]?.id ?? '';
    const [w1, w2] = await sockets(lc);
    if (!w1 || !w2) throw new Error('two sockets');
    const [s1] = lc.students;
    if (!s1) throw new Error('student');
    await playQuestion(lc, q);
    expect((await answer(s1, q, { options: [opt(q, 'B')] })).status).toBe(200);
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);

    const mine = (await w1.next('activity.settled')).data;
    expect(mine).toMatchObject({ activity_id: q.id, revealed: true, my_correct: { [item]: true } });
    expect(((mine.items ?? []) as { options: Opt[] }[])[0]?.options.some((o) => o.is_correct === true)).toBe(true);
    expect(mine.stats).toMatchObject({ answered_count: 1, audience: 'students' });
    // Closed: everyone gets the key, as REST then shows it; no answer, no mark.
    const other = (await w2.next('activity.settled')).data;
    expect(other).toMatchObject({ revealed: true, my_correct: {} });
    expect(((other.items ?? []) as { options: Opt[] }[])[0]?.options.some((o) => o.is_correct === true)).toBe(true);

    await playQuestion(lc, hidden);
    expect((await answer(s1, hidden, { options: [opt(hidden, 'B')] })).status).toBe(200);
    expect((await call('POST', `/activities/${hidden.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
    await drainAlarms(lc.stub);
    const settled = w1.messages.filter((m) => m.type === 'activity.settled' && m.data.activity_id === hidden.id);
    expect(settled).toHaveLength(1);
    expect(settled[0]?.data).toMatchObject({ revealed: false });
    expect(settled[0]?.data.items).toBeUndefined();
    expect(settled[0]?.data.my_correct).toBeUndefined();
  });
});
