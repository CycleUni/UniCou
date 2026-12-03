/**
 * The school's enrolment file (SDD §22.20), read in the browser and sent to POST /admin/schools/{id}/roster-sync in
 * batches of whole courses. One row per person per course; columns by header name (Chinese or English):
 *   課號 course_code · 課名 course_title · 身分 role (教師／助教／學生) · Email · 姓名 name · 學號 student_no
 * Files from the 校務系統 are often Big5 (Excel's "CSV" on a Traditional Chinese Windows): UTF-8 is tried first.
 */

export type SyncRole = 'teacher' | 'ta' | 'student';

export interface SyncRow {
  course_code: string;
  course_title: string;
  role: SyncRole;
  email: string;
  name?: string;
  student_no?: string;
}

/** Same limits as the API (services/schools/rosterSync.ts SYNC_MAX_COURSES / SYNC_MAX_ROWS). */
export const BATCH_MAX_COURSES = 20;
export const BATCH_MAX_ROWS = 2000;

type Col = keyof SyncRow;

const EMAIL = /^[^\s@]+@[^\s@]+\.[^\s@]+$/;

const HEADERS: Record<string, Col> = {
  課號: 'course_code',
  課程代碼: 'course_code',
  選課代號: 'course_code',
  course_code: 'course_code',
  課名: 'course_title',
  課程名稱: 'course_title',
  course_title: 'course_title',
  身分: 'role',
  角色: 'role',
  role: 'role',
  email: 'email',
  'e-mail': 'email',
  電子郵件: 'email',
  信箱: 'email',
  姓名: 'name',
  name: 'name',
  學號: 'student_no',
  student_no: 'student_no',
};

const ROLES: Record<string, SyncRole> = {
  教師: 'teacher',
  老師: 'teacher',
  授課教師: 'teacher',
  teacher: 'teacher',
  助教: 'ta',
  ta: 'ta',
  學生: 'student',
  修課學生: 'student',
  student: 'student',
};

export const TEMPLATE = '﻿課號,課名,身分,Email,姓名,學號\r\nCS101,程式設計,教師,teacher@example.edu.tw,王老師,\r\nCS101,程式設計,學生,s1@example.edu.tw,林同學,B11001\r\n';

/** Decode an uploaded file: UTF-8 (with or without BOM), else Big5. */
export async function readText(file: File): Promise<string> {
  const bytes = new Uint8Array(await file.arrayBuffer());
  try {
    return new TextDecoder('utf-8', { fatal: true }).decode(bytes).replace(/^﻿/, '');
  } catch {
    return new TextDecoder('big5').decode(bytes);
  }
}

function parseCsv(text: string): string[][] {
  const rows: string[][] = [];
  let row: string[] = [];
  let field = '';
  let quoted = false;
  for (let i = 0; i < text.length; i++) {
    const ch = text[i] ?? '';
    if (quoted) {
      if (ch === '"' && text[i + 1] === '"') {
        field += '"';
        i++;
      } else if (ch === '"') quoted = false;
      else field += ch;
    } else if (ch === '"' && field === '') quoted = true;
    else if (ch === ',') {
      row.push(field);
      field = '';
    } else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && text[i + 1] === '\n') i++;
      row.push(field);
      rows.push(row);
      row = [];
      field = '';
    } else field += ch;
  }
  if (field !== '' || row.length > 0) {
    row.push(field);
    rows.push(row);
  }
  return rows.filter((r) => r.some((f) => f.trim() !== ''));
}

export interface Parsed {
  rows: SyncRow[];
  /** 1-based line numbers with what is wrong (a catalog key). */
  problems: { line: number; problem: string }[];
  courses: number;
}

export function parseEnrolments(text: string): Parsed {
  const [header, ...body] = parseCsv(text);
  const cols = (header ?? []).map((h) => HEADERS[h.trim().toLowerCase()] ?? HEADERS[h.trim()]);
  const missing = (['course_code', 'course_title', 'role', 'email'] as const).filter((c) => !cols.includes(c));
  if (missing.length > 0) return { rows: [], problems: [{ line: 1, problem: '缺少必要欄位：課號、課名、身分、Email' }], courses: 0 };

  const rows: SyncRow[] = [];
  const problems: Parsed['problems'] = [];
  for (const [i, cells] of body.entries()) {
    const v: Partial<Record<Col, string>> = {};
    cols.forEach((c, j) => {
      if (c !== undefined) v[c] = (cells[j] ?? '').trim();
    });
    const role = ROLES[(v.role ?? '').toLowerCase()] ?? ROLES[v.role ?? ''];
    const line = i + 2;
    const skip = (problem: string) => problems.push({ line, problem });
    if (!v.course_code || !v.course_title) {
      skip('缺少課號或課名');
      continue;
    }
    if (role === undefined) {
      skip('身分必須是教師、助教或學生');
      continue;
    }
    if (!EMAIL.test(v.email ?? '')) {
      skip('Email 格式不正確');
      continue;
    }
    rows.push({
      course_code: v.course_code,
      course_title: v.course_title,
      role,
      email: (v.email ?? '').toLowerCase(),
      ...(v.name ? { name: v.name.slice(0, 50) } : {}),
      ...(v.student_no ? { student_no: v.student_no } : {}),
    });
  }
  return { rows, problems, courses: new Set(rows.map((r) => r.course_code)).size };
}

/** Whole courses per batch, within the API's limits. */
export function batches(rows: readonly SyncRow[]): SyncRow[][] {
  const byCourse = new Map<string, SyncRow[]>();
  for (const r of rows) {
    const list = byCourse.get(r.course_code);
    if (list === undefined) byCourse.set(r.course_code, [r]);
    else list.push(r);
  }
  const out: SyncRow[][] = [];
  let cur: SyncRow[] = [];
  let courses = 0;
  for (const course of byCourse.values()) {
    if (cur.length > 0 && (courses >= BATCH_MAX_COURSES || cur.length + course.length > BATCH_MAX_ROWS)) {
      out.push(cur);
      cur = [];
      courses = 0;
    }
    cur.push(...course);
    courses++;
  }
  if (cur.length > 0) out.push(cur);
  return out;
}
