/**
 * The order of a review session (P2-18, SDD §22.52). Concepts that are easy to mix up are interleaved, so each
 * question has to be told apart from its neighbour; vocabulary is practised one set at a time. Rules over tags only.
 */
import { POLICY } from '../../lib/policy';

export interface Orderable {
  /** The question's tags; without any, its activity is its concept. */
  tags: readonly string[];
  activity_id: string;
}

/** A tag that marks rote vocabulary: those questions stay together. */
const VOCABULARY = /單字|詞彙|生字|片語|字彙|vocab|spelling/i;

export const isVocabulary = (tags: readonly string[]) => tags.some((t) => VOCABULARY.test(t));

const norm = (s: string) => s.normalize('NFKC').toLowerCase().replace(/\s+/g, '');

function bigrams(s: string): Set<string> {
  const c = Array.from(norm(s));
  return new Set(c.length < 2 ? c : c.slice(1).map((x, i) => `${c[i]}${x}`));
}

/** Dice coefficient of two tags' character pairs (works for Chinese and Latin text alike). */
export function tagSimilarity(a: string, b: string): number {
  const x = bigrams(a);
  const y = bigrams(b);
  if (x.size === 0 || y.size === 0) return 0;
  let both = 0;
  for (const g of x) if (y.has(g)) both++;
  return (2 * both) / (x.size + y.size);
}

interface Concept<T> {
  tags: readonly string[];
  items: T[];
}

const alike = <T>(a: Concept<T>, b: Concept<T>) =>
  a.tags.some((x) => b.tags.some((y) => tagSimilarity(x, y) >= POLICY.REVIEW_SIMILAR_TAGS));

/** `items` come most overdue first; that order is kept within a concept and between unrelated ones. */
export function orderSession<T extends Orderable>(items: readonly T[]): T[] {
  const concepts = new Map<string, Concept<T>>();
  for (const i of items) {
    const key = i.tags.length > 0 ? `t:${norm(i.tags[0] as string)}` : `a:${i.activity_id}`;
    const c = concepts.get(key);
    if (c) c.items.push(i);
    else concepts.set(key, { tags: i.tags, items: [i] });
  }
  // Families of look-alike concepts; vocabulary never joins one.
  const families: { mixed: boolean; members: Concept<T>[] }[] = [];
  for (const c of concepts.values()) {
    const mixed = !isVocabulary(c.tags);
    const family = mixed ? families.find((f) => f.mixed && f.members.some((m) => alike(m, c))) : undefined;
    if (family) family.members.push(c);
    else families.push({ mixed, members: [c] });
  }
  return families.flatMap(({ members }) => {
    const out: T[] = [];
    for (let round = 0; ; round++) {
      const next = members.flatMap((m) => m.items.slice(round, round + 1));
      if (next.length === 0) return out;
      out.push(...next);
    }
  });
}
