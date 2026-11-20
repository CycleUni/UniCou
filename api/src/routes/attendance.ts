/** /api/v1/courses/{cid}/attendance*, /api/v1/attendance/* (SDD §9.2 點名). Schedules arrive with T-ATT-09 (v1.1). */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { viewerEdgeCache } from '../middleware/cache';
import { getCourse, requireCourseRole, STAFF } from '../middleware/courseRole';
import { REPLAYED_HEADER, requireIdempotencyKey } from '../middleware/idempotency';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import {
  checkInBody,
  createAttendanceBody,
  listQuery,
  openAttendanceBody,
  patchRecordBody,
  updateAttendanceBody,
} from '../schemas/attendance';
import { params, uuid } from '../schemas/common';
import { z } from 'zod';
import {
  attendanceCourseId,
  checkIn,
  closeAttendance,
  createAttendance,
  currentCode,
  deleteAttendance,
  listAttendance,
  listRecords,
  openAttendance,
  patchRecord,
  updateAttendance,
} from '../services/attendance/attendance';
import { attendanceCsv, attendanceSummary } from '../services/attendance/summary';
import { requestMeta } from './helpers';
import type { Actor } from '../durable-objects/live/protocol';
import type { Context } from 'hono';

const atidParam = z.object({ atid: uuid });
const atidUidParam = z.object({ atid: uuid, uid: uuid });
const byAttendance = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, (c) => attendanceCourseId(c.env, c.req.param('atid') ?? ''));

function actorOf(c: Context<AppEnv>): Actor {
  return { userId: getAuth(c).userId, courseRole: getCourse(c).role, displayName: '' };
}

export const courseAttendanceRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/attendance',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', listQuery),
    async (c) => c.json(await listAttendance(c.env, getCourse(c).courseId, c.req.valid('query'))),
  )
  .post(
    '/:cid/attendance',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('attendance', '30/min'),
    validate('json', createAttendanceBody),
    async (c) => c.json(await createAttendance(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201),
  )
  .get(
    '/:cid/attendance/summary',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    viewerEdgeCache('attendance-summary'),
    async (c) => c.json(await attendanceSummary(c.env, getCourse(c).courseId)),
  )
  .get(
    '/:cid/attendance/export',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('attendance-export', '10/min'),
    async (c) => {
      const cid = getCourse(c).courseId;
      return c.body(await attendanceCsv(c.env, cid), 200, {
        'Content-Type': 'text/csv; charset=utf-8',
        'Content-Disposition': `attachment; filename="attendance-${cid}.csv"`,
        'Cache-Control': 'private, no-store',
      });
    },
  );

export const attendanceRoutes = new Hono<AppEnv>()
  .patch(
    '/:atid',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance', '30/min'),
    validate('json', updateAttendanceBody),
    async (c) => c.json(await updateAttendance(c.env, c.req.valid('param').atid, c.req.valid('json'))),
  )
  .delete(
    '/:atid',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance', '30/min'),
    noBody(),
    async (c) => {
      await deleteAttendance(c.env, c.req.valid('param').atid, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .post(
    '/:atid/open',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance', '30/min'),
    validate('json', openAttendanceBody, { optional: true }),
    async (c) => c.json(await openAttendance(c.env, c.req.valid('param').atid, c.req.valid('json'))),
  )
  .post(
    '/:atid/close',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance', '30/min'),
    noBody(),
    async (c) => c.json(await closeAttendance(c.env, c.req.valid('param').atid)),
  )
  .get('/:atid/records', requireAuth(), validate('param', atidParam), byAttendance(STAFF), validate('query', listQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listRecords(c.env, c.req.valid('param').atid, c.req.valid('query')));
  })
  .patch(
    '/:atid/records/:uid',
    requireAuth(),
    validate('param', atidUidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance-records', '120/min'),
    validate('json', patchRecordBody),
    async (c) => {
      const p = c.req.valid('param');
      return c.json(await patchRecord(c.env, p.atid, p.uid, actorOf(c), c.req.valid('json'), requestMeta(c)));
    },
  )
  .post(
    '/:atid/check-in',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(['student']),
    platformRateLimit('check-in', '10/min'),
    requireIdempotencyKey(),
    validate('json', checkInBody, { optional: true }),
    async (c) => {
      const result = await checkIn(c.env, c.req.valid('param').atid, actorOf(c), c.req.valid('json'), c.get('idemKey') ?? '');
      if (result.replayed) c.header(REPLAYED_HEADER, 'true');
      const { replayed: _r, ...body } = result;
      return c.json(body);
    },
  )
  .get(
    '/:atid/code',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance-code', '30/min'),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await currentCode(c.env, c.req.valid('param').atid));
    },
  );
