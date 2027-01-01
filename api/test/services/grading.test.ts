/** Pure exam scoring and ordering (T-EXAM-02～04, D-06) and exam statistics helpers (T-EXAM-06). */
import { describe, expect, it } from 'vitest';
import {
  earlyScoreOf,
  examOrder,
  examSettingsOf,
  examAccess,
  extraMsOf,
  drawItems,
  paperShape,
  examWindow,
  hasScorePrecision,
  orderSeed,
  roundScore,
  scoreAnswerJson,
  scoreChoice,
  shuffle,
} from '../../src/durable-objects/live/policies/exam';
import { distribution, median } from '../../src/services/exams/stats';

const multi = {
  type: 'multi',
  points: 4,
  options: [
    { id: 'a', is_correct: true },
    { id: 'b', is_correct: false },
    { id: 'c', is_correct: true },
    { id: 'd', is_correct: false },
  ],
};
const single = {
  type: 'single',
  points: 2.5,
  options: [
    { id: 'x', is_correct: true },
    { id: 'y', is_correct: false },
  ],
};

describe('scoreChoice (D-06)', () => {
  it('single: full points or zero', () => {
    expect(scoreChoice(single, ['x'], 'all_or_nothing')).toBe(2.5);
    expect(scoreChoice(single, ['y'], 'per_option')).toBe(0);
  });

  it('multi all_or_nothing (default): only the exact key scores', () => {
    expect(scoreChoice(multi, ['a', 'c'], 'all_or_nothing')).toBe(4);
    expect(scoreChoice(multi, ['c', 'a'], 'all_or_nothing')).toBe(4);
    expect(scoreChoice(multi, ['a'], 'all_or_nothing')).toBe(0);
    expect(scoreChoice(multi, ['a', 'b', 'c'], 'all_or_nothing')).toBe(0);
  });

  it('multi per_option: every option judged independently, never negative', () => {
    expect(scoreChoice(multi, ['a', 'c'], 'per_option')).toBe(4);
    expect(scoreChoice(multi, ['a'], 'per_option')).toBe(3);
    expect(scoreChoice(multi, ['a', 'b'], 'per_option')).toBe(2);
    expect(scoreChoice(multi, ['b', 'd'], 'per_option')).toBe(0);
    expect(scoreChoice({ ...multi, points: 1, options: multi.options.slice(0, 3) }, ['a'], 'per_option')).toBe(0.67);
  });

  it('manual items and items without points have no automatic score', () => {
    expect(scoreChoice({ type: 'text', points: 3, options: [] }, [], 'all_or_nothing')).toBeNull();
    expect(scoreChoice({ ...single, points: null }, ['x'], 'all_or_nothing')).toBeNull();
    expect(scoreAnswerJson(single, JSON.stringify({ text: 'hi' }), 'all_or_nothing')).toBeNull();
    expect(scoreAnswerJson(single, JSON.stringify({ options: ['x'] }), 'all_or_nothing')).toBe(2.5);
  });
});

describe('the score shown at hand-in (SDD §22.94)', () => {
  const items = [
    { id: 'right', points: 2 },
    { id: 'wrong', points: 3 },
    { id: 'blank', points: 4 },
    { id: 'essay', points: 5 },
    { id: 'given', points: 6, full_credit: true },
  ];

  it('an unmarked answer is pending, a blank one is worth nothing, and full points for everyone need no answer', () => {
    const answers = [
      { item_id: 'right', score: 2 },
      { item_id: 'wrong', score: 0 },
      { item_id: 'essay', score: null },
    ];
    expect(earlyScoreOf(items, answers)).toEqual({ score: 8, max: 20, pending_items: 1 });
    // Answered, the points are on the answer already and are not added a second time.
    expect(earlyScoreOf(items, [...answers, { item_id: 'given', score: 6 }])).toEqual({ score: 8, max: 20, pending_items: 1 });
    expect(earlyScoreOf(items, [])).toEqual({ score: 6, max: 20, pending_items: 0 });
  });
});

