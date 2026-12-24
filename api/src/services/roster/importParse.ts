/**
 * Roster import sources (T-ROS-02, T-ROS-05, T-ROS-06, T-ROS-10): a file (csv or xlsx with a header row, or a school
 * report, SDD §22.82), or text pasted from the school system (student number, name, optional group per line, no header
 * needed). All produce the same raw rows; previewImport() validates them.
 *
 * Email domain (T-ROS-06): when `email_domain` is given, a row whose account cell has no `@` (or that has only a
 * student number) becomes `<student_no>@<domain>`, and the cell value is kept as the student number.
 */
import { parseCsv } from '../../lib/csv';
import { AppError } from '../../lib/errors';
import { normaliseEmail } from '../accounts/users';
import { readRosterRows, UNREADABLE_CHAR } from './rosterFile';
import { readSchoolReport } from './schoolReports';

export interface ImportSource {
  /** An uploaded file as it is. */
  file?: Uint8Array | undefined;
  csv?: string | undefined;
  paste?: string | undefined;
  email_domain?: string | undefined;
}

export interface RawRow {
  line: number;
  email: string;
  name: string;
  student_no: string | null;
  group: string | null;
  /** The name has a character that could not be read (shown as 〓). */
  name_unclear?: true;
}

/** What the file was recognized as; the App says what is left out of a report. */
export type RosterKind = 'table' | 'chihlee' | 'zuvio_attendance';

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

const alias = (h: string): Col | undefined => HEADER_ALIASES[h.trim().toLowerCase()] ?? HEADER_ALIASES[h.trim()];

const invalid = (field: string, key: string, extra: Record<string, unknown> = {}) =>
  new AppError('common.errValidation', { extra: { fields: { [field]: key }, ...extra } });

/** Account cell + student number → (email, student_no), applying the domain when the cell is not an e-mail. */
function account(cell: string, studentNo: string | null, domain: string | undefined): { email: string; student_no: string | null } {
  const c = cell.trim();
  if (c.includes('@')) return { email: normaliseEmail(c), student_no: studentNo };
  const no = studentNo ?? (c === '' ? null : c);
  if (domain !== undefined && no !== null) return { email: normaliseEmail(`${no}@${domain}`), student_no: no };
  return { email: normaliseEmail(c), student_no: studentNo };
}

/** How many leading rows may come before the header (course name, semester…). */
const HEADER_WITHIN = 20;

function fromTable(rows: readonly string[][], domain: string | undefined): RawRow[] {
  const isHeader = (r: readonly string[]) => {
    const found = new Set(r.map(alias));
    return found.has('name') && (found.has('email') || found.has('student_no'));
  };
  const at = Math.max(rows.slice(0, HEADER_WITHIN).findIndex(isHeader), 0);
  const header = (rows[at] ?? []).map(alias);
  const cols = (k: Col) => header.flatMap((h, i) => (h === k ? [i] : []));
  const emailCol = cols('email')[0];
  const noCol = cols('student_no')[0];
  if (emailCol === undefined && !(domain !== undefined && noCol !== undefined))
    throw invalid('csv', 'roster.validation.csvMissingEmailColumn');
  return rows.slice(at + 1).flatMap((cells, i) => {
    if (!cells.some((c) => c.trim() !== '')) return [];
    const get = (c: number | undefined) => (c === undefined ? '' : (cells[c] ?? '').trim());
    // Several group columns are allowed (feature list: columns C and D); the first non-empty one wins.
    const group =
      cols('group')
        .map(get)
        .find((g) => g !== '') ?? null;
    const acc = account(get(emailCol), get(noCol) || null, domain);
    return [{ line: at + i + 2, name: get(cols('name')[0]), group, ...acc }];
  });
}

/** One pasted line: tab-separated (spreadsheet copy), else comma-separated, else "<id> <name…>". */
function splitPasted(line: string): string[] {
  if (line.includes('\t')) return line.split('\t');
  if (line.includes(',')) return parseCsv(line)[0] ?? [];
  const m = /^(\S+)\s+(.+)$/.exec(line.trim());
  return m ? [m[1] ?? '', m[2] ?? ''] : [line];
}

function fromPaste(text: string, domain: string | undefined): RawRow[] {
  const src = text.charCodeAt(0) === 0xfeff ? text.slice(1) : text;
  const out: RawRow[] = [];
  src.split(/\r\n|\r|\n/).forEach((line, i) => {
    if (line.trim() === '') return;
    const cells = splitPasted(line).map((c) => c.trim());
    const first = cells[0] ?? '';
    if (out.length === 0 && alias(first) !== undefined) return; // optional header line
    const acc = account(first, null, domain);
    out.push({ line: i + 1, name: cells[1] ?? '', group: cells[2] || null, ...acc });
  });
  if (domain === undefined && out.some((r) => !r.email.includes('@')))
    throw invalid('email_domain', 'roster.validation.emailDomainRequired');
  return out;
}

function fromFile(bytes: Uint8Array, domain: string | undefined): { kind: RosterKind; rows: RawRow[] } {
  const rows = readRosterRows(bytes);
  const report = readSchoolReport(rows);
  if (report === null) return { kind: 'table', rows: fromTable(rows, domain) };
  if (report.kind === 'seating_chart') throw invalid('csv', 'roster.validation.fileNoStudents');
  // School reports carry no e-mail: the teacher has to say which domain the accounts are at.
  if (domain === undefined && report.students.some((s) => s.email === null))
    throw invalid('email_domain', 'roster.validation.emailDomainRequired');
  return {
    kind: report.kind,
    rows: report.students.map((s) => ({
      line: s.line,
      name: s.name,
      group: s.group ?? null,
      ...account(s.email ?? '', s.student_no, domain),
    })),
  };
}

/** Private-use characters are the school's own in an xlsx, as the user-defined codes are in Big5. */
function markUnclear(row: RawRow): RawRow {
  const name = row.name.replace(/\p{Co}/gu, UNREADABLE_CHAR);
  return name.includes(UNREADABLE_CHAR) ? { ...row, name, name_unclear: true } : row;
}

export function parseImportSource(src: ImportSource): { kind: RosterKind; rows: RawRow[] } {
  const { kind, rows } =
    src.file !== undefined
      ? fromFile(src.file, src.email_domain)
      : {
          kind: 'table' as const,
          rows: src.paste !== undefined ? fromPaste(src.paste, src.email_domain) : fromTable(parseCsv(src.csv ?? ''), src.email_domain),
        };
  return { kind, rows: rows.map(markUnclear) };
}
