/**
 * Spaced review of missed questions (P1-4, SDD §22.52). Everything under /me/ is the caller's own.
 *  - GET  /me/review/queue          what is due now, without answer keys
 *  - GET  /me/review/book           every question in the book, with the original answer and the key
 *  - POST /me/review/items/{iid}    answer one due question → feedback and the next date
 *  - GET/PUT /me/study-reminder     the one daily reminder: on/off and the hour
 *  - GET  /me/study-plan(.ics)      exam countdown and suggested review sessions (§22.52.3)
 *  - POST/DELETE /me/study-exams    the student's own exam dates
 *  - GET  /courses/{cid}/review-hotspots   staff: the questions the class missed most
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { reminderBody, reviewAnswerBody, reviewQuery, studyExamBody } from '../schemas/review';
import { reminderJson, reminderRead, saveReminder } from '../services/learning/reminders';
import { answerReview, courseHotspots, reviewBook, reviewEntriesRead, reviewItemRead, reviewQueue } from '../services/learning/review';
import { addStudyExam, deleteStudyExam, planRead, studyPlan, studyPlanCalendar } from '../services/learning/studyPlan';

// Each page's first read goes with the sign-in check. A bad query or id reads nothing here and is refused by `validate` right after.
const signedInEntries = signedInWith((db, userId, c) => {
  const q = reviewQuery.safeParse(c.req.query()).data;
  return q && reviewEntriesRead(db, userId, { courseId: q.course_id });
});
const signedInItem = signedInWith((db, userId, c) => {
  const id = params.iid.safeParse(c.req.param()).data;
  return id && reviewItemRead(db, userId, id.iid);
});
const signedInPlan = signedInWith(planRead);
const signedInReminder = signedInWith(reminderRead);

export const meReviewRoutes = new Hono<AppEnv>()
  .get('/review/queue', signedInEntries.guard, validate('query', reviewQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await reviewQueue(c.env, signedInEntries.of(c)));
  })
  .get('/review/book', signedInEntries.guard, validate('query', reviewQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await reviewBook(c.env, signedInEntries.of(c)));
  })
  .post(
    '/review/items/:iid',
    signedInItem.guard,
    platformRateLimit('review-answer', '120/min'),
    validate('param', params.iid),
    validate('json', reviewAnswerBody),
    async (c) =>
      c.json(await answerReview(c.env, getAuth(c).userId, c.req.valid('param').iid, c.req.valid('json').options, signedInItem.of(c))),
  )
  .get('/study-plan', signedInPlan.guard, async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await studyPlan(c.env, getAuth(c).userId, getAuth(c).locale, signedInPlan.of(c)));
  })
  .get('/study-plan.ics', signedInPlan.guard, platformRateLimit('study-plan-ics', '30/min'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    c.header('Content-Type', 'text/calendar; charset=utf-8');
    c.header('Content-Disposition', 'attachment; filename="unicou-study-plan.ics"');
    return c.body(await studyPlanCalendar(c.env, getAuth(c).userId, getAuth(c).locale, signedInPlan.of(c)));
  })
  .post('/study-exams', requireAuth(), platformRateLimit('study-exams', '30/min'), validate('json', studyExamBody), async (c) =>
    c.json(await addStudyExam(c.env, getAuth(c).userId, c.req.valid('json')), 201),
  )
  .delete(
    '/study-exams/:iid',
    requireAuth(),
    platformRateLimit('study-exams', '30/min'),
    validate('param', params.iid),
    noBody(),
    async (c) => {
      await deleteStudyExam(c.env, getAuth(c).userId, c.req.valid('param').iid);
      return c.body(null, 204);
    },
  )
  .get('/study-reminder', signedInReminder.guard, (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(reminderJson(signedInReminder.of(c)));
  })
  .put(
    '/study-reminder',
    signedInReminder.guard,
    platformRateLimit('study-reminder', '30/min'),
    validate('json', reminderBody),
    async (c) => c.json(await saveReminder(c.env, getAuth(c).userId, c.req.valid('json'), signedInReminder.of(c))),
  );

export const courseReviewRoutes = new Hono<AppEnv>().get(
  '/:cid/review-hotspots',
  requireAuth(),
  validate('param', params.cid),
  requireCourseRole(STAFF),
  async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await courseHotspots(c.env, getCourse(c).courseId));
  },
);
