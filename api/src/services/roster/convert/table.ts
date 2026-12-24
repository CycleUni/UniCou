/** Roster rows and the table with column names they come from: shared by the converter and the API's csv and paste. */
import { UNREADABLE_CHAR } from './unreadable';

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
