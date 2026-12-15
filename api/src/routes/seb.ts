/**
 * Safe Exam Browser support (docs/05-seb-api.md §4): settings and events for staff, the launch link and the file for
 * students, and the token-authenticated download SEB itself calls. Mounted at /activities and /seb.
 */
import { Hono, type Context } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { pageQuery } from '../lib/cursor';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, MEMBER, requireCourseRole, STAFF } from '../middleware/courseRole';
import { clientIp, platformRateLimit, rateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { browserEventBody } from '../services/seb/browser';
import { sebExemptBody, sebSettingsBody, sebTemplateBody } from '../schemas/seb';
import { clientKind, deviceLabel, uuid } from '../schemas/common';
import { activityCourseId } from '../services/courses/membership';
import {
  configFile,
  configFileByToken,
  deleteTemplate,
  getSettings,
  listEvents,
  putSettings,
  putTemplate,
  recordBrowserEvent,
  setExempt,
  startLaunch,
  startNonce,
  startShortLogin,
  startTatLaunch,
  status,
} from '../services/seb/staff';
import { assertClientAllowed, requestMeta, sessionResponse } from './helpers';
import { exchangeLogin, exchangeShortLogin } from '../services/seb/login';
import { POLICY } from '../lib/policy';

const aidParam = z.object({ aid: uuid });
const userParam = z.object({ aid: uuid, uid: uuid });
const eventsQuery = pageQuery.extend({ user: uuid.optional() });
const tokenParam = z.object({ token: z.string().regex(/^[A-Za-z0-9._-]{20,400}$/) });

const byActivity = (roles: Parameters<typeof requireCourseRole>[0]) =>
  requireCourseRole(roles, (c) => activityCourseId(c.env, c.req.param('aid') ?? ''));
const originOf = (c: Context<AppEnv>) => new URL(c.req.url).origin;
const byIp = (c: Context<AppEnv>) => `ip:${clientIp(c)}`;

function sebFile(c: Context<AppEnv>, bytes: Uint8Array, name: string): Response {
  return c.body(bytes as unknown as ArrayBuffer, 200, {
    'Content-Type': 'application/seb',
    'Content-Disposition': `attachment; filename="${name}.seb"`,
    'Cache-Control': 'private, no-store',
  });
}

export const sebActivityRoutes = new Hono<AppEnv>()
  .get('/:aid/seb/settings', requireAuth(), validate('param', aidParam), byActivity(STAFF), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getSettings(c.env, c.req.valid('param').aid, originOf(c)));
  })
  .put(
    '/:aid/seb/settings',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('seb-settings', '30/min'),
    validate('json', sebSettingsBody),
    async (c) =>
      c.json(await putSettings(c.env, c.req.valid('param').aid, c.req.valid('json'), originOf(c), getAuth(c).userId, requestMeta(c))),
  )
  .put(
    '/:aid/seb/template',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('seb-template', '10/min'),
    validate('json', sebTemplateBody, { limit: 'submission' }),
    async (c) => {
      const b = c.req.valid('json');
      return c.json(await putTemplate(c.env, c.req.valid('param').aid, b.file, b.password, originOf(c), getAuth(c).userId, requestMeta(c)));
    },
  )
  .delete(
    '/:aid/seb/template',
    requireAuth(),
    validate('param', aidParam),
    byActivity(STAFF),
    platformRateLimit('seb-template', '10/min'),
    noBody(),
    async (c) => c.json(await deleteTemplate(c.env, c.req.valid('param').aid, originOf(c), getAuth(c).userId, requestMeta(c))),
  )
  .get(
    '/:aid/seb/config',
    requireAuth(),
    validate('param', aidParam),
    // The class-wide file is for staff to preview and test; students get their own through the launch link.
    byActivity(STAFF),
    platformRateLimit('seb-config', '30/min'),
    async (c) => sebFile(c, await configFile(c.env, c.req.valid('param').aid, originOf(c)), 'exam'),
  )
  .post(
    '/:aid/seb/launch',
    requireAuth(),
    validate('param', aidParam),
    byActivity(['student']),
    platformRateLimit('seb-launch', '10/min'),
    noBody(),
    async (c) => c.json(await startLaunch(c.env, c.req.valid('param').aid, getAuth(c).userId, new URL(c.req.url))),
  )
  .post(
    '/:aid/seb/short-code',
    requireAuth(),
    validate('param', aidParam),
    byActivity(['student']),
    platformRateLimit('seb-launch', '10/min'),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await startShortLogin(c.env, c.req.valid('param').aid, getAuth(c).userId));
    },
  )
  .post(
    '/:aid/take-a-test/launch',
    requireAuth(),
    validate('param', aidParam),
    byActivity(['student']),
    platformRateLimit('tat-launch', '10/min'),
    noBody(),
    async (c) => c.json(await startTatLaunch(c.env, c.req.valid('param').aid, getAuth(c).userId, originOf(c))),
  )
  .post(
    '/:aid/seb/browser-events',
    requireAuth(),
    validate('param', aidParam),
    byActivity(['student']),
    platformRateLimit('seb-browser-event', '120/min'),
    validate('json', browserEventBody),
    async (c) =>
      c.json(
        await recordBrowserEvent(c.env, c.req.valid('param').aid, getAuth(c).userId, c.req.valid('json').kind, c.req.header('user-agent')),
      ),
  )
  .get('/:aid/seb/status', requireAuth(), validate('param', aidParam), byActivity(MEMBER), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(
      await status(
        c.env,
        c.req.valid('param').aid,
        getAuth(c).userId,
        { url: c.req.url, header: (n) => c.req.header(n) },
        getCourse(c).courseId,
        getCourse(c).role !== 'student',
      ),
    );
  })
  .post(
    '/:aid/seb/nonce',
    requireAuth(),
    validate('param', aidParam),
    byActivity(['student']),
    platformRateLimit('seb-nonce', '120/min'),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await startNonce(c.env, c.req.valid('param').aid, getAuth(c).userId));
    },
  )
  .get('/:aid/seb/events', requireAuth(), validate('param', aidParam), byActivity(STAFF), validate('query', eventsQuery), async (c) => {
    const q = c.req.valid('query');
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listEvents(c.env, c.req.valid('param').aid, { userId: q.user, cursor: q.cursor, limit: q.limit }));
  })
  .put(
    '/:aid/seb/exempt/:uid',
    requireAuth(),
    validate('param', userParam),
    byActivity(STAFF),
    platformRateLimit('seb-exempt', '60/min'),
    validate('json', sebExemptBody),
    async (c) => {
      const p = c.req.valid('param');
      return c.json(await setExempt(c.env, p.aid, p.uid, c.req.valid('json').exempt, getAuth(c).userId, requestMeta(c)));
    },
  );

