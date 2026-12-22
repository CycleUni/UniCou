/** /api/v1/courses/{cid}/activities, /api/v1/activities/* (SDD §9.2, questions and activities). v1.1 grading, peer and draws come later. */
import { Hono, type Context } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import type { Actor } from '../durable-objects/live/protocol';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, isStaff, MEMBER, requireCourseRole, STAFF, requireActiveCourse } from '../middleware/courseRole';
import { optionalIdempotencyKey, REPLAYED_HEADER, requireIdempotencyKey } from '../middleware/idempotency';
import { platformRateLimit, rateLimit } from '../middleware/rateLimit';
import { POLICY } from '../lib/policy';
import { issuesToFields, noBody, validate, validationError } from '../middleware/validate';
import { readCapped } from '../lib/body';
import { AppError } from '../lib/errors';
import { BODY_LIMITS } from '../lib/limits';
import {
  activityExportBody,
  answerBody,
  closeActivityBody,
  resetActivityBody,
  createActivityBody,
  quickBody,
  reviewQuery,
  submissionBody,
  listActivitiesQuery,
  liveActivityBody,
  misconceptionsBody,
  openActivityBody,
  questionImportBody,
  questionImportQuery,
  qtiExportQuery,
  questionTemplateQuery,
  responsesQuery,
  scheduleActivityBody,
  updateActivityBody,
} from '../schemas/activities';
import { params, uuid } from '../schemas/common';
import { setPublicBody } from '../schemas/public';
import { numericPreviewBody } from '../schemas/questionTypes';
import { previewNumeric } from '../services/activities/numericPreview';
import { setPublic } from '../services/public/public';
import {
  createActivity,
  deleteActivity,
  duplicateActivity,
  getActivityFor,
  listActivities,
  setMisconceptions,
  updateActivity,
} from '../services/activities/activities';
import {
  activityResponses,
  activityStats,
  closeActivity,
  endCurrentClassSession,
  myResponse,
  openActivity,
  patchLive,
  submitAnswer,
} from '../services/activities/live';
import { scheduleActivity, unscheduleActivity } from '../services/activities/schedule';
import { createQuick, exportActivity, resetActivity, reviewActivity, submitSet } from '../services/activities/operations';
import { activityCourseId } from '../services/courses/membership';
import { commitQuestionImport, previewQuestionImport, questionTemplate, type ImportFormat } from '../services/activities/questionImport';
import { requestMeta } from './helpers';
import { registerLiveActivity, unregisterLiveActivity } from '../services/notify/liveActivities';
import { exportQti } from '../services/activities/qti/export';
import { APP_HEADER } from '../services/exams/appVersion';
import { ITEM_TYPES_HEADER } from '../services/exams/itemTypeSupport';

const aidParam = z.object({ aid: uuid });
const lockScreenParam = z.object({
  aid: uuid,
  /** The FCM registration token of this device (as PUT /me/push-tokens/{token}). */
  device_token: z.string().regex(/^[A-Za-z0-9_:.-]{20,4096}$/, 'push.validation.tokenInvalid'),
});
const lockScreenBody = z.object({
  run_no: z.number().int().min(1),
  /** iOS only: the Live Activity's ActivityKit push token (hex). */
  apns_token: z
    .string()
    .regex(/^[0-9a-fA-F]{32,512}$/, 'push.validation.tokenInvalid')
    .optional(),
});
const byActivity = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, async (c) => {
    const activityId = c.req.param('aid') ?? '';
    const courseId = await activityCourseId(c.env, activityId);
    // Kept for the handler (answer submission) so it does not look the activity up again.
    if (courseId !== null) c.set('activityCourse', { activityId, courseId });
    return courseId;
  });
const viewOf = (c: Context<AppEnv>) => {
  const course = getCourse(c);
  return {
    staff: isStaff(course.role),
    studentHistory: course.studentHistory,
    userId: getAuth(c).userId,
    app: c.req.header(APP_HEADER) ?? null,
    itemTypes: c.req.header(ITEM_TYPES_HEADER) ?? null,
  };
};
const actorOf = (c: Context<AppEnv>): Actor => ({ userId: getAuth(c).userId, courseRole: getCourse(c).role, displayName: '' });

