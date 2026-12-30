import * as z from 'zod';
import { pageQuery } from '../lib/cursor';
import { uuid } from './common';

const reportKind = z.enum(['reply', 'question', 'user', 'question_set'], 'common.validation.invalidValue');

/** POST /me/blocks */
export const blockBody = z.object({ user_id: uuid });

/** POST /reports: a discussion reply, a class Q&A question (with its course), a person or a shared question set. */
export const reportBody = z
  .object({
    kind: reportKind,
    target_id: uuid,
    course_id: uuid.optional(),
    reason: z.enum(['spam', 'harassment', 'inappropriate', 'other'], 'common.validation.invalidValue'),
    note: z.string().trim().max(500, 'common.validation.tooLong').optional(),
  })
  .refine((b) => b.kind !== 'question' || b.course_id !== undefined, { error: 'common.validation.invalidValue', path: ['course_id'] });

/** GET /admin/reports: one state (open by default), optionally one kind. */
export const listReportsQuery = pageQuery.extend({
  status: z.enum(['open', 'resolved'], 'common.validation.invalidValue').default('open'),
  kind: reportKind.optional(),
});

export const reportParam = z.object({ rid: uuid });
export const courseReportParams = z.object({ cid: uuid, rid: uuid });
