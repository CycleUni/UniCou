/**
 * P2-23 (SDD §22.56.3): the check of questions a teacher brings in, wherever they were written (an outside AI tool
 * included). Fixed string rules over the import preview: duplicates, answers that contradict themselves, and
 * leftovers of copy-and-paste. Nothing here judges whether a question is true, nothing blocks an import and nothing
 * leaves the server. The two option-quality rules of the editor (SDD §22.41.2) stay in the App, which runs them on
 * the same preview.
 */
import { and, asc, desc, eq, isNull } from 'drizzle-orm';
import { activities, activityItems, createDb, itemOptions } from '../../db';
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';

export interface ImportCheck {
  code:
    | 'duplicateInFile'
    | 'duplicateInFileKeyDiffers'
    | 'duplicateInBank'
    | 'duplicateInBankKeyDiffers'
    | 'noKey'
    | 'allCorrect'
    | 'conflictingOptions'
    | 'answerInText'
    | 'optionPrefix'
    | 'markdown';
  /** The other row's number, the bank question's title, or the options' letters. */
  detail?: string;
}

export interface CheckedQuestion {
  row: number;
  type: string | null;
  prompt: string;
  options: readonly { label: string; is_correct: boolean; has_image?: boolean }[];
  allow_other: boolean;
  has_image?: boolean;
  /** A row with errors is not imported, so it is not checked. */
  errors?: readonly unknown[];
}

const refused = (q: CheckedQuestion) => (q.errors?.length ?? 0) > 0;

/**
 * What is left of a text once differences that do not make it another question are gone: full / half width, spacing
 * and closing punctuation. Case, digits and symbols stay (Co / CO, x² / x2).
 */
export function normalizeText(s: string): string {
  const t = s
    .replace(/[！-～]/g, (c) => String.fromCharCode(c.charCodeAt(0) - 0xfee0))
    .replace(/\s+/g, ' ')
    .trim()
    .replace(/(?<=[\u2e80-\u9fff\uf900-\ufaff]) | (?=[\u2e80-\u9fff\uf900-\ufaff])/g, '');
  // By hand: `/[。.?:]+$/` can rescan a run of dots from each of them.
  let end = t.length;
  while (end > 0 && '。.?:'.includes(t.charAt(end - 1))) end--;
  return t.slice(0, end).trim();
}

interface Signature {
  /** The question and its options, in any order. */
  content: string;
  /** Which of them are correct. */
  key: string;
}

function signature(prompt: string, options: readonly { label: string; is_correct: boolean }[]): Signature {
  const labels = options.map((o) => ({ label: normalizeText(o.label), ok: o.is_correct })).sort((a, b) => (a.label < b.label ? -1 : 1));
  return {
    content: JSON.stringify([normalizeText(prompt), labels.map((o) => o.label)]),
    key: JSON.stringify(labels.filter((o) => o.ok).map((o) => o.label)),
  };
}

const letter = (i: number) => String.fromCharCode(65 + (i % 26));

