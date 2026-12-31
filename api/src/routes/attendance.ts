/** /api/v1/courses/{cid}/attendance*, /api/v1/attendance/*, /api/v1/attendance-schedules/* (SDD §9.2, attendance). */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { viewerEdgeCache } from '../middleware/cache';
import { getCourse, requireCourseRole, STAFF, requireActiveCourse } from '../middleware/courseRole';
import { REPLAYED_HEADER, requireIdempotencyKey } from '../middleware/idempotency';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import {
  bulkRecordsBody,
  bulkUndoBody,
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
import * as z from 'zod';
import {
  attendanceListRead,
  bulkMarkRecords,
  checkIn,
  closeAttendance,
  createAttendance,
  currentCode,
  deleteAttendance,
  deletedAttendanceCourse,
  readRecord,
  recordRead,
  restoreAttendance,
  listLocations,
  listRecords,
  newSheetRead,
  onRosterRead,
  openAttendance,
  patchRecord,
  readAttendance,
  recordsRead,
  undoBulkMark,
  updateAttendance,
} from '../services/attendance/attendance';
import {
  createSchedule,
  deletedScheduleCourse,
  deleteSchedule,
  readSchedule,
  restoreSchedule,
  schedulesRead,
  updateSchedule,
} from '../services/attendance/schedules';
import { attendanceDefaultsRead, rememberAttendanceShowOnHome, resolveAttendanceSettings } from '../services/accounts/prefs';
import { attendanceCsv, attendanceMatrix, attendanceSummary } from '../services/attendance/summary';
import { requestMeta } from './helpers';
import type { Actor } from '../durable-objects/live/protocol';
import type { Context, MiddlewareHandler } from 'hono';
import { liveUnitsRead } from '../services/live/inProgress';

const atidParam = z.object({ atid: uuid });
const atidUidParam = z.object({ atid: uuid, uid: uuid });
const byAttendance = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, { resource: 'attendance', id: (c) => c.req.param('atid') });

function actorOf(c: Context<AppEnv>): Actor {
  return { userId: getAuth(c).userId, courseRole: getCourse(c).role, displayName: '' };
}

/** The sheet the path names, read with the sign-in check. */
const sheetOf = (c: Context<AppEnv>) => c.get('first')?.attendance ?? undefined;

// A query that does not parse is refused by the route's own validation.
const signedInSheets = signedInWith((db, _userId, c) => {
  const q = sheetListQuery.safeParse(c.req.query());
  return q.success ? attendanceListRead(db, c.req.param('cid') ?? '', q.data) : undefined;
});
const signedInRecords = signedInWith((db, _userId, c) => {
  const q = listQuery.safeParse(c.req.query());
  return q.success ? recordsRead(db, c.req.param('atid') ?? '', q.data) : undefined;
});
const signedInRecord = signedInWith((db, _userId, c) => recordRead(db, c.req.param('atid') ?? '', c.req.param('uid') ?? ''));
const signedInOnRoster = signedInWith((db, _userId, c) => onRosterRead(db, c.req.param('atid') ?? '', c.req.param('uid') ?? ''));
const signedInLocations = signedInWith((db, _userId, c) => recordsRead(db, c.req.param('atid') ?? ''));
const signedInSchedules = signedInWith((db, _userId, c) => schedulesRead(db, c.req.param('cid') ?? ''));
const signedInDefaults = signedInWith(attendanceDefaultsRead);
const signedInNewSheet = signedInWith((db, userId, c) => newSheetRead(db, c.req.param('cid') ?? '', userId));
const signedInLiveUnits = signedInWith((db, _userId, c) => liveUnitsRead(db, c.req.param('cid') ?? ''));
/** Opening something does not change stats_rev, but the table says whether anything is in progress: stored apart. */
const matrixCache: MiddlewareHandler<AppEnv> = (c, next) =>
  viewerEdgeCache(signedInLiveUnits.of(c) ? 'attendance-matrix-live' : 'attendance-matrix')(c, next);

