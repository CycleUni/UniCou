/**
 * Weighted course grade (coursework grade, T-GRD-08, SDD §22.19).
 *   GET|PUT /courses/{cid}/grade-scheme   staff: weights, attendance credit rules, student visibility
 *   GET     /courses/{cid}/grades         staff: one row per student by seat, cursor-paged
 *   GET     /courses/{cid}/me/grade       course students, only when the course shows it (403 grades.errHidden)
 * Not edge-cached: exam grading, homework and peer reviews change grades without bumping stats_rev.
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { pageQuery } from '../lib/cursor';
import { getAuth, signedInWith } from '../middleware/auth';
import { getCourse, requireActiveCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { putGradeSchemeBody } from '../schemas/grades';
import { gradePageFrom, gradePageRead, myGrade, myGradeStart, putScheme, schemeRead } from '../services/grades/grades';
import { requestMeta } from './helpers';

// Sent with the sign-in check (a bad id reads nothing and is refused by `validate` right after); used once the course role is checked.
const signedInScheme = signedInWith((db, _userId, c) => {
  const id = params.cid.safeParse(c.req.param()).data;
  return id && schemeRead(db, id.cid);
});
const signedInGrades = signedInWith((db, _userId, c) => {
  const id = params.cid.safeParse(c.req.param()).data;
  const q = pageQuery.safeParse(c.req.query()).data;
  return id && q && gradePageRead(db, id.cid, q);
});
const signedInMyGrade = signedInWith((db, userId, c) => {
  const id = params.cid.safeParse(c.req.param()).data;
  return id && myGradeStart(db, id.cid, userId);
});

export const gradeRoutes = new Hono<AppEnv>()
  .get('/:cid/grade-scheme', signedInScheme.guard, validate('param', params.cid), requireCourseRole(STAFF), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInScheme.of(c));
  })

  .put(
    '/:cid/grade-scheme',
    signedInScheme.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('course-update', '60/min'),
    validate('json', putGradeSchemeBody),
    async (c) =>
      c.json(await putScheme(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), signedInScheme.of(c), requestMeta(c))),
  )

  .get('/:cid/grades', signedInGrades.guard, validate('param', params.cid), requireCourseRole(STAFF), validate('query', pageQuery), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(gradePageFrom(signedInGrades.of(c)));
  })

  .get('/:cid/me/grade', signedInMyGrade.guard, validate('param', params.cid), requireCourseRole(['student']), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await myGrade(c.env, getCourse(c).courseId, getAuth(c).userId, signedInMyGrade.of(c)));
  });
