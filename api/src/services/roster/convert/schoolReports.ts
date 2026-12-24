/**
 * Student lists inside school reports (SDD §22.87): the five reports of Chihlee's course system and Zuvio's
 * attendance download. They were made for printing, so a header does not always sit above its data; each layout is
 * recognized by its labels. Only the student number and the name are read, plus e-mail and group columns the teacher
 * added: attendance and leave records in the same files are ignored, and so is the school e-mail in Zuvio's file (students
 * sign in with their own accounts). The home class is not a UniCou group and is ignored too.
 */
import { decodeEntities } from '../../../lib/xml';
import { elements } from '../../../lib/xlsxRead';

export interface ReportStudent {
  /** Row in the file, 1-based. */
  line: number;
  /** Null when the file leaves it blank. */
  student_no: string | null;
  name: string;
  /** E-mail and group: only from columns the teacher added. */
  email?: string | null;
  group?: string | null;
}

/** Letters are allowed (some numbers end in one) and the length varies by admission type (docs/09 §8). */
const STUDENT_NO = /^(?=.*\d)[A-Za-z0-9]{5,20}$/;
const LABELS = ['班級', '學號', '座號', '姓名'];

/** 空白點名表's header and nothing else: a teacher who added columns has made it a table of their own. */
export const isPrintedHeader = (r: readonly string[]) =>
  r
    .map((c) => c.trim())
    .filter((c) => c !== '')
    .join() === LABELS.join();

const trimmed = (r: readonly string[]) => r.map((c) => c.trim());
/** The first cell that can be a name: 空白點名表1 puts it under 座號 and leaves 姓名 empty. */
const nameIn = (cells: readonly string[]) => cells.find((c) => c !== '' && !/^\d+$/.test(c)) ?? '';

/** Zuvio's attendance download: only the summary block, which ends at the first blank row (docs/09 §7). */
function zuvioAttendance(rows: readonly string[][]): ReportStudent[] | null {
  const at = rows.findIndex((r) => r.length > 0);
  const head = trimmed(rows[at] ?? []);
  const [no, name] = [head.indexOf('學號'), head.indexOf('姓名')];
  if (no < 0 || name < 0 || !head.includes('準時次數')) return null;
  const out: ReportStudent[] = [];
  for (let i = at + 1; i < rows.length; i++) {
    const cells = trimmed(rows[i] ?? []);
    // Never stop at an odd student number: everyone after it would be lost without a word.
    if (!cells.some((c) => c !== '') || cells[no] === '學號') break;
    // `<school>_<number>`
    const studentNo = (cells[no] ?? '').replace(/^[A-Za-z]+_/, '');
    if (studentNo === '' && !cells[name]) continue;
    // `name（number）`
    const label = cells[name] ?? '';
    const paren = Math.max(label.lastIndexOf('('), label.lastIndexOf('（'));
    const bare = paren > 0 && studentNo !== '' && label.slice(paren + 1, -1) === studentNo ? label.slice(0, paren).trim() : label;
    out.push({ line: i + 1, student_no: studentNo || null, name: bare });
  }
  return out;
}

/** 空白點名表 as csv: no header row; every record repeats the labels before its own data. */
function labelledRecords(rows: readonly string[][]): ReportStudent[] {
  return rows.flatMap((r, i) => {
    const cells = trimmed(r);
    const at = cells.indexOf('學號');
    if (at < 1 || !LABELS.every((l, k) => cells[at - 1 + k] === l)) return [];
    const no = cells.findIndex((c, k) => k > at + 2 && STUDENT_NO.test(c));
    return no < 0 ? [] : [{ line: i + 1, student_no: cells[no] ?? '', name: nameIn(cells.slice(no + 1, no + 3)) }];
  });
}

/**
 * 空白點名表 as xlsx: a real header row, then one student per row and a signature line. E-mail and group columns are
 * the teacher's own additions; the name still has to be looked for, so this is not left to the ordinary table reader.
 */
