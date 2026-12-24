/**
 * Any roster file → students (SDD §22.82). Pure code with one source and two homes: the API runs it for files the phone
 * App uploads, and scripts/build-site.sh bundles it (browser.ts) for the web App, which converts in the teacher's
 * browser so that the rest of a school report never leaves it. Nothing here may import API code.
 */
import { RosterFileError } from './error';
import { readFileContent, UNREADABLE_CHAR } from './fileRows';
import { isPrintedHeader, type ReportStudent, readSchoolReport, studentsInPieces, studentsInXml } from './schoolReports';

export type RosterKind = 'table' | 'chihlee' | 'zuvio_attendance';

export interface FileRow {
  /** Row in the file, 1-based; unique. */
  line: number;
  name: string;
  student_no: string | null;
  /** The e-mail / account cell as written; '' when there is none. */
  account: string;
  group: string | null;
}

export interface ConvertedRoster {
  source: RosterKind;
  rows: FileRow[];
}

type Col = 'name' | 'email' | 'student_no' | 'group';
const HEADER_ALIASES: Record<string, Col> = {
  name: 'name',
  姓名: 'name',
  display_name: 'name',
  email: 'email',
  'e-mail': 'email',
  電子郵件: 'email',
  信箱: 'email',
  帳號: 'email',
  student_no: 'student_no',
  學號: 'student_no',
  group: 'group',
  group_name: 'group',
  組別: 'group',
  組名: 'group',
  分組: 'group',
};

export const headerColumn = (h: string): Col | undefined => HEADER_ALIASES[h.trim().toLowerCase()] ?? HEADER_ALIASES[h.trim()];

/** How many leading rows may come before the header (course name, semester…). */
const HEADER_WITHIN = 20;

export function tableRows(rows: readonly string[][]): { rows: FileRow[]; hasEmail: boolean; hasStudentNo: boolean } {
  const isHeader = (r: readonly string[]) => {
    const found = new Set(r.map(headerColumn));
    return found.has('name') && (found.has('email') || found.has('student_no'));
  };
  const at = Math.max(rows.slice(0, HEADER_WITHIN).findIndex(isHeader), 0);
  const header = (rows[at] ?? []).map(headerColumn);
  const cols = (k: Col) => header.flatMap((h, i) => (h === k ? [i] : []));
  const emailCol = cols('email')[0];
  const noCol = cols('student_no')[0];
  return {
    hasEmail: emailCol !== undefined,
    hasStudentNo: noCol !== undefined,
    rows: rows.slice(at + 1).flatMap((cells, i) => {
      if (!cells.some((c) => c.trim() !== '')) return [];
      const get = (c: number | undefined) => (c === undefined ? '' : (cells[c] ?? '').trim());
      // Several group columns are allowed (feature list: columns C and D); the first non-empty one wins.
      const group =
        cols('group')
          .map(get)
          .find((g) => g !== '') ?? null;
      return [{ line: at + i + 2, name: get(cols('name')[0]), student_no: get(noCol) || null, account: get(emailCol), group }];
    }),
  };
}

/** Private-use characters are the school's own in an xlsx or RTF, as the user-defined codes are in Big5. */
export const readableName = (name: string) => name.replace(/\p{Co}/gu, UNREADABLE_CHAR);

const fromStudents = (students: readonly ReportStudent[]): FileRow[] =>
  students.map((s) => ({
    line: s.line,
    name: readableName(s.name),
    student_no: s.student_no,
    account: s.email ?? '',
    group: s.group ?? null,
  }));

export function convertRoster(bytes: Uint8Array): ConvertedRoster {
  const content = readFileContent(bytes);
  if ('xml' in content || 'pieces' in content) {
    const students = 'xml' in content ? studentsInXml(content.xml) : studentsInPieces(content.pieces);
    if (students.length === 0) throw new RosterFileError('roster.validation.fileNoStudents');
    return { source: 'chihlee', rows: fromStudents(students) };
  }
  const report = readSchoolReport(content.rows);
  if (report?.kind === 'seating_chart') throw new RosterFileError('roster.validation.fileNoStudents');
  if (report !== null) return { source: report.kind, rows: fromStudents(report.students) };
  const table = tableRows(content.rows);
  const isTable = table.hasEmail || table.hasStudentNo;
  // A Chihlee xls laid out for printing has page headers between the students: go by the order of the texts.
  if (content.printed && (!isTable || content.rows.some(isPrintedHeader))) {
    const pieces = content.rows.flat().flatMap((c) => c.split(/[\r\n]+/));
    const students = studentsInPieces(pieces.map((c) => c.trim()).filter((c) => c !== ''));
    if (students.length > 0) return { source: 'chihlee', rows: fromStudents(students) };
  }
  if (!isTable) throw new RosterFileError('roster.validation.fileMissingColumns');
  return { source: 'table', rows: table.rows.map((r) => ({ ...r, name: readableName(r.name) })) };
}
