import { z } from 'zod';
import { pageQuery } from '../lib/cursor';
import { uuid } from './common';
import { schoolIdOrNull } from './schools';

export const listCoursesQuery = pageQuery.extend({
  q: z.string().trim().max(100).optional(),
  archived: z
    .enum(['true', 'false'])
    .transform((v) => v === 'true')
    .optional(),
});

export const patchCourseBody = z.object({ archived: z.boolean() });

export const listUsersQuery = pageQuery.extend({
  q: z.string().trim().max(100).optional(),
  role: z.enum(['student', 'ta', 'teacher', 'admin']).optional(),
  admin_scope: z.enum(['platform', 'school']).optional(),
  school_id: uuid.optional(),
});

export const updateUserBody = z
  .object({
    /** Optimistic lock: users have no rev column, so updated_at plays that role. */
    expected_updated_at: z.number().int(),
    role: z.enum(['student', 'ta', 'teacher', 'admin']).optional(),
    /** Platform admins only; meaningful with role 'admin' (docs/04-admin.md §4.1). */
    admin_scope: z.enum(['platform', 'school']).optional(),
    /** Platform admins only: assign the user to a school, or null to detach (docs/04-admin.md §4.3). */
    school_id: schoolIdOrNull.optional(),
    is_banned: z.boolean().optional(),
    is_active: z.boolean().optional(),
  })
  .refine(
    (b) =>
      b.role !== undefined ||
      b.admin_scope !== undefined ||
      b.school_id !== undefined ||
      b.is_banned !== undefined ||
      b.is_active !== undefined,
    {
      message: 'common.validation.nothingToUpdate',
    },
  );

export const auditQuery = pageQuery.extend({ actor: uuid.optional(), course: uuid.optional() });

// ── Statistics (docs/04-admin.md §4.4) ──
const days = (allowed: readonly number[], fallback: number) =>
  z
    .string()
    .regex(/^\d{1,3}$/, 'common.validation.invalid_value')
    .transform(Number)
    .refine((n) => allowed.includes(n), 'common.validation.invalid_value')
    .optional()
    .transform((n) => n ?? fallback);

/** `school_id`: platform admins may narrow to one school; a school admin is always pinned to their own. */
export const statsPeriodQuery = z.object({ days: days([1, 7, 30, 90, 365, 0], 30), school_id: uuid.optional() });

export const activeUsersQuery = z.object({
  days: z
    .string()
    .regex(/^\d{1,2}$/, 'common.validation.invalid_value')
    .transform(Number)
    .refine((n) => n >= 1 && n <= 90, 'common.validation.invalid_value')
    .optional()
    .transform((n) => n ?? 30),
  school_id: uuid.optional(),
});

export const retentionQuery = z.object({
  terms: z
    .string()
    .regex(/^\d$/, 'common.validation.invalid_value')
    .transform(Number)
    .refine((n) => n >= 1 && n <= 8, 'common.validation.invalid_value')
    .optional()
    .transform((n) => n ?? 6),
  role: z.enum(['student', 'teacher']).default('student'),
  school_id: uuid.optional(),
});