const loginBody = z.object({
  code: z.string().regex(/^[A-Za-z0-9._-]{20,200}$/, 'seb.validation'),
  client: clientKind,
  device_label: deviceLabel,
});
/** A short code as the student typed it (`ABCD-EFGH`; case, spaces and dashes are ignored). */
const shortLoginBody = z.object({
  activity_id: uuid,
  code: z.string().regex(/^[A-Za-z0-9 -]{8,20}$/, 'seb.validation'),
  client: clientKind,
  device_label: deviceLabel,
});

/**
 * What SEB calls when the student opens the `sebs://` link (no cookies, the token is the credential), and the
 * one-time sign-in the exam page inside SEB or Take a Test makes with the code in its start URL or a short code.
 */
export const sebConfigRoutes = new Hono<AppEnv>()
  .get('/config/:token', platformRateLimit('seb-config-token', '120/min'), validate('param', tokenParam), async (c) =>
    sebFile(c, await configFileByToken(c.env, c.req.valid('param').token, originOf(c)), 'exam'),
  )
  .post('/login', rateLimit('login-ip', POLICY.LOGIN_IP_LIMIT, byIp), validate('json', loginBody), async (c) => {
    const body = c.req.valid('json');
    assertClientAllowed(c, body.client);
    const { session, user } = await exchangeLogin(
      c.env,
      { code: body.code, client: body.client, deviceLabel: body.device_label },
      requestMeta(c),
    );
    return sessionResponse(c, session, user);
  })
  .post('/short-login', rateLimit('login-ip', POLICY.LOGIN_IP_LIMIT, byIp), validate('json', shortLoginBody), async (c) => {
    const body = c.req.valid('json');
    assertClientAllowed(c, body.client);
    const { session, user } = await exchangeShortLogin(
      c.env,
      { activityId: body.activity_id, code: body.code, client: body.client, deviceLabel: body.device_label },
      requestMeta(c),
    );
    return sessionResponse(c, session, user);
  });
