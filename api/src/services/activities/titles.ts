/**
 * An activity saved without a title is named after the start of its first question (defaultTitle). For an exam that
 * is part of the paper, and titles show in lists, on Home and on the live page before anybody may read the questions.
 * New exams therefore need a title; older ones keep theirs in the database, and students are shown a neutral one.
 */
import type { Database } from '../../db';
import { activityItems } from '../../db';
import { maskPlaceholders } from '../../durable-objects/live/policies/numeric';
import { defaultTitleText, renderActivityTitle } from '../../lib/defaultNames';
import { localized, type UiLocale } from '../../lib/localeText';
import { inList } from '../../lib/sql';

export const UNTITLED = '未命名題目';
/** The default title for an untitled activity in `locale`; stored canonically in Chinese, marked title_kind='untitled' (0012). */
export const untitledTitle = (locale: UiLocale): string => defaultTitleText('untitled', null, locale);
/** What a student sees instead of a title taken from a question. */
export const HIDDEN_EXAM_TITLE = '考試';
/** The neutral exam title, rendered in the viewer's locale; nothing is stored. */
export const hiddenExamTitle = (locale: UiLocale): string => localized(locale, HIDDEN_EXAM_TITLE, 'Exam');
const AUTO_TITLE_CHARS = 50;

// A cut through a surrogate pair is stored as U+FFFD: compare both sides the way the database keeps them.
const stored = (s: string) => new TextDecoder().decode(new TextEncoder().encode(s));

/** The title taken from a question: its start, without the placeholders of a numeric one ({{c}}), which nobody is to read. */
export const titleFromPrompt = (prompt: string): string => Array.from(maskPlaceholders(prompt.trim())).slice(0, AUTO_TITLE_CHARS).join('');

/** Whether `title` is what an untitled activity would have been given from one of `prompts`. */
export function isAutoTitle(title: string, prompts: readonly string[]): boolean {
  const t = stored(title).trim();
  return prompts.some((prompt) => {
    const p = prompt.trim();
    if (p === '') return false;
    // The editor cuts by UTF-16 units, the question import by characters. Older titles still have the placeholders of a
    // numeric question, or had them hidden after the cut.
    return [p, maskPlaceholders(p)]
      .flatMap((s) => [s.slice(0, AUTO_TITLE_CHARS), Array.from(s).slice(0, AUTO_TITLE_CHARS).join('')])
      .some((cut) => stored(cut).trim() === t || stored(maskPlaceholders(cut)).trim() === t);
  });
}

/**
 * The title a viewer reads: a marked default (0012) in their locale; otherwise a student's exam title
 * never quotes a question and staff see the stored title, without placeholders ({{c}}) in an older one.
 */
export function viewerTitle(
  view: 'staff' | 'student',
  row: { kind: string; title: string; title_kind?: string | null; title_arg?: string | null },
  prompts: readonly string[],
  locale: UiLocale = 'zh-TW',
): string {
  if (row.title_kind) return renderActivityTitle(row.title, row.title_kind, row.title_arg, locale);
  return view === 'student' ? studentTitle(row.kind, row.title, prompts, locale) : maskPlaceholders(row.title);
}

/** The title a student may see: an exam's never quotes a question. */
export function studentTitle(kind: string, title: string, prompts: readonly string[], locale: UiLocale = 'zh-TW'): string {
  if (kind === 'exam' && isAutoTitle(title, prompts)) return hiddenExamTitle(locale);
  // A title taken from a numeric question quotes its placeholders (P1-6).
  return maskPlaceholders(title);
}

/**
 * {@link studentTitle} for list rows, which come without their questions: one query for the exams among
 * them. A marked default title (0012) renders in the viewer's locale and never quotes a question, so
 * it needs no neutral exam title.
 */
export async function withStudentTitles<T extends TitledRow>(db: Database, rows: readonly T[], locale: UiLocale = 'zh-TW'): Promise<T[]> {
  const exams = rows.filter((r) => r.kind === 'exam' && !r.title_kind).map((r) => r.id);
  const items = exams.length === 0 ? [] : await db.select(promptCols).from(activityItems).where(inList(activityItems.activityId, exams));
  return studentTitles(rows, items, locale);
}

type TitledRow = { id: string; kind: string; title: string; title_kind?: string | null; title_arg?: string | null };
/** What {@link studentTitles} needs of the questions of the exams among its rows. */
export const promptCols = { activity_id: activityItems.activityId, prompt: activityItems.prompt };

/** The rows with the titles a student may see; `items`: the questions of the exams among them. */
export function studentTitles<T extends TitledRow>(
  rows: readonly T[],
  items: readonly { activity_id: string; prompt: string }[],
  locale: UiLocale,
): T[] {
  const prompts = new Map<string, string[]>();
  for (const i of items) prompts.set(i.activity_id, [...(prompts.get(i.activity_id) ?? []), i.prompt]);
  return rows.map((r) => ({
    ...r,
    title: r.title_kind
      ? renderActivityTitle(r.title, r.title_kind, r.title_arg, locale)
      : studentTitle(r.kind, r.title, prompts.get(r.id) ?? [], locale),
  }));
}
