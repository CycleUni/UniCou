/** /api/v1/courses/{cid}/assignments, /api/v1/assignments/* (SDD §9.2, assignments, §22.26 grading; T-HW-01, T-HW-03, S-HW-01, S-HW-02). */
import { keepFiles, keepRead } from '../services/assignments/fileRetention';
import { Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { pageQuery } from '../lib/cursor';
import { POLICY } from '../lib/policy';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { getCourse, isStaff, MEMBER, requireCourseRole, STAFF, requireActiveCourse } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { idempotentCreate } from '../middleware/idempotentCreate';
import { params, uuid } from '../schemas/common';
import {
  assignmentsRead,
  createAssignment,
  deleteAssignment,
  editRead,
  gradeRead,
  gradeSubmission,
  listAssignments,
  deletedAssignment,
  restoreAssignment,
  MAX_SUBMISSION_FILES,
  mySubmissionRead,
  readSubmissionGrade,
  submissionsPage,
  submissionsRead,
  submitAssignment,
  updateAssignment,
} from '../services/assignments/assignments';
import { courseOfDeleted } from '../services/courses/membership';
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
/** An https address without a name or password in it (`https://bank.example@evil.example`), written the way a browser would. */
const link = z
  .string()
  .trim()
  .max(2000, 'hw.validation.link')
  .transform((v, ctx) => {
    const url = URL.canParse(v) ? new URL(v) : undefined;
    if (url?.protocol === 'https:' && url.username === '' && url.password === '' && url.href.length <= 2000) return url.href;
    ctx.addIssue({ code: 'custom', message: 'hw.validation.link' });
    return z.NEVER;
  });
/** The whole submission: `file_ids` and `links`; `file_id` stays for older apps (one file). */
const submissionBody = z
  .object({
    file_ids: z.array(uuid).max(MAX_SUBMISSION_FILES).optional(),
    file_id: uuid.optional(),
    links: z.array(link).max(MAX_SUBMISSION_FILES).default([]),
  })
  .transform((b) => ({ fileIds: b.file_ids ?? (b.file_id === undefined ? [] : [b.file_id]), links: b.links }))
  .refine((b) => b.fileIds.length + b.links.length >= 1 && b.fileIds.length + b.links.length <= MAX_SUBMISSION_FILES, {
    error: 'hw.validation.submissionCount',
  });
const gradeBody = z
  .object({
    score: z.number('hw.validation.scoreRange').min(0, 'hw.validation.scoreRange').max(1000, 'hw.validation.scoreRange').nullable(),
    feedback: z.string().trim().max(2000).default(''),
    /** The hand-in that was graded; older Apps and the MCP server do not send it. */
    version: z.number().int().min(1).optional(),
  })
  .strict();
export const byAssignment = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, { resource: 'assignments', id: (c) => c.req.param('hid') });
/** A deleted assignment, for the roles that may delete it (requireCourseRole finds live ones only). */
const byDeletedAssignment = requireCourseRole(STAFF, (c) => courseOfDeleted(c.env, 'assignments', c.req.param('hid') ?? ''));

// What each route reads rides the sign-in check (SDD §22.77); its answer is used after the course role was checked.
const signedInList = signedInWith((db, userId, c) => assignmentsRead(db, c.req.param('cid') ?? '', userId));
const signedInEdit = signedInWith((db, _userId, c) => editRead(db, c.req.param('hid') ?? ''));
const signedInMine = signedInWith((db, userId, c) => mySubmissionRead(db, c.req.param('hid') ?? '', userId));
const signedInKeep = signedInWith((db, _userId, c) => keepRead(db, c.req.param('hid') ?? ''));
const signedInGrade = signedInWith((db, _userId, c) => gradeRead(db, c.req.param('hid') ?? '', c.req.param('uid') ?? ''));
// A query that does not parse is refused by the route's own validation.
const signedInSubmissions = signedInWith((db, _userId, c) => {
  const q = pageQuery.safeParse(c.req.query());
  return q.success ? submissionsRead(db, c.req.param('hid') ?? '', q.data) : undefined;
});

export const courseAssignmentRoutes = new Hono<AppEnv>()
  .get('/:cid/assignments', signedInList.guard, validate('param', params.cid), requireCourseRole(MEMBER), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(listAssignments(signedInList.of(c), { staff: isStaff(getCourse(c).role) }));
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
    signedInEdit.guard,
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    validate('json', updateBody),
    async (c) => c.json(await updateAssignment(c.env, c.req.valid('param').hid, signedInEdit.of(c), c.req.valid('json'))),
  )
  .delete(
    '/:hid',
    requireAuth(),
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    noBody(),
    async (c) => {
      await deleteAssignment(c.env, c.req.valid('param').hid, getCourse(c).courseId, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .post(
    '/:hid/restore',
    requireAuth(),
    validate('param', hidParam),
    byDeletedAssignment,
    platformRateLimit('assignments', '30/min'),
    noBody(),
    async (c) => c.json(await restoreAssignment(c.env, c.req.valid('param').hid, getCourse(c).courseId, getAuth(c).userId, requestMeta(c))),
  )
  // What it was called, for whoever may put it back.
  .get(
    '/:hid/deleted',
    requireAuth(),
    validate('param', hidParam),
    byDeletedAssignment,
    platformRateLimit('assignments', '30/min'),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await deletedAssignment(c.env, c.req.valid('param').hid));
    },
  )
  .put(
    '/:hid/my-submission',
    signedInMine.guard,
    validate('param', hidParam),
    byAssignment(['student']),
    platformRateLimit('hw-submit', '10/min'),
    validate('json', submissionBody),
    async (c) =>
      c.json(
        await submitAssignment(c.env, c.req.valid('param').hid, getAuth(c).userId, signedInMine.of(c), c.req.valid('json'), requestMeta(c)),
      ),
  )
  .post(
    '/:hid/keep-files',
    signedInKeep.guard,
    validate('param', hidParam),
    byAssignment(STAFF),
    platformRateLimit('assignments', '30/min'),
    noBody(),
    async (c) =>
      c.json(
        await keepFiles(c.env, c.req.valid('param').hid, getCourse(c).courseId, signedInKeep.of(c), getAuth(c).userId, requestMeta(c)),
      ),
  )
  .get(
    '/:hid/submissions',
    signedInSubmissions.guard,
    validate('param', hidParam),
    byAssignment(STAFF),
    validate('query', pageQuery),
    (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(submissionsPage(signedInSubmissions.of(c), c.req.valid('query').limit));
    },
  )
  .get('/:hid/submissions/:uid/grade', requireAuth(), validate('param', submissionParam), byAssignment(STAFF), async (c) => {
    const { hid, uid } = c.req.valid('param');
    c.header('Cache-Control', 'private, no-store');
    return c.json(await readSubmissionGrade(c.env, hid, uid));
  })
  .put(
    '/:hid/submissions/:uid/grade',
    signedInGrade.guard,
    validate('param', submissionParam),
    byAssignment(STAFF),
    // Grading stays allowed in an archived course (SDD §22.11, like exam grading).
    platformRateLimit('hw-grade', '120/min'),
    validate('json', gradeBody),
    async (c) => {
      const { hid, uid } = c.req.valid('param');
      return c.json(await gradeSubmission(c.env, hid, uid, signedInGrade.of(c), getAuth(c).userId, c.req.valid('json'), requestMeta(c)));
    },
  );
