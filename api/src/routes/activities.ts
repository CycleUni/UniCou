/** /api/v1/courses/{cid}/activities, /api/v1/activities/* (SDD §9.2, questions and activities). v1.1 grading, peer and draws come later. */
import { Hono, type Context, type MiddlewareHandler } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import type { Actor } from '../durable-objects/live/protocol';
import { uiLocale } from '../lib/localeText';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { viewerEdgeCache } from '../middleware/cache';
import { BY_ACTIVITY, getCourse, isStaff, MEMBER, requireCourseRole, STAFF, requireActiveCourse } from '../middleware/courseRole';
import { IDEMPOTENCY_HEADER, optionalIdempotencyKey, REPLAYED_HEADER, requireIdempotencyKey } from '../middleware/idempotency';
import { platformRateLimit, rateLimit } from '../middleware/rateLimit';
import { POLICY } from '../lib/policy';
import { noBody, validate } from '../middleware/validate';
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
import { publicStatus, setPublic } from '../services/public/public';
import {
  createActivity,
  deleteActivity,
  duplicateActivity,
  found,
  deletedActivity,
  restoreActivity,
  getActivityFor,
  viewedRead,
  activityListRead,
  listActivities,
  assertReleasedToAi,
  setMisconceptions,
  updateActivity,
} from '../services/activities/activities';
import {
  activityResponses,
  activityStats,
  activityToOpenRead,
  closeActivity,
  endCurrentClassSession,
  myResponse,
  myResponseRead,
  openActivity,
  patchLive,
  submitAnswer,
} from '../services/activities/live';
import { scheduleActivity, unscheduleActivity } from '../services/activities/schedule';
import {
  createQuick,
  quickRead,
  exportActivity,
  handInRead,
  resetActivity,
  reviewActivity,
  submitSet,
} from '../services/activities/operations';
import { commitQuestionImport, importRead, previewQuestionImport } from '../services/activities/questionImport';
import { courseOfDeleted } from '../services/courses/membership';
import { activityOf, activityRowOf, signedInActivity, signedInActivityRow } from './activityReads';
import { requestMeta } from './helpers';
import { readQuestionFile, sendTemplate } from './questionFile';
import { registerLiveActivity, unregisterLiveActivity } from '../services/notify/liveActivities';
import { keepImages } from '../services/activities/imageRetention';
import { exportQti } from '../services/activities/qti/export';
import { questionPageRead, studentPage } from '../services/slides/slides';
import { slidesOn } from './slides';
import { examEntry, examEntryRead } from '../services/exams/entry';

const signedInHandIn = signedInWith((db, _userId, c) => handInRead(db, c.req.param('aid') ?? ''));
const signedInViewed = signedInWith((db, userId, c) => viewedRead(db, c.req.param('aid') ?? '', userId));
const signedInMine = signedInWith((db, userId, c) => myResponseRead(db, c.req.param('aid') ?? '', userId));
const signedInSlide = signedInWith((db, _userId, c) => questionPageRead(db, c.req.param('aid') ?? ''));
const signedInToOpen = signedInWith((db, _userId, c) => activityToOpenRead(db, c.req.param('aid') ?? ''));
const signedInExamEntry = signedInWith((db, userId, c) => {
  const id = aidParam.safeParse(c.req.param()).data;
  return id && examEntryRead(db, id.aid, userId);
});
// The key as `optionalIdempotencyKey` takes it; a malformed one is refused there, before what this read is used.
const signedInQuick = signedInWith((db, userId, c) =>
  quickRead(db, c.req.param('cid') ?? '', userId, c.req.header(IDEMPOTENCY_HEADER)?.toLowerCase() || undefined),
);

