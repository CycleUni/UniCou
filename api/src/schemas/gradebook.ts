/** Gradebook backfill (SDD §22.43, P1-18): the school's xlsx (base64) and which column gets which score. */
import * as z from 'zod';

export const GRADEBOOK_FILLS_MAX = 20;

const column = z.string({ error: 'gradebook.validation.column' }).regex(/^[A-Z]{1,2}$/, 'gradebook.validation.column');

/** `total` (coursework grade), `component:<name>` (a percentage), `exam:<id>` or `homework:<id>` (the score as given). */
const source = z
  .string({ error: 'gradebook.validation.source' })
  .regex(/^(total|component:[a-z_]{1,20}|(exam|homework):[0-9a-f-]{36})$/, 'gradebook.validation.source');

export const gradebookMapping = z
  .strictObject({
    sheet: z.string().max(100),
    /** The row with the column headings; students start on the next one. 0 = no heading row. */
    header_row: z.number().int().min(0).max(100),
    id_column: column,
    fills: z
      .array(z.strictObject({ column, source }))
      .min(1, 'gradebook.validation.noFills')
      .max(GRADEBOOK_FILLS_MAX, 'gradebook.validation.tooManyFills'),
  })
  .refine((m) => new Set(m.fills.map((f) => f.column)).size === m.fills.length, {
    error: 'gradebook.validation.columnTwice',
    path: ['fills'],
  })
  .refine((m) => !m.fills.some((f) => f.column === m.id_column), { error: 'gradebook.validation.idColumn', path: ['fills'] });
export type GradebookMapping = z.infer<typeof gradebookMapping>;

const file = z.base64({ error: 'gradebook.validation.file' }).min(1, 'gradebook.validation.file');

export const gradebookInspectBody = z.strictObject({ file, sheet: z.string().max(100).optional() });
export const gradebookPreflightBody = z.strictObject({ file, mapping: gradebookMapping });
export const gradebookFillBody = z.strictObject({
  file,
  mapping: gradebookMapping,
  /** From the preflight report the teacher saw. */
  digest: z.string({ error: 'gradebook.validation.digest' }).regex(/^[0-9a-f]{64}$/, 'gradebook.validation.digest'),
});
