/** Revealed while open (or from the start): each student sees the key only after answering, then cannot change it. */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { answer, connect, createQuestion, liveCourse, opt, playQuestion } from '../helpers/live';

type Opt = { is_correct?: boolean };

describe('reveal while open', () => {
  it('hides the key until the student answers, then sends it to them alone and locks the answer', async () => {
    const lc = await liveCourse(2);
    const [s1, s2] = lc.students;
    if (!s1 || !s2) throw new Error('two students');
    const q = await createQuestion(lc, { allow_revise: true });
    const w1 = (await connect(lc, s1)).socket;
    const w2 = (await connect(lc, s2)).socket;
    if (!w1 || !w2) throw new Error('sockets');
    await playQuestion(lc, q);
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });

    // Neither student got the key with the open / reveal events.
    for (const w of [w1, w2]) {
      await w.next('activity.updated');
      for (const m of w.messages.filter((x) => x.type === 'activity.opened' || x.type === 'activity.updated')) {
        const items = (m.data.items ?? []) as { options: Opt[] }[];
        expect(items.every((i) => i.options.every((o) => !('is_correct' in o)))).toBe(true);
      }
    }
    const read = async (u: { id: string }) =>
      (await (await call('GET', `/activities/${q.id}`, { headers: await bearer(u) })).json<{ items: { options: Opt[] }[] }>()).items[0]
        ?.options ?? [];
    expect((await read(s1)).every((o) => !('is_correct' in o))).toBe(true);

    expect((await answer(s1, q, { options: [opt(q, 'A')] })).status).toBe(200);
    // s1 now has the key (live and REST); s2 still does not.
    const keyed = (await w1.next('activity.updated')).data.items as { options: Opt[] }[];
    expect(keyed[0]?.options.some((o) => o.is_correct === true)).toBe(true);
    expect((await read(s1)).some((o) => o.is_correct === true)).toBe(true);
    expect((await read(s2)).every((o) => !('is_correct' in o))).toBe(true);
    expect((await call('GET', `/activities/${q.id}/stats`, { headers: await bearer(s1) })).status).toBe(200);
    expect((await call('GET', `/activities/${q.id}/stats`, { headers: await bearer(s2) })).status).toBe(403);

    // Revising after seeing the key is refused even with allow_revise.
    expect((await answer(s1, q, { options: [opt(q, 'B')] })).status).toBe(409);
    // s2 can still answer.
    expect((await answer(s2, q, { options: [opt(q, 'B')] })).status).toBe(200);
  });
});
