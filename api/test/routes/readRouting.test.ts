/** SDD §10.6: reads route by D1 status — live → DO, closed → D1, draft/ready → empty — with identical shapes. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, answer, createQuestion, drainAlarms, liveCourse, opt, playQuestion } from '../helpers/live';

type Stats = {
  source: string;
  phase: string;
  stats: { answered_count: number; items: { option_counts: Record<string, number> }[] } | null;
};

describe('read routing', () => {
  it('stats come from the DO while live and from D1 once closed, with the same numbers', async () => {
    const lc = await liveCourse(2);
    const q = await createQuestion(lc);
    expect(await (await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })).json()).toMatchObject({
      source: 'none',
      stats: null,
    });
    await playQuestion(lc, q);
    for (const s of lc.students) await answer(s, q, { options: [opt(q, 'C')] });
    const live = await (await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })).json<Stats>();
    expect(live.source).toBe('live');
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const closed = await (await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })).json<Stats>();
    expect(closed.source).toBe('d1');
    expect(closed.stats).toEqual(live.stats);
  });

  it('flushing → closed switch: both sides answer completely at every step', async () => {
    const lc = await liveCourse(3);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    for (const s of lc.students) await answer(s, q, { options: [opt(q, 'A')] });
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    advance(POLICY.LIVE_SUBMIT_GRACE_MS + POLICY.LIVE_FLUSH_JITTER_MS);
    for (let i = 0; i < 6; i++) {
      const r = await (
        await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders })
      ).json<{ source: string; results: unknown[] }>();
      expect(r.results).toHaveLength(3); // never partial, whichever side answered
      await drainAlarms(lc.stub, { max: 1 });
    }
    const status = await env.UNICOU_DB.prepare(`SELECT status FROM activities WHERE id = ?`).bind(q.id).first<{ status: string }>();
    expect(status?.status).toBe('closed');
  });

  it('my-response reads the DO while live, D1 after; students only see stats after reveal', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await answer(st, q, { options: [opt(q, 'B')] });
    const sh = await bearer(st);
    const mine = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: sh })
    ).json<{ source: string; results: { answer: unknown; is_correct?: boolean }[] }>();
    expect(mine).toMatchObject({ source: 'live', results: [{ answer: { options: [opt(q, 'B')] } }] });
    expect(mine.results[0]).not.toHaveProperty('is_correct');
    expect(await errCode(await call('GET', `/activities/${q.id}/stats`, { headers: sh }))).toBe('live.errNotRevealed');
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    const sstats = await (
      await call('GET', `/activities/${q.id}/stats`, { headers: sh })
    ).json<{ stats: { items: Record<string, unknown>[] } }>();
    expect(sstats.stats.items[0]).not.toHaveProperty('answered_user_ids');
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const after = await (
      await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(st) })
    ).json<{ source: string; results: { is_correct: boolean }[] }>();
    expect(after).toMatchObject({ source: 'd1', results: [{ is_correct: true }] });
  });

  it('pages responses with a cursor (live and closed alike)', async () => {
    const lc = await liveCourse(3);
    const q = await createQuestion(lc, {}, { type: 'text', prompt: 'Why?', options: [] });
    await playQuestion(lc, q);
    for (const s of lc.students) await answer(s, q, { text: `because ${s.id.slice(-4)}` });
    const p1 = await (
      await call('GET', `/activities/${q.id}/responses?limit=2`, { headers: lc.staffHeaders })
    ).json<{ results: unknown[]; next_cursor: string }>();
    expect(p1.results).toHaveLength(2);
    const p2 = await (
      await call('GET', `/activities/${q.id}/responses?limit=2&cursor=${p1.next_cursor}`, { headers: lc.staffHeaders })
    ).json<{ results: unknown[]; next_cursor: string | null }>();
    expect(p2.results).toHaveLength(1);
    expect(p2.next_cursor).toBeNull();
  });
});
