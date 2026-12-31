import * as z from 'zod';
import { pageQuery } from '../lib/cursor';
import { email, uuid } from './common';
import { schoolIdOrNull } from './schools';

/** `school_id` narrows a platform admin's list; a school's administrator is confined to theirs anyway. */
export const listCoursesQuery = pageQuery.extend({
  school_id: uuid.optional(),
  q: z.string().trim().max(100).optional(),
  archived: z
    .enum(['true', 'false'])
    .transform((v) => v === 'true')
    .optional(),
});

export const overviewQuery = z.object({ school_id: uuid.optional() });

export const patchCourseBody = z.object({ archived: z.boolean() });

/** POST /admin/courses/{cid}/teacher: the new primary teacher's account e-mail. */
export const assignTeacherBody = z.strictObject({ email });

export const listUsersQuery = pageQuery.extend({
  q: z.string().trim().max(100).optional(),
  role: z.enum(['student', 'ta', 'teacher', 'admin']).optional(),
  admin_scope: z.enum(['super', 'platform', 'school']).optional(),
  school_id: uuid.optional(),
  /** 'true' lets a super admin's search match e-mail addresses too (the console masks them until asked). */
  show_email: z.enum(['true', 'false']).optional(),
});

export const updateUserBody = z
  .object({
    /** Optimistic lock: users have no rev column, so updated_at plays that role. */
    expected_updated_at: z.number().int(),
    role: z.enum(['student', 'ta', 'teacher', 'admin']).optional(),
    /** Platform admins only; meaningful with role 'admin' (docs/04-admin.md §4.1). */
    admin_scope: z.enum(['super', 'platform', 'school']).optional(),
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
      error: 'common.validation.nothingToUpdate',
    },
  );

// ── Teacher applications (SDD §22.33) ──
export const listTeacherApplicationsQuery = pageQuery.extend({
  /** Default `pending` (the review queue); `all` lists every status. */
  status: z.enum(['pending', 'approved', 'rejected', 'withdrawn', 'all']).default('pending'),
  /** Platform admins: one school's applications; a school admin is always pinned to their own. */
  school_id: uuid.optional(),
  /** Platform admins: only applications naming no school (the platform queue). */
  no_school: z
    .enum(['true', 'false'])
    .transform((v) => v === 'true')
    .optional(),
  /** Only applications sent through an invitation link (SDD §22.114). */
  invited: z
    .enum(['true', 'false'])
    .transform((v) => v === 'true')
    .optional(),
  /** Applicant e-mail or name contains. */
  q: z.string().trim().max(100).optional(),
});

export const rejectTeacherApplicationBody = z.object({ reason: z.string().trim().min(1).max(500) });

export const auditQuery = pageQuery.extend({ actor: uuid.optional(), course: uuid.optional(), school_id: uuid.optional() });

/** School review pack (SDD §22.44). `include_audit` adds the audit log; platform admins only. */
export const trustPackQuery = z.object({
  include_audit: z
    .enum(['true', 'false'])
    .transform((v) => v === 'true')
    .optional(),
});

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

// ── site-wide announcement (SDD §22.50.2) ──
export const putSiteNoticeBody = z.strictObject({
  level: z.enum(['info', 'warning']),
  message_zh: z.string().trim().min(1).max(300),
  /** Optional; readers show message_zh when it is empty. */
  message_en: z.string().trim().max(300).default(''),
  /** When it stops showing by itself (epoch ms, in the future); null = until withdrawn. */
  ends_at: z.number().int().positive().nullable().default(null),
});
export type PutSiteNoticeBody = z.infer<typeof putSiteNoticeBody>;
