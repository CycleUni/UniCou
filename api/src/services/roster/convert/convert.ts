/**
 * Any roster file → students (SDD §22.87). Runs only in the teacher's browser: scripts/build-site.sh bundles it
 * (browser.ts) for the web App, so a school's file never reaches the server. The API only knows table.ts.
 */
import { RosterFileError } from './error';
import { readFileContent } from './fileRows';
import { isPrintedHeader, type ReportStudent, readSchoolReport, studentsInPieces, studentsInXml } from './schoolReports';
import { type FileRow, readableName, type RosterKind, tableRows } from './table';

export interface ConvertedRoster {
  source: RosterKind;
  rows: FileRow[];
}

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
