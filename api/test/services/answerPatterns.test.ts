/**
 * The rules for answers worth a look (SDD §22.55). The acceptance check of P1-21 is the first test: on seeded synthetic classes
 * with planted rapid guessers, straight-liners and reversed patterns, at least 90 % of the planted papers are listed
 * and under 5 % of the ordinary ones.
 */
import { describe, expect, it } from 'vitest';
import { ANSWER_PATTERN, analyzePatterns, type PatternAnswer, type PatternPaper } from '../../src/services/exams/answerPatterns';

function random(seed: number) {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = a;
    t = Math.imul(t ^ (t >>> 15), t | 1);
    t ^= t + Math.imul(t ^ (t >>> 7), t | 61);
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}
type Rng = () => number;
const normal = (r: Rng) => Math.sqrt(-2 * Math.log(1 - r())) * Math.cos(2 * Math.PI * r());

const OPTIONS = 4;
interface Question {
  id: string;
  difficulty: number;
  key: number;
}

const exam = (r: Rng, n: number): Question[] =>
  Array.from({ length: n }, (_, k) => ({ id: `q${k}`, difficulty: -2 + (4 * k) / (n - 1), key: Math.floor(r() * OPTIONS) }))
    // Shown in an order unrelated to difficulty.
    .map((q) => ({ q, at: r() }))
    .sort((a, b) => a.at - b.at)
    .map(({ q }) => q);

const wrongOption = (r: Rng, key: number) => (key + 1 + Math.floor(r() * (OPTIONS - 1))) % OPTIONS;
const answer = (q: Question, position: number): PatternAnswer => ({
  item_id: q.id,
  answered: true,
  correct: position === q.key,
  position,
});
/** Seconds per question of an ordinary student: median 40, a long tail both ways. */
const usualSeconds = (r: Rng) => 40 * Math.exp(0.4 * normal(r));

/** Rasch model: the chance of a right answer rises with ability minus difficulty (guessing floor 1 in 4). */
function ordinary(r: Rng, qs: Question[]): PatternPaper {
  const ability = normal(r);
  return {
    seconds: usualSeconds(r) * qs.length,
    answers: qs.map((q) => {
      const knows = r() < 1 / (1 + Math.exp(-1.2 * (ability - q.difficulty)));
      return answer(q, knows || r() < 1 / OPTIONS ? q.key : wrongOption(r, q.key));
    }),
  };
}

const planted = {
  rapid: (r: Rng, qs: Question[]): PatternPaper => ({
    seconds: (1 + 3 * r()) * qs.length,
    answers: qs.map((q) => answer(q, Math.floor(r() * OPTIONS))),
  }),
  straight: (r: Rng, qs: Question[]): PatternPaper => {
    const position = Math.floor(r() * OPTIONS);
    return { seconds: usualSeconds(r) * qs.length, answers: qs.map((q) => answer(q, position)) };
  },
  // Right on the hard half, wrong on the easy half, with an odd one out.
  reversed: (r: Rng, qs: Question[]): PatternPaper => ({
    seconds: usualSeconds(r) * qs.length,
    answers: qs.map((q) => answer(q, q.difficulty > 0 !== r() < 0.08 ? q.key : wrongOption(r, q.key))),
  }),
};

describe('answer patterns on planted samples', () => {
  it('lists at least 90 % of each planted kind and under 5 % of ordinary papers', () => {
    const found = { rapid: 0, straight: 0, reversed: 0 };
    const per = { rapid: 0, straight: 0, reversed: 0 };
    let normals = 0;
    let listed = 0;
    for (let seed = 1; seed <= 100; seed++) {
      const r = random(seed);
      const qs = exam(r, 20);
      const papers = Array.from({ length: 54 }, () => ordinary(r, qs));
      const kinds = ['rapid', 'rapid', 'straight', 'straight', 'reversed', 'reversed'] as const;
      for (const kind of kinds) papers.push(planted[kind](r, qs));
      const reasons = analyzePatterns(papers);
      normals += 54;
      listed += reasons.slice(0, 54).filter((x) => x.length > 0).length;
      kinds.forEach((kind, i) => {
        per[kind]++;
        const code = ({ rapid: 'fast', straight: 'same_position', reversed: 'reversed_difficulty' } as const)[kind];
        if (reasons[54 + i]?.some((x) => x.code === code)) found[kind]++;
      });
    }
    const recall = Object.fromEntries(Object.entries(found).map(([k, n]) => [k, n / per[k as keyof typeof per]]));
    console.info(JSON.stringify({ recall, false_positive_rate: listed / normals }));
    expect(recall['rapid']).toBeGreaterThanOrEqual(0.9);
    expect(recall['straight']).toBeGreaterThanOrEqual(0.9);
    expect(recall['reversed']).toBeGreaterThanOrEqual(0.9);
    expect(listed / normals).toBeLessThan(0.05);
  });
});

describe('answer pattern rules', () => {
  const r = random(7);
  const qs = exam(r, 20);
  const klass = Array.from({ length: 12 }, () => ordinary(r, qs));
  const last = (p: PatternPaper) => analyzePatterns([...klass, p]).at(-1) ?? [];

  it('says nothing about a class too small to compare with', () => {
    const few = Array.from({ length: ANSWER_PATTERN.MIN_PAPERS - 1 }, () => planted.rapid(r, qs));
    expect(analyzePatterns(few).flat()).toEqual([]);
  });

  it('gives the numbers behind a fast paper', () => {
    expect(last({ ...planted.rapid(r, qs), seconds: 40 })).toContainEqual(
      expect.objectContaining({ code: 'fast', seconds_per_item: 2, scored: 20 }),
    );
  });

  it('does not judge speed when the time is unknown or little was answered', () => {
    const quick = { ...planted.rapid(r, qs), seconds: 40 };
    const blank = quick.answers.map((a, i) => (i < 5 ? a : { ...a, answered: false, correct: false, position: null }));
    for (const p of [
      { ...quick, seconds: null },
      { ...quick, answers: blank },
    ])
      expect(last(p).map((x) => x.code)).not.toContain('fast');
  });

  it('leaves a run alone when it is what the key says', () => {
    const allA = qs.map((q) => ({ item_id: q.id, answered: true, correct: true, position: 0 }));
    expect(last({ seconds: 900, answers: allA })).toEqual([]);
  });

  it('does not take a strong or a weak paper for a reversed one', () => {
    for (const right of [true, false]) {
      const answers = qs.map((q, i) => ({ item_id: q.id, answered: true, correct: right, position: i % OPTIONS }));
      expect(last({ seconds: 900, answers })).toEqual([]);
    }
  });
});
