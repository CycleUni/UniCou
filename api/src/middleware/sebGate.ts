/**
 * Keeps students out of an exam's content unless the request proves Safe Exam Browser (docs/05-seb-api.md §3).
 *
 * It is one middleware in front of the activity routes, not a hook inside each of them, so the activity routes stay
 * as they are. The settings are read first (one primary-key lookup); only an activity that uses SEB pays for a second
 * sign-in and membership check here. Staff pass untouched. `record` mode lets everyone in and only writes the event.
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getAuth, requireAuth } from './auth';
import { getCourse, MEMBER, requireCourseRole } from './courseRole';
import { activityCourseId } from '../services/courses/membership';
import { evaluateAccess, isExempt, recordBlock } from '../services/seb/gate';
import { launchKeys } from '../services/seb/login';
import { loadSettings } from '../services/seb/settings';

/** What a student reads or writes in an activity: its content, answers, hand-in and own response. */
const PROTECTED = /\/activities\/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})(\/responses|\/submission|\/my-response)?$/i;
const METHOD_OF: Record<string, string> = { '': 'GET', '/responses': 'POST', '/submission': 'POST', '/my-response': 'GET' };

const done = () => Promise.resolve();

export const sebGate = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const m = PROTECTED.exec(c.req.path);
  const activityId = m?.[1];
  if (m === null || activityId === undefined || METHOD_OF[m[2] ?? ''] !== c.req.method) return next();
  const settings = await loadSettings(c.env, activityId);
  if (settings === null || (settings.mode === 'off' && settings.tat.mode === 'off')) return next();

  await requireAuth()(c, done);
  await requireCourseRole(MEMBER, (ctx) => activityCourseId(ctx.env, activityId))(c, done);
  const course = getCourse(c);
  if (course.role !== 'student') return next();
  const userId = getAuth(c).userId;
  if (await isExempt(c.env, activityId, userId)) return next();
  const access = await evaluateAccess(settings, { url: c.req.url, header: (n) => c.req.header(n) }, course.courseId, (fresh) =>
    launchKeys(c.env, settings, userId, fresh),
  );
  if (access.satisfied || access.reason === null) return next();
  const enforced = access.mode === 'required';
  await recordBlock(c.env, { activityId, userId, reason: access.reason, enforced, userAgent: c.req.header('User-Agent') });
  if (!enforced) return next();
  throw new AppError('common.errForbidden', { extra: { reason: access.reason } });
};
