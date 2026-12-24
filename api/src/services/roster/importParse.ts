/**
 * Roster import sources (T-ROS-02, T-ROS-05, T-ROS-06, T-ROS-10) as raw rows; previewImport() validates them. A file is
 * read by convert/ (in the web App before the upload, or here); csv text needs a header row; pasted text is one student
 * per line (number or e-mail, name, optional group) with no header needed.
 *
 * Rows with an e-mail become accounts. Rows that only have a student number are compared with the numbers the course's
 * students typed in themselves (`numbersOnly`, SDD §22.88), or with `email_domain` become `<student_no>@<domain>`.
 */
import { parseCsv } from '../../lib/csv';
import { AppError } from '../../lib/errors';
import { normaliseEmail } from '../accounts/users';
import { convertRoster, type FileRow, headerColumn, readableName, type RosterKind, tableRows } from './convert/convert';
import { RosterFileError } from './convert/error';
import { UNREADABLE_CHAR } from './convert/fileRows';

export type { RosterKind };

export interface ImportSource {
  /** An uploaded file as it is. */
  file?: Uint8Array | undefined;
  /** What the web App read from a file. */
  rows?: FileRow[] | undefined;
  source?: RosterKind | undefined;
  csv?: string | undefined;
  paste?: string | undefined;
  email_domain?: string | undefined;
  /** The App can show a comparison by student number; older ones get an error for rows without an e-mail. */
  match?: boolean | undefined;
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

export interface ParsedImport {
  kind: RosterKind;
  /** No row has an e-mail: compare student numbers, create nothing. */
  numbersOnly: boolean;
  rows: RawRow[];
}

const invalid = (field: string, key: string) => new AppError('common.errValidation', { extra: { fields: { [field]: key } } });

/** Account cell + student number → (email, student_no), applying the domain when the cell is not an e-mail. */
function account(cell: string, studentNo: string | null, domain: string | undefined): { email: string; student_no: string | null } {
  const c = cell.trim();
  if (c.includes('@')) return { email: normaliseEmail(c), student_no: studentNo };
  const no = studentNo ?? (c === '' ? null : c);
  if (domain !== undefined && no !== null) return { email: normaliseEmail(`${no}@${domain}`), student_no: no };
  return { email: normaliseEmail(c), student_no: studentNo };
}

/** One pasted line: tab-separated (spreadsheet copy), else comma-separated, else "<id> <name…>". */
function splitPasted(line: string): string[] {
  if (line.includes('\t')) return line.split('\t');
  if (line.includes(',')) return parseCsv(line)[0] ?? [];
  const m = /^(\S+)\s+(.+)$/.exec(line.trim());
  return m ? [m[1] ?? '', m[2] ?? ''] : [line];
}

function pastedRows(text: string): FileRow[] {
  const src = text.charCodeAt(0) === 0xfeff ? text.slice(1) : text;
  const out: FileRow[] = [];
  src.split(/\r\n|\r|\n/).forEach((line, i) => {
    if (line.trim() === '') return;
    const cells = splitPasted(line).map((c) => c.trim());
    const first = cells[0] ?? '';
    if (out.length === 0 && headerColumn(first) !== undefined) return; // optional header line
    out.push({ line: i + 1, name: cells[1] ?? '', student_no: null, account: first, group: cells[2] || null });
  });
  return out;
}

function readSource(src: ImportSource): { kind: RosterKind; rows: FileRow[]; hasEmail: boolean; hasStudentNo: boolean } {
  if (src.rows !== undefined) return { kind: src.source ?? 'table', rows: src.rows, hasEmail: true, hasStudentNo: true };
  if (src.paste !== undefined) return { kind: 'table', rows: pastedRows(src.paste), hasEmail: true, hasStudentNo: true };
  if (src.file === undefined) return { kind: 'table', ...tableRows(parseCsv(src.csv ?? '')) };
  try {
    const { source, rows } = convertRoster(src.file);
    return { kind: source, rows, hasEmail: true, hasStudentNo: true };
  } catch (e) {
    if (e instanceof RosterFileError) throw invalid('csv', e.key);
    throw e;
  }
}

export function parseImportSource(src: ImportSource): ParsedImport {
  const domain = src.email_domain;
  const { kind, rows, hasEmail, hasStudentNo } = readSource(src);
  const numbersOnly = src.match === true && domain === undefined && hasStudentNo && !rows.some((r) => r.account.includes('@'));
  if (!numbersOnly && !hasEmail && !(domain !== undefined && hasStudentNo)) throw invalid('csv', 'roster.validation.csvMissingEmailColumn');
  if (src.paste !== undefined && src.match !== true && domain === undefined && rows.some((r) => !r.account.includes('@')))
    throw invalid('email_domain', 'roster.validation.emailDomainRequired');
  return {
    kind,
    numbersOnly,
    rows: rows.map((r) => {
      const name = readableName(r.name);
      const who = numbersOnly ? { email: '', student_no: (r.student_no ?? r.account) || null } : account(r.account, r.student_no, domain);
      return { line: r.line, name, group: r.group, ...who, ...(name.includes(UNREADABLE_CHAR) ? { name_unclear: true as const } : {}) };
    }),
  };
}
