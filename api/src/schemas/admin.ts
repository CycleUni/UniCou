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
  teacher_status: z.enum(['none', 'pending', 'approved']).optional(),
  school_id: uuid.optional(),
});

export const updateUserBody = z
  .object({
    /** Optimistic lock: users have no rev column, so updated_at plays that role. */
    expected_updated_at: z.number().int(),
    role: z.enum(['student', 'ta', 'teacher', 'admin']).optional(),
    /** Platform admins only; meaningful with role 'admin' (docs/04-admin.md §4.1). */
    admin_scope: z.enum(['platform', 'school']).optional(),
    teacher_status: z.enum(['none', 'pending', 'approved']).optional(),
    /** Platform admins only: assign the user to a school, or null to detach (docs/04-admin.md §4.3). */
    school_id: schoolIdOrNull.optional(),
    is_banned: z.boolean().optional(),
    is_active: z.boolean().optional(),
  })
  .refine(
    (b) =>
      b.role !== undefined ||
      b.admin_scope !== undefined ||
      b.teacher_status !== undefined ||
      b.school_id !== undefined ||
      b.is_banned !== undefined ||
      b.is_active !== undefined,
    {
      message: 'common.validation.nothingToUpdate',
    },
  );

export const auditQuery = pageQuery.extend({ actor: uuid.optional(), course: uuid.optional() });