function rollCallSheet(rows: readonly string[][]): ReportStudent[] {
  const head = rows.findIndex((r) => LABELS.every((l, k) => (r[k] ?? '').trim() === l));
  if (head < 0) return [];
  const added = (label: RegExp) => (rows[head] ?? []).findIndex((c, k) => k >= LABELS.length && label.test(c.trim()));
  const email = added(/^(e-?mail|電子郵件|信箱|帳號)$/i);
  const group = added(/^(group|group_name|組別|組名|分組)$/i);
  return rows.flatMap((r, i) => {
    const cells = trimmed(r);
    const no = cells[1] ?? '';
    if (i <= head || !STUDENT_NO.test(no)) return [];
    return [{ line: i + 1, student_no: no, name: nameIn(cells.slice(2, 4)), email: cells[email] || null, group: cells[group] || null }];
  });
}

/** 缺曠總表: number, name and class share the first cell, split by line breaks (xlsx) or runs of spaces (HTML). */
function absenceSheet(rows: readonly string[][]): ReportStudent[] {
  if (!rows.some((r) => r.some((c) => c.trim() === '第01週'))) return [];
  const seen = new Set<string>();
  return rows.flatMap((r, i) => {
    const [no = '', name = ''] = (r[0] ?? '').trim().split(/\s*[\r\n]\s*|\s{2,}/);
    // The cell is merged over one row per class period, and repeats down them.
    if (!STUDENT_NO.test(no) || name === '' || seen.has(no)) return [];
    seen.add(no);
    return [{ line: i + 1, student_no: no, name }];
  });
}

/**
 * Students in a printed layout (RTF, xls), where only the order of the texts is certain: the name follows the number.
 * A student whose name is blank has one text fewer than the others before the next number; without that check the class
 * would be taken for the name.
 */
export function studentsInPieces(pieces: readonly string[]): ReportStudent[] {
  if (!pieces.some((p) => p === '第01週') && !(pieces.includes('學號') && pieces.includes('姓名'))) return [];
  const at = pieces.flatMap((p, i) => (STUDENT_NO.test(p) ? [i] : []));
  const gaps = at.slice(1).map((n, k) => n - (at[k] ?? 0));
  const count = (g: number) => gaps.filter((x) => x === g).length;
  const usual = gaps.reduce((best, g) => (count(g) > count(best) ? g : best), gaps[0] ?? 0);
  const seen = new Set<string>();
  return at.flatMap((i, k) => {
    const no = pieces[i] ?? '';
    if (seen.has(no)) return [];
    seen.add(no);
    const next = pieces[i + 1] ?? '';
    const blank = (gaps[k] ?? usual) < usual || LABELS.includes(next) || next === '任課教師簽名' || STUDENT_NO.test(next);
    return [{ line: k + 1, student_no: no, name: blank ? '' : next }];
  });
}

/** Crystal Reports XML: fields named by the report's own formulas. The absence report's export has none of them. */
export function studentsInXml(xml: string): ReportStudent[] {
  const out: ReportStudent[] = [];
  for (const field of elements(xml, 'Field')) {
    const value = [...elements(field.body ?? '', 'Value')][0]?.body ?? '';
    const text = decodeEntities(value).trim();
    if (field.attrs.includes('{@sStdID}') && text !== '') out.push({ line: out.length + 1, student_no: text, name: '' });
    const last = out.at(-1);
    if (field.attrs.includes('{@sStdName}') && last !== undefined && last.name === '') last.name = text;
  }
  return out;
}

export type RosterReport =
  | { kind: 'chihlee' | 'zuvio_attendance'; students: ReportStudent[] }
  /** 課程座位表 only has seat numbers. */
  | { kind: 'seating_chart' };

/** null when the rows are none of these reports. */
export function readSchoolReport(rows: readonly string[][]): RosterReport | null {
  const zuvio = zuvioAttendance(rows);
  if (zuvio !== null) return { kind: 'zuvio_attendance', students: zuvio };
  for (const read of [labelledRecords, rollCallSheet, absenceSheet]) {
    const students = read(rows);
    if (students.length > 0) return { kind: 'chihlee', students };
  }
  if ((rows.find((r) => r.length > 0)?.[0] ?? '').includes('課程座位表')) return { kind: 'seating_chart' };
  return null;
}