export const courseAttendanceRoutes = new Hono<AppEnv>()
  .get(
    '/:cid/attendance',
    signedInSheets.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    validate('query', sheetListQuery),
    (c) => c.json(signedInSheets.of(c)),
  )
  .post(
    '/:cid/attendance',
    signedInNewSheet.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('attendance', '30/min'),
    validate('json', createAttendanceBody),
    async (c) => {
      const uid = getAuth(c).userId;
      const body = c.req.valid('json');
      const { defaults, open } = signedInNewSheet.of(c);
      // Left-out settings are the teacher's last choice; given ones become it (a write only on change).
      const settings = await resolveAttendanceSettings(c.env, uid, defaults, body, { remember: body.mode !== 'manual' });
      return c.json(await createAttendance(c.env, getCourse(c).courseId, uid, { ...body, ...settings }, requestMeta(c), open), 201);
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
  .get(
    '/:cid/attendance/matrix',
    signedInLiveUnits.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    matrixCache,
    async (c) => c.json(await attendanceMatrix(c.env, getCourse(c).courseId)),
  )
  .get('/:cid/attendance-schedules', signedInSchedules.guard, validate('param', params.cid), requireCourseRole(STAFF), (c) =>
    c.json(signedInSchedules.of(c)),
  )
  .post(
    '/:cid/attendance-schedules',
    signedInDefaults.guard,
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('attendance-schedules', '10/min'),
    validate('json', createScheduleBody),
    async (c) => {
      const uid = getAuth(c).userId;
      const body = c.req.valid('json');
      const settings = await resolveAttendanceSettings(c.env, uid, signedInDefaults.of(c), body);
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
      return c.body(await attendanceCsv(c.env, cid, getAuth(c).userId, requestMeta(c)), 200, {
        'Content-Type': 'text/csv; charset=utf-8',
        'Content-Disposition': `attachment; filename="attendance-${cid}.csv"`,
        'Cache-Control': 'private, no-store',
      });
    },
  );

export const attendanceRoutes = new Hono<AppEnv>()
  .get('/:atid', requireAuth(), validate('param', atidParam), byAttendance(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await readAttendance(c.env, c.req.valid('param').atid, sheetOf(c)));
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
      const updated = await updateAttendance(c.env, c.req.valid('param').atid, body, sheetOf(c));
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
      await deleteAttendance(c.env, c.req.valid('param').atid, getAuth(c).userId, requestMeta(c), sheetOf(c));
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
    async (c) => {
      const row = sheetOf(c);
      return c.json(await openAttendance(c.env, c.req.valid('param').atid, c.req.valid('json'), row && { row }));
    },
  )
  .post(
    '/:atid/close',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance', '30/min'),
    noBody(),
    async (c) => c.json(await closeAttendance(c.env, c.req.valid('param').atid, sheetOf(c))),
  )
  .get(
    '/:atid/records',
    signedInRecords.guard,
    validate('param', atidParam),
    byAttendance(STAFF),
    validate('query', listQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await listRecords(c.env, c.req.valid('param').atid, signedInRecords.of(c), c.req.valid('query'), sheetOf(c)));
    },
  )
  .get('/:atid/locations', signedInLocations.guard, validate('param', atidParam), byAttendance(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listLocations(c.env, c.req.valid('param').atid, signedInLocations.of(c), sheetOf(c)));
  })
  .get('/:atid/records/:uid', signedInRecord.guard, validate('param', atidUidParam), byAttendance(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const p = c.req.valid('param');
    return c.json(await readRecord(c.env, p.atid, p.uid, signedInRecord.of(c), sheetOf(c)));
  })
  .post(
    '/:atid/records:bulk',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance', '30/min'),
    validate('json', bulkRecordsBody),
    async (c) => c.json(await bulkMarkRecords(c.env, c.req.valid('param').atid, getAuth(c).userId, requestMeta(c), sheetOf(c))),
  )
  .post(
    '/:atid/records:bulk-undo',
    requireAuth(),
    validate('param', atidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance', '30/min'),
    validate('json', bulkUndoBody),
    async (c) => {
      const { records } = c.req.valid('json');
      return c.json(await undoBulkMark(c.env, c.req.valid('param').atid, getAuth(c).userId, records, requestMeta(c), sheetOf(c)));
    },
  )
  .patch(
    '/:atid/records/:uid',
    signedInOnRoster.guard,
    validate('param', atidUidParam),
    byAttendance(STAFF),
    platformRateLimit('attendance-records', '120/min'),
    validate('json', patchRecordBody),
    async (c) => {
      const p = c.req.valid('param');
      return c.json(
        await patchRecord(c.env, p.atid, p.uid, actorOf(c), c.req.valid('json'), requestMeta(c), signedInOnRoster.of(c), sheetOf(c)),
      );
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
        sheetOf(c),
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
      return c.json(await currentCode(c.env, c.req.valid('param').atid, sheetOf(c)));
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
