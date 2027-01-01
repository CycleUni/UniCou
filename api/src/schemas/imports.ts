/** School import (SDD §22.116): the mapping configuration and the run routes. */
import * as z from 'zod';
import { CANONICAL_LIMITS, MAPPING_LIMITS as L, type MappingConfig } from '../lib/importMapping';
import { POLICY } from '../lib/policy';
import { isoDate, uuid } from './common';
import { term } from './schools';

/** Text Postgres can hold: neither U+0000 nor half of a surrogate pair. */
const stored = (min: number, max: number, error: string) =>
  z
    .string(error)
    .trim()
    .min(min, error)
    .max(max, error)
    .refine((s) => !s.includes('\0') && !/\p{Cs}/u.test(s), { error });

const INVALID = 'common.validation.invalid_value';

const transform = z.discriminatedUnion('kind', [
  z.strictObject({ kind: z.enum(['trim', 'lower', 'upper', 'periods']) }),
  z.strictObject({ kind: z.enum(['prefix', 'suffix']), value: z.string().min(1).max(L.affix) }),
  z.strictObject({
    kind: z.literal('split'),
    separator: z.string().min(1).max(L.separator),
    part: z
      .int()
      .min(0)
      .max(L.splitPart - 1),
  }),
  z.strictObject({
    kind: z.literal('values'),
    table: z
      .record(z.string().max(L.valueText), z.string().max(L.valueText))
      .refine((t) => Object.keys(t).length <= L.values, { error: INVALID }),
  }),
]);

const fieldSpec = z.strictObject({ from: z.string().min(1).max(L.from), transform: transform.optional() });
const emailSpec = z.union([
  fieldSpec,
  z.strictObject({
    student_no_domain: z
      .string()
      .max(L.domain)
      .regex(/^([A-Za-z0-9][A-Za-z0-9-]*\.)+[A-Za-z]{2,}$/),
  }),
]);

const read = z.enum(['columns', 'paths']);
const course = { course_code: fieldSpec, course_title: fieldSpec };

export const mappingConfig = z
  .discriminatedUnion('kind', [
    z.strictObject({
      read,
      kind: z.literal('member'),
      fields: z.strictObject({
        ...course,
        role: fieldSpec,
        email: emailSpec,
        name: fieldSpec.optional(),
        student_no: fieldSpec.optional(),
      }),
    }),
    z.strictObject({
      read,
      kind: z.literal('meeting'),
      fields: z.strictObject({
        ...course,
        weekday: fieldSpec,
        period_from: fieldSpec,
        period_to: fieldSpec.optional(),
        place: fieldSpec.optional(),
      }),
    }),
  ])
  .refine((c) => c.read !== 'paths' || paths(c).every(safePath), { error: INVALID }) satisfies z.ZodType<MappingConfig>;

const paths = (c: { fields: Record<string, unknown> }) =>
  Object.values(c.fields).flatMap((f) => (typeof f === 'object' && f !== null && 'from' in f ? [String(f.from)] : []));
const safePath = (path: string) => {
  const segments = path.split('.');
  return segments.length <= L.pathSegments && segments.every((s) => s !== '' && !['__proto__', 'prototype', 'constructor'].includes(s));
};

// ── runs ────────────────────────────────────────────────

/** POST …/imports: a file run. */
export const createImportBody = z.strictObject({
  term,
  file_name: stored(1, 200, INVALID),
  /** Rows the file will send; the check waits until all have arrived. */
  rows: z.int().min(0).max(POLICY.SCHOOL_IMPORT_ROWS_MAX),
});

/**
 * A member row as the browser mapped it. Course code, title, role and address are the canonical limits; a name or number that is too long
 * is taken in and reported by the check, with today's keys.
 */
const importRow = z.strictObject({
  n: z.int().min(1).max(POLICY.SCHOOL_IMPORT_ROWS_MAX),
  course_code: stored(1, CANONICAL_LIMITS.course_code, INVALID),
  course_title: stored(1, CANONICAL_LIMITS.course_title, INVALID),
  role: z.enum(['teacher', 'ta', 'student']),
  email: z
    .email('roster.validation.invalidEmail')
    .max(CANONICAL_LIMITS.email)
    .transform((e) => e.toLowerCase()),
  name: stored(0, 200, 'roster.validation.nameTooLong').optional(),
  student_no: stored(0, 100, 'roster.validation.studentNoInvalid').optional(),
});
export type ImportRowInput = z.infer<typeof importRow>;

export const putImportRowsBody = z.strictObject({
  rows: z
    .array(importRow)
    .min(1, 'schools.validation.rosterEmpty')
    .max(POLICY.SCHOOL_IMPORT_CHUNK_ROWS)
    .refine((rows) => new Set(rows.map((r) => r.n)).size === rows.length, { error: INVALID }),
});

export const problemsQuery = z.object({
  /** `courses`: the courses with a problem of their own; `people`: the rows that have one. */
  part: z.enum(['courses', 'people']),
  cursor: z.coerce.number().int().min(-10_000_000).max(10_000_000).optional(),
});

// ── terms (SDD §22.117) ─────────────────────────────────

const DATES = 'schools.validation.termDates';

export const termBody = z
  .strictObject({
    code: term,
    name: stored(1, 40, 'schools.validation.termName'),
    first_day: isoDate(DATES),
    last_day: isoDate(DATES),
  })
  .refine((t) => t.first_day <= t.last_day, { error: DATES, path: ['last_day'] });
export type TermInput = z.infer<typeof termBody>;

export const applyImportBody = z.strictObject({
  /** The person has seen why the run is held and applies it all the same. */
  accept_held: z.boolean().default(false),
});

export const importParams = {
  run: z.object({ schoolId: uuid, runId: uuid }),
  course: z.object({ schoolId: uuid, runId: uuid, code: z.string().min(1).max(CANONICAL_LIMITS.course_code) }),
  term: z.object({ schoolId: uuid, code: term }),
};

export const importCursorQuery = z.object({ cursor: z.coerce.number().int().min(-10_000_000).max(10_000_000).optional() });
