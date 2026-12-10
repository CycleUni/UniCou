/** Item analysis formulas and flag rules (SDD §22.35), hand-computed. */
import { describe, expect, it } from 'vitest';
import { analyzeItem, topWeights, type AnalysisAnswer, type AnalysisItem, type Paper } from '../../src/services/stats/itemAnalysis';

const item = (id: string, type = 'single', keys = ['a']): AnalysisItem => ({
  id,
  type,
  keyed_text: false,
  options: ['a', 'b', 'c'].map((o) => ({ id: o, is_correct: keys.includes(o) })),
});
const ITEMS = ['q', 'r1', 'r2', 'r3'].map((id) => item(id));
const [Q] = ITEMS as [AnalysisItem];

/** A respondent who picked `pick` on q (null = blank) and got `rest` of the three other questions right. */
function paper(pick: string | null, rest: number, keys: string[] = ['a']): Paper {
  const answers = new Map(
    ['r1', 'r2', 'r3'].map((id, k) => [id, { options: [k < rest ? 'a' : 'b'], other: false, correct: k < rest }] as const),
  );
  const mine = new Map<string, AnalysisAnswer>(answers);
  if (pick !== null) mine.set('q', { options: pick.split(''), other: false, correct: pick.split('').sort().join('') === keys.join('') });
  return { assigned: null, answers: mine };
}
const many = (count: number, pick: string | null, rest: number, keys?: string[]) =>
  Array.from({ length: count }, () => paper(pick, rest, keys));
const option = (r: ReturnType<typeof analyzeItem>, id: string) => r.options.find((o) => o.option_id === id);

describe('topWeights', () => {
  it('shares the last places among those tied for them', () => {
    expect(topWeights([3, 1, 2, 2], 2)).toEqual([1, 0, 0.5, 0.5]);
    expect(topWeights([1, 1, 1, 1], 1)).toEqual([0.25, 0.25, 0.25, 0.25]);
  });
});

describe('analyzeItem', () => {
  it('difficulty, upper–lower discrimination and option shares', () => {
    // 20 respondents, groups of 5: the top 10 (rest 3/3) hold 8 right + 2 "b"; the bottom 10 (rest 0) 2 right + 8 "b".
    const papers = [...many(8, 'a', 3), ...many(2, 'b', 3), ...many(2, 'a', 0), ...many(8, 'b', 0)];
    const r = analyzeItem(Q, ITEMS, papers, 'wrong');
    expect(r).toMatchObject({ status: 'ok', respondent_count: 20, correct_count: 10, correct_rate: 0.5, group_size: 5 });
    expect(r.discrimination).toBe(0.6);
    expect(option(r, 'a')).toMatchObject({ count: 10, share: 0.5, upper_share: 0.8, lower_share: 0.2, flags: [] });
    expect(option(r, 'b')).toMatchObject({ upper_share: 0.2, lower_share: 0.8, flags: [] });
    expect(option(r, 'c')).toMatchObject({ count: 0, flags: ['unused_distractor'] });
    expect(r.flags).toEqual(['unused_distractor']);
  });

  it('flags a probably wrong key: strong respondents pick another option', () => {
    const papers = [...many(10, 'b', 3), ...many(6, 'a', 0), ...many(4, 'c', 0)];
    const r = analyzeItem(Q, ITEMS, papers, 'wrong');
    expect(r.discrimination).toBeLessThan(0);
    expect(r.flags).toEqual(expect.arrayContaining(['negative_discrimination', 'possible_miskey']));
    expect(option(r, 'b')?.flags).toEqual(['attracts_strong', 'possible_miskey']);
    expect(option(r, 'c')?.flags).toEqual([]);
  });

  it('too easy is not also reported as low discrimination', () => {
    const r = analyzeItem(Q, ITEMS, [...many(10, 'a', 3), ...many(10, 'a', 0)], 'wrong');
    expect(r.correct_rate).toBe(1);
    expect(r.flags.sort()).toEqual(['too_easy', 'unused_distractor']);
  });

  it('too hard; a middling question that separates nobody is low discrimination', () => {
    expect(analyzeItem(Q, ITEMS, [...many(2, 'a', 3), ...many(18, 'b', 0)], 'wrong').flags).toContain('too_hard');
    const even = [...many(5, 'a', 3), ...many(5, 'b', 3), ...many(5, 'a', 0), ...many(5, 'b', 0)];
    const r = analyzeItem(Q, ITEMS, even, 'wrong');
    expect(r.discrimination).toBe(0);
    expect(r.flags).toContain('low_discrimination');
  });

  it('gives no numbers under 10 respondents, and no discrimination under 20', () => {
    const few = analyzeItem(Q, ITEMS, many(9, 'b', 1), 'wrong');
    expect(few).toMatchObject({ status: 'insufficient_data', respondent_count: 9, correct_rate: null, correct_count: null, flags: [] });
    expect(few.options.every((o) => o.count === null && o.share === null && o.flags.length === 0)).toBe(true);
    const some = analyzeItem(Q, ITEMS, [...many(10, 'a', 3), ...many(9, 'b', 0)], 'wrong');
    expect(some).toMatchObject({ status: 'ok', discrimination: null, discrimination_unavailable: 'too_few_respondents' });
  });

  it('needs other questions to rank by, and a difference between respondents', () => {
    const papers = [...many(10, 'a', 3), ...many(10, 'b', 0)];
    expect(analyzeItem(Q, ITEMS.slice(0, 3), papers, 'wrong').discrimination_unavailable).toBe('too_few_items');
    // Everyone has the same score elsewhere: the question's own answers must not decide the groups.
    expect(analyzeItem(Q, ITEMS, [...many(10, 'a', 2), ...many(10, 'b', 2)], 'wrong')).toMatchObject({
      discrimination: null,
      discrimination_unavailable: 'no_spread',
    });
  });

  it('a blank is wrong in an exam and left out of a live question', () => {
    const papers = [...many(10, 'a', 2), ...many(10, null, 2)];
    expect(analyzeItem(Q, ITEMS, papers, 'wrong')).toMatchObject({ respondent_count: 20, blank_count: 10, correct_rate: 0.5 });
    expect(analyzeItem(Q, ITEMS, papers, 'skipped')).toMatchObject({ respondent_count: 10, blank_count: 0, correct_rate: 1 });
  });

  it('only papers that drew the question count', () => {
    const without: Paper = { assigned: new Set(['r1', 'r2', 'r3']), answers: new Map() };
    const r = analyzeItem(Q, ITEMS, [...many(10, 'a', 3), without, without], 'wrong');
    expect(r).toMatchObject({ respondent_count: 10, correct_rate: 1 });
  });

  it('multi-select: a distractor most strong respondents tick, more than a key, is suspicious', () => {
    const multi = item('q', 'multi', ['a', 'b']);
    const items = [multi, ...ITEMS.slice(1)];
    const papers = [...many(10, 'ac', 3, ['a', 'b']), ...many(10, 'b', 0, ['a', 'b'])];
    const r = analyzeItem(multi, items, papers, 'wrong');
    expect(option(r, 'c')?.flags).toContain('possible_miskey');
    expect(option(r, 'a')?.flags).toEqual([]);
  });

  it('a poll (no correct option) has counts but no judgement', () => {
    const poll = item('q', 'single', []);
    const r = analyzeItem(poll, [poll], many(12, 'a', 0), 'skipped');
    expect(r).toMatchObject({ status: 'not_scored', correct_rate: null, discrimination: null, flags: [] });
    expect(option(r, 'a')).toMatchObject({ count: 12, share: 1 });
  });
});
