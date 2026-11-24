/** SDD §10.7: live counts, throttled stats.update to staff, rebuild after eviction. */
import { describe, expect, it } from 'vitest';
import { computeStats } from '../../src/durable-objects/live/policies/stats';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { answer, connect, createQuestion, drainAlarms, evictDurableObject, liveCourse, opt, playQuestion } from '../helpers/live';

describe('computeStats', () => {
  const config = {
    anonymous: false,
    roster_count: 3,
    items: [
      {
        id: 'i',
        type: 'single' as const,
        prompt: '',
        max_chars: 1,
        options: [
          { id: 'a', label: 'A', is_correct: true },
          { id: 'b', label: 'B', is_correct: false },
        ],
      },
    ],
  };
  const answers = [
    { item_id: 'i', user_id: 'u1', answer_json: '{"options":["a"]}', is_correct: 1 },
    { item_id: 'i', user_id: 'u2', answer_json: '{"options":["b"]}', is_correct: 0 },
  ];
  it('counts options, correct answers and respondents', () => {
    expect(computeStats(config, answers, { includeUsers: true })).toEqual({
      answered_count: 2,
      roster_count: 3,
      items: [
        {
          item_id: 'i',
          type: 'single',
          answered_count: 2,
          option_counts: { a: 1, b: 1 },
          correct_count: 1,
          answered_user_ids: ['u1', 'u2'],
        },
      ],
    });
  });
  it('never lists respondents for anonymous activities, nor when not asked', () => {
    expect(computeStats({ ...config, anonymous: true }, answers, { includeUsers: true }).items[0]).not.toHaveProperty('answered_user_ids');
    expect(computeStats(config, answers, { includeUsers: false }).items[0]).not.toHaveProperty('answered_user_ids');
  });
});

describe('live stats', () => {
  it('staff get one throttled stats.update for a burst of answers', async () => {
    const lc = await liveCourse(3);
    const staff = (await connect(lc, lc.teacher)).socket;
    staff?.send('hello', {});
    await staff?.next('snapshot');
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    for (const s of lc.students) await answer(s, q, { options: [opt(q, 'B')] });
    await drainAlarms(lc.stub, { max: 1 });
    const upd = await staff?.next('stats.update');
    expect(upd?.data).toMatchObject({ activity_id: q.id, answered_count: 3, roster_count: 3 });
    expect(staff?.messages.filter((m) => m.type === 'stats.update')).toHaveLength(1);
    expect(
      (upd?.data.items as { option_counts: Record<string, number>; answered_user_ids: string[] }[])[0]?.option_counts[opt(q, 'B')],
    ).toBe(3);
    expect(POLICY.LIVE_STATS_THROTTLE_MS).toBe(500);
  });

  it('counts are rebuilt from storage after eviction (no in-memory state)', async () => {
    const lc = await liveCourse(2);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    for (const s of lc.students) await answer(s, q, { options: [opt(q, 'A')] });
    try {
      await evictDurableObject(lc.stub);
    } catch {
      /* not running */
    }
    const res = await (
      await call('GET', `/activities/${q.id}/stats`, { headers: lc.staffHeaders })
    ).json<{ source: string; stats: { answered_count: number } }>();
    expect(res).toMatchObject({ source: 'live', stats: { answered_count: 2 } });
  });
});