/**
 * T-QST-14 import body: the raw file (text/csv, an xlsx type or application/octet-stream) or JSON `{csv}`, capped at
 * QUESTION_IMPORT_BODY_MAX; or a QTI package (application/zip, SDD §22.56) or item (application/xml), capped at
 * QTI_IMPORT_BODY_MAX.
 */
async function readQuestionFile(c: Context<AppEnv>): Promise<{ bytes: Uint8Array; format: ImportFormat }> {
  const ct = c.req.header('content-type') ?? '';
  const qti = /^(application\/(zip|x-zip-compressed|xml)|text\/xml)\b/i.test(ct);
  const bytes = await readCapped(c.req.raw, qti ? BODY_LIMITS.qtiImport : BODY_LIMITS.questionImport);
  if (/^application\/json\b/i.test(ct)) {
    let parsed: unknown;
    try {
      parsed = JSON.parse(new TextDecoder().decode(bytes));
    } catch {
      throw validationError({ _: 'common.validation.invalidJson' });
    }
    const r = questionImportBody.safeParse(parsed);
    if (!r.success) throw validationError(issuesToFields(r.error.issues));
    return { bytes: new TextEncoder().encode(r.data.csv), format: 'sheet' };
  }
  if (
    qti ||
    /^(text\/(csv|plain)|application\/(octet-stream|vnd\.openxmlformats-officedocument\.spreadsheetml\.sheet|vnd\.ms-excel))\b/i.test(ct)
  ) {
    if (bytes.byteLength === 0) throw validationError({ _: 'qimport.validation.fileEmpty' });
    return { bytes, format: qti ? 'qti' : 'sheet' };
  }
  throw new AppError('common.errUnsupportedMediaType');
}
/** Marks the route as validated for the zod-coverage test (body checked inside readQuestionFile). */
const questionFileBody = Object.assign(async (_c: Context<AppEnv>, next: () => Promise<void>) => next(), {
  [Symbol.for('unicou.validates')]: 'json',
});