describe('order (T-EXAM-02)', () => {
  const items = Array.from({ length: 10 }, (_, i) => ({ id: `i${i}`, options: ['a', 'b', 'c', 'd'].map((o) => `${i}${o}`) }));

  it('seed is stable per student, run and activity', () => {
    expect(orderSeed('A', 1, 'u1')).toBe(orderSeed('A', 1, 'u1'));
    expect(orderSeed('A', 1, 'u1')).not.toBe(orderSeed('A', 1, 'u2'));
    expect(orderSeed('A', 1, 'u1')).not.toBe(orderSeed('A', 2, 'u1'));
    expect(orderSeed('A', 1, 'u1')).toBeGreaterThan(0);
    expect(orderSeed('A', 1, 'u1')).toBeLessThan(2 ** 31);
  });

  it('shuffle is a deterministic permutation', () => {
    const xs = Array.from({ length: 20 }, (_, i) => i);
    expect(shuffle(xs, 42)).toEqual(shuffle(xs, 42));
    expect([...shuffle(xs, 42)].sort((a, b) => a - b)).toEqual(xs);
    expect(shuffle(xs, 42)).not.toEqual(xs);
  });

  it('examOrder honours the settings', () => {
    expect(examOrder(items, 7, { shuffle_items: false, shuffle_options: false })).toEqual(items);
    const both = examOrder(items, 7, { shuffle_items: true, shuffle_options: true });
    expect(both).toEqual(examOrder(items, 7, { shuffle_items: true, shuffle_options: true }));
    expect(both.map((i) => i.id)).not.toEqual(items.map((i) => i.id));
    for (const i of both) expect([...i.options].sort()).toEqual(items.find((x) => x.id === i.id)?.options);
    const onlyOptions = examOrder(items, 7, { shuffle_items: false, shuffle_options: true });
    expect(onlyOptions.map((i) => i.id)).toEqual(items.map((i) => i.id));
  });

  // Written down from the code before parts existed: an exam that is running keeps the order its students know (SDD §22.96).
  it.each([
    [6, 1, 'q5bcad q2bcda q6abcd q3cdba q1cbad q4dabc'],
    [6, 7, 'q5abdc q2cabd q3cdba q4dcba q6dcba q1dbca'],
    [10, 123456789, 'q6adbc q10acbd q1bacd q5cbda q4cdab q8acdb q2cadb q7badc q9cbad q3bacd'],
    [10, 2147483647, 'q9dbca q6bdac q8cdba q7bcda q10dacb q1acbd q3cdba q4cdab q2cadb q5dabc'],
    [13, 987654, 'q5abcd q2bdca q12bdac q11bcda q9bcda q10badc q8cadb q3acdb q4acdb q13dbca q7dabc q6dcab q1dabc'],
  ])('a paper of %i questions without parts keeps its order for seed %i', (n, seed, expected) => {
    const paper = Array.from({ length: n }, (_, k) => ({ id: `q${k + 1}`, options: ['a', 'b', 'c', 'd'] }));
    const ids = expected.split(' ').map((x) => x.slice(0, -4));
    for (const p of [paper, paper.map((i) => ({ ...i, section: null }))]) {
      const both = examOrder(p, seed, { shuffle_items: true, shuffle_options: true });
      expect(both.map((i) => i.id + i.options.join('')).join(' ')).toBe(expected);
      expect(examOrder(p, seed, { shuffle_items: true, shuffle_options: false }).map((i) => i.id)).toEqual(ids);
    }
  });

  it('with parts, questions move only within their own part and the parts keep their order (SDD §22.96)', () => {
    const heading = (k: number) => (k < 2 ? null : k < 10 ? 'One' : k < 18 ? 'Two' : null);
    const paper = Array.from({ length: 20 }, (_, k) => ({ id: `q${k}`, section: heading(k), options: ['a', 'b'] }));
    const place = (from: number, to: number, seed: number) =>
      examOrder(paper, seed, { shuffle_items: true, shuffle_options: false })
        .slice(from, to)
        .map((i) => Number(i.id.slice(1)) - from);
    const all = Array.from({ length: 8 }, (_, k) => k);
    let moved = 0;
    let alike = 0;
    for (let seed = 1; seed <= 50; seed++) {
      const seen = examOrder(paper, seed, { shuffle_items: true, shuffle_options: false });
      expect(seen).toEqual(examOrder(paper, seed, { shuffle_items: true, shuffle_options: false }));
      expect(seen.map((i) => i.section)).toEqual(paper.map((i) => i.section));
      const [one, two] = [place(2, 10, seed), place(10, 18, seed)];
      for (const p of [one, two]) expect([...p].sort((x, y) => x - y)).toEqual(all);
      if (one.join() !== all.join()) moved++;
      if (one.join() === two.join()) alike++;
    }
    expect(moved).toBeGreaterThan(45);
    // Parts of the same length are not shuffled alike.
    expect(alike).toBeLessThan(5);
  });
});

