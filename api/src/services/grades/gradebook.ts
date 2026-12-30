/**
 * Gradebook backfill (SDD §22.43, P1-18): the teacher uploads the school's gradebook, says which column holds the student
 * numbers and which columns get which score, reads the preflight report, and downloads the same file with those cells
 * filled. Nothing is stored: every call carries the file.
 *
 * The preflight flags six problems — a missing score, a student number twice in the file, one that two students of the course
 * share, a withdrawn student, a score outside 0–100 and an item not handed in — plus what would otherwise be silently skipped. A cell with a problem
 * is left exactly as the school had it, except that a computed grade (total, component) is still written when some
 * item behind it was never handed in (the grade counts it as 0; the report says which).
 *
 * The download needs the digest of the report: if anything the report said has changed since, it is refused.
 */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { activities, courseMembers, createDb, type Database, submissions, users } from '../../db';
import { read, readTogether, runRead } from '../../db/read';
import type { Env } from '../../env';
import { sha256Hex } from '../../lib/crypto';
import { type Cursor, decodeCursor } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { localized, type UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';
import { columnIndex, columnName, formulaCells, openWorkbook, rowsOf, type Sheet, type Workbook, writeNumbers } from '../../lib/xlsxPatch';
import { XlsxReadError } from '../../lib/xlsxRead';
import type { GradebookMapping } from '../../schemas/gradebook';
import { GRADE_COMPONENTS, type GradeComponent } from '../../schemas/grades';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { countedStudents } from '../roster/counted';
import { countsInGrade, GRADE_CLASS_PAGE, gradePage, type GradeRow, homeworkRead, schemeRead } from './grades';
import { localeOf } from '../accounts/users';

export type GradebookIssueType =
  | 'missing_score'
  | 'duplicate_student_no'
  | 'student_no_conflict'
  | 'withdrawn'
  | 'out_of_range'
  | 'not_submitted'
  | 'auditor'
  | 'unknown_student'
  | 'formula_cell'
  | 'not_in_file';

export interface GradebookIssue {
  type: GradebookIssueType;
  /** Spreadsheet row number; null for a student who is not in the file. */
  row: number | null;
  column: string | null;
  student_no: string | null;
  name: string | null;
  /** The items behind it (not handed in / not graded). */
  items: string[];
  value: number | null;
}

export interface GradebookChange {
  row: number;
  column: string;
  student_no: string;
  name: string;
  /** What the cell says now ('' = empty). */
  before: string;
  after: number;
}

const unreadable = () => new AppError('grades.errGradebookUnreadable');

function open(base64: string, readOnly = false): Workbook {
  try {
    const bin = atob(base64);
    const bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return openWorkbook(bytes, { readOnly });
  } catch (e) {
    if (e instanceof XlsxReadError) throw unreadable();
    throw e;
  }
}

function sheetOf(wb: Workbook, name: string | undefined): Sheet {
  const sheet = name === undefined ? (wb.sheets.find((s) => !s.hidden) ?? wb.sheets[0]) : wb.sheets.find((s) => s.name === name);
  if (!sheet) throw new AppError('common.errValidation', { extra: { fields: { 'mapping.sheet': 'gradebook.validation.sheet' } } });
  return sheet;
}

const PREVIEW_ROWS = 15;
const PREVIEW_COLUMNS = 40;
const ID_HEADING = /學號|学号|student\s*_?\s*(id|no|number)/i;

/** What the teacher needs to choose the mapping: the sheets, the first rows, and a guess at the student-number column. */
export function inspectGradebook(input: { file: string; sheet?: string | undefined }) {
  const wb = open(input.file, true);
  const sheet = sheetOf(wb, input.sheet);
  const rows = rowsOf(wb, sheet);
  const top = Array.from({ length: Math.min(rows.length, PREVIEW_ROWS) }, (_, i) => rows[i] ?? []);
  const width = Math.min(PREVIEW_COLUMNS, Math.max(1, ...top.map((r) => r.length)));
  let header: number | null = null;
  let idColumn: string | null = null;
  for (const [i, r] of top.entries()) {
    const k = r.findIndex((c) => ID_HEADING.test(c));
    if (k >= 0) {
      header = i + 1;
      idColumn = columnName(k);
      break;
    }
  }
  return {
    sheets: wb.sheets.filter((s) => !s.hidden).map((s) => s.name),
    sheet: sheet.name,
    columns: Array.from({ length: width }, (_, k) => columnName(k)),
    rows: top.map((r) => Array.from({ length: width }, (_, k) => (r[k] ?? '').slice(0, 60))),
    row_count: rows.length,
    header_row: header ?? 1,
    id_column: idColumn,
  };
}

/** Component labels shown to the operator, paired Chinese / English (the English follows the app's grade terms). */
const COMPONENT_TITLE: Record<GradeComponent, readonly [string, string]> = {
  attendance: ['出席', 'Attendance'],
  answer_rate: ['作答率', 'Answer rate'],
  correct_rate: ['答對率', 'Correct rate'],
  exam: ['考卷', 'Exams'],
  homework: ['作業', 'Homework'],
  peer: ['互評', 'Peer review'],
};

function examsRead(db: Database, courseId: string) {
  const exams = db
    .select({ id: activities.id, title: activities.title, run_no: activities.runNo, revealed: activities.revealed })
    .from(activities)
    .where(
      and(
        eq(activities.courseId, courseId),
        eq(activities.kind, 'exam'),
        eq(activities.status, 'closed'),
        eq(activities.anonymous, false),
        isNull(activities.deletedAt),
      ),
    )
    .orderBy(activities.createdAt, activities.id);
  return read([exams], ([rows]) => rows);
}

/** Reads for GET /courses/:cid/gradebook/sources; rides the sign-in check. */
export const gradebookSourcesRead = (db: Database, courseId: string) =>
  readTogether({ scheme: schemeRead(db, courseId), exams: examsRead(db, courseId), hw: homeworkRead(db, courseId) });

export type GradebookSourcesLoaded = ReturnType<ReturnType<typeof gradebookSourcesRead>['of']>;

export function gradebookSourcesFrom({ scheme, exams, hw }: GradebookSourcesLoaded, locale: UiLocale) {
  return {
    sources: [
      { key: 'total', kind: 'total' as const, title: localized(locale, '平時成績', 'Course grade') },
      ...GRADE_COMPONENTS.filter((k) => scheme.weights[k] > 0).map((k) => ({
        key: `component:${k}`,
        kind: 'component' as const,
        title: localized(locale, COMPONENT_TITLE[k][0], COMPONENT_TITLE[k][1]),
      })),
      ...exams.map((e) => ({ key: `exam:${e.id}`, kind: 'exam' as const, title: e.title })),
      ...hw.assignments
        .filter((a) => a.max_score !== null)
        .map((a) => ({ key: `homework:${a.id}`, kind: 'homework' as const, title: a.title })),
    ],
  };
}

/** The scores a column can be filled with. `kind` tells the client how to label them; titles follow the operator's locale. */
export async function gradebookSources(env: Env, courseId: string, actorId: string) {
  const db = createDb(env.UNICOU_DB);
  const locale = await localeOf(env, actorId);
  return gradebookSourcesFrom(await runRead(db, gradebookSourcesRead(db, courseId)), locale);
}

/** Student numbers as spreadsheets write them: spaces, a leading apostrophe, a numeric cell's ".0", letter case. */
export const studentKey = (s: string): string =>
  s
    .trim()
    .replace(/^'/, '')
    .replace(/^(\d+)\.0+$/, '$1')
    .toUpperCase();

interface Value {
  value: number | null;
  problem: 'not_submitted' | 'missing_score' | null;
  items: string[];
}

/** One lookup per chosen source: the value of a counted student. */
async function valuesFor(env: Env, courseId: string, sources: readonly string[], userIds: readonly string[]) {
  const grades = new Map<string, GradeRow>();
  const computed = sources.some((s) => s === 'total' || s.startsWith('component:'));
  if (computed) {
    let cursor: Cursor | undefined;
    do {
      const page = await gradePage(env, courseId, { cursor, limit: GRADE_CLASS_PAGE });
      for (const r of page.results) grades.set(r.user_id, r);
      cursor = page.next_cursor === null ? undefined : (decodeCursor(page.next_cursor) ?? undefined);
    } while (cursor !== undefined);
  }
  const db = createDb(env.UNICOU_DB);
  const counted = db.select({ id: courseMembers.userId }).from(courseMembers).where(countedStudents(courseId));
  const { exams, hw } = await runRead(
    db,
    readTogether({ exams: examsRead(db, courseId), hw: homeworkRead(db, courseId, sql`ARRAY(${counted.getSQL()})`) }),
  );
  const wanted = exams.filter((e) => sources.includes(`exam:${e.id}`) || (computed && e.revealed));
  const subs = new Map<string, { status: string; total: number | null }>();
  if (wanted.length > 0) {
    const rows = await db
      .select({
        activity_id: submissions.activityId,
        run_no: submissions.runNo,
        user_id: submissions.userId,
        status: submissions.status,
        total: submissions.totalScore,
      })
      .from(submissions)
      .where(
        and(
          inList(
            submissions.activityId,
            wanted.map((e) => e.id),
          ),
          inList(
            submissions.respondentKey,
            userIds.map((u) => `u:${u}`),
          ),
        ),
      );
    const run = new Map(wanted.map((e) => [e.id, e.run_no]));
    for (const r of rows) if (run.get(r.activity_id) === r.run_no) subs.set(`${r.activity_id}:${r.user_id}`, r);
  }
  const handedIn = (examId: string, userId: string) => {
    const s = subs.get(`${examId}:${userId}`);
    return s !== undefined && s.status !== 'in_progress';
  };
  const at = now();
  /** Counted exams and assignments this student never handed in: what a computed grade scored as 0. */
  const unsubmitted = (userId: string, kind: 'exam' | 'homework' | 'all'): string[] => [
    ...(kind === 'homework' ? [] : exams.filter((e) => e.revealed && !handedIn(e.id, userId)).map((e) => e.title)),
    ...(kind === 'exam' ? [] : hw.assignments.filter((a) => countsInGrade(a, at) && !hw.of(userId, a.id).submitted).map((a) => a.title)),
  ];

  return (source: string): ((userId: string) => Value) => {
    const gone = () => new AppError('common.errValidation', { extra: { fields: { 'mapping.fills': 'gradebook.validation.sourceGone' } } });
    const [kind, id = ''] = source.split(':');
    if (kind === 'total')
      return (u) => {
        const value = grades.get(u)?.total ?? null;
        const items = unsubmitted(u, 'all');
        return { value, problem: value === null ? 'missing_score' : items.length > 0 ? 'not_submitted' : null, items };
      };
    if (kind === 'component') {
      const k = GRADE_COMPONENTS.find((c) => c === id);
      if (k === undefined) throw gone();
      return (u) => {
        const f = grades.get(u)?.scores[k] ?? null;
        const items = k === 'exam' || k === 'homework' ? unsubmitted(u, k) : [];
        return {
          value: f === null ? null : Math.round(f * 10_000) / 100,
          problem: f === null ? 'missing_score' : items.length > 0 ? 'not_submitted' : null,
          items,
        };
      };
    }
    if (kind === 'exam') {
      const exam = exams.find((e) => e.id === id);
      if (!exam) throw gone();
      const title = exam.title;
      return (u) => {
        if (!handedIn(id, u)) return { value: null, problem: 'not_submitted', items: [title] };
        const s = subs.get(`${id}:${u}`);
        // Handed in and waiting for manual grading: the total so far is not the score.
        const value = s?.status === 'graded' ? s.total : null;
        return { value, problem: value === null ? 'missing_score' : null, items: value === null ? [title] : [] };
      };
    }
    const a = hw.assignments.find((x) => x.id === id && x.max_score !== null);
    if (!a) throw gone();
    return (u) => {
      const cell = hw.of(u, a.id);
      if (!cell.submitted) return { value: null, problem: 'not_submitted', items: [a.title] };
      return { value: cell.score, problem: cell.score === null ? 'missing_score' : null, items: cell.score === null ? [a.title] : [] };
    };
  };
}

async function build(env: Env, courseId: string, input: { file: string; mapping: GradebookMapping }, readOnly = false) {
  const { mapping } = input;
  const wb = open(input.file, readOnly);
  const sheet = sheetOf(wb, mapping.sheet);
  const rows = rowsOf(wb, sheet);
  const formulas = formulaCells(wb, sheet);
  const idAt = columnIndex(mapping.id_column);

  // The file's students: every row below the heading with something in the student-number column.
  const lines: { row: number; no: string; cells: string[] }[] = [];
  for (let i = mapping.header_row; i < rows.length; i++) {
    const cells = rows[i] ?? [];
    const no = studentKey(cells[idAt] ?? '');
    if (no !== '') lines.push({ row: i + 1, no, cells });
  }
  if (lines.length > POLICY.GRADEBOOK_ROWS_MAX) throw unreadable();

  const members = await createDb(env.UNICOU_DB)
    .select({
      user_id: courseMembers.userId,
      student_no: courseMembers.studentNo,
      status: courseMembers.status,
      auditing: courseMembers.auditing,
      name: users.displayName,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.courseRole, 'student')))
    .orderBy(courseMembers.seatNo, courseMembers.userId);
  // An active membership wins over an old removed one with the same number. Two active ones (a conflict staff have not settled,
  // SDD §22.69): nobody knows whose row it is.
  const shared = new Set<string>();
  const byNo = new Map<string, (typeof members)[number]>();
  for (const m of members) {
    const no = studentKey(m.student_no ?? '');
    if (no === '') continue;
    if (byNo.get(no)?.status !== 'active') byNo.set(no, m);
    else if (m.status === 'active') shared.add(no);
  }
  const counted = members.filter((m) => m.status === 'active' && !m.auditing);
  const lookup = await valuesFor(
    env,
    courseId,
    mapping.fills.map((f) => f.source),
    counted.map((m) => m.user_id),
  );
  const fills = mapping.fills.map((f) => ({ column: f.column, at: columnIndex(f.column), of: lookup(f.source) }));

  const times = new Map<string, number>();
  for (const l of lines) times.set(l.no, (times.get(l.no) ?? 0) + 1);

  const issues: GradebookIssue[] = [];
  const changes: GradebookChange[] = [];
  const writes = new Map<number, Map<number, number>>();
  for (const l of lines) {
    const m = byNo.get(l.no);
    const flag = (type: GradebookIssueType, more: Partial<GradebookIssue> = {}) =>
      issues.push({ type, row: l.row, column: null, student_no: l.no, name: m?.name ?? null, items: [], value: null, ...more });
    if ((times.get(l.no) ?? 0) > 1) {
      flag('duplicate_student_no');
      continue;
    }
    if (shared.has(l.no)) {
      flag('student_no_conflict', { name: null });
      continue;
    }
    if (!m) {
      flag('unknown_student');
      continue;
    }
    if (m.status !== 'active') {
      flag('withdrawn');
      continue;
    }
    if (m.auditing) {
      flag('auditor');
      continue;
    }
    for (const f of fills) {
      const { value, problem, items } = f.of(m.user_id);
      if (problem !== null) flag(problem, { column: f.column, items });
      if (value === null) continue;
      if (value < 0 || value > 100) {
        flag('out_of_range', { column: f.column, value });
        continue;
      }
      if (formulas.has(`${f.column}${l.row}`)) {
        flag('formula_cell', { column: f.column, value });
        continue;
      }
      const mine = writes.get(l.row) ?? new Map<number, number>();
      mine.set(f.at, value);
      writes.set(l.row, mine);
      changes.push({ row: l.row, column: f.column, student_no: l.no, name: m.name, before: l.cells[f.at] ?? '', after: value });
    }
  }
  for (const m of counted) {
    const no = studentKey(m.student_no ?? '');
    if (no === '' || !times.has(no))
      issues.push({ type: 'not_in_file', row: null, column: null, student_no: no || null, name: m.name, items: [], value: null });
  }

  const report = { sheet: sheet.name, students_in_file: lines.length, changes, issues };
  const digest = await sha256Hex(JSON.stringify([await sha256Hex(input.file), mapping, report]));
  return { wb, sheet, writes, report: { ...report, digest } };
}

export async function preflightGradebook(env: Env, courseId: string, input: { file: string; mapping: GradebookMapping }) {
  return (await build(env, courseId, input, true)).report;
}

export async function fillGradebook(
  env: Env,
  courseId: string,
  actorId: string,
  input: { file: string; mapping: GradebookMapping; digest: string },
  meta: RequestMeta,
): Promise<Uint8Array> {
  const { wb, sheet, writes, report } = await build(env, courseId, input, false);
  if (report.digest !== input.digest) throw new AppError('grades.errReportStale');
  const out = writeNumbers(wb, sheet, writes);
  await auditInsert(createDb(env.UNICOU_DB), {
    actorId,
    courseId,
    action: 'gradebook.fill',
    targetType: 'course',
    targetId: courseId,
    details: { cells: report.changes.length, issues: report.issues.length },
    ...meta,
  });
  return out;
}
