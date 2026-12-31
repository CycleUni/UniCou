/**
 * School import, mapping (docs/superpowers/specs/2026-12-31-school-import-design.md "Mapping"): turns a row of a file (cells by column
 * name) or of a school's API (a JSON value) into the canonical row, by a configuration. Pure and without imports, so the console runs the
 * very same code in the browser. The configuration's limits are MAPPING_LIMITS; schemas/imports.ts is its zod form.
 */

export const MAPPING_LIMITS = {
  /** A column name or a dot path, and the segments of a path. */
  from: 200,
  pathSegments: 10,
  /** A raw cell or value before its transform. */
  value: 1000,
  /** The text a prefix or suffix adds, and a separator. */
  affix: 100,
  separator: 10,
  splitPart: 20,
  /** Entries of a value table, and the length of its keys and results. */
  values: 100,
  valueText: 100,
  /** Periods of a school's table, and how many one cell may name. */
  periods: 30,
  periodCode: 16,
  domain: 253,
} as const;

/** Lengths of the canonical fields: the same as the roster sync's rows (schemas/schools.ts syncRow). */
export const CANONICAL_LIMITS = {
  course_code: 60,
  course_title: 100,
  email: 254,
  name: 50,
  student_no: 20,
  place: 100,
} as const;

/** Path segments that would reach into an object's own machinery. */
const REFUSED_SEGMENTS: readonly string[] = ['__proto__', 'prototype', 'constructor'];

export type Transform =
  | { kind: 'trim' | 'lower' | 'upper' | 'periods' }
  | { kind: 'prefix' | 'suffix'; value: string }
  | { kind: 'split'; separator: string; part: number }
  | { kind: 'values'; table: Readonly<Record<string, string>> };

export interface FieldSpec {
  /** A column name (file) or a dot path (API). */
  from: string;
  transform?: Transform | undefined;
}

export type EmailSpec = FieldSpec | { student_no_domain: string };

export type MemberFields = {
  course_code: FieldSpec;
  course_title: FieldSpec;
  role: FieldSpec;
  email: EmailSpec;
  name?: FieldSpec | undefined;
  student_no?: FieldSpec | undefined;
};

export type MeetingFields = {
  course_code: FieldSpec;
  course_title: FieldSpec;
  weekday: FieldSpec;
  /** With the `periods` transform on `period_from`, one cell names both ends and `period_to` is left out. */
  period_from: FieldSpec;
  period_to?: FieldSpec | undefined;
  place?: FieldSpec | undefined;
};

export type MappingConfig =
  | { read: 'columns' | 'paths'; kind: 'member'; fields: MemberFields }
  | { read: 'columns' | 'paths'; kind: 'meeting'; fields: MeetingFields };

export interface MemberRow {
  kind: 'member';
  course_code: string;
  course_title: string;
  role: 'teacher' | 'ta' | 'student';
  email: string;
  name?: string;
  student_no?: string;
}

export interface MeetingRow {
  kind: 'meeting';
  course_code: string;
  course_title: string;
  /** 1 (Monday) to 7. */
  weekday: number;
  /** Codes of the school's period table. */
  period_from: string;
  period_to: string;
  place?: string;
}

export type CanonicalRow = MemberRow | MeetingRow;

export type MappingCode =
  | 'required'
  | 'not_text'
  | 'too_long'
  | 'bad_path'
  | 'unknown_value'
  | 'split_missing'
  | 'invalid_email'
  | 'invalid_role'
  | 'invalid_weekday'
  | 'invalid_period';

export interface MappingError {
  field: string;
  code: MappingCode;
}

export type Mapped = { ok: true; row: CanonicalRow } | { ok: false; errors: MappingError[] };

