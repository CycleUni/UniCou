/** Weighted course grade (T-GRD-08, SDD §22.19). Messages are i18n keys (SDD §7 #16). */
import * as z from 'zod';

/** Components in display / export order. */
export const GRADE_COMPONENTS = ['attendance', 'answer_rate', 'correct_rate', 'exam', 'homework', 'peer'] as const;
export type GradeComponent = (typeof GRADE_COMPONENTS)[number];

const weight = z
  .number('grades.validation.weightRange')
  .int('grades.validation.weightRange')
  .min(0, 'grades.validation.weightRange')
  .max(100, 'grades.validation.weightRange');
const credit = z
  .number('grades.validation.creditRange')
  .int('grades.validation.creditRange')
  .min(0, 'grades.validation.creditRange')
  .max(100, 'grades.validation.creditRange');

export const gradeWeights = z
  .object(Object.fromEntries(GRADE_COMPONENTS.map((k) => [k, weight])) as Record<GradeComponent, typeof weight>)
  .strict()
  .refine((w) => Object.values(w).reduce((a, b) => a + b, 0) === 100, 'grades.validation.weightsTotal');

/**
 * Attendance credit per status, in percent of one on-time check-in (on time = 100, absent = 0).
 * `leave_credit: null` leaves excused sheets out of the student's denominator.
 */
export const attendanceRules = z.strictObject({ late_credit: credit, leave_credit: credit.nullable() });

export const gradeConfig = z.strictObject({ weights: gradeWeights, attendance: attendanceRules });
export type GradeConfig = z.infer<typeof gradeConfig>;

export const putGradeSchemeBody = gradeConfig.extend({ rev: z.number().int().min(0), visible_to_students: z.boolean() }).strict();

/** Used until the course saves its own scheme: late counts as present, leave as absent (matches the attendance rate). */
export const DEFAULT_GRADE_CONFIG: GradeConfig = {
  weights: { attendance: 40, answer_rate: 30, correct_rate: 0, exam: 30, homework: 0, peer: 0 },
  attendance: { late_credit: 100, leave_credit: 0 },
};
