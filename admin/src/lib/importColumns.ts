/**
 * Which column holds what, and the file's rows as the rows the API takes (SDD §22.117). The mapping itself is the Worker's own module
 * (api/src/lib/importMapping.ts); here are only the names a column is recognised by and what a file needs before it.
 */
import { type MappingCode, type MappingConfig, mapRow, type MemberFields } from '../../../api/src/lib/importMapping';
import type { Table } from './importFile';

export const FIELDS = ['course_code', 'course_title', 'role', 'email', 'name', 'student_no'] as const;
export type Field = (typeof FIELDS)[number];
export const REQUIRED: readonly Field[] = ['course_code', 'course_title', 'role', 'email'];
/** The column of each field, by its header; '' = none. */
export type Columns = Record<Field, string>;

/** Header names that are recognised, compared without case, spaces, `_` and `-`. */
const KNOWN: Record<Field, readonly string[]> = {
  course_code: ['課號', '課程代碼', '課程代號', '科目代號', '科目代碼', '選課代號', '選課代碼', 'course_code', 'course id'],
  course_title: ['課名', '課程名稱', '科目名稱', 'course_title', 'course name'],
  role: ['身分', '身份', '角色', 'role'],
  email: ['email', 'e-mail', 'mail', '電子郵件', '電子信箱', '信箱', 'email address'],
  name: ['姓名', 'name', 'full name'],
  student_no: ['學號', '學生證號', 'student_no', 'student number', 'student id'],
};

const ROLES: Record<string, 'teacher' | 'ta' | 'student'> = {
  教師: 'teacher',
  老師: 'teacher',
  授課教師: 'teacher',
  teacher: 'teacher',
  instructor: 'teacher',
  助教: 'ta',
  ta: 'ta',
  學生: 'student',
  修課學生: 'student',
  student: 'student',
};

const plain = (s: string) => s.normalize('NFKC').toLowerCase().replace(/[\s_-]/g, '');

export function matchColumns(headers: readonly string[]): Columns {
  const by = new Map(headers.map((h) => [plain(h), h]));
  const of = (field: Field) => KNOWN[field].map((n) => by.get(plain(n))).find((h) => h !== undefined) ?? '';
  return Object.fromEntries(FIELDS.map((f) => [f, of(f)])) as Columns;
}

export const missingFields = (columns: Columns): Field[] => REQUIRED.filter((f) => columns[f] === '');

export interface UploadRow {
  n: number;
  course_code: string;
  course_title: string;
  role: 'teacher' | 'ta' | 'student';
  email: string;
  name?: string;
  student_no?: string;
}

/** A row that cannot be sent. */
export interface BadRow {
  line: number;
  field: string;
  code: MappingCode;
}

/** Codes, addresses and roles are often typed full-width in Chinese input methods; names and titles are left as written. */
const HALF_WIDTH: readonly Field[] = ['course_code', 'role', 'email', 'student_no'];

/** The longest a name or number goes to the server, which reports those that are over the limit with the sync's own keys. */
const head = (value: string, max: number) => Array.from(value).slice(0, max).join('');

export function prepareRows(table: Pick<Table, 'headers' | 'rows' | 'lines'>, columns: Columns): { rows: UploadRow[]; bad: BadRow[] } {
  const index = (field: Field) => (columns[field] === '' ? -1 : table.headers.indexOf(columns[field]));
  const at = Object.fromEntries(FIELDS.map((f) => [f, index(f)])) as Record<Field, number>;
  const cell = (row: readonly string[], field: Field) => {
    const value = row[at[field]] ?? '';
    return HALF_WIDTH.includes(field) ? value.replace(/[\uff01-\uff5e]/g, (c) => c.normalize('NFKC')) : value;
  };
  // The school's words for the roles, as the mapping module's value table.
  const roles: Record<string, string> = {};
  if (at.role >= 0)
    for (const row of table.rows) {
      const word = cell(row, 'role').trim();
      // The file's own words: `constructor` is not a role.
      const key = word.toLowerCase();
      if (Object.hasOwn(ROLES, key)) roles[word] = ROLES[key]!;
    }
  const fields: MemberFields = {
    course_code: { from: 'course_code' },
    course_title: { from: 'course_title' },
    role: { from: 'role', transform: { kind: 'values', table: roles } },
    email: { from: 'email' },
  };
  const config: MappingConfig = { read: 'columns', kind: 'member', fields };

  const rows: UploadRow[] = [];
  const bad: BadRow[] = [];
  table.rows.forEach((row, i) => {
    const input = Object.fromEntries(FIELDS.map((f) => [f, cell(row, f)]));
    const mapped = mapRow(input, config);
    if (!mapped.ok) {
      const [first] = mapped.errors;
      bad.push({ line: table.lines[i] ?? i + 2, field: first!.field, code: first!.code });
      return;
    }
    if (mapped.row.kind !== 'member') return;
    const { kind: _, ...member } = mapped.row;
    const name = head(input.name!.replaceAll('\0', '').trim(), 100);
    const no = head(input.student_no!.trim(), 50);
    rows.push({ n: rows.length + 1, ...member, ...(name === '' ? {} : { name }), ...(no === '' ? {} : { student_no: no }) });
  });
  return { rows, bad };
}