/** "Answer: B", "Answer: (c)" — the key written into what students will read. */
const ANSWER_LINE =
  /(?:正確答案|標準答案|正解|答案|correct answer|answer)\s*[:：]\s*[（(]?(?:[A-Ha-h1-8]|是|否|對|錯|true|false)(?![A-Za-z0-9])/i;
const ANSWER_MARK = /[（([【]\s*(?:正確答案|正確|正解|correct answer|correct)\s*[）)\]】]|[✓✔✅]/i;
const PREFIX = /^[（(]?([A-Ha-h]|[1-8])(?:[)）、]|[.:：](?=\s|[^\d\s]))/;
const MARKDOWN = /\*\*[^*\n]+\*\*|```|^#{1,4} /m;

/** Every option starts with its own number or letter, in order: "A. …", "B. …". */
function numbered(labels: readonly string[]): boolean {
  if (labels.length < 2) return false;
  const marks = labels.map((l) => PREFIX.exec(l)?.[1]?.toUpperCase());
  const first = marks[0] === '1' ? 49 : marks[0] === 'A' ? 65 : null;
  return first !== null && marks.every((m, i) => m === String.fromCharCode(first + i));
}

/** The rules that need only the question itself. */
export function questionChecks(q: CheckedQuestion): ImportCheck[] {
  const out: ImportCheck[] = [];
  const choice = q.type === 'single' || q.type === 'multi';
  if (choice && q.options.length > 0) {
    // A question that offers "Other" is a survey.
    if (!q.options.some((o) => o.is_correct) && !q.allow_other) out.push({ code: 'noKey' });
    if (q.type === 'multi' && q.options.length > 1 && q.options.every((o) => o.is_correct)) out.push({ code: 'allCorrect' });
    const seen = new Map<string, number>();
    q.options.forEach((o, i) => {
      if (o.has_image === true) return;
      const label = normalizeText(o.label);
      const first = seen.get(label);
      if (first === undefined) seen.set(label, i);
      else if (q.options[first]?.is_correct !== o.is_correct)
        out.push({ code: 'conflictingOptions', detail: `${letter(first)}, ${letter(i)}` });
    });
  }
  const labels = q.options.map((o) => o.label);
  if (ANSWER_LINE.test(q.prompt) || labels.some((l) => ANSWER_MARK.test(l))) out.push({ code: 'answerInText' });
  if (numbered(labels)) out.push({ code: 'optionPrefix' });
  if ([q.prompt, ...labels].some((t) => MARKDOWN.test(t))) out.push({ code: 'markdown' });
  return out;
}

export interface BankQuestion extends Signature {
  title: string;
}

/** Duplicates within the file (reported on the later row) and against the course's questions, plus `questionChecks`. */
export function checkImport(rows: readonly CheckedQuestion[], bank: readonly BankQuestion[]): Map<number, ImportCheck[]> {
  const known = new Map<string, BankQuestion>();
  for (const b of bank) if (!known.has(b.content)) known.set(b.content, b);
  const seen = new Map<string, Signature & { row: number }>();
  const out = new Map<number, ImportCheck[]>();
  for (const q of rows) {
    if (refused(q)) {
      out.set(q.row, []);
      continue;
    }
    const checks = questionChecks(q);
    // Two questions about different pictures can share every word.
    if (q.prompt !== '' && q.has_image !== true && !q.options.some((o) => o.has_image === true)) {
      const s = signature(q.prompt, q.options);
      const earlier = seen.get(s.content);
      if (earlier === undefined) seen.set(s.content, { ...s, row: q.row });
      else checks.push({ code: earlier.key === s.key ? 'duplicateInFile' : 'duplicateInFileKeyDiffers', detail: String(earlier.row) });
      const same = known.get(s.content);
      if (same !== undefined)
        checks.push({ code: same.key === s.key ? 'duplicateInBank' : 'duplicateInBankKeyDiffers', detail: same.title });
    }
    out.set(q.row, checks);
  }
  return out;
}

/**
 * The course's questions that could duplicate one of `rows`: the newest IMPORT_CHECK_BANK_MAX items without a
 * picture, then the options of those whose text matches.
 */
export async function bankMatches(env: Env, courseId: string, rows: readonly CheckedQuestion[]): Promise<BankQuestion[]> {
  const wanted = new Set(rows.filter((r) => !refused(r)).map((r) => normalizeText(r.prompt)));
  const db = createDb(env.UNICOU_DB);
  const items = await db
    .select({ id: activityItems.id, prompt: activityItems.prompt, title: activities.title })
    .from(activityItems)
    .innerJoin(activities, eq(activities.id, activityItems.activityId))
    .where(and(eq(activities.courseId, courseId), isNull(activities.deletedAt), isNull(activityItems.mediaFileId)))
    .orderBy(desc(activities.createdAt))
    .limit(POLICY.IMPORT_CHECK_BANK_MAX);
  const matches = items.filter((i) => wanted.has(normalizeText(i.prompt)));
  if (matches.length === 0) return [];
  const options = await db
    .select({ item_id: itemOptions.itemId, label: itemOptions.label, is_correct: itemOptions.isCorrect })
    .from(itemOptions)
    .where(
      inList(
        itemOptions.itemId,
        matches.map((m) => m.id),
      ),
    )
    .orderBy(asc(itemOptions.sort));
  return matches.map((m) => ({
    title: Array.from(m.title).slice(0, 60).join(''),
    ...signature(
      m.prompt,
      options.filter((o) => o.item_id === m.id),
    ),
  }));
}
