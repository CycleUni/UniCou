import { z } from 'zod';
import { pageQuery } from '../lib/cursor';
import { uuid } from './common';

export const listUsersQuery = pageQuery.extend({
  q: z.string().trim().max(100).optional(),
  role: z.enum(['student', 'ta', 'teacher', 'admin']).optional(),
  teacher_status: z.enum(['none', 'pending', 'approved']).optional(),
});

export const updateUserBody = z
  .object({
    /** Optimistic lock: users have no rev column, so updated_at plays that role. */
    expected_updated_at: z.number().int(),
    role: z.enum(['student', 'ta', 'teacher', 'admin']).optional(),
    teacher_status: z.enum(['none', 'pending', 'approved']).optional(),
    is_banned: z.boolean().optional(),
    is_active: z.boolean().optional(),
  })
  .refine((b) => b.role !== undefined || b.teacher_status !== undefined || b.is_banned !== undefined || b.is_active !== undefined, {
    message: 'common.validation.nothingToUpdate',
  });

export const auditQuery = pageQuery.extend({ actor: uuid.optional(), course: uuid.optional() });
