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
import { wakeJobsLater } from '../lib/jobAlarm';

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

export const jobsWake = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  await next();
  // Off the response path (waitUntil inside wakeJobsLater); a lost wake is reconciled hourly.
  if (c.res.status < 400) wakeJobsLater(c.env);
};
