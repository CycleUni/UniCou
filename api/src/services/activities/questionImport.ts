/**
 * Question import (T-QST-14, SDD §22.27): a csv (UTF-8, BOM optional) or xlsx file → one `question` per row.
 * A QTI package (SDD §22.56.1, qti/read.ts) goes through the same preview and commit, one `question` per item;
 * unlike a sheet, its items that cannot be imported may be skipped (`skip_invalid`).
 * Parsed here, not in the app, so the preview and the commit run the very same checks (the commit re-reads
 * the file and refuses it whole if any row is invalid). Stateless: nothing is stored between the two calls,
 * except the optional Idempotency-Key of a committed import (question_import_keys, kept IDEMPOTENCY_TTL).
 */
import { and, eq, isNull, lt, sql, type SQLWrapper } from 'drizzle-orm';
import { activities, activityItems, courses, createDb, files, folders, itemOptions, questionImportKeys, type Database } from '../../db';
import { read, readTogether, runRead } from '../../db/read';
import { assertUploadQuota } from '../files/uploads';
import type { Env } from '../../env';
import { sha256Hex } from '../../lib/crypto';
import { parseCsv, toCsv } from '../../lib/csv';
import { assertCap, capCount, capped } from '../../lib/caps';
import { AppError, isAppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import type { UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { inList, jsonCol, jsonIndex, jsonRows } from '../../lib/sql';
import { now } from '../../lib/time';
import { XlsxWriter } from '../../lib/xlsx';
import { XlsxReadError, isZip, readXlsxRows } from '../../lib/xlsxRead';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { oneWrite } from '../courses/oneWrite';
import { notifyCourseChanged } from '../live/liveClient';
import { isUniqueViolation } from '../roster/members';
import { bankMatches, checkImport, type ImportCheck } from './importChecks';
import { readQti, type ImportNote, type QtiImage, type QtiQuestion } from './qti/read';
import { readBundle } from './sheetBundle';
import { titleFromPrompt } from './titles';

export type ImportFormat = 'sheet' | 'qti' | 'bundle';

/** Whether invalid rows/items may be skipped on commit (`skip_invalid`). */
export const skipsInvalid = (format: ImportFormat): boolean => format !== 'sheet';

export type ImportType = 'single' | 'multi' | 'text';

const EDITOR_ONLY = new Set([
  ...['hotspot', '熱點', '熱點題', '圖片熱點', '圖片熱點題'],
  ...['numeric', '數值', '數值題', '參數題'],
  ...['ordering', '排序', '排序題', '步驟排序'],
]);

export interface ImportedQuestion {
  /** Row number in the file (1 = the first line / spreadsheet row 1). */
  row: number;
  type: ImportType | null;
  prompt: string;
  options: { label: string; is_correct: boolean; misconception: string | null; has_image?: boolean }[];
  allow_other: boolean;
  folder: string | null;
  tags: string[];
  /** Field → i18n validation key; empty when the row is valid. */
  errors: { field: string; message: string; detail?: string }[];
  /** Preview only (SDD §22.56.3): what the teacher should look at before importing. */
  checks?: ImportCheck[];
  /** QTI / bundle: the item's file in the package and whether the question has a picture. `warnings` is also used by the
   * Zuvio single-question sheet compatibility path below (what could not be carried over). */
  source?: string;
  /** Bundle: original row number in the file, set only when that file produced more than one question. */
  source_row?: number;
  has_image?: boolean;
  /** QTI (SDD §22.56.1): answers, explanation and hints of the file, for staff only. Course imports; a question set has no such field. */
  teacher_note?: string;
  warnings?: ImportNote[];
}

export interface ImportPreview {
  format: ImportFormat;
  total: number;
  valid_count: number;
  error_count: number;
  /** Chapter names not yet in the course; created by the commit. */
  new_folders: string[];
  rows: ImportedQuestion[];
}

// ── reading ─────────────────────────────────────────────
type Column = 'type' | 'prompt' | 'correct' | 'other' | 'folder' | 'tags';

const ALIASES: Record<Column, readonly string[]> = {
  type: ['題型', 'type'],
  prompt: ['題目', 'prompt', 'question'],
  correct: ['正解', '正確答案', '標準答案', '答案', 'correct', 'answer', 'correctanswer'],
  other: ['開放其他', '其他', 'allowother', 'other'],
  folder: ['章節', 'chapter', 'folder'],
  tags: ['標籤', 'tags', 'tag'],
};
/** Option headers in Chinese or English: option1…, optionA… (A = 1, up to T = 20), or a bare A…T (after norm: no spaces, lowercase). */
const OPTION_HEADER = /^(?:(?:選項|option)(\d{1,2}|[a-t])|([a-t]))$/;
const optionNo = (m: RegExpExecArray): number | null => {
  const v = m[1] ?? m[2];
  if (v === undefined) return null;
  return /^\d+$/.test(v) ? Number(v) : v.charCodeAt(0) - 96;
};
const norm = (s: string) => s.replace(/[\s_]+/g, '').toLowerCase();
/** SDD §22.41.1: misconception headers in Chinese or English (misconception1…, option1 misconception) — the number names the option column. */
const MISCONCEPTION_HEADER =
  /^(?:(?:迷思概念|迷思|misconception)(\d{1,2}|[a-t])|(?:選項|option)(\d{1,2}|[a-t])(?:迷思概念|迷思|misconception))$/;

/** The file's rows (index = row number − 1, blank rows []). xlsx is recognized by its zip signature. */
export function readRows(bytes: Uint8Array, budget?: { left: number }): string[][] {
  if (isZip(bytes)) {
    try {
      return readXlsxRows(bytes, budget);
    } catch (e) {
      if (e instanceof XlsxReadError) {
        if (budget !== undefined && budget.left < 0) throw new AppError('qimport.errTooLarge');
        throw new AppError('qimport.errUnreadable');
      }
      throw e;
    }
  }
  let text: string;
  try {
    // Strict UTF-8: a Big5 csv (Excel's default "CSV" in zh-TW) would otherwise import as garbled text.
    text = new TextDecoder('utf-8', { fatal: true, ignoreBOM: false }).decode(bytes);
  } catch {
    throw new AppError('qimport.errUnreadable');
  }
  // A binary that is not an xlsx (xls, pdf, image…): NUL bytes never appear in a text csv.
  if (text.includes('\u0000')) throw new AppError('qimport.errUnreadable');
  return parseCsv(text, { keepBlank: true });
}

const TYPES: Record<string, ImportType> = {
  single: 'single',
  單選: 'single',
  單選題: 'single',
  multi: 'multi',
  multiple: 'multi',
  多選: 'multi',
  多選題: 'multi',
  複選: 'multi',
  text: 'text',
  問答: 'text',
  問答題: 'text',
};
const YES = new Set(['是', 'y', 'yes', 'true', '1', 'v', '開放']);
const NO = new Set(['', '否', 'n', 'no', 'false', '0']);
const LIST_SEP = /[,，、;；]+/;
/** Tags also split at line breaks and other control characters (never stored inside a tag). */
const TAG_SEP = /[,，、;；\p{Cc}]+/u;

/**
 * A key token → option index: a number is a position (1…), a single letter A… a position, anything else an
 * exact label. A number that is a valid position but also the text of another option (options 2, 3, 5 with key
 * "2") is `ambiguous`: the row must say A… or the option text instead. A number past the last option that is an
 * option's text is that option.
 */
function keyIndex(token: string, labels: readonly string[]): number | 'ambiguous' | null {
  if (/^\d+$/.test(token)) {
    const n = Number(token) - 1;
    const label = labels.indexOf(token);
    if (n >= 0 && n < labels.length) return label >= 0 && label !== n ? 'ambiguous' : n;
    return label >= 0 ? label : null;
  }
  if (/^[A-Za-z]$/.test(token)) {
    const n = token.toUpperCase().charCodeAt(0) - 65;
    return n < labels.length ? n : null;
  }
  const i = labels.indexOf(token);
  return i < 0 ? null : i;
}

// ── Zuvio single-question sheet compatibility (docs/09 §2–§8) ─────────────
// A teacher who only has the per-question result download (metadata block +
// result sections) can still recover the question itself. Only the question
// is rebuilt; student answers are never imported. Sections are located by
// their header text, never by row number (blank-row counts differ per type).
const ZUVIO_META_LABELS = new Set(['資料夾名稱', '問題題型', '是否分組', '是否匿名', '問題敘述', '正解']);
const NO_CORRECT = '無正解';
/** Per-option correct-answer cell values that plausibly mark that row as the key (encoding unverified, docs/09 §8). */
const CORRECT_MARKERS = new Set(['正解', '正確', '是', '1', 'o', 'O', '○', '✓', '✔', 'y', 'Y', 'true']);
const NOT_CORRECT_MARKERS = new Set(['0', '否', 'x', 'X', '✕', '✗', '錯', '錯誤', 'n', 'N', 'false', '-']);

const blankRow = (r: readonly string[]) => !r.some((c) => c.trim() !== '');
const trimmed = (r: readonly string[]) => r.map((c) => c.trim());

function sheetPreview(out: ImportedQuestion[], existingFolders: ReadonlySet<string>): ImportPreview {
  const newFolders = [...new Set(out.flatMap((q) => (q.folder !== null && !existingFolders.has(q.folder) ? [q.folder] : [])))];
  const errorCount = out.filter((q) => q.errors.length > 0).length;
  return {
    format: 'sheet',
    total: out.length,
    valid_count: out.length - errorCount,
    error_count: errorCount,
    new_folders: newFolders,
    rows: out,
  };
}

/** A recognized file that holds no importable question (peer evaluation, attendance): one invalid row, never a throw. */
function notQuestionPreview(row: number, format: string, prompt: string, folder: string | null, warnings: ImportNote[]): ImportPreview {
  const q: ImportedQuestion = {
    row,
    type: null,
    prompt,
    options: [],
    allow_other: false,
    folder,
    tags: [],
    errors: [{ field: 'type', message: 'qimport.validation.notQuestionFile', detail: format }],
    ...(warnings.length > 0 ? { warnings } : {}),
  };
  // The folder of a rejected file is reported for context but must not be created.
  return sheetPreview([q], new Set(folder === null ? [] : [folder]));
}

/** Attendance summary header (docs/09 §7): no metadata block, recognized by its count columns. */
function isAttendanceHeader(cells: readonly string[]): boolean {
  // Real downloads have half-width brackets in the count column; full-width ones are accepted too.
  const t = trimmed(cells).map((c) => c.replaceAll('（', '(').replaceAll('）', ')'));
  return t.includes('學號') && t.includes('全部(記錄次數)') && t.includes('準時次數');
}

interface ZuvioOption {
  no: number;
  label: string;
  correctCell: string;
}

/**
 * The key of a choice/choices question. Observed files say "no correct answer" everywhere; any other value is mapped by
 * option number, letter or exact option text (metadata cell, split on separators incl. the backslash of
 * docs/09 §5) or read as a per-option marker. Anything unmappable is reported, never guessed: the whole
 * key is left empty rather than risk a wrong or partial one.
 */
function zuvioCorrect(metaCorrect: string, options: readonly ZuvioOption[], type: ImportType): { key: Set<number>; unmapped: string[] } {
  const labels = options.map((o) => o.label);
  const key = new Set<number>();
  const unmapped: string[] = [];
  const mapToken = (token: string): number | null => {
    if (/^\d+$/.test(token)) {
      const byNo = options.findIndex((o) => o.no === Number(token));
      if (byNo >= 0) return byNo;
    }
    const i = keyIndex(token, labels);
    return i === null || i === 'ambiguous' ? null : i;
  };
  for (const token of metaCorrect.split(/[,，、;；\\/|]+/).map((t) => t.trim())) {
    if (token === '' || token === NO_CORRECT) continue;
    const i = mapToken(token);
    if (i === null) unmapped.push(token);
    else key.add(i);
  }
  options.forEach((o, i) => {
    const v = o.correctCell;
    if (v === '' || v === NO_CORRECT || NOT_CORRECT_MARKERS.has(v)) return;
    if (CORRECT_MARKERS.has(v)) {
      key.add(i);
      return;
    }
    const at = mapToken(v);
    if (at === null) unmapped.push(v);
    else key.add(at);
  });
  if (type === 'single' && key.size > 1) unmapped.push([...key].map((i) => String(options[i]?.no ?? i + 1)).join(','));
  if (unmapped.length > 0) key.clear();
  return { key, unmapped };
}

/**
 * One Zuvio single-question file → one rebuilt question (or one invalid row for evaluation). Returns null
 * when the rows are not that layout, so the caller falls through to the native header path / errNoHeader.
 */
function parseZuvioSheet(rows: string[][], start: number, existingFolders: ReadonlySet<string>): ImportPreview | null {
  const meta = new Map<string, { value: string; row: number }>();
  for (let i = start; i < rows.length; i++) {
    const cells = rows[i] ?? [];
    const label = (cells[0] ?? '').trim();
    if (!ZUVIO_META_LABELS.has(label)) break;
    if (!meta.has(label)) meta.set(label, { value: (cells[1] ?? '').trim(), row: i + 1 });
  }
  if (meta.size < 2 || (!meta.has('問題題型') && !meta.has('問題敘述'))) return null;

  const get = (label: string) => meta.get(label)?.value ?? '';
  const prompt = get('問題敘述');
  const folderRaw = get('資料夾名稱');
  const folder = folderRaw === '' || folderRaw === '未分類題目' ? null : folderRaw;
  const row = meta.get('問題敘述')?.row ?? start + 1;
  // Group/anonymous flags have no question-level field to land in; say so instead of dropping them silently.
  const warnings: ImportNote[] = [];
  if (get('是否分組') === '是') warnings.push({ code: 'groupFlagDropped' });
  if (get('是否匿名') === '是') warnings.push({ code: 'anonymousFlagDropped' });

  const rawType = get('問題題型');
  if (rawType === '同儕互評') return notQuestionPreview(row, 'evaluation', prompt, folder, warnings);
  const type: ImportType | null = rawType === '單選題' ? 'single' : rawType === '多選題' ? 'multi' : rawType === '問答題' ? 'text' : null;

  const errors: { field: string; message: string; detail?: string }[] = [];
  if (type === null) errors.push({ field: 'type', message: 'qimport.validation.typeInvalid', detail: rawType });
  if (prompt === '') errors.push({ field: 'prompt', message: 'qimport.validation.promptRequired' });
  else if (prompt.length > POLICY.PROMPT_MAX_CHARS) errors.push({ field: 'prompt', message: 'qimport.validation.promptTooLong' });
  if (folder !== null && folder.length > 50) errors.push({ field: 'folder', message: 'qimport.validation.folderTooLong' });

  const base: ImportedQuestion = { row, type, prompt, options: [], allow_other: false, folder, tags: [], errors };
  const finish = (q: ImportedQuestion) => sheetPreview([{ ...q, ...(warnings.length > 0 ? { warnings } : {}) }], existingFolders);
  if (type === null) return finish(base);

  if (type === 'text') {
    // Essay answers stay behind; only the question is restored. The answer header may be shifted one
    // column right of its data (docs/09 §4), so locate it by text and count data rows, not columns.
    const headIdx = rows.findIndex((r) => trimmed(r).includes('作答時間') && trimmed(r).includes('回答'));
    let answers = 0;
    if (headIdx >= 0)
      for (let i = headIdx + 1; i < rows.length; i++) {
        const cells = trimmed(rows[i] ?? []);
        if (cells[0] === '未作答學生' || (cells.includes('學號') && cells.includes('姓名'))) break;
        if (!blankRow(cells)) answers++;
      }
    warnings.push({ code: 'answersNotImported', detail: String(answers) });
    return finish(base);
  }

  // choice/choices: the option section is located by its header; option rows may be consecutive (choice)
  // or blank-separated (choices). The section ends at the next section header (answer combinations,
  // per-student rows, unanswered list) or any row that is not an option row — combination codes and
  // student answers are never read as options.
  const headIdx = rows.findIndex((r) => trimmed(r).includes('選項編號') && trimmed(r).includes('選項'));
  const options: ZuvioOption[] = [];
  if (headIdx >= 0) {
    const head = trimmed(rows[headIdx] ?? []);
    const noCol = head.indexOf('選項編號');
    const labelCol = head.indexOf('選項');
    const correctCol = head.indexOf('正解');
    for (let i = headIdx + 1; i < rows.length; i++) {
      const cells = rows[i] ?? [];
      if (blankRow(cells)) continue;
      const t = trimmed(cells);
      const no = t[noCol] ?? '';
      if (!/^\d+$/.test(no)) break;
      const label = t[labelCol] ?? '';
      if (label === '') continue;
      options.push({ no: Number(no), label, correctCell: correctCol < 0 ? '' : (t[correctCol] ?? '') });
    }
    options.sort((a, b) => a.no - b.no);
  }
  if (options.length < 2) errors.push({ field: 'options', message: 'qimport.validation.needTwoOptions' });
  if (options.length > POLICY.OPTIONS_MAX) errors.push({ field: 'options', message: 'qimport.validation.tooManyOptions' });
  if (options.some((o) => o.label.length > 500)) errors.push({ field: 'options', message: 'qimport.validation.optionTooLong' });
  const { key, unmapped } = zuvioCorrect(get('正解'), options, type);
  if (unmapped.length > 0) warnings.push({ code: 'correctUnmapped', detail: [...new Set(unmapped)].join(',') });
  return finish({
    ...base,
    options: options.map((o, i) => ({ label: o.label, is_correct: key.has(i), misconception: null })),
  });
}

/**
 * Header + per-row validation. Throws for file-level problems (no type / prompt columns, no rows, too many).
 * `existingFolders` are the course's chapter names (to report which ones the commit would create).
 */
export function parseQuestions(rows: string[][], existingFolders: ReadonlySet<string>): ImportPreview {
  const blank = (r: readonly string[]) => !r.some((c) => c.trim() !== '');
  const headerIdx = rows.findIndex((r) => !blank(r));
  if (headerIdx < 0) throw new AppError('qimport.errEmpty');
  const header = rows[headerIdx] ?? [];
  // A native type/prompt header always wins; otherwise a Zuvio single-question download (metadata block,
  // or the attendance summary) is recognized and rebuilt / refused with a reason instead of errNoHeader.
  const firstNorm = header.map(norm);
  const native = ALIASES.type.some((a) => firstNorm.includes(a)) && ALIASES.prompt.some((a) => firstNorm.includes(a));
  if (!native) {
    if (isAttendanceHeader(header)) return notQuestionPreview(headerIdx + 1, 'attendance', '', null, []);
    const compat = parseZuvioSheet(rows, headerIdx, existingFolders);
    if (compat !== null) return compat;
  }
  const col: Partial<Record<Column, number>> = {};
  const optionCols: { n: number; at: number }[] = [];
  const noteCols = new Map<number, number>();
  header.forEach((h, at) => {
    const k = norm(h);
    if (k === '') return;
    const note = MISCONCEPTION_HEADER.exec(k);
    const noteNo = note === null ? null : optionNo(note);
    if (noteNo !== null) {
      if (!noteCols.has(noteNo)) noteCols.set(noteNo, at);
      return;
    }
    const opt = OPTION_HEADER.exec(k);
    const n = opt === null ? null : optionNo(opt);
    if (n !== null) {
      optionCols.push({ n, at });
      return;
    }
    for (const [name, aliases] of Object.entries(ALIASES) as [Column, readonly string[]][])
      if (col[name] === undefined && aliases.includes(k)) col[name] = at;
  });
  if (col.type === undefined || col.prompt === undefined) throw new AppError('qimport.errNoHeader');
  optionCols.sort((a, b) => a.n - b.n || a.at - b.at);

  const data = rows.map((r, i) => ({ row: i + 1, cells: r })).filter((r, i) => i > headerIdx && !blank(r.cells));
  if (data.length === 0) throw new AppError('qimport.errEmpty');
  if (data.length > POLICY.QUESTION_IMPORT_MAX_ROWS)
    throw new AppError('qimport.errTooManyRows', { extra: { max: POLICY.QUESTION_IMPORT_MAX_ROWS } });

  const out = data.map(({ row, cells }) => parseRow(row, cells, col, optionCols, noteCols));
  return sheetPreview(out, existingFolders);
}

function parseRow(
  row: number,
  cells: readonly string[],
  col: Partial<Record<Column, number>>,
  optionCols: readonly { n: number; at: number }[],
  noteCols: ReadonlyMap<number, number>,
): ImportedQuestion {
  const cell = (c: Column) => (col[c] === undefined ? '' : (cells[col[c]] ?? '').trim());
  const errors: { field: string; message: string }[] = [];
  const err = (field: string, message: string) => {
    if (!errors.some((e) => e.field === field)) errors.push({ field, message });
  };

  const rawType = norm(cell('type'));
  const type = TYPES[rawType] ?? null;
  // A newer type needs the editor (an image, regions, a formula): say so rather than "unknown type".
  if (type === null) err('type', EDITOR_ONLY.has(rawType) ? 'qimport.validation.typeNeedsEditor' : 'qimport.validation.typeInvalid');

  const prompt = cell('prompt');
  if (prompt === '') err('prompt', 'qimport.validation.promptRequired');
  else if (prompt.length > POLICY.PROMPT_MAX_CHARS) err('prompt', 'qimport.validation.promptTooLong');

  const text = (at: number | undefined) => (at === undefined ? '' : (cells[at] ?? '').trim());
  // Pair each option with its tag by option number *before* blank option cells are dropped.
  const filled = optionCols.map((o) => ({ label: text(o.at), note: text(noteCols.get(o.n)) })).filter((o) => o.label !== '');
  const labels = filled.map((o) => o.label);
  const orphan = [...noteCols].some(([n, at]) => text(at) !== '' && !optionCols.some((o) => o.n === n && text(o.at) !== ''));
  if (orphan) err('misconception', 'qimport.validation.misconceptionNoOption');
  if (filled.some((o) => o.note.length > POLICY.MISCONCEPTION_MAX_CHARS)) err('misconception', 'qimport.validation.misconceptionTooLong');
  else if (filled.some((o) => /\p{Cc}/u.test(o.note))) err('misconception', 'qimport.validation.misconceptionInvalid');
  if (labels.some((l) => l.length > 500)) err('options', 'qimport.validation.optionTooLong');
  const choice = type === 'single' || type === 'multi';
  if (type === 'text' && labels.length > 0) err('options', 'qimport.validation.textHasOptions');
  if (choice && labels.length < 2) err('options', 'qimport.validation.needTwoOptions');
  if (choice && labels.length > POLICY.OPTIONS_MAX) err('options', 'qimport.validation.tooManyOptions');

  const tokens = cell('correct')
    .split(LIST_SEP)
    .map((t) => t.trim())
    .filter((t) => t !== '');
  const key = new Set<number>();
  if (type === 'text' && tokens.length > 0) err('correct', 'qimport.validation.textHasCorrect');
  if (choice)
    for (const t of tokens) {
      const i = keyIndex(t, labels);
      if (i === null) err('correct', 'qimport.validation.correctInvalid');
      else if (i === 'ambiguous') err('correct', 'qimport.validation.correctAmbiguous');
      else key.add(i);
    }
  if (type === 'single' && key.size > 1) err('correct', 'qimport.validation.singleOneCorrect');

  const rawOther = cell('other').toLowerCase();
  let allowOther = false;
  if (YES.has(rawOther)) allowOther = true;
  else if (!NO.has(rawOther)) err('other', 'qimport.validation.otherInvalid');
  if (allowOther && type !== null && type !== 'single') err('other', 'qimport.validation.otherSingleOnly');

  const folder = cell('folder');
  if (folder.length > 50) err('folder', 'qimport.validation.folderTooLong');

  const tags = [
    ...new Set(
      cell('tags')
        .split(TAG_SEP)
        .map((t) => t.trim())
        .filter((t) => t !== ''),
    ),
  ];
  if (tags.length > POLICY.TAGS_MAX) err('tags', 'qimport.validation.tooManyTags');
  if (tags.some((t) => t.length > POLICY.TAG_MAX_CHARS)) err('tags', 'qimport.validation.tagTooLong');

  return {
    row,
    type,
    prompt,
    options: type === 'text' ? [] : filled.map(({ label, note }, i) => ({ label, is_correct: key.has(i), misconception: note || null })),
    allow_other: allowOther && type === 'single',
    folder: folder === '' ? null : folder,
    tags,
    errors,
  };
}

// ── service ─────────────────────────────────────────────
function foldersRead(db: Database, courseId: string) {
  const rows = db
    .select({ id: folders.id, name: folders.name })
    .from(folders)
    .where(and(eq(folders.courseId, courseId), isNull(folders.deletedAt)));
  return read([rows], ([results]) => {
    const byName = new Map<string, string>();
    for (const f of results) if (!byName.has(f.name)) byName.set(f.name, f.id);
    return byName;
  });
}

/** The stored row of an import's Idempotency-Key, expired or not. */
function keyRead(db: Database, actorId: string, key: string) {
  const k = questionImportKeys;
  const row = db
    .select({ course_id: k.courseId, body_hash: k.bodyHash, result_json: k.resultJson, created_at: k.createdAt })
    .from(k)
    .where(and(eq(k.actorId, actorId), eq(k.idemKey, key)))
    .limit(1);
  return read([row], ([[hit]]) => hit);
}
type StoredKey = ReturnType<ReturnType<typeof keyRead>['of']>;

/** What an import starts from: the course's chapters by name and what its Idempotency-Key holds. Rides the sign-in check. */
export const importRead = (db: Database, courseId: string, actorId: string, key: string | undefined) =>
  readTogether({ folders: foldersRead(db, courseId), stored: keyRead(db, actorId, key ?? '') });
type ImportStart = ReturnType<ReturnType<typeof importRead>['of']>;

/** Where each row's pictures are in the package; sheets have none. */
export interface Parsed {
  preview: ImportPreview;
  media: Map<number, Pick<QtiQuestion, 'image' | 'options'>>;
  images: Map<string, QtiImage>;
}

const BUNDLE_FILE_ERRORS: Partial<Record<AppError['code'], string>> = {
  'qimport.errUnreadable': 'qimport.validation.fileUnreadable',
  'qimport.errNoHeader': 'qimport.validation.fileNotRecognized',
  'qimport.errEmpty': 'qimport.validation.fileNoQuestions',
};

function bundleErrorRow(row: number, source: string, message: string): ImportedQuestion {
  return {
    row,
    type: null,
    prompt: '',
    options: [],
    allow_other: false,
    folder: null,
    tags: [],
    errors: [{ field: 'file', message }],
    source,
  };
}

/** A marking reference as the column takes it; one that is cut ends in "…", and never in half a character. */
function cutNote(note: string): string {
  if (note.length <= POLICY.TEACHER_NOTE_MAX_CHARS) return note;
  return `${note
    .slice(0, POLICY.TEACHER_NOTE_MAX_CHARS - 1)
    .replace(/[\uD800-\uDBFF]$/, '')
    .trimEnd()}…`;
}

export function parseUpload(bytes: Uint8Array, format: ImportFormat, existingFolders: ReadonlySet<string>, locale: UiLocale): Parsed {
  if (format === 'sheet') return { preview: parseQuestions(readRows(bytes), existingFolders), media: new Map(), images: new Map() };
  if (format === 'bundle') {
    const entries = readBundle(bytes);
    const budget = { left: POLICY.QUESTION_BUNDLE_UNZIPPED_MAX_BYTES };
    const rows: ImportedQuestion[] = [];
    for (const entry of entries) {
      if (entry.bytes === null) {
        rows.push(bundleErrorRow(rows.length + 1, entry.name, 'qimport.validation.fileTooLarge'));
        continue;
      }
      try {
        const sub = parseQuestions(readRows(entry.bytes, budget), existingFolders);
        const multi = sub.rows.length > 1;
        for (const q of sub.rows) {
          rows.push({
            ...q,
            row: rows.length + 1,
            source: entry.name,
            ...(multi ? { source_row: q.row } : {}),
          });
        }
      } catch (e) {
        if (!isAppError(e)) throw e;
        const message = BUNDLE_FILE_ERRORS[e.code];
        if (message === undefined) throw e;
        rows.push(bundleErrorRow(rows.length + 1, entry.name, message));
      }
    }
    if (rows.length === 0) throw new AppError('qimport.errEmpty');
    if (rows.length > POLICY.QUESTION_IMPORT_MAX_ROWS)
      throw new AppError('qimport.errTooManyRows', { extra: { max: POLICY.QUESTION_IMPORT_MAX_ROWS } });
    const errorCount = rows.filter((r) => r.errors.length > 0).length;
    const newFolders = [
      ...new Set(rows.flatMap((q) => (q.errors.length === 0 && q.folder !== null && !existingFolders.has(q.folder) ? [q.folder] : []))),
    ];
    return {
      preview: {
        format,
        total: rows.length,
        valid_count: rows.length - errorCount,
        error_count: errorCount,
        new_folders: newFolders,
        rows,
      },
      media: new Map(),
      images: new Map(),
    };
  }
  const pkg = readQti(bytes, locale);
  const rows: ImportedQuestion[] = pkg.questions.map(({ note, ...q }) => ({
    row: q.row,
    type: q.type,
    prompt: q.prompt,
    options: q.options.map((o) => ({ label: o.label, is_correct: o.is_correct, misconception: null, has_image: o.image !== null })),
    allow_other: false,
    folder: q.folder,
    tags: q.tags,
    errors: q.errors,
    source: q.source,
    has_image: q.image !== null,
    ...(note === null ? {} : { teacher_note: cutNote(note) }),
    // The whole text goes with the warning, to be copied from there.
    warnings: note === null || cutNote(note) === note ? q.warnings : [...q.warnings, { code: 'noteCut', detail: note }],
  }));
  const errorCount = rows.filter((r) => r.errors.length > 0).length;
  const newFolders = [
    ...new Set(rows.flatMap((q) => (q.errors.length === 0 && q.folder !== null && !existingFolders.has(q.folder) ? [q.folder] : []))),
  ];
  return {
    preview: { format, total: rows.length, valid_count: rows.length - errorCount, error_count: errorCount, new_folders: newFolders, rows },
    media: new Map(pkg.questions.map((q) => [q.row, q])),
    images: pkg.images,
  };
}

/** [locale]: the importing teacher's, for generated folder names and true/false labels. */
export async function previewQuestionImport(
  env: Env,
  courseId: string,
  own: ImportStart,
  bytes: Uint8Array,
  format: ImportFormat,
  locale: UiLocale,
): Promise<ImportPreview> {
  const { preview } = parseUpload(bytes, format, new Set(own.folders.keys()), locale);
  const checks = checkImport(preview.rows, await bankMatches(env, courseId, preview.rows));
  return { ...preview, rows: preview.rows.map((r) => ({ ...r, checks: checks.get(r.row) ?? [] })) };
}

type Purpose = 'item_media' | 'option_media';
const mediaKey = (purpose: Purpose, path: string) => `${purpose}:${path}`;

/**
 * Stores the pictures of the rows being imported as `pending` uploads of the course (as in mediaCopy.ts): the
 * import's batch commits them with the questions, so a failure anywhere leaves only pending rows that the hourly
 * upload cleanup deletes with their objects.
 */
async function storeImages(
  env: Env,
  courseId: string,
  actorId: string,
  rows: readonly ImportedQuestion[],
  parsed: Parsed,
  t: number,
): Promise<Map<string, string>> {
  const planned = new Map<string, { id: string; p: Purpose; key: string; image: QtiImage; name: string }>();
  const plan = (purpose: Purpose, path: string | null) => {
    const image = path === null ? undefined : parsed.images.get(path);
    if (path === null || image === undefined || planned.has(mediaKey(purpose, path))) return;
    const id = uuidv7();
    const name = path.slice(path.lastIndexOf('/') + 1).slice(0, 200);
    planned.set(mediaKey(purpose, path), { id, p: purpose, key: `c/${courseId}/${purpose}/${id}`, image, name });
  };
  for (const r of rows) {
    const m = parsed.media.get(r.row);
    if (m === undefined) continue;
    plan('item_media', m.image);
    for (const o of m.options) plan('option_media', o.image);
  }
  const all = [...planned.values()];
  if (all.length === 0) return new Map();
  await assertUploadQuota(
    env,
    actorId,
    courseId,
    all.reduce((n, f) => n + f.image.bytes.byteLength, 0),
    all.length,
    false,
  );
  const json = JSON.stringify(
    all.map((f) => ({ id: f.id, p: f.p, key: f.key, ct: f.image.type, size: f.image.bytes.byteLength, name: f.name })),
  );
  // files: id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, original_name, status, created_at, committed_at.
  const j = (p: string) => jsonCol('j', p);
  await createDb(env.UNICOU_DB)
    .insert(files)
    .select(
      sql`SELECT ${j('id')}, ${actorId}, ${courseId}, ${j('p')}, ${j('key')}, ${j('ct')}, ${j('size')}, ${j('name')}, 'pending', ${t}, NULL
            FROM ${jsonRows(json, 'j', ['a', 'c', 'ct', 'f', 'i', 'id', 'key', 'label', 'm', 'name', 'ok', 'other', 'p', 'prompt', 's', 'size', 'tags', 'title', 'type'])}`,
    );
  for (const f of all) await env.UNICOU_R2_FILES.put(f.key, f.image.bytes, { httpMetadata: { contentType: f.image.type } });
  return new Map([...planned].map(([k, f]) => [k, f.id]));
}

/** A question as the bank stores it: one `question` activity with one item. */
export interface QuestionInsert {
  type: ImportType;
  prompt: string;
  folderId: string | null;
  tags: readonly string[];
  allow_other: boolean;
  mediaId: string | null;
  teacherNote: string | null;
  options: readonly { label: string; is_correct: boolean; misconception: string | null; mediaId: string | null }[];
}

/**
 * The statements that add questions to a course's bank, in one place because the inserts list every column by position:
 * the file import and "add to a course" of a personal question set (SDD §22.72) both write through it. At most three
 * inserts however many questions (each bound as one JSON parameter), for one `oneWrite`. `ids`: the new activities, in `rows` order.
 */
export function questionInserts(
  db: Database,
  to: { courseId: string; actorId: string; status: 'draft' | 'ready'; t: number },
  rows: readonly QuestionInsert[],
): { ids: string[]; stmts: SQLWrapper[] } {
  const acts: { id: string; f: string | null; title: string; tags: string | null }[] = [];
  const items: { id: string; a: string; type: string; prompt: string; other: number; m: string | null; note: string | null }[] = [];
  const options: { id: string; i: string; s: number; label: string; m: string | null; ok: number; c: string | null }[] = [];
  for (const q of rows) {
    const aid = uuidv7();
    const iid = uuidv7();
    acts.push({
      id: aid,
      f: q.folderId,
      title: titleFromPrompt(q.prompt),
      tags: q.tags.length === 0 ? null : JSON.stringify(q.tags),
    });
    items.push({ id: iid, a: aid, type: q.type, prompt: q.prompt, other: q.allow_other ? 1 : 0, m: q.mediaId, note: q.teacherNote });
    q.options.forEach((o, s) =>
      options.push({ id: uuidv7(), i: iid, s, label: o.label, m: o.mediaId, ok: o.is_correct ? 1 : 0, c: o.misconception }),
    );
  }
  if (acts.length === 0) return { ids: [], stmts: [] };
  const j = (p: string) => jsonCol('j', p);
  const stmts: SQLWrapper[] = [
    // activities, in table order (see copy.ts): every play / schedule / public column starts empty.
    db.insert(activities).select(
      sql`SELECT ${j('id')}, ${to.courseId}, ${j('f')}, 'question', ${j('title')}, ${to.status}, 'individual', 0, 0,
                   0, 0, NULL, NULL, NULL, NULL, NULL, NULL, NULL, NULL, ${to.t}, NULL, NULL, NULL, NULL,
                   1, NULL, 0, ${to.actorId}, ${capped('activities', to.t, to.courseId, { extra: acts.length })}, ${to.t}, NULL, 0, NULL, ${j('tags')}, NULL, NULL, NULL, NULL, NULL
              FROM ${jsonRows(JSON.stringify(acts), 'j', ['id', 'f', 'title', 'tags'])}`,
    ),
    // activity_items: id, activity_id, sort, type, prompt, media_file_id, points, correct_text, require_image, max_chars, explanation_file_id, allow_other, draw_group, ext_type, spec_json, full_credit_run, ext_kind, section, teacher_note
    db.insert(activityItems).select(
      sql`SELECT ${j('id')}, ${j('a')}, 0, ${j('type')}, ${j('prompt')}, ${j('m')}, NULL, NULL, 0, ${POLICY.TEXT_ANSWER_MAX_CHARS}, NULL, ${j('other')}, NULL, NULL, NULL, NULL, NULL, NULL, ${j('note')}
              FROM ${jsonRows(JSON.stringify(items), 'j', ['id', 'a', 'type', 'prompt', 'm', 'other', 'note:text'])}`,
    ),
  ];
  // item_options: id, item_id, sort, label, media_file_id, is_correct, misconception
  if (options.length > 0)
    stmts.push(
      db
        .insert(itemOptions)
        .select(
          sql`SELECT ${j('id')}, ${j('i')}, ${j('s')}, ${j('label')}, ${j('m')}, ${j('ok')}, ${j('c')} FROM ${jsonRows(JSON.stringify(options), 'j', ['id', 'i', 's', 'label', 'm', 'ok', 'c'])}`,
        ),
    );
  return { ids: acts.map((a) => a.id), stmts };
}

/** Refuses an import that cannot fit before its pictures are stored; the INSERTs check again. */
async function assertImportRoom(env: Env, courseId: string, questions: number, newFolders: number): Promise<void> {
  const [have] = await createDb(env.UNICOU_DB)
    .select({ activities: capCount('activities', courseId), folders: capCount('folders', courseId) })
    .from(courses)
    .where(eq(courses.id, courseId));
  assertCap('activities', have?.activities ?? 0, questions);
  if (newFolders > 0) assertCap('folders', have?.folders ?? 0, newFolders);
}

export interface ImportResult {
  created: number;
  folders_created: number;
  status: 'draft' | 'ready';
  /** QTI with `skip_invalid`: items of the package that were not imported. */
  skipped?: number;
}

/** Hash of what the import writes: the course, the status, the file bytes and, for QTI, whether bad items are skipped. */
async function importHash(courseId: string, status: string, bytes: Uint8Array, skipInvalid?: boolean): Promise<string> {
  const file = await sha256Hex(bytes);
  return sha256Hex(JSON.stringify({ courseId, status, file, ...(skipInvalid === undefined ? {} : { skipInvalid }) }));
}

/** A live (within IDEMPOTENCY_TTL) key of this actor: the stored result, or 422 when it was used for another import. */
function replayOf(hit: StoredKey, courseId: string, hash: string, t: number): ImportResult | null {
  if (hit === undefined || hit.created_at < t - POLICY.IDEMPOTENCY_TTL) return null;
  if (hit.course_id !== courseId || hit.body_hash !== hash) throw new AppError('common.errIdempotencyMismatch');
  return JSON.parse(hit.result_json) as ImportResult;
}

/**
 * Writes every row as a `question` (draft or ready), creating missing chapters; all or nothing. With an
 * Idempotency-Key the result is stored in the same statement: a resend returns it (`replayed`) without writing again.
 */
export async function commitQuestionImport(
  env: Env,
  courseId: string,
  actorId: string,
  own: ImportStart,
  bytes: Uint8Array,
  status: 'draft' | 'ready',
  meta: RequestMeta,
  idemKey: string | undefined,
  opts: { format: ImportFormat; skipInvalid: boolean; locale: UiLocale },
): Promise<{ result: ImportResult; replayed: boolean }> {
  const t = now();
  const { format } = opts;
  const hash =
    idemKey === undefined ? null : await importHash(courseId, status, bytes, skipsInvalid(format) ? opts.skipInvalid : undefined);
  if (idemKey !== undefined && hash !== null) {
    const hit = replayOf(own.stored, courseId, hash, t);
    if (hit !== null) return { result: hit, replayed: true };
  }
  const existing = own.folders;
  const parsed = parseUpload(bytes, format, new Set(existing.keys()), opts.locale);
  const { preview } = parsed;
  // A sheet can be fixed and sent again; a package or bundle usually cannot, so its bad items may be left out.
  const skip = skipsInvalid(format) && opts.skipInvalid && preview.valid_count > 0;
  if (preview.error_count > 0 && !skip)
    throw new AppError('qimport.errInvalidRows', {
      extra: { errors: preview.rows.flatMap((q) => q.errors.map((e) => ({ row: q.row, ...e }))) },
    });
  const rows = preview.rows.filter((q) => q.errors.length === 0);
  if (parsed.images.size > 0) await assertImportRoom(env, courseId, rows.length, preview.new_folders.length);
  const fileIds = await storeImages(env, courseId, actorId, rows, parsed, t);
  const fileOf = (purpose: Purpose, path: string | null | undefined) =>
    path === null || path === undefined ? null : (fileIds.get(mediaKey(purpose, path)) ?? null);
  const folderIds = new Map(existing);
  const newFolders = preview.new_folders.map((name) => ({ id: uuidv7(), name }));
  for (const f of newFolders) folderIds.set(f.name, f.id);

  const db = createDb(env.UNICOU_DB);
  const written = questionInserts(
    db,
    { courseId, actorId, status, t },
    rows.map((q) => {
      const media = parsed.media.get(q.row);
      return {
        type: q.type ?? 'text',
        prompt: q.prompt,
        folderId: q.folder === null ? null : (folderIds.get(q.folder) ?? null),
        tags: q.tags,
        allow_other: q.allow_other,
        mediaId: fileOf('item_media', media?.image),
        teacherNote: q.teacher_note ?? null,
        options: q.options.map((o, s) => ({ ...o, mediaId: fileOf('option_media', media?.options[s]?.image) })),
      };
    }),
  );
  const j = (p: string) => jsonCol('j', p);
  const stmts = [
    // folders: id, course_id, name, sort, auto_date, created_at, deleted_at — appended after the existing ones.
    ...(newFolders.length > 0
      ? [
          db.insert(folders).select(
            sql`SELECT ${j('id')}, ${courseId}, ${j('name')},
                         (SELECT COALESCE(MAX(${folders.sort}), -1) + 1 FROM ${folders} WHERE ${folders.courseId} = ${courseId} AND ${folders.deletedAt} IS NULL) + ${jsonIndex()},
                         NULL, ${capped('folders', t, courseId, { extra: newFolders.length })}, NULL
                    FROM ${jsonRows(JSON.stringify(newFolders), 'j', ['a', 'c', 'ct', 'f', 'i', 'id', 'key', 'label', 'm', 'name', 'ok', 'other', 'p', 'prompt', 's', 'size', 'tags', 'title', 'type'])}`,
          ),
        ]
      : []),
    ...written.stmts,
    ...(fileIds.size > 0
      ? [
          db
            .update(files)
            .set({ status: 'committed', committedAt: t })
            .where(and(inList(files.id, [...fileIds.values()]), eq(files.status, 'pending'))),
        ]
      : []),
    auditInsert(db, {
      actorId,
      courseId,
      action: 'activity.import',
      targetType: 'course',
      targetId: courseId,
      details: {
        count: written.ids.length,
        status,
        folders_created: newFolders.length,
        ...(skipsInvalid(format) ? { format, skipped: preview.error_count, files: fileIds.size } : {}),
      },
      ...meta,
    }),
  ];
  const result: ImportResult = {
    created: written.ids.length,
    folders_created: newFolders.length,
    status,
    ...(skipsInvalid(format) ? { skipped: preview.error_count } : {}),
  };
  const k = questionImportKeys;
  // First of the parts, so that a resend overlapping this one waits on the key before anything else is checked.
  const keyInsert =
    idemKey === undefined || hash === null
      ? []
      : [db.insert(k).values({ actorId, idemKey, courseId, bodyHash: hash, resultJson: JSON.stringify(result), createdAt: t })];
  // An expired row of the same key would otherwise block the insert; it has to be gone before the statement that inserts.
  const expired =
    idemKey === undefined || own.stored === undefined
      ? {}
      : { first: db.delete(k).where(and(eq(k.actorId, actorId), eq(k.idemKey, idemKey), lt(k.createdAt, t - POLICY.IDEMPOTENCY_TTL))) };
  try {
    await oneWrite(db, [...keyInsert, ...stmts], expired);
  } catch (e) {
    // A concurrent request with the same key committed first (nothing was written here).
    if (idemKey !== undefined && hash !== null && isUniqueViolation(e, 'question_import_keys')) {
      const hit = replayOf(await runRead(db, keyRead(db, actorId, idemKey)), courseId, hash, t);
      if (hit !== null) return { result: hit, replayed: true };
    }
    throw e;
  }
  await notifyCourseChanged(env, courseId, { scope: 'activities', audience: 'staff' });
  return { result, replayed: false };
}

// ── template ────────────────────────────────────────────
// The misconception columns come after the older ones, whose positions therefore stay the same.
// prettier-ignore
const TEMPLATE = {
  zh: [
    ['題型', '題目', '選項1', '選項2', '選項3', '選項4', '選項5', '選項6', '正解', '開放其他', '章節', '標籤', '迷思1', '迷思2', '迷思3', '迷思4', '迷思5', '迷思6'],
    ['single', '台灣最高的山是哪一座？', '玉山', '雪山', '合歡山', '', '', '', '1', '否', '第一章', '地理、基礎', '', '以為雪山比玉山高', '把熱門景點當成最高峰', '', '', ''],
    ['multi', '下列哪些是質數？', '2', '3', '4', '9', '', '', 'A,B', '', '第一章', '數學', '', '', '忘了 4 能被 2 整除', '以為奇數都是質數', '', ''],
    ['single', '你最常用的通勤方式是？', '公車', '捷運', '機車', '', '', '', '', '是', '課堂調查', '', '', '', '', '', '', ''],
    ['text', '請用一句話說明本週學到的重點。', '', '', '', '', '', '', '', '', '第二章', '心得', '', '', '', '', '', ''],
  ],
  en: [
    ['type', 'prompt', 'option1', 'option2', 'option3', 'option4', 'option5', 'option6', 'correct', 'allow_other', 'chapter', 'tags', 'misconception1', 'misconception2', 'misconception3', 'misconception4', 'misconception5', 'misconception6'],
    ['single', 'What is the tallest mountain in Taiwan?', 'Yushan', 'Xueshan', 'Hehuanshan', '', '', '', '1', 'no', 'Chapter 1', 'geography, basics', '', 'Thinks Xueshan is higher than Yushan', 'Takes the best-known spot for the highest', '', '', ''],
    ['multi', 'Which of these are prime numbers?', '2', '3', '4', '9', '', '', 'A,B', '', 'Chapter 1', 'math', '', '', 'Forgets that 4 divides by 2', 'Thinks every odd number is prime', '', ''],
    ['single', 'How do you usually get to class?', 'Bus', 'Metro', 'Scooter', '', '', '', '', 'yes', 'Class survey', '', '', '', '', '', '', ''],
    ['text', "Sum up this week's key idea in one sentence.", '', '', '', '', '', '', '', '', 'Chapter 2', 'reflection', '', '', '', '', '', ''],
  ],
} as const;

/** The downloadable template (header + example rows of every type). */
export function questionTemplate(format: 'csv' | 'xlsx', lang: 'zh' | 'en'): { body: Uint8Array | string; type: string; name: string } {
  const rows = TEMPLATE[lang];
  const name = lang === 'zh' ? 'question-import-template' : 'question-import-template-en';
  if (format === 'csv') return { body: toCsv(rows), type: 'text/csv; charset=utf-8', name: `${name}.csv` };
  // Every column as text (plus spare option columns), so keys like 1,2 and options like 3/4 or 50% stay as typed.
  const w = new XlsxWriter({ textColumns: rows[0].length + POLICY.OPTIONS_MAX });
  w.addRows(rows);
  w.finish();
  const parts = w.drain();
  const out = new Uint8Array(parts.reduce((n, p) => n + p.byteLength, 0));
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.byteLength;
  }
  return { body: out, type: 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet', name: `${name}.xlsx` };
}
