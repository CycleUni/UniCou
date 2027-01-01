/**
 * T-EXAM-14 individual windows (SDD §22.32.3): an extension (seconds or a multiplier) and / or an absolute make-up period
 * for one student in the exam's current run. Cross-field rules (one of extension / make-up, the make-up range against the
 * server clock, a multiplier only on a timed exam) are checked by the service.
 */
import * as z from 'zod';
import { POLICY } from '../lib/policy';
import { uuid } from './common';

const ms = z.number('exam.validation.windowRange').int('exam.validation.windowRange').min(0, 'exam.validation.windowRange');

export const examWindowFields = z
  .object({
    extra_sec: z
      .number('exam.validation.windowExtra')
      .int('exam.validation.windowExtra')
      .min(1, 'exam.validation.windowExtra')
      .max(POLICY.EXAM_WINDOW_EXTRA_MAX_SEC, 'exam.validation.windowExtra')
      .nullable()
      .optional(),
    multiplier_pct: z
      .number('exam.validation.windowExtra')
      .int('exam.validation.windowExtra')
      .min(POLICY.EXAM_WINDOW_MULTIPLIER_MIN, 'exam.validation.windowExtra')
      .max(POLICY.EXAM_WINDOW_MULTIPLIER_MAX, 'exam.validation.windowExtra')
      .refine((v) => v % 5 === 0, 'exam.validation.windowExtra')
      .nullable()
      .optional(),
    makeup_starts_at: ms.nullable().optional(),
    makeup_ends_at: ms.nullable().optional(),
    reason: z.enum(['accommodation', 'leave', 'other'], 'exam.validation.windowReason'),
    note: z.string('exam.validation.windowNote').max(POLICY.EXAM_WINDOW_NOTE_MAX, 'exam.validation.windowNote').nullable().optional(),
  })
  .strict();

/** PUT /activities/{aid}/windows/{user_id}: `rev` is the lock when the window already exists. */
export const examWindowBody = examWindowFields.extend({ rev: z.number().int().min(0).optional() }).strict();
export type ExamWindowInput = z.output<typeof examWindowBody>;

/** POST /activities/{aid}/windows:bulk: the same window for up to EXAM_WINDOWS_BULK_MAX students (replaces theirs). */
export const examWindowsBulkBody = examWindowFields
  .extend({
    user_ids: z
      .array(uuid)
      .min(1, 'exam.validation.windowUsers')
      .max(POLICY.EXAM_WINDOWS_BULK_MAX, 'exam.validation.windowUsers')
      .refine((ids) => new Set(ids).size === ids.length, 'exam.validation.windowUsers'),
  })
  .strict();
export type ExamWindowsBulkInput = z.output<typeof examWindowsBulkBody>;

export const windowParam = z.object({ aid: uuid, uid: uuid });

/** PUT /activities/{aid}/exam-students/{uid}: the exam page's limits lifted for one student. */
export const examStudentBody = z.strictObject({ no_limits: z.boolean('exam.validation.monitor') });

/** PATCH /activities/{aid}/exam-limits: the cover can only be taken off. */
export const examLimitsBody = z.strictObject({ cover_on_blur: z.literal(false, 'exam.validation.monitor') });
