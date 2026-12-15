/**
 * Keeps students out of an exam's content unless the request proves Safe Exam Browser (docs/05-seb-api.md §3).
 *
 * It is one middleware in front of the activity routes, not a hook inside each of them, so the activity routes stay
 * as they are. The settings are read first (one primary-key lookup); only an activity that uses SEB pays for a second
 * sign-in and membership check here. Staff pass untouched. Who else passes is decided in services/seb/access.ts, which
 * the other ways to the content (picture downloads, public play, the live channel) share.
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from './auth';
import { getCourse, MEMBER, requireCourseRole } from './courseRole';
import { activityCourseId } from '../services/courses/membership';
import { assertSebAccess } from '../services/seb/access';
import { loadSettings } from '../services/seb/settings';

/** What a student reads or writes in an activity: its content, answers, hand-in and own response. */
const PROTECTED = /\/activities\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(\/responses|\/submission|\/my-response)?$/i;
const METHOD_OF: Record<string, string> = { '': 'GET', '/responses': 'POST', '/submission': 'POST', '/my-response': 'GET' };

const done = () => Promise.resolve();

export const sebGate = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const m = PROTECTED.exec(c.req.path);
  const activityId = m?.[1];
  // HEAD is answered by the GET handlers, so it is checked like GET.
  const method = c.req.method === 'HEAD' ? 'GET' : c.req.method;
  if (m === null || activityId === undefined || METHOD_OF[m[2] ?? ''] !== method) return next();
  const settings = await loadSettings(c.env, activityId);
  if (settings === null || (settings.mode === 'off' && settings.tat.mode === 'off')) return next();

  await requireAuth()(c, done);
  await requireCourseRole(MEMBER, (ctx) => activityCourseId(ctx.env, activityId))(c, done);
  const course = getCourse(c);
  if (course.role !== 'student') return next();
  const headers = await assertSebAccess(c.env, settings, getAuth(c).userId, course.courseId, {
    url: c.req.url,
    header: (n) => c.req.header(n),
  });
  await next();
  for (const [k, v] of Object.entries(headers)) c.res.headers.set(k, v);
};