/** The same pattern as the server's e-mail check (zod's). */
const EMAIL = /^(?!\.)(?!.*\.\.)([A-Za-z0-9_'+\-.]*)[A-Za-z0-9_+-]@([A-Za-z0-9][A-Za-z0-9-]*\.)+[A-Za-z]{2,}$/;

type Read = { value: string } | { code: MappingCode };

const own = (o: unknown, key: string): o is Record<string, unknown> => typeof o === 'object' && o !== null && Object.hasOwn(o, key);

function valueAt(input: unknown, from: string, read: 'columns' | 'paths'): Read {
  const segments = read === 'paths' ? from.split('.') : [from];
  if (segments.length > MAPPING_LIMITS.pathSegments || segments.some((s) => s === '' || REFUSED_SEGMENTS.includes(s)))
    return { code: 'bad_path' };
  let at: unknown = input;
  for (const segment of segments) {
    if (!own(at, segment)) return { value: '' };
    at = at[segment];
  }
  if (at === null || at === undefined) return { value: '' };
  if (typeof at !== 'string' && typeof at !== 'boolean' && !(typeof at === 'number' && Number.isFinite(at))) return { code: 'not_text' };
  const value = String(at);
  if (value.length > MAPPING_LIMITS.value) return { code: 'too_long' };
  // Postgres holds neither U+0000 nor half of a surrogate pair.
  if (value.includes('\0') || /\p{Cs}/u.test(value)) return { code: 'not_text' };
  return { value: value.trim() };
}

function transformed(value: string, t: Transform | undefined): Read {
  // Nothing stays nothing: a prefix or suffix does not turn an empty cell into a value.
  if (t === undefined || value === '') return { value };
  switch (t.kind) {
    case 'trim':
    case 'periods': // Read by the caller, which has the period table.
      return { value: value.trim() };
    case 'lower':
      return { value: value.toLowerCase() };
    case 'upper':
      return { value: value.toUpperCase() };
    case 'prefix':
      return { value: t.value + value };
    case 'suffix':
      return { value: value + t.value };
    case 'split': {
      const part = value.split(t.separator)[t.part];
      return part === undefined ? { code: 'split_missing' } : { value: part.trim() };
    }
    case 'values': {
      const found = Object.hasOwn(t.table, value) ? t.table[value] : undefined;
      return found === undefined ? { code: 'unknown_value' } : { value: found };
    }
  }
}

/** `3`, `3-4` or `3,4` against the school's period codes in their order: the first and the last, when they follow each other. */
export function parsePeriodRange(value: string, codes: readonly string[]): { from: string; to: string } | null {
  const text = value.trim().toUpperCase();
  const index = (code: string) => codes.findIndex((c) => c.trim().toUpperCase() === code.trim());
  // A whole code first: a school may call a period "3-4" or "D5".
  const whole = index(text);
  if (whole >= 0) return { from: codes[whole] ?? '', to: codes[whole] ?? '' };
  const parts = text.split(/[-~,、，]/u);
  if (parts.length < 2 || parts.length > MAPPING_LIMITS.periods) return null;
  const found = parts.map(index);
  const [first = -1] = found;
  const last = found.at(-1) ?? -1;
  if (found.some((i) => i < 0) || last < first) return null;
  // A list names every period; a range only its ends.
  if (/[,、，]/u.test(text) && found.some((i, at) => i !== first + at)) return null;
  return { from: codes[first] ?? '', to: codes[last] ?? '' };
}

/**
 * One row. `periods`: the codes of the school's period table, in order (meeting rows only). Every problem of the row is listed, so a
 * person fixes a column once.
 */
export function mapRow(input: unknown, config: MappingConfig, periods: readonly string[] = []): Mapped {
  const errors: MappingError[] = [];
  const fail = (field: string, code: MappingCode): '' => {
    errors.push({ field, code });
    return '';
  };
  const get = (field: string, spec: FieldSpec | undefined, max: number, required: boolean): string => {
    if (spec === undefined) return required ? fail(field, 'required') : '';
    const raw = valueAt(input, spec.from, config.read);
    if ('code' in raw) return fail(field, raw.code);
    const out = transformed(raw.value, spec.transform);
    if ('code' in out) return fail(field, out.code);
    const value = out.value.trim();
    if (value === '') return required ? fail(field, 'required') : '';
    return value.length > max ? fail(field, 'too_long') : value;
  };
  const fields = config.fields;
  const course_code = get('course_code', fields.course_code, CANONICAL_LIMITS.course_code, true);
  const course_title = get('course_title', fields.course_title, CANONICAL_LIMITS.course_title, true);

  if (config.kind === 'member') {
    const f = config.fields;
    const student_no = get('student_no', f.student_no, CANONICAL_LIMITS.student_no, false);
    const name = get('name', f.name, CANONICAL_LIMITS.name, false);
    const role = get('role', f.role, 20, true).toLowerCase();
    if (role !== '' && role !== 'teacher' && role !== 'ta' && role !== 'student') fail('role', 'invalid_role');
    let email: string;
    if ('student_no_domain' in f.email) {
      email = student_no === '' ? fail('email', 'required') : `${student_no}@${f.email.student_no_domain}`;
    } else email = get('email', f.email, CANONICAL_LIMITS.email, true);
    email = email.toLowerCase();
    if (email !== '' && (email.length > CANONICAL_LIMITS.email || !EMAIL.test(email))) fail('email', 'invalid_email');
    if (errors.length > 0) return { ok: false, errors };
    return {
      ok: true,
      row: {
        kind: 'member',
        course_code,
        course_title,
        role: role as MemberRow['role'],
        email,
        ...(name === '' ? {} : { name }),
        ...(student_no === '' ? {} : { student_no }),
      },
    };
  }

  const f = config.fields;
  const day = get('weekday', f.weekday, 20, true);
  const weekday = /^[1-7]$/.test(day) ? Number(day) : 0;
  if (day !== '' && weekday === 0) fail('weekday', 'invalid_weekday');
  let from = get('period_from', f.period_from, MAPPING_LIMITS.value, true);
  let to = f.period_to === undefined ? '' : get('period_to', f.period_to, MAPPING_LIMITS.value, true);
  const range = (field: string, value: string) =>
    value === '' ? null : (parsePeriodRange(value, periods) ?? fail(field, 'invalid_period'));
  const first = range('period_from', from);
  const last = f.period_to === undefined ? first : range('period_to', to);
  from = first ? first.from : '';
  to = last ? last.to : '';
  // Without the `periods` transform each cell is one period.
  if (first && f.period_from.transform?.kind !== 'periods' && first.from !== first.to) fail('period_from', 'invalid_period');
  if (last && f.period_to !== undefined && f.period_to.transform?.kind !== 'periods' && last.from !== last.to)
    fail('period_to', 'invalid_period');
  if (from !== '' && to !== '' && periods.indexOf(to) < periods.indexOf(from)) fail('period_to', 'invalid_period');
  const place = get('place', f.place, CANONICAL_LIMITS.place, false);
  if (errors.length > 0) return { ok: false, errors };
  return {
    ok: true,
    row: { kind: 'meeting', course_code, course_title, weekday, period_from: from, period_to: to, ...(place === '' ? {} : { place }) },
  };
}
