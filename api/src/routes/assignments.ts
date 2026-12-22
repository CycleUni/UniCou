/** /api/v1/courses/{cid}/assignments, /api/v1/assignments/* (SDD §9.2, assignments, §22.26 grading; T-HW-01, T-HW-03, S-HW-01, S-HW-02). */
import { keepFiles } from '../services/assignments/fileRetention';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { pageQuery } from '../lib/cursor';
import { POLICY } from '../lib/policy';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, isStaff, MEMBER, requireCourseRole, STAFF, requireActiveCourse } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { idempotentCreate } from '../middleware/idempotentCreate';
import { params, uuid } from '../schemas/common';
import {
  assignmentCourseId,
  createAssignment,
  deleteAssignment,
  gradeSubmission,
  listAssignments,
  listSubmissions,
  MAX_SUBMISSION_FILES,
  submitAssignment,
  updateAssignment,
} from '../services/assignments/assignments';
import { requestMeta } from './helpers';

const title = z.string().trim().min(1, 'hw.validation.titleRequired').max(200);
const body = z.string().max(10_000).default('');
const dueAt = z.number().int().min(0).nullable().optional();
const attachmentIds = z.array(uuid).max(POLICY.ASSIGNMENT_ATTACH_MAX, 'hw.validation.tooManyAttachments').optional();
/** At most two decimals (scores are kept to 2 decimals, so full marks never need more). */
const twoDecimals = (v: number) => Math.abs(v * 100 - Math.round(v * 100)) < 1e-6;
/** Full marks: optional, > 0 and ≤ 1000, at most 2 decimals; null = submission only (T-HW-03). */
const maxScore = z
  .number('hw.validation.maxScoreRange')
  .positive('hw.validation.maxScoreRange')
  .max(1000, 'hw.validation.maxScoreRange')
  .refine(twoDecimals, 'hw.validation.maxScoreRange')
  .nullable()
  .optional();
const createBody = z.object({
  title,
  body,
  due_at: dueAt,
  status: z.enum(['draft', 'published']).default('draft'),
  attachment_ids: attachmentIds,
  max_score: maxScore,
});
const updateBody = z
  .object({
    rev: z.number().int().min(0),
    title: title.optional(),
    body: z.string().max(10_000).optional(),
    due_at: dueAt,
    status: z.enum(['draft', 'published', 'closed']).optional(),
    attachment_ids: attachmentIds,
    max_score: maxScore,
    scores_released: z.boolean().optional(),
  })
  .refine((b) => Object.keys(b).some((k) => k !== 'rev'), { error: 'common.validation.nothingToUpdate' });
export const hidParam = z.object({ hid: uuid });
/** One student's submission of the assignment. */
export const submissionParam = z.object({ hid: uuid, uid: uuid });
const gradeBody = z
  .object({
    score: z.number('hw.validation.scoreRange').min(0, 'hw.validation.scoreRange').max(1000, 'hw.validation.scoreRange').nullable(),
    feedback: z.string().trim().max(2000).default(''),
  })
  .strict();
export const byAssignment = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, (c) => assignmentCourseId(c.env, c.req.param('hid') ?? ''));

export const courseAssignmentRoutes = new Hono<AppEnv>()
  .get('/:cid/assignments', requireAuth(), validate('param', params.cid), requireCourseRole(MEMBER), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listAssignments(c.env, getCourse(c).courseId, { staff: isStaff(getCourse(c).role), userId: getAuth(c).userId }));
  })
  .post(
    '/:cid/assignments',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('assignments', '30/min'),
    validate('json', createBody),
    idempotentCreate(),
    async (c) => c.json(await createAssignment(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201),
  );

export const assignmentRoutes = new Hono<AppEnv>()
  .patch(
    '/:hid',
    requireAuth(),
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    validate('json', updateBody),
    async (c) => c.json(await updateAssignment(c.env, c.req.valid('param').hid, c.req.valid('json'))),
  )
  .delete(
    '/:hid',
    requireAuth(),
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    noBody(),
    async (c) => {
      await deleteAssignment(c.env, c.req.valid('param').hid, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .put(
    '/:hid/my-submission',
    requireAuth(),
    validate('param', hidParam),
    byAssignment(['student']),
    platformRateLimit('hw-submit', '10/min'),
    // `file_ids` is the whole submission (several files); `file_id` stays for older apps (one file).
    validate('json', z.union([z.object({ file_ids: z.array(uuid).min(1).max(MAX_SUBMISSION_FILES) }), z.object({ file_id: uuid })])),
    async (c) => {
      const body = c.req.valid('json');
      const ids = 'file_ids' in body ? body.file_ids : [body.file_id];
      return c.json(await submitAssignment(c.env, c.req.valid('param').hid, getAuth(c).userId, ids, requestMeta(c)));
    },
  )
  .post(
    '/:hid/keep-files',
    requireAuth(),
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    noBody(),
    async (c) => c.json(await keepFiles(c.env, c.req.valid('param').hid, getAuth(c).userId, requestMeta(c))),
  )
  .get('/:hid/submissions', requireAuth(), validate('param', hidParam), byAssignment(STAFF), validate('query', pageQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listSubmissions(c.env, c.req.valid('param').hid, c.req.valid('query')));
  })
  .put(
    '/:hid/submissions/:uid/grade',
    requireAuth(),
    validate('param', submissionParam),
    byAssignment(STAFF),
    // Grading stays allowed in an archived course (SDD §22.11, like exam grading).
    platformRateLimit('hw-grade', '120/min'),
    validate('json', gradeBody),
    async (c) => {
      const { hid, uid } = c.req.valid('param');
      return c.json(await gradeSubmission(c.env, hid, uid, getAuth(c).userId, c.req.valid('json'), requestMeta(c)));
    },
  );
