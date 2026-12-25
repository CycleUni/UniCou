/** /api/v1/courses/{cid}/attendance*, /api/v1/attendance/*, /api/v1/attendance-schedules/* (SDD §9.2, attendance). */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { viewerEdgeCache } from '../middleware/cache';
import { getCourse, requireCourseRole, STAFF, requireActiveCourse } from '../middleware/courseRole';
import { REPLAYED_HEADER, requireIdempotencyKey } from '../middleware/idempotency';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import {
  checkInBody,
  createAttendanceBody,
  createScheduleBody,
  patchScheduleBody,
  listQuery,
  sheetListQuery,
  openAttendanceBody,
  patchRecordBody,
  updateAttendanceBody,
} from '../schemas/attendance';
import { params, uuid } from '../schemas/common';
import { z } from 'zod';
import {
  checkIn,
  closeAttendance,
  createAttendance,
  currentCode,
  deleteAttendance,
  deletedAttendanceCourse,
  readRecord,
  restoreAttendance,
  listAttendance,
  listLocations,
  listRecords,
  openAttendance,
  patchRecord,
  readAttendance,
  updateAttendance,
} from '../services/attendance/attendance';
import {
  createSchedule,
  deletedScheduleCourse,
  deleteSchedule,
  listSchedules,
  readSchedule,
  restoreSchedule,
  updateSchedule,
} from '../services/attendance/schedules';
import { rememberAttendanceShowOnHome, resolveAttendanceSettings } from '../services/accounts/prefs';
import { attendanceCsv, attendanceSummary } from '../services/attendance/summary';
import { requestMeta } from './helpers';
import type { Actor } from '../durable-objects/live/protocol';
import type { Context } from 'hono';

const atidParam = z.object({ atid: uuid });
const atidUidParam = z.object({ atid: uuid, uid: uuid });
const byAttendance = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, { resource: 'attendance', id: (c) => c.req.param('atid') });

function actorOf(c: Context<AppEnv>): Actor {
  return { userId: getAuth(c).userId, courseRole: getCourse(c).role, displayName: '' };
}

export const courseAttendanceRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/attendance',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', sheetListQuery),
    async (c) => c.json(await listAttendance(c.env, getCourse(c).courseId, c.req.valid('query'))),
  )
  .post(
    '/:cid/attendance',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('attendance', '30/min'),
    validate('json', createAttendanceBody),
    async (c) => {
      const uid = getAuth(c).userId;
      const body = c.req.valid('json');
      // Left-out settings are the teacher's last choice; given ones become it (one users read, a write only on change).
      const settings = await resolveAttendanceSettings(c.env, uid, body, { remember: body.mode !== 'manual' });
      return c.json(await createAttendance(c.env, getCourse(c).courseId, uid, { ...body, ...settings }, requestMeta(c)), 201);
    },
  )
  .get(
    '/:cid/attendance/summary',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    viewerEdgeCache('attendance-summary'),
    async (c) => c.json(await attendanceSummary(c.env, getCourse(c).courseId)),
  )
  .get('/:cid/attendance-schedules', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) =>
    c.json(await listSchedules(c.env, getCourse(c).courseId)),
  )
  .post(
    '/:cid/attendance-schedules',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('attendance-schedules', '10/min'),
    validate('json', createScheduleBody),
    async (c) => {
      const uid = getAuth(c).userId;
      const body = c.req.valid('json');
      const settings = await resolveAttendanceSettings(c.env, uid, body);
      return c.json(await createSchedule(c.env, getCourse(c).courseId, uid, { ...body, ...settings }, requestMeta(c)), 201);
    },
  )
  .get(
    '/:cid/attendance/export',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('attendance-export', '10/min'),
    async (c) => {
      const cid = getCourse(c).courseId;
      return c.body(await attendanceCsv(c.env, cid, getAuth(c).userId), 200, {
        'Content-Type': 'text/csv; charset=utf-8',
        'Content-Disposition': `attachment; filename="attendance-${cid}.csv"`,
        'Cache-Control': 'private, no-store',
      });
    },
  );

