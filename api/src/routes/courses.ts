/** /api/v1/courses, /api/v1/folders (SDD §9.2 課程). */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, requireGlobalRole } from '../middleware/auth';
import { getCourse, MEMBER, requireCourseRole, STAFF } from '../middleware/courseRole';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { createCourseBody, createFolderBody, joinBody, updateCourseBody, updateFolderBody } from '../schemas/courses';
import {
  createCourse,
  createFolder,
  deleteFolder,
  disableJoinCode,
  getCourseDetail,
  joinByCode,
  listFolders,
  listMyCourses,
  resetJoinCode,
  updateCourse,
  updateFolder,
} from '../services/courses/courses';
import { folderCourseId } from '../services/courses/membership';
import { requestMeta } from './helpers';

const folderCourse = requireCourseRole(STAFF, (c) => folderCourseId(c.env, c.req.param('fid') ?? ''));

export const courseRoutes = new Hono<AppEnv>()
  .get('/', requireAuth(), async (c) => c.json({ results: await listMyCourses(c.env, getAuth(c).userId) }))

  .post(
    '/',
    requireAuth(),
    requireGlobalRole('teacher'),
    platformRateLimit('course-create', '30/min'),
    validate('json', createCourseBody),
    async (c) => c.json(await createCourse(c.env, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201),
  )

  .post('/join', requireAuth(), platformRateLimit('join', '10/min'), validate('json', joinBody), async (c) => {
    const auth = getAuth(c);
    const result = await joinByCode(c.env, { id: auth.userId, role: auth.role }, c.req.valid('json').code);
    return c.json(result, result.already_member ? 200 : 201);
  })

  .get('/:cid', requireAuth(), validate('param', params.cid), requireCourseRole(MEMBER), async (c) => {
    const course = getCourse(c);
    return c.json(await getCourseDetail(c.env, course.courseId, course.role));
  })

  .patch(
    '/:cid',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('course-update', '60/min'),
    validate('json', updateCourseBody),
    async (c) => {
      const course = getCourse(c);
      return c.json(await updateCourse(c.env, course.courseId, course.role, c.req.valid('json')));
    },
  )

  .post(
    '/:cid/join-code',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('join-code', '10/min'),
    noBody(),
    async (c) => c.json(await resetJoinCode(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c))),
  )

  .delete(
    '/:cid/join-code',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('join-code', '10/min'),
    noBody(),
    async (c) => {
      await disableJoinCode(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )

  .get('/:cid/folders', requireAuth(), validate('param', params.cid), requireCourseRole(MEMBER), async (c) =>
    c.json({ results: await listFolders(c.env, getCourse(c).courseId) }),
  )

  .post(
    '/:cid/folders',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('folders', '60/min'),
    validate('json', createFolderBody),
    async (c) => c.json(await createFolder(c.env, getCourse(c).courseId, c.req.valid('json')), 201),
  );

export const folderRoutes = new Hono<AppEnv>()
  .patch(
    '/:fid',
    requireAuth(),
    validate('param', params.fid),
    folderCourse,
    platformRateLimit('folders', '60/min'),
    validate('json', updateFolderBody),
    async (c) => c.json(await updateFolder(c.env, c.req.valid('param').fid, c.req.valid('json'))),
  )
  .delete(
    '/:fid',
    requireAuth(),
    validate('param', params.fid),
    folderCourse,
    platformRateLimit('folders', '60/min'),
    noBody(),
    async (c) => {
      await deleteFolder(c.env, c.req.valid('param').fid);
      return c.body(null, 204);
    },
  );