// A bad id or query reads nothing and is refused by `validate` right after.
const signedInList = signedInWith((db, userId, c) => {
  const id = params.cid.safeParse(c.req.param()).data;
  const q = listActivitiesQuery.safeParse(c.req.query()).data;
  return id && q && activityListRead(db, id.cid, userId, q);
});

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
const byActivity = (roles: Parameters<typeof requireCourseRole>[0]) => requireCourseRole(roles, BY_ACTIVITY);
/** A deleted activity, for the roles that may delete it (requireCourseRole finds live ones only). */
const byDeletedActivity = requireCourseRole(STAFF, (c) => courseOfDeleted(c.env, 'activities', c.req.param('aid') ?? ''));
const viewOf = (c: Context<AppEnv>) => {
  const course = getCourse(c);
  return {
    staff: isStaff(course.role),
    studentHistory: course.studentHistory,
    userId: getAuth(c).userId,
  };
};
/**
 * Statistics of a closed activity, one entry for its staff (SDD §12.2). Open or settling: the live numbers. Students: what they see
 * depends on what was shown to them, which does not move stats_rev, so theirs are always computed.
 */
const closedStatsCache: MiddlewareHandler<AppEnv> = async (c, next) =>
  isStaff(getCourse(c).role) && activityOf(c).row.status === 'closed'
    ? viewerEdgeCache(`activity-stats/${c.req.param('aid') ?? ''}`)(c, next)
    : next();
/** A student's AI tool reads only what has been released (docs/11-mcp-server.md §4.2); anything else is not there for it. */
const releasedForAi: MiddlewareHandler<AppEnv> = async (c, next) => {
  const course = getCourse(c);
  if (getAuth(c).mcp !== null && !isStaff(course.role)) await assertReleasedToAi(c.env, c.req.param('aid') ?? '', course.studentHistory);
  await next();
};
const actorOf = (c: Context<AppEnv>): Actor => ({ userId: getAuth(c).userId, courseRole: getCourse(c).role, displayName: '' });

/** T-QST-14 import body: a sheet is capped at QUESTION_IMPORT_BODY_MAX, a QTI package (SDD §22.56) at QTI_IMPORT_BODY_MAX. */
const IMPORT_MAX = { sheet: BODY_LIMITS.questionImport, qti: BODY_LIMITS.qtiImport };
/** Marks the route as validated for the zod-coverage test (body checked inside readQuestionFile). */
const questionFileBody = Object.assign(async (_c: Context<AppEnv>, next: () => Promise<void>) => next(), {
  [Symbol.for('unicou.validates')]: 'json',
});

// Rides the sign-in check (SDD §22.77): used after the course role was checked, and the key's format by optionalIdempotencyKey.
const signedInImport = signedInWith((db, userId, c) =>
  importRead(db, c.req.param('cid') ?? '', userId, c.req.header(IDEMPOTENCY_HEADER)?.toLowerCase()),
);