export const attendanceRoutes = new Hono<AppEnv>()
  .get('/:atid', requireAuth(), validate('param', atidParam), byAttendance(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await readAttendance(c.env, c.req.valid('param').atid));
  })
  .patch(
    '/:atid',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance', '30/min'),
    validate('json', updateAttendanceBody),
    async (c) => {
      const body = c.req.valid('json');
      const updated = await updateAttendance(c.env, c.req.valid('param').atid, body);
      // Flipping the switch on a sheet is also the teacher's new default for the next ones, in every course.
      if (body.show_on_home !== undefined) await rememberAttendanceShowOnHome(c.env, getAuth(c).userId, body.show_on_home);
      return c.json(updated);
    },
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
    '/:atid/restore',
    requireAuth(),
    validate('param', atidParam),
    requireCourseRole(STAFF, (c) => deletedAttendanceCourse(c.env, c.req.param('atid') ?? '')),
    platformRateLimit('attendance', '30/min'),
    noBody(),
    async (c) =>
      c.json(await restoreAttendance(c.env, getCourse(c).courseId, c.req.valid('param').atid, getAuth(c).userId, requestMeta(c))),
  )
  .post(
    '/:atid/open',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(STAFF),
    requireActiveCourse(),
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
    return c.json(await listRecords(c.env, getCourse(c).courseId, c.req.valid('param').atid, c.req.valid('query')));
  })
  .get('/:atid/records/:uid', requireAuth(), validate('param', atidUidParam), byAttendance(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const p = c.req.valid('param');
    return c.json(await readRecord(c.env, getCourse(c).courseId, p.atid, p.uid));
  })
  .get('/:atid/locations', requireAuth(), validate('param', atidParam), byAttendance(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listLocations(c.env, getCourse(c).courseId, c.req.valid('param').atid));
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
      const result = await checkIn(
        c.env,
        c.req.valid('param').atid,
        actorOf(c),
        c.req.valid('json'),
        c.get('idemKey') ?? '',
        c.get('first')?.attendance ?? undefined,
        c.get('receivedAt'),
      );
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

const sidParam = z.object({ sid: uuid });

export const attendanceScheduleRoutes = new Hono<AppEnv>()
  .get(
    '/:sid',
    requireAuth(),
    validate('param', sidParam),
    requireCourseRole(STAFF, { resource: 'attendance-schedules', id: (c) => c.req.param('sid') }),
    async (c) => c.json(await readSchedule(c.env, getCourse(c).courseId, c.req.valid('param').sid)),
  )
  .post(
    '/:sid/restore',
    requireAuth(),
    validate('param', sidParam),
    requireCourseRole(STAFF, (c) => deletedScheduleCourse(c.env, c.req.param('sid') ?? '')),
    platformRateLimit('attendance-schedules', '10/min'),
    noBody(),
    async (c) => c.json(await restoreSchedule(c.env, getCourse(c).courseId, c.req.valid('param').sid, getAuth(c).userId, requestMeta(c))),
  )
  .patch(
    '/:sid',
    requireAuth(),
    validate('param', sidParam),
    requireCourseRole(STAFF, { resource: 'attendance-schedules', id: (c) => c.req.param('sid') }),
    requireActiveCourse(),
    platformRateLimit('attendance-schedules', '10/min'),
    validate('json', patchScheduleBody),
    async (c) => {
      const sid = c.req.valid('param').sid;
      return c.json(await updateSchedule(c.env, getCourse(c).courseId, sid, getAuth(c).userId, c.req.valid('json'), requestMeta(c)));
    },
  )
  .delete(
    '/:sid',
    requireAuth(),
    validate('param', sidParam),
    requireCourseRole(STAFF, { resource: 'attendance-schedules', id: (c) => c.req.param('sid') }),
    platformRateLimit('attendance-schedules', '10/min'),
    noBody(),
    async (c) => c.json(await deleteSchedule(c.env, getCourse(c).courseId, c.req.valid('param').sid, getAuth(c).userId, requestMeta(c))),
  );