describe('settings, precision, window', () => {
  it('settings default to all-or-nothing without shuffling', () => {
    expect(examSettingsOf(null)).toEqual({
      shuffle_items: false,
      shuffle_options: false,
      multi_scoring: 'all_or_nothing',
      monitor: false,
      monitor_fullscreen: false,
      cover_on_blur: false,
      watermark: false,
      draw_groups: [],
      page_size: null,
      review: 'full',
      timing: 'class',
      latest_end_at: null,
      score_on_submit: false,
    });
    expect(examSettingsOf('{"idem_key":"x"}').multi_scoring).toBe('all_or_nothing');
    expect(examSettingsOf('{"multi_scoring":"per_option","shuffle_items":true}')).toMatchObject({
      multi_scoring: 'per_option',
      shuffle_items: true,
    });
    expect(examSettingsOf('not json').shuffle_options).toBe(false);
  });

  it('two decimals', () => {
    expect(hasScorePrecision(2.5)).toBe(true);
    expect(hasScorePrecision(0.01)).toBe(true);
    expect(hasScorePrecision(1.005)).toBe(false);
    expect(roundScore(1 / 3)).toBe(0.33);
    expect(roundScore(2.675)).toBe(2.68);
    // Above 2 the binary fraction is off by more than Number.EPSILON.
    expect(roundScore((2.9 * 3) / 4)).toBe(2.18);
    expect(roundScore(1000.005)).toBe(1000.01);
    expect(roundScore(2.1749)).toBe(2.17);
  });

  it('hand-in window (SDD §10.4 rules 1, 2, 5)', () => {
    const base = {
      phase: 'open',
      now: 1000,
      endsAt: 2000,
      effectiveEndAt: null,
      closeReason: null,
      handedIn: false,
      allowRevise: false,
      generalEndedAt: null,
      makeup: false,
    };
    expect(examWindow(base)).toBeNull();
    expect(examWindow({ ...base, phase: 'flushing' })).toBe('live.errClosed');
    expect(examWindow({ ...base, now: 2000 + 1501 })).toBe('live.errTimeUp');
    expect(examWindow({ ...base, now: 3000, endsAt: null, phase: 'closing', effectiveEndAt: 1000, closeReason: 'timer' })).toBe(
      'live.errTimeUp',
    );
    expect(examWindow({ ...base, handedIn: true })).toBe('live.errAlreadyAnswered');
    expect(examWindow({ ...base, handedIn: true, allowRevise: true })).toBeNull();
  });

  it('individual windows: openFor and my_ends_at (SDD §22.32.1)', () => {
    const t = { phase: 'open', now: 1000, endsAt: 2000, generalEndedAt: null, makeup: false };
    const ext = { extra_ms: 600, makeup_starts_at: null, makeup_ends_at: null };
    const mk = { extra_ms: null, makeup_starts_at: 5000, makeup_ends_at: 6000 };
    expect(examAccess(t, null)).toEqual({ open: true, ends_at: 2000, state: 'class' });
    expect(examAccess(t, ext)).toEqual({ open: true, ends_at: 2600, state: 'class' });
    // Class over (general end at 1800): the extension runs from the general end.
    const ended = { ...t, now: 2300, generalEndedAt: 1800 };
    expect(examAccess(ended, null).open).toBe(false);
    expect(examAccess(ended, ext)).toEqual({ open: true, ends_at: 2400, state: 'extended' });
    expect(examAccess({ ...ended, now: 2400 + 1501 }, ext).open).toBe(false);
    // Untimed class still running: an extension has no deadline yet.
    expect(examAccess({ ...t, endsAt: null }, ext)).toEqual({ open: true, ends_at: null, state: 'class' });
    // Make-up: pending before, open inside, closed after; a make-up reopen ignores class and extension.
    expect(examAccess(ended, mk).state).toBe('pending');
    const mu = { ...t, now: 5500, generalEndedAt: 1800, makeup: true };
    expect(examAccess(mu, mk)).toEqual({ open: true, ends_at: 6000, state: 'makeup' });
    expect(examAccess(mu, ext).open).toBe(false);
    expect(examAccess(mu, null).open).toBe(false);
    // Untimed exam in a make-up reopen: the class is over for everyone else.
    expect(examAccess({ ...mu, endsAt: null }, null).open).toBe(false);
    const w = { effectiveEndAt: null, closeReason: null, handedIn: false, allowRevise: false };
    expect(examWindow({ ...mu, ...w })).toBe('live.errTimeUp');
    expect(examWindow({ ...mu, ...w, personal: mk })).toBeNull();
    expect(extraMsOf({ extra_sec: null, multiplier_pct: 150 }, 600)).toBe(300_000);
    expect(extraMsOf({ extra_sec: null, multiplier_pct: 150 }, null)).toBeNull();
  });

  it('draws: deterministic, fixed items kept, original order; paper shape', () => {
    const items = [
      { id: 'a', draw_group: null, points: 2 },
      { id: 'b', draw_group: 'g1', points: 3 },
      { id: 'c', draw_group: 'g1', points: 3 },
      { id: 'd', draw_group: 'g1', points: 3 },
      { id: 'e', draw_group: 'g2', points: 5 },
      { id: 'f', draw_group: 'g2', points: 5 },
    ];
    const groups = [
      { key: 'g2', pick: 1 },
      { key: 'g1', pick: 2 },
    ];
    const one = drawItems(items, groups, 'act', 1, 'u1');
    expect(drawItems(items, groups, 'act', 1, 'u1')).toEqual(one);
    expect(one).toHaveLength(4);
    expect(one[0]).toBe('a');
    expect(one.map((id) => items.findIndex((i) => i.id === id))).toEqual(
      [...one.map((id) => items.findIndex((i) => i.id === id))].sort((x, y) => x - y),
    );
    // Snapshot: a program change must not silently re-draw stored papers (the stored result wins anyway).
    expect(drawItems(items, groups, 'act', 1, 'u1')).toEqual(['a', 'c', 'd', 'f']);
    expect(drawItems(items, [], 'act', 1, 'u1')).toEqual(['a', 'b', 'c', 'd', 'e', 'f']);
    expect(paperShape(items, groups)).toEqual({ items_per_student: 4, total_points: 13 });
    expect(paperShape(items, [])).toEqual({ items_per_student: 6, total_points: 21 });
    expect(examSettingsOf('{"draw_groups":[{"key":"g1","pick":2},{"key":"BAD","pick":1}]}').draw_groups).toEqual([{ key: 'g1', pick: 2 }]);
  });
});

describe('exam statistics helpers (T-EXAM-06)', () => {
  it('median', () => {
    expect(median([])).toBeNull();
    expect(median([3, 1, 2])).toBe(2);
    expect(median([4, 1, 2, 3])).toBe(2.5);
  });

  it('ten buckets over the total; the full mark falls in the last', () => {
    const d = distribution([0, 5, 9.99, 10, 10], 10);
    expect(d).toHaveLength(10);
    expect(d[0]).toEqual({ from: 0, to: 1, count: 1 });
    expect(d[5]?.count).toBe(1);
    expect(d[9]).toEqual({ from: 9, to: 10, count: 3 });
    // On a boundary: the bucket that starts there, whatever 0.3 / 0.1 comes to.
    expect(distribution([0.3, 0.6, 0.7], 1).flatMap((b, k) => (b.count > 0 ? [k] : []))).toEqual([3, 6, 7]);
    expect(distribution([0, 0], 0)).toEqual([{ from: 0, to: 0, count: 2 }]);
  });
});
