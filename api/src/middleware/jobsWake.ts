/**
 * Wakes the JobAlarm (durable-objects/JobAlarm.ts) after a teacher write that gives the time-driven jobs new work without
 * a CourseLive call (those wake from services/live/liveClient.ts): a schedule, a make-up window, a course teardown that
 * may have failed. It sits in front of the routes, so the services stay as they are; a route that writes such data and is
 * missing here delays its job until the hourly reconcile, so test/jobs/jobAlarm.test.ts checks this list against the app.
 *
 * Only successful responses wake, after the handler: one DO request, and one row written only when it moves the alarm earlier.
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { wakeHourlyLater, wakeJobsLater } from '../lib/jobAlarm';

/** [method, path under API_PREFIX], as the routes register them. */
export const JOB_WAKE_ROUTES: readonly (readonly ['POST' | 'PUT' | 'PATCH' | 'DELETE', string])[] = [
  // Scheduled attendance (sheets made from a schedule).
  ['POST', '/courses/:cid/attendance-schedules'],
  ['PATCH', '/attendance-schedules/:sid'],
  // Scheduled play.
  ['PUT', '/activities/:aid/schedule'],
  // Make-up periods (T-EXAM-14).
  ['POST', '/activities/:aid/windows:bulk'],
  ['PUT', '/activities/:aid/windows/:uid'],
  // A teardown that fails leaves open units in a gone course: the sweeper retries it every due minute.
  ['DELETE', '/courses/:cid'],
  ['POST', '/courses/:cid/archive'],
];

/**
 * Writes that can make work for the hourly jobs (jobs/hourly.ts): deadlines and who is in class, study reminders, roster syncs.
 * PATCH /me is not here: only its notification switches can, so updateProfile (services/accounts/profile.ts) wakes for those.
 */
export const HOURLY_WORK_ROUTES: readonly (readonly ['POST' | 'PUT' | 'PATCH' | 'DELETE', string])[] = [
  ['POST', '/courses/:cid/assignments'],
  ['PATCH', '/assignments/:hid'],
  ['POST', '/assignments/:hid/restore'],
  ['POST', '/courses/join'],
  ['PUT', '/me/study-reminder'],
  ['PUT', '/admin/schools/:schoolId/roster-source'],
];

export const hourlyWork = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  await next();
  if (c.res.status < 400) wakeHourlyLater(c.env);
};

export const jobsWake = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  await next();
  // Off the response path (waitUntil inside wakeJobsLater); a wake that failed is noted in KV and reconciled at the next hour (lib/jobAlarm.ts).
  if (c.res.status < 400) wakeJobsLater(c.env);
};
