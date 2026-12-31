/**
 * Scored exams (M5-B06; SDD §9.2 EXAM): manual grading (T-EXAM-05) and exam statistics (T-EXAM-06).
 * Creation, play and whole-paper hand-in reuse /courses/{cid}/activities, /activities/{aid}/open and
 * /activities/{aid}/submission. Mounted at /activities and /responses.
 */
import { Hono, type Context, type MiddlewareHandler } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { viewerEdgeCache } from '../middleware/cache';
import { BY_ACTIVITY, getCourse, MEMBER, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { REPLAYED_HEADER, requireIdempotencyKey } from '../middleware/idempotency';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { bulkGradesBody, examDraftBody, gradeBody, textKeyBody } from '../schemas/activities';
import { AppError } from '../lib/errors';
import { uuid } from '../schemas/common';
import { appealAnswerBody, appealBody, appealSettingsBody, correctionApplyBody, correctionPreviewBody } from '../schemas/corrections';
import { idempotentCreate } from '../middleware/idempotentCreate';
import { answerAppeal, createAppeal, listAppeals, setAppeals } from '../services/exams/appeals';
import { monitorEventsBody } from '../schemas/monitor';
import { examWindowBody, examWindowsBulkBody, windowParam } from '../schemas/examWindows';
import { bulkWindows, deleteWindow, listWindows, putWindow, windowListRead } from '../services/exams/windows';
import { setTextKey } from '../services/exams/answerKey';
import { readExamDraft, saveExamDraft } from '../services/exams/draft';
import { answerPatterns } from '../services/exams/answerPatterns';
import { applyCorrection, listCorrections, myCorrections, previewCorrection } from '../services/exams/corrections';
import { bulkGrade, gradeResponse, gradeTargetRead, readGrade } from '../services/exams/grading';
import { monitorView, recordMonitorEvents } from '../services/exams/monitor';
import { examStats } from '../services/exams/stats';
import { itemAnalysis } from '../services/stats/itemAnalysis';
import { activityOf, activityRowOf, signedInActivity, signedInActivityRow } from './activityReads';
import { requestMeta } from './helpers';

const aidParam = z.object({ aid: uuid });
const ridParam = z.object({ rid: uuid });
const itemParam = z.object({ aid: uuid, iid: uuid });
const appealParam = z.object({ aid: uuid, apid: uuid });
const examStatsCache: MiddlewareHandler<AppEnv> = (c, next) => viewerEdgeCache(`exam-stats/${c.req.param('aid') ?? ''}`)(c, next);
const itemAnalysisCache: MiddlewareHandler<AppEnv> = (c, next) => viewerEdgeCache(`item-analysis/${c.req.param('aid') ?? ''}`)(c, next);
const byActivity = requireCourseRole(STAFF, BY_ACTIVITY);
const asStudent = requireCourseRole(['student'], BY_ACTIVITY);
const asMember = requireCourseRole(MEMBER, BY_ACTIVITY);

const signedInWindows = signedInWith((db, _userId, c) => windowListRead(db, c.req.param('aid') ?? ''));

export const examActivityRoutes = new Hono<AppEnv>()
  // T-EXAM-05: grade one item for the whole class at once.
  .post(
    '/:aid/grades:bulk',
    requireAuth(),
    validate('param', aidParam),
    byActivity,
    platformRateLimit('grades-bulk', '30/min'),
    validate('json', bulkGradesBody),
    async (c) => c.json(await bulkGrade(c.env, c.req.valid('param').aid, c.req.valid('json'), getAuth(c).userId, requestMeta(c))),
  )
  // T-EXAM-07 (SDD §22.31): change a text item's key after play and rescore the current run's automatic scores.
  // Like grading, allowed on an archived course (it corrects existing results).
  .put(
    '/:aid/items/:iid/correct-text',
    signedInActivity.guard,
    validate('param', itemParam),
    byActivity,
    platformRateLimit('grade', '120/min'),
    validate('json', textKeyBody),
    async (c) => {
      const p = c.req.valid('param');
      return c.json(await setTextKey(c.env, activityOf(c), p.iid, c.req.valid('json'), getAuth(c).userId, requestMeta(c)));
    },
  )
  // SDD §22.58: retroactive corrections. Like grading, allowed on an archived course. The preview writes nothing.
  .post(
    '/:aid/items/:iid/corrections:preview',
    requireAuth(),
    validate('param', itemParam),
    byActivity,
    platformRateLimit('grade', '120/min'),
    validate('json', correctionPreviewBody),
    async (c) => {
      const p = c.req.valid('param');
      c.header('Cache-Control', 'private, no-store');
      return c.json(await previewCorrection(c.env, p.aid, p.iid, c.req.valid('json')));
    },
  )
  .post(
    '/:aid/items/:iid/corrections',
    requireAuth(),
    validate('param', itemParam),
    byActivity,
    platformRateLimit('grade', '120/min'),
    requireIdempotencyKey(),
    validate('json', correctionApplyBody),
    async (c) => {
      const p = c.req.valid('param');
      const res = await applyCorrection(
        c.env,
        p.aid,
        p.iid,
        c.req.valid('json'),
        c.get('idemKey') ?? '',
        getAuth(c).userId,
        requestMeta(c),
      );
      if (res.replayed) c.header(REPLAYED_HEADER, 'true');
      return c.json(res);
    },
  )
  // SDD §22.58.7: a student appeals about one question of their own published paper; the teaching staff answer.
  .post(
    '/:aid/items/:iid/appeals',
    requireAuth(),
    validate('param', itemParam),
    asStudent,
    requireActiveCourse(),
    platformRateLimit('exam-appeal', '10/min'),
    validate('json', appealBody),
    idempotentCreate(),
    async (c) => {
      const p = c.req.valid('param');
      return c.json(await createAppeal(c.env, p.aid, p.iid, getAuth(c).userId, c.req.valid('json')), 201);
    },
  )
  .get('/:aid/appeals', requireAuth(), validate('param', aidParam), byActivity, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listAppeals(c.env, c.req.valid('param').aid));
  })
  .patch(
    '/:aid/appeals/:apid',
    requireAuth(),
    validate('param', appealParam),
    byActivity,
    requireActiveCourse(),
    platformRateLimit('grade', '120/min'),
    validate('json', appealAnswerBody),
    async (c) => {
      const p = c.req.valid('param');
      return c.json(await answerAppeal(c.env, p.aid, p.apid, c.req.valid('json'), getAuth(c).userId, requestMeta(c)));
    },
  )
  .put(
    '/:aid/appeal-settings',
    requireAuth(),
    validate('param', aidParam),
    byActivity,
    requireActiveCourse(),
    platformRateLimit('grade', '120/min'),
    validate('json', appealSettingsBody),
    async (c) => c.json(await setAppeals(c.env, c.req.valid('param').aid, c.req.valid('json').enabled, getAuth(c).userId, requestMeta(c))),
  )
  // Staff get the whole history and the versions; a student their own scores, question by question.
  .get('/:aid/corrections', requireAuth(), validate('param', aidParam), asMember, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const aid = c.req.valid('param').aid;
    return c.json(getCourse(c).role === 'student' ? await myCorrections(c.env, aid, getAuth(c).userId) : await listCorrections(c.env, aid));
  })
  // T-EXAM-06. Staff view shared per course and stats_rev; the activity id is part of the cache route id.
  .get('/:aid/exam-stats', signedInActivity.guard, validate('param', aidParam), byActivity, examStatsCache, async (c) =>
    c.json(await examStats(c.env, activityOf(c))),
  )
  // Item health check (SDD §22.35): per-question quality of the settled run; aggregates only, any activity kind.
  .get('/:aid/item-analysis', signedInActivity.guard, validate('param', aidParam), byActivity, itemAnalysisCache, async (c) =>
    c.json(await itemAnalysis(c.env, activityOf(c))),
  )
  // Answers worth a look (SDD §22.55): names students, so never cached. Computed on request; changes nothing.
  .get('/:aid/answer-patterns', signedInActivity.guard, validate('param', aidParam), byActivity, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await answerPatterns(c.env, activityOf(c)));
  })
  // T-EXAM-09 / S-EXAM-03 (SDD §22.28): the student's App reports leaving the paper and the devices that
  // opened it, only while the exam is open. Batched (weak network) and idempotent per client event id.
  .post(
    '/:aid/monitor-events',
    signedInActivityRow.guard,
    validate('param', aidParam),
    asStudent,
    platformRateLimit('exam-monitor', '60/min'),
    validate('json', monitorEventsBody),
    async (c) => c.json(await recordMonitorEvents(c.env, activityRowOf(c), getAuth(c).userId, c.req.valid('json'))),
  )
  // SDD §22.70: the App's best-effort server copy of a paper in progress (students; the exam open for them). Not a
  // response: it only becomes a submission if the exam settles without the student's own hand-in. The SEB gate
  // (app.ts, /activities/*) applies like to every exam route.
  .put(
    '/:aid/draft',
    requireAuth(),
    validate('param', aidParam),
    asStudent,
    platformRateLimit('exam-draft', '30/min'),
    validate('json', examDraftBody, { limit: 'examDraft' }),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const own = c.get('own');
      const preloaded = own ? ((own() as { id?: string } | null) ?? null) : null;
      return c.json(
        await saveExamDraft(
          c.env,
          getCourse(c).courseId,
          c.req.valid('param').aid,
          getAuth(c).userId,
          c.req.valid('json'),
          preloaded?.id === c.req.valid('param').aid ? (preloaded as Parameters<typeof saveExamDraft>[5]) : undefined,
        ),
      );
    },
  )
  .get('/:aid/draft', requireAuth(), validate('param', aidParam), asStudent, platformRateLimit('exam-draft-read', '10/min'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await readExamDraft(c.env, getCourse(c).courseId, c.req.valid('param').aid, getAuth(c).userId));
  })
  // T-EXAM-14 (SDD §22.32.3): individual extensions and make-up periods of the current run. Staff only; writes need an
  // active course.
  .get('/:aid/windows', signedInWindows.guard, validate('param', aidParam), byActivity, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listWindows(c.env, signedInWindows.of(c)));
  })
  .post(
    '/:aid/windows:bulk',
    signedInActivityRow.guard,
    validate('param', aidParam),
    byActivity,
    requireActiveCourse(),
    platformRateLimit('exam-windows', '60/min'),
    validate('json', examWindowsBulkBody),
    async (c) => c.json(await bulkWindows(c.env, activityRowOf(c), c.req.valid('json'), getAuth(c).userId, requestMeta(c))),
  )
  .put(
    '/:aid/windows/:uid',
    signedInActivityRow.guard,
    validate('param', windowParam),
    byActivity,
    requireActiveCourse(),
    platformRateLimit('exam-windows', '60/min'),
    validate('json', examWindowBody),
    async (c) => {
      const p = c.req.valid('param');
      return c.json(await putWindow(c.env, activityRowOf(c), p.uid, c.req.valid('json'), getAuth(c).userId, requestMeta(c)));
    },
  )
  .delete(
    '/:aid/windows/:uid',
    signedInActivityRow.guard,
    validate('param', windowParam),
    byActivity,
    requireActiveCourse(),
    platformRateLimit('exam-windows', '60/min'),
    noBody(),
    async (c) => {
      const p = c.req.valid('param');
      await deleteWindow(c.env, activityRowOf(c), p.uid, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  // T-EXAM-09: the proctoring log (feed and per-student totals), live or after the exam closed.
  .get('/:aid/monitor', signedInActivityRow.guard, validate('param', aidParam), byActivity, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await monitorView(c.env, activityRowOf(c)));
  });

// A bad id reads nothing here and is refused by `validate` right after.
const signedInTarget = signedInWith((db, userId, c) => {
  const id = ridParam.safeParse(c.req.param()).data;
  return id && gradeTargetRead(db, id.rid, userId);
});
const targetOf = (c: Context<AppEnv>) => signedInTarget.of(c).target;
/** The path names no course: hands `requireCourseRole` the membership that came with the response, as firstRead.ts does for the others. */
const accessOfTarget: MiddlewareHandler<AppEnv> = async (c, next) => {
  const { target, access } = signedInTarget.of(c);
  if (target)
    c.set('first', {
      path: { resource: 'courses', id: target.course_id, seb: false },
      access,
      attendance: null,
      seb: undefined,
      sebExempt: undefined,
    });
  await next();
};

const byTarget = requireCourseRole(STAFF, (c) => targetOf(c)?.course_id ?? null);

export const responseRoutes = new Hono<AppEnv>()
  .get('/:rid/grade', signedInTarget.guard, validate('param', ridParam), accessOfTarget, byTarget, async (c) => {
    const target = targetOf(c);
    if (!target) throw new AppError('common.errNotFound');
    c.header('Cache-Control', 'private, no-store');
    return c.json(await readGrade(c.env, target));
  })
  .patch(
    '/:rid/grade',
    signedInTarget.guard,
    validate('param', ridParam),
    accessOfTarget,
    byTarget,
    platformRateLimit('grade', '120/min'),
    validate('json', gradeBody),
    async (c) => {
      const target = targetOf(c);
      if (!target) throw new AppError('common.errNotFound');
      return c.json(await gradeResponse(c.env, target, c.req.valid('json'), getAuth(c).userId, requestMeta(c)));
    },
  );
