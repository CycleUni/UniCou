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

/** A headerless single-column list of student numbers: letters, digits or hyphens, 4–20 chars, at least one digit. */
const STUDENT_NO_CELL = /^(?=.*\d)[A-Za-z0-9-]{4,20}$/;

function headerlessNumbers(rows: readonly string[][]): FileRow[] | null {
  let col: number | undefined;
  const out: FileRow[] = [];
  for (let i = 0; i < rows.length; i++) {
    const cells = rows[i] ?? [];
    const filled: [number, string][] = [];
    for (let k = 0; k < cells.length; k++) {
      const v = (cells[k] ?? '').trim();
      if (v !== '') filled.push([k, v]);
    }
    if (filled.length === 0) continue;
    if (filled.length > 1) return null;
    const first = filled[0];
    if (first === undefined) continue;
    const [k, v] = first;
    if (col === undefined) col = k;
    else if (col !== k) return null;
    if (!STUDENT_NO_CELL.test(v)) return null;
    out.push({ line: i + 1, name: '', student_no: v, account: '', group: null });
  }
  return out.length > 0 ? out : null;
}

export function tableRows(rows: readonly string[][]): { rows: FileRow[]; hasEmail: boolean; hasStudentNo: boolean } {
  const head = rows.slice(0, HEADER_WITHIN);
  const strong = head.findIndex((r) => {
    const found = new Set(r.map(headerColumn));
    return found.has('name') && (found.has('email') || found.has('student_no'));
  });
  const weak =
    strong >= 0
      ? strong
      : head.findIndex((r) => {
          const found = new Set(r.map(headerColumn));
          return found.has('email') || found.has('student_no');
        });
  if (weak < 0) {
    const single = headerlessNumbers(rows);
    if (single !== null) return { hasEmail: false, hasStudentNo: true, rows: single };
    return { hasEmail: false, hasStudentNo: false, rows: [] };
  }
  const at = weak;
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
