/** D-05 / D-21: anonymous answers never reveal who; projector view hides names unless show_names. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { answer, connect, createQuestion, drainAlarms, liveCourse, opt, playQuestion } from '../helpers/live';

describe('anonymous activities', () => {
  it('responses, stats and pushes carry no user id or name — live and after close — though D1 keeps user_id', async () => {
    const lc = await liveCourse(2);
    const staff = (await connect(lc, lc.teacher)).socket;
    staff?.send('hello', {});
    await staff?.next('snapshot');
    const q = await createQuestion(lc, { anonymous: true });
    await playQuestion(lc, q);
    for (const s of lc.students) await answer(s, q, { options: [opt(q, 'A')] });
    const check = async () => {
      const r = await (
        await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders })
      ).json<{ anonymous: boolean; results: Record<string, unknown>[] }>();
      expect(r.anonymous).toBe(true);
      for (const row of r.results) {
        expect(row).not.toHaveProperty('user_id');
        expect(row).not.toHaveProperty('display_name');
      }
      const st = await (
        await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })
      ).json<{ stats: { items: Record<string, unknown>[] } }>();
      expect(st.stats.items[0]).not.toHaveProperty('answered_user_ids');
      const text = JSON.stringify([r, st]);
      for (const s of lc.students) expect(text).not.toContain(s.id);
    };
    await check();
    await drainAlarms(lc.stub, { max: 1 });
    const push = await staff?.next('stats.update');
    expect(JSON.stringify(push)).not.toContain(lc.students[0]?.id ?? '');
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    await check();
    const stored = await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM responses WHERE activity_id = ? AND user_id IS NOT NULL`)
      .bind(q.id)
      .first<{ n: number }>();
    expect(stored?.n).toBe(2); // kept, never exposed
  });

  it('cannot be switched back to named after it was played', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc, { anonymous: true });
    await playQuestion(lc, q);
    expect((await call('PUT', `/activities/${q.id}`, { body: { rev: 0, anonymous: false }, headers: lc.staffHeaders })).status).toBe(409);
  });
});

describe('projector names (D-21)', () => {
  it('named activity: console shows names; projector hides them until show_names', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await answer(lc.students[0] ?? lc.teacher, q, { options: [opt(q, 'B')] });
    const consoleView = await (
      await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders })
    ).json<{ results: Record<string, unknown>[] }>();
    expect(consoleView.results[0]).toHaveProperty('display_name');
    expect(consoleView.results[0]).toHaveProperty('user_id');
    const proj = await (
      await call('GET', `/activities/${q.id}/responses?view=projector`, { headers: lc.staffHeaders })
    ).json<{ results: Record<string, unknown>[] }>();
    expect(proj.results[0]).not.toHaveProperty('display_name');
    await call('PATCH', `/activities/${q.id}/live`, { body: { show_names: true }, headers: lc.staffHeaders });
    const proj2 = await (
      await call('GET', `/activities/${q.id}/responses?view=projector`, { headers: lc.staffHeaders })
    ).json<{ results: Record<string, unknown>[] }>();
    expect(proj2.results[0]).toHaveProperty('display_name');
  });
});