export const courseActivityRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/activities',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(MEMBER),
    validate('query', listActivitiesQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await listActivities(c.env, getCourse(c).courseId, viewOf(c), c.req.valid('query')));
    },
  )
  .post(
    '/:cid/activities',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities', '60/min'),
    validate('json', createActivityBody),
    async (c) => c.json(await createActivity(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201),
  )
  // P1-6: what some students would see of a parametric question (SDD §22.53.3). Writes nothing.
  .post(
    '/:cid/numeric-preview',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('activities', '60/min'),
    validate('json', numericPreviewBody),
    (c) => c.json(previewNumeric(c.req.valid('json'))),
  )
  // T-QST-14: question import — template, preview (nothing written), commit (all rows or none).
  .get(
    '/:cid/question-imports/template',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', questionTemplateQuery),
    (c) => {
      const q = c.req.valid('query');
      const t = questionTemplate(q.format, q.lang);
      c.header('Content-Type', t.type);
      c.header('Content-Disposition', `attachment; filename="${t.name}"`);
      c.header('Cache-Control', 'private, max-age=3600');
      return c.body(typeof t.body === 'string' ? t.body : (t.body.buffer as ArrayBuffer));
    },
  )
  .post(
    '/:cid/question-imports/preview',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('question-import', '30/min'),
    questionFileBody,
    async (c) => {
      const file = await readQuestionFile(c);
      return c.json(await previewQuestionImport(c.env, getCourse(c).courseId, file.bytes, file.format, getAuth(c).userId));
    },
  )
  .post(
    '/:cid/question-imports',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('question-import', '30/min'),
    validate('query', questionImportQuery),
    // Idempotency-Key optional: a resend of the same file and status returns the first result without importing again.
    optionalIdempotencyKey(),
    questionFileBody,
    async (c) => {
      const file = await readQuestionFile(c);
      const q = c.req.valid('query');
      const { result, replayed } = await commitQuestionImport(
        c.env,
        getCourse(c).courseId,
        getAuth(c).userId,
        file.bytes,
        q.status,
        requestMeta(c),
        c.get('idemKey'),
        { format: file.format, skipInvalid: q.skip_invalid === '1' },
      );
      if (replayed) c.header(REPLAYED_HEADER, 'true');
      return c.json(result, replayed ? 200 : 201);
    },
  )
  // P1-3 (SDD §22.56.2): the question bank as a QTI 3.0 package.
  .get(
    '/:cid/question-exports/qti',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('question-export', '10/min'),
    validate('query', qtiExportQuery),
    async (c) => {
      const { courseId } = getCourse(c);
      const out = await exportQti(c.env, courseId, getAuth(c).userId, c.req.valid('query').folder_id, requestMeta(c));
      c.header('Content-Type', 'application/zip');
      c.header('Content-Disposition', 'attachment; filename="question-bank-qti.zip"');
      c.header('Cache-Control', 'private, no-store');
      c.header('X-UniCou-Exported', String(out.count));
      c.header('X-UniCou-Skipped', String(out.skipped));
      return c.body(out.body);
    },
  )
  // T-QST-07: create + open in one tap (Idempotency-Key optional).
  .post(
    '/:cid/quick',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-quick', '30/min'),
    optionalIdempotencyKey(),
    validate('json', quickBody, { optional: true }),
    async (c) => {
      const { activity, replayed } = await createQuick(
        c.env,
        getCourse(c).courseId,
        getAuth(c).userId,
        c.req.valid('json'),
        c.get('idemKey'),
        requestMeta(c),
      );
      if (replayed) c.header(REPLAYED_HEADER, 'true');
      return c.json(activity, replayed ? 200 : 201);
    },
  )
  .post(
    '/:cid/class-sessions/current/end',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('class-session', '30/min'),
    noBody(),
    async (c) => c.json(await endCurrentClassSession(c.env, getCourse(c).courseId)),
  );

export const activityRoutes = new Hono<AppEnv>()
  .get('/:aid', requireAuth(), validate('param', aidParam), byActivity(MEMBER), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getActivityFor(c.env, c.req.valid('param').aid, viewOf(c)));
  })
  .put(
    '/:aid',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities', '60/min'),
    validate('json', updateActivityBody),
    async (c) => c.json(await updateActivity(c.env, c.req.valid('param').aid, c.req.valid('json'), getAuth(c).userId)),
  )
  // SDD §22.48.2: the one part of a question that can still change after it has been played.
  .put(
    '/:aid/misconceptions',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities', '60/min'),
    validate('json', misconceptionsBody),
    async (c) => c.json(await setMisconceptions(c.env, c.req.valid('param').aid, c.req.valid('json'))),
  )
  .delete(
    '/:aid',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities', '60/min'),
    noBody(),
    async (c) => {
      await deleteActivity(c.env, c.req.valid('param').aid, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .post(
    '/:aid/duplicate',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-dup', '30/min'),
    noBody(),
    async (c) => c.json(await duplicateActivity(c.env, c.req.valid('param').aid, getAuth(c).userId, requestMeta(c)), 201),
  )
  .post(
    '/:aid/open',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-live', '60/min'),
    validate('json', openActivityBody, { optional: true }),
    async (c) => c.json(await openActivity(c.env, c.req.valid('param').aid, c.req.valid('json'))),
  )
  // T-LIVE-14: scheduled play (ready ⇄ scheduled).
  .put(
    '/:aid/schedule',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-live', '60/min'),
    validate('json', scheduleActivityBody),
    async (c) => c.json(await scheduleActivity(c.env, c.req.valid('param').aid, c.req.valid('json'))),
  )
  .delete(
    '/:aid/schedule',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities-live', '60/min'),
    noBody(),
    async (c) => c.json(await unscheduleActivity(c.env, c.req.valid('param').aid)),
  )
  .post(
    '/:aid/close',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities-live', '60/min'),
    validate('json', closeActivityBody, { optional: true }),
    async (c) => c.json(await closeActivity(c.env, c.req.valid('param').aid, c.req.valid('json'))),
  )
  .patch(
    '/:aid/live',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities-live-patch', '120/min'),
    validate('json', liveActivityBody),
    async (c) => c.json(await patchLive(c.env, c.req.valid('param').aid, c.req.valid('json'))),
  )
  // Public play: anyone with the code / QR may answer without signing in (off by default).
  .patch(
    '/:aid/public',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities-live-patch', '120/min'),
    validate('json', setPublicBody),
    async (c) => c.json(await setPublic(c.env, c.req.valid('param').aid, c.req.valid('json').enabled)),
  )
  .post(
    '/:aid/responses',
    requireAuth(),
    validate('param', aidParam),
    byActivity(['student']),
    platformRateLimit('answer', '30/min'),
    requireIdempotencyKey(),
    validate('json', answerBody),
    async (c) => {
      const result = await submitAnswer(
        c.env,
        c.req.valid('param').aid,
        actorOf(c),
        c.req.valid('json'),
        c.get('idemKey') ?? '',
        c.get('activityCourse')?.activityId === c.req.valid('param').aid ? c.get('activityCourse')?.courseId : undefined,
        c.get('receivedAt'),
      );
      if (result.replayed) c.header(REPLAYED_HEADER, 'true');
      const { replayed: _r, ...body } = result;
      return c.json(body);
    },
  )
  // T-QST-11: whole question-set submission (≤ 256 KB).
  .post(
    '/:aid/submission',
    requireAuth(),
    validate('param', aidParam),
    byActivity(['student']),
    platformRateLimit('submission', '10/min'),
    requireIdempotencyKey(),
    validate('json', submissionBody, { limit: 'submission' }),
    async (c) => {
      const result = await submitSet(c.env, c.req.valid('param').aid, actorOf(c), c.req.valid('json'), c.get('idemKey') ?? '');
      if (result.replayed) c.header(REPLAYED_HEADER, 'true');
      const { replayed: _r, ...body } = result;
      return c.json(body);
    },
  )
  // T-LIVE-13: clear records (closed → ready, run_no + 1).
  .post(
    '/:aid/reset',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-reset', '10/min'),
    validate('json', resetActivityBody, { optional: true }),
    async (c) => c.json(await resetActivity(c.env, c.req.valid('param').aid, getAuth(c).userId, requestMeta(c), c.req.valid('json'))),
  )
  // T-LIVE-11: review page data (settled runs, D1).
  .get('/:aid/review', requireAuth(), validate('param', aidParam), byActivity(STAFF), validate('query', reviewQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await reviewActivity(c.env, c.req.valid('param').aid, c.req.valid('query'), getAuth(c).userId));
  })
  // T-LIVE-12: single-activity export (activity_result job).
  .post(
    '/:aid/export',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    rateLimit('export', POLICY.EXPORT_LIMIT),
    validate('json', activityExportBody, { optional: true }),
    async (c) =>
      c.json(await exportActivity(c.env, c.req.valid('param').aid, getAuth(c).userId, c.req.valid('json').format, requestMeta(c)), 202),
  )
  // Lock-screen "question open" pilot: this device shows the question (and, on iOS, its Live Activity's push token).
  .put(
    '/:aid/live-activity/:device_token',
    requireAuth(),
    validate('param', lockScreenParam),
    byActivity(['student']),
    platformRateLimit('live-activity', '30/min'),
    validate('json', lockScreenBody),
    async (c) => {
      const { aid, device_token } = c.req.valid('param');
      return c.json(await registerLiveActivity(c.env, getAuth(c).userId, aid, device_token, c.req.valid('json')));
    },
  )
  .delete(
    '/:aid/live-activity/:device_token',
    requireAuth(),
    validate('param', lockScreenParam),
    byActivity(['student']),
    platformRateLimit('live-activity', '30/min'),
    noBody(),
    async (c) => {
      const { aid, device_token } = c.req.valid('param');
      await unregisterLiveActivity(c.env, getAuth(c).userId, aid, device_token);
      return c.body(null, 204);
    },
  )
  .get('/:aid/my-response', requireAuth(), validate('param', aidParam), byActivity(['student']), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await myResponse(c.env, c.req.valid('param').aid, getAuth(c).userId));
  })
  .get('/:aid/stats', requireAuth(), validate('param', aidParam), byActivity(MEMBER), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await activityStats(c.env, c.req.valid('param').aid, viewOf(c)));
  })
  .get('/:aid/responses', requireAuth(), validate('param', aidParam), byActivity(STAFF), validate('query', responsesQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await activityResponses(c.env, c.req.valid('param').aid, c.req.valid('query'), getAuth(c).userId));
  });
