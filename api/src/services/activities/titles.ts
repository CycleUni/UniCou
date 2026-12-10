/**
 * An activity saved without a title is named after the start of its first question (defaultTitle). For an exam that
 * is part of the paper, and titles show in lists, on Home and on the live page before anybody may read the questions.
 * New exams therefore need a title; older ones keep theirs in the database, and students are shown a neutral one.
 */
import type { Database } from '../../db';
import { activityItems } from '../../db';
import { maskPlaceholders } from '../../durable-objects/live/policies/numeric';
import { inList } from '../../lib/sql';

export const UNTITLED = '未命名題目';
/** What a student sees instead of a title taken from a question. */
export const HIDDEN_EXAM_TITLE = '考試';
const AUTO_TITLE_CHARS = 50;

// A cut through a surrogate pair is stored as U+FFFD: compare both sides the way the database keeps them.
const stored = (s: string) => new TextDecoder().decode(new TextEncoder().encode(s));

/** Whether `title` is what an untitled activity would have been given from one of `prompts`. */
export function isAutoTitle(title: string, prompts: readonly string[]): boolean {
  const t = stored(title).trim();
  return prompts.some((prompt) => {
    const p = prompt.trim();
    if (p === '') return false;
    // The editor cuts by UTF-16 units, the question import by characters.
    return [p.slice(0, AUTO_TITLE_CHARS), Array.from(p).slice(0, AUTO_TITLE_CHARS).join('')].some((cut) => stored(cut).trim() === t);
  });
}

/** The title a student may see: an exam's never quotes a question. */
export function studentTitle(kind: string, title: string, prompts: readonly string[]): string {
  if (kind === 'exam' && isAutoTitle(title, prompts)) return HIDDEN_EXAM_TITLE;
  // A title taken from a numeric question quotes its placeholders (P1-6).
  return maskPlaceholders(title);
}

/** {@link studentTitle} for list rows, which come without their questions: one query for the exams among them. */
export async function withStudentTitles<T extends { id: string; kind: string; title: string }>(
  db: Database,
  rows: readonly T[],
): Promise<T[]> {
  const exams = rows.filter((r) => r.kind === 'exam').map((r) => r.id);
  if (exams.length === 0) return [...rows];
  const items = await db
    .select({ activity_id: activityItems.activityId, prompt: activityItems.prompt })
    .from(activityItems)
    .where(inList(activityItems.activityId, exams));
  const prompts = new Map<string, string[]>();
  for (const i of items) prompts.set(i.activity_id, [...(prompts.get(i.activity_id) ?? []), i.prompt]);
  return rows.map((r) => ({ ...r, title: studentTitle(r.kind, r.title, prompts.get(r.id) ?? []) }));
}
