/** /api/v1/courses/{cid}/tas (T-AUTH-02, D-11) and /teachers, /staff (SDD §22.14). Teachers (course_role owner) only. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, requireCourseRole } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { addTaBody, addTeacherBody } from '../schemas/roster';
import { addTa, listTas, removeTa } from '../services/roster/tas';
import { addTeacher, listStaff, removeTeacher } from '../services/roster/teachers';
import { requestMeta } from './helpers';

const owner = () => requireCourseRole(['owner']);

export const taRoutes = new Hono<AppEnv>()
  .get('/:cid/tas', requireAuth(), validate('param', params.cid), owner(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listTas(c.env, getCourse(c).courseId));
  })

  .post(
    '/:cid/tas',
    requireAuth(),
    validate('param', params.cid),
    owner(),
    platformRateLimit('tas', '10/min'),
    validate('json', addTaBody),
    async (c) => {
      const result = await addTa(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c));
      return c.json(result, result.already_member ? 200 : 201);
    },
  )

  .delete(
    '/:cid/tas/:uid',
    requireAuth(),
    validate('param', params.cidUid),
    owner(),
    platformRateLimit('tas', '10/min'),
    noBody(),
    async (c) => {
      await removeTa(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('param').uid, requestMeta(c));
      return c.body(null, 204);
    },
  )

  // Every teacher and TA with their level (primary / teacher / ta); any staff member may read it.
  .get('/:cid/staff', requireAuth(), validate('param', params.cid), requireCourseRole(['owner', 'ta']), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listStaff(c.env, getCourse(c).courseId));
  })

  .post(
    '/:cid/teachers',
    requireAuth(),
    validate('param', params.cid),
    owner(),
    platformRateLimit('tas', '10/min'),
    validate('json', addTeacherBody),
    async (c) => {
      const result = await addTeacher(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json').email, requestMeta(c));
      return c.json(result, result.already_member ? 200 : 201);
    },
  )

  .delete(
    '/:cid/teachers/:uid',
    requireAuth(),
    validate('param', params.cidUid),
    owner(),
    platformRateLimit('tas', '10/min'),
    noBody(),
    async (c) => {
      const course = getCourse(c);
      await removeTeacher(
        c.env,
        course.courseId,
        { id: getAuth(c).userId, primary: course.primary },
        c.req.valid('param').uid,
        requestMeta(c),
      );
      return c.body(null, 204);
    },
  );
