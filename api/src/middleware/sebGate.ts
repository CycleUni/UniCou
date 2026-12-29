/**
 * Keeps students out of an exam's content unless the request proves Safe Exam Browser (docs/05-seb-api.md §3).
 *
 * It is one middleware in front of the activity routes, not a hook inside each of them, so the activity routes stay
 * as they are. It asks for the sign-in itself; the settings and the membership come in that same statement. Staff pass
 * untouched. Who else passes is decided in services/seb/access.ts, which the other ways to the content (picture
 * downloads, public play, the live channel) share.
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from './auth';
import { getCourse, MEMBER, requireCourseRole } from './courseRole';
import { assertSebAccess } from '../services/seb/access';
import { loadSettings } from '../services/seb/settings';
import type { OwnRead } from '../services/accounts/users';
import { activityRowRead, viewedRead } from '../services/activities/activities';
import { myResponseRead } from '../services/activities/live';
import { handInRead } from '../services/activities/operations';
import { protectedActivity } from './firstRead';

const done = () => Promise.resolve();

/**
 * What the route reads first, by the path's end (routes/activities.ts): it rides the sign-in made here, as the route's own guard then
 * finds that done and cannot add one. The route uses it only after everything it checks.
 */
const ridingRead = (method: string, path: string, activityId: string): OwnRead | undefined => {
  if (path.endsWith('/submission')) return (db) => handInRead(db, activityId);
  if (path.endsWith('/my-response')) return (db, userId) => myResponseRead(db, activityId, userId);
  if (method === 'PUT' && path.endsWith('/draft')) return (db) => activityRowRead(db, activityId);
  if (path.endsWith(activityId)) return (db, userId) => viewedRead(db, activityId, userId);
  return undefined;
};

export const sebGate = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const activityId = protectedActivity(c.req.method, c.req.path);
  if (activityId === null) return next();
  // The settings come with the sign-in check (middleware/firstRead.ts), which the route's own guard then finds done.
  const own = ridingRead(c.req.method, c.req.path, activityId);
  await requireAuth(own ? { own } : {})(c, done);
  const first = c.get('first');
  const read = first?.seb;
  const settings = read === undefined ? await loadSettings(c.env, activityId) : read;
  if (settings === null || (settings.mode === 'off' && settings.tat.mode === 'off')) return next();

  await requireCourseRole(MEMBER, { resource: 'activities', id: () => activityId })(c, done);
  const course = getCourse(c);
  if (course.role !== 'student') return next();
  const headers = await assertSebAccess(
    c.env,
    settings,
    getAuth(c).userId,
    course.courseId,
    { url: c.req.url, header: (n) => c.req.header(n) },
    first?.sebExempt,
  );
  await next();
  for (const [k, v] of Object.entries(headers)) c.res.headers.set(k, v);
};
