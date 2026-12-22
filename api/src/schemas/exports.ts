/** School-administration export format (SDD §22.43, P1-10): which columns a grade export has, in what order, under which headings and encoding. */
import { z } from 'zod';

/** The exports whose columns a school format can rearrange. */
export const LAYOUT_KINDS = ['weighted_grades', 'grade_summary'] as const;
export type LayoutKind = (typeof LAYOUT_KINDS)[number];

export const EXPORT_ENCODINGS = ['utf-8-bom', 'utf-8', 'big5'] as const;
export type ExportEncoding = (typeof EXPORT_ENCODINGS)[number];

export const LAYOUT_COLUMNS_MAX = 60;

const column = z.strictObject({
  /** A column of the export (`student_no`, `total`, `homework:<id>`…) or `text`: the same value on every row. */
  key: z.string({ error: 'exports.validation.column' }).regex(/^[a-z_]{1,30}(:[A-Za-z0-9_-]{1,40})?$/, 'exports.validation.column'),
  /** The heading the school expects; the export's own when absent. */
  title: z.string().max(60, 'exports.validation.columnTitle').optional(),
  /** `text` columns only. */
  value: z.string().max(100, 'exports.validation.columnValue').optional(),
});

export const exportLayout = z.strictObject({
  columns: z.array(column).min(1, 'exports.validation.noColumns').max(LAYOUT_COLUMNS_MAX, 'exports.validation.tooManyColumns'),
  /** CSV only; xlsx files carry their own encoding. */
  encoding: z.enum(EXPORT_ENCODINGS, { error: 'exports.validation.encoding' }).default('utf-8-bom'),
  header: z.boolean().default(true),
});
export type ExportLayout = z.infer<typeof exportLayout>;

export const layoutKindParam = z.object({ cid: z.uuid(), kind: z.enum(LAYOUT_KINDS) });

export const putExportLayoutBody = z.strictObject({
  /** `mine`: this teacher's, in this course. `course`: what the other staff of the course get without their own. */
  scope: z.enum(['mine', 'course'], { error: 'exports.validation.scope' }),
  /** null forgets the saved format. */
  layout: exportLayout.nullable(),
});
