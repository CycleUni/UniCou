/**
 * Scored exams (M5-B06; SDD §9.2 EXAM): manual grading (T-EXAM-05) and exam statistics (T-EXAM-06).
 * Creation, play and whole-paper hand-in reuse /courses/{cid}/activities, /activities/{aid}/open and
 * /activities/{aid}/submission. Mounted at /activities and /responses.
 */
import { Hono, type Context, type MiddlewareHandler } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { viewerEdgeCache } from '../middleware/cache';
import { getCourse, MEMBER, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { REPLAYED_HEADER, requireIdempotencyKey } from '../middleware/idempotency';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { AppError } from '../lib/errors';
import { bulkGradesBody, examDraftBody, gradeBody, textKeyBody } from '../schemas/activities';
import { uuid } from '../schemas/common';
import { correctionApplyBody, correctionPreviewBody } from '../schemas/corrections';
import { monitorEventsBody } from '../schemas/monitor';
import { examWindowBody, examWindowsBulkBody, windowParam } from '../schemas/examWindows';
import { APP_HEADER } from '../services/exams/appVersion';
import { bulkWindows, deleteWindow, listWindows, putWindow } from '../services/exams/windows';
import { getActivityRow } from '../services/activities/activities';
import { activityCourseId } from '../services/courses/membership';
import { setTextKey } from '../services/exams/answerKey';
import { readExamDraft, saveExamDraft } from '../services/exams/draft';
import { answerPatterns } from '../services/exams/answerPatterns';
import { applyCorrection, listCorrections, myCorrections, previewCorrection } from '../services/exams/corrections';
import { bulkGrade, gradeResponse, responseCourseId } from '../services/exams/grading';
import { monitorView, recordMonitorEvents } from '../services/exams/monitor';
import { examStats } from '../services/exams/stats';
import { itemAnalysis } from '../services/stats/itemAnalysis';
import { requestMeta } from './helpers';

const aidParam = z.object({ aid: uuid });
const ridParam = z.object({ rid: uuid });
const itemParam = z.object({ aid: uuid, iid: uuid });
const examStatsCache: MiddlewareHandler<AppEnv> = (c, next) => viewerEdgeCache(`exam-stats/${c.req.param('aid') ?? ''}`)(c, next);
const itemAnalysisCache: MiddlewareHandler<AppEnv> = (c, next) => viewerEdgeCache(`item-analysis/${c.req.param('aid') ?? ''}`)(c, next);
const byActivity = requireCourseRole(STAFF, (c) => activityCourseId(c.env, c.req.param('aid') ?? ''));
const asStudent = requireCourseRole(['student'], (c) => activityCourseId(c.env, c.req.param('aid') ?? ''));
const asMember = requireCourseRole(MEMBER, (c) => activityCourseId(c.env, c.req.param('aid') ?? ''));

async function activityRow(c: Context<AppEnv>) {
  const r = await getActivityRow(c.env, c.req.param('aid') ?? '');
  if (r === null) throw new AppError('common.errNotFound');
  return r;
}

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
    requireAuth(),
    validate('param', itemParam),
    byActivity,
    platformRateLimit('grade', '120/min'),
    validate('json', textKeyBody),
    async (c) => {
      const p = c.req.valid('param');
      return c.json(await setTextKey(c.env, p.aid, p.iid, c.req.valid('json'), getAuth(c).userId, requestMeta(c)));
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
  // Staff get the whole history; a student only their own scores' changes.
  .get('/:aid/corrections', requireAuth(), validate('param', aidParam), asMember, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const aid = c.req.valid('param').aid;
    return c.json(getCourse(c).role === 'student' ? await myCorrections(c.env, aid, getAuth(c).userId) : await listCorrections(c.env, aid));
  })
  // T-EXAM-06. Staff view shared per course and stats_rev; the activity id is part of the cache route id.
  .get('/:aid/exam-stats', requireAuth(), validate('param', aidParam), byActivity, examStatsCache, async (c) =>
    c.json(await examStats(c.env, c.req.valid('param').aid)),
  )
  // Item health check (SDD §22.35): per-question quality of the settled run; aggregates only, any activity kind.
  .get('/:aid/item-analysis', requireAuth(), validate('param', aidParam), byActivity, itemAnalysisCache, async (c) =>
    c.json(await itemAnalysis(c.env, c.req.valid('param').aid)),
  )
  // Answers worth a look (SDD §22.55): names students, so never cached. Computed on request; changes nothing.
  .get('/:aid/answer-patterns', requireAuth(), validate('param', aidParam), byActivity, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await answerPatterns(c.env, c.req.valid('param').aid));
  })
  // T-EXAM-09 / S-EXAM-03 (SDD §22.28): the student's App reports leaving the paper and the devices that
  // opened it, only while the exam is open. Batched (weak network) and idempotent per client event id.
  .post(
    '/:aid/monitor-events',
    requireAuth(),
    validate('param', aidParam),
    asStudent,
    platformRateLimit('exam-monitor', '60/min'),
    validate('json', monitorEventsBody),
    async (c) =>
      c.json(
        await recordMonitorEvents(c.env, await activityRow(c), getAuth(c).userId, c.req.valid('json'), c.req.header(APP_HEADER) ?? null),
      ),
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
      return c.json(await saveExamDraft(c.env, getCourse(c).courseId, c.req.valid('param').aid, getAuth(c).userId, c.req.valid('json')));
    },
  )
  .get('/:aid/draft', requireAuth(), validate('param', aidParam), asStudent, platformRateLimit('exam-draft-read', '10/min'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await readExamDraft(c.env, getCourse(c).courseId, c.req.valid('param').aid, getAuth(c).userId));
  })
  // T-EXAM-14 (SDD §22.32.3): individual extensions and make-up periods of the current run. Staff only; writes need an
  // active course.
  .get('/:aid/windows', requireAuth(), validate('param', aidParam), byActivity, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listWindows(c.env, c.req.valid('param').aid));
  })
  .post(
    '/:aid/windows:bulk',
    requireAuth(),
    validate('param', aidParam),
    byActivity,
    requireActiveCourse(),
    platformRateLimit('exam-windows', '60/min'),
    validate('json', examWindowsBulkBody),
    async (c) => c.json(await bulkWindows(c.env, c.req.valid('param').aid, c.req.valid('json'), getAuth(c).userId, requestMeta(c))),
  )
  .put(
    '/:aid/windows/:uid',
    requireAuth(),
    validate('param', windowParam),
    byActivity,
    requireActiveCourse(),
    platformRateLimit('exam-windows', '60/min'),
    validate('json', examWindowBody),
    async (c) => {
      const p = c.req.valid('param');
      return c.json(await putWindow(c.env, p.aid, p.uid, c.req.valid('json'), getAuth(c).userId, requestMeta(c)));
    },
  )
  .delete(
    '/:aid/windows/:uid',
    requireAuth(),
    validate('param', windowParam),
    byActivity,
    requireActiveCourse(),
    platformRateLimit('exam-windows', '60/min'),
    noBody(),
    async (c) => {
      const p = c.req.valid('param');
      await deleteWindow(c.env, p.aid, p.uid, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  // T-EXAM-09: the proctoring log (feed and per-student totals), live or after the exam closed.
  .get('/:aid/monitor', requireAuth(), validate('param', aidParam), byActivity, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await monitorView(c.env, await activityRow(c)));
  });

export const responseRoutes = new Hono<AppEnv>().patch(
  '/:rid/grade',
  requireAuth(),
  validate('param', ridParam),
  requireCourseRole(STAFF, (c) => responseCourseId(c.env, c.req.param('rid') ?? '')),
  platformRateLimit('grade', '120/min'),
  validate('json', gradeBody),
  async (c) => c.json(await gradeResponse(c.env, c.req.valid('param').rid, c.req.valid('json'), getAuth(c).userId, requestMeta(c))),
);