export const courseActivityRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/activities',
    signedInList.guard,
    validate('param', params.cid),
    requireCourseRole(MEMBER),
    validate('query', listActivitiesQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const view = { ...viewOf(c), released: getAuth(c).mcp !== null };
      return c.json(await listActivities(c.env, getCourse(c).courseId, view, c.req.valid('query'), signedInList.of(c)));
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
      return sendTemplate(c, q.format, q.lang);
    },
  )
  .post(
    '/:cid/question-imports/preview',
    signedInImport.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('question-import', '30/min'),
    questionFileBody,
    async (c) => {
      const file = await readQuestionFile(c, IMPORT_MAX);
      return c.json(
        await previewQuestionImport(
          c.env,
          getCourse(c).courseId,
          signedInImport.of(c),
          file.bytes,
          file.format,
          uiLocale(getAuth(c).locale),
        ),
      );
    },
  )
  .post(
    '/:cid/question-imports',
    signedInImport.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('question-import', '30/min'),
    validate('query', questionImportQuery),
    // Idempotency-Key optional: a resend of the same file and status returns the first result without importing again.
    optionalIdempotencyKey(),
    questionFileBody,
    async (c) => {
      const file = await readQuestionFile(c, IMPORT_MAX);
      const q = c.req.valid('query');
      const { result, replayed } = await commitQuestionImport(
        c.env,
        getCourse(c).courseId,
        getAuth(c).userId,
        signedInImport.of(c),
        file.bytes,
        q.status,
        requestMeta(c),
        c.get('idemKey'),
        { format: file.format, skipInvalid: q.skip_invalid === '1', locale: uiLocale(getAuth(c).locale) },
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
    signedInQuick.guard,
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
        signedInQuick.of(c),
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
  .get('/:aid', signedInViewed.guard, validate('param', aidParam), byActivity(MEMBER), releasedForAi, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getActivityFor(c.env, c.req.valid('param').aid, viewOf(c), signedInViewed.of(c)));
  })
  .put(
    '/:aid',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities', '60/min'),
    validate('json', updateActivityBody),
    async (c) => c.json(await updateActivity(c.env, activityOf(c), c.req.valid('json'), getAuth(c).userId)),
  )
  // SDD §22.48.2: the one part of a question that can still change after it has been played.
  .put(
    '/:aid/misconceptions',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities', '60/min'),
    validate('json', misconceptionsBody),
    async (c) => c.json(await setMisconceptions(c.env, activityOf(c), c.req.valid('json'))),
  )
  .delete(
    '/:aid',
    signedInActivityRow.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities', '60/min'),
    noBody(),
    async (c) => {
      await deleteActivity(c.env, activityRowOf(c), getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .post(
    '/:aid/restore',
    requireAuth(),
    validate('param', aidParam),
    byDeletedActivity,
    platformRateLimit('activities', '60/min'),
    noBody(),
    async (c) => c.json(await restoreActivity(c.env, c.req.valid('param').aid, getCourse(c).courseId, getAuth(c).userId, requestMeta(c))),
  )
  // What it was called, for whoever may put it back.
  .get(
    '/:aid/deleted',
    requireAuth(),
    validate('param', aidParam),
    byDeletedActivity,
    platformRateLimit('activities', '60/min'),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await deletedActivity(c.env, c.req.valid('param').aid, uiLocale(getAuth(c).locale)));
    },
  )
  .post(
    '/:aid/keep-images',
    signedInActivityRow.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities', '60/min'),
    noBody(),
    async (c) => c.json(await keepImages(c.env, activityRowOf(c), getAuth(c).userId, requestMeta(c))),
  )
  .post(
    '/:aid/duplicate',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-dup', '30/min'),
    noBody(),
    async (c) => c.json(await duplicateActivity(c.env, activityOf(c), getAuth(c).userId, requestMeta(c)), 201),
  )
  .post(
    '/:aid/open',
    signedInToOpen.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-live', '60/min'),
    validate('json', openActivityBody, { optional: true }),
    async (c) => {
      const { activity, opening } = signedInToOpen.of(c);
      return c.json(await openActivity(c.env, c.req.valid('param').aid, c.req.valid('json'), found(activity), opening));
    },
  )
  // T-LIVE-14: scheduled play (ready ⇄ scheduled).
  .put(
    '/:aid/schedule',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-live', '60/min'),
    validate('json', scheduleActivityBody),
    async (c) => c.json(await scheduleActivity(c.env, activityOf(c), c.req.valid('json'))),
  )
  .delete(
    '/:aid/schedule',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities-live', '60/min'),
    noBody(),
    async (c) => c.json(await unscheduleActivity(c.env, activityOf(c))),
  )
  .post(
    '/:aid/close',
    signedInActivityRow.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities-live', '60/min'),
    validate('json', closeActivityBody, { optional: true }),
    async (c) => c.json(await closeActivity(c.env, c.req.valid('param').aid, c.req.valid('json'), activityRowOf(c))),
  )
  .patch(
    '/:aid/live',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities-live-patch', '120/min'),
    validate('json', liveActivityBody),
    async (c) => c.json(await patchLive(c.env, c.req.valid('param').aid, c.req.valid('json'), activityOf(c), getAuth(c).userId)),
  )
  // Public play: anyone with the code / QR may answer without signing in (off by default).
  .get('/:aid/public', signedInActivity.guard, validate('param', aidParam), byActivity(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await publicStatus(c.env, activityOf(c)));
  })
  .patch(
    '/:aid/public',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('activities-live-patch', '120/min'),
    validate('json', setPublicBody),
    async (c) => c.json(await setPublic(c.env, activityOf(c), c.req.valid('json').enabled)),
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
        getCourse(c).courseId,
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
    signedInHandIn.guard,
    validate('param', aidParam),
    byActivity(['student']),
    platformRateLimit('submission', '10/min'),
    requireIdempotencyKey(),
    validate('json', submissionBody, { limit: 'submission' }),
    async (c) => {
      const act = signedInHandIn.of(c);
      const result = await submitSet(
        c.env,
        c.req.valid('param').aid,
        act,
        actorOf(c),
        c.req.valid('json'),
        c.get('idemKey') ?? '',
        c.get('receivedAt'),
      );
      if (result.replayed) c.header(REPLAYED_HEADER, 'true');
      const { replayed: _r, ...body } = result;
      return c.json(body);
    },
  )
  // T-LIVE-13: clear records (closed → ready, run_no + 1).
  .post(
    '/:aid/reset',
    signedInActivityRow.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    requireActiveCourse(),
    platformRateLimit('activities-reset', '10/min'),
    validate('json', resetActivityBody, { optional: true }),
    async (c) => c.json(await resetActivity(c.env, activityRowOf(c), getAuth(c).userId, requestMeta(c), c.req.valid('json'))),
  )
  // T-LIVE-11: review page data (settled runs, D1).
  .get(
    '/:aid/review',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    validate('query', reviewQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await reviewActivity(c.env, activityOf(c), c.req.valid('query'), getAuth(c).userId));
    },
  )
  // T-LIVE-12: single-activity export (activity_result job).
  .post(
    '/:aid/export',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    rateLimit('export', POLICY.EXPORT_LIMIT),
    validate('json', activityExportBody, { optional: true }),
    async (c) =>
      c.json(
        await exportActivity(
          c.env,
          getCourse(c).courseId,
          c.req.valid('param').aid,
          getAuth(c).userId,
          c.req.valid('json').format,
          requestMeta(c),
        ),
        202,
      ),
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
  // The page before an exam: reading it never starts the paper (GET /:aid does).
  .get('/:aid/exam-entry', signedInExamEntry.guard, validate('param', aidParam), byActivity(['student']), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { courseId, studentHistory } = getCourse(c);
    const { userId, locale } = getAuth(c);
    return c.json(await examEntry(c.env, c.req.valid('param').aid, { courseId, studentHistory, userId, locale }, signedInExamEntry.of(c)));
  })
  .get('/:aid/my-response', signedInMine.guard, validate('param', aidParam), byActivity(['student']), releasedForAi, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await myResponse(c.env, c.req.valid('param').aid, getAuth(c).userId, signedInMine.of(c)));
  })
  // SDD §22.51.3: the slide page a question was asked on, asked for after the question is shown.
  .get('/:aid/slide', signedInSlide.guard, slidesOn, validate('param', aidParam), byActivity(['student']), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await studentPage(c.env, signedInSlide.of(c), getAuth(c).userId, getCourse(c).studentHistory));
  })
  .get('/:aid/stats', signedInActivity.guard, validate('param', aidParam), byActivity(MEMBER), closedStatsCache, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await activityStats(c.env, c.req.valid('param').aid, viewOf(c), activityOf(c)));
  })
  .get(
    '/:aid/responses',
    signedInActivity.guard,
    validate('param', aidParam),
    byActivity(STAFF),
    validate('query', responsesQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await activityResponses(c.env, c.req.valid('param').aid, c.req.valid('query'), getAuth(c).userId, activityOf(c)));
    },
  );
