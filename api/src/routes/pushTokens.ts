/** /api/v1/me/push-tokens/{token} (SDD §9.2, accounts; C-FBK-01). iOS, Android and the Web App (FCM web, a browser or an installed PWA). */
import { Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { knownDeviceRead, registerDeviceToken, unregisterDeviceToken } from '../services/notify/deviceTokens';

/** FCM registration tokens: URL-safe characters plus ':' (path segment, so no '/'). */
const tokenParam = z.object({
  token: z.string().regex(/^[A-Za-z0-9_:.-]{20,4096}$/, 'push.validation.tokenInvalid'),
});
const registerBody = z.object({
  platform: z.enum(['ios', 'android', 'web'], 'push.validation.platformInvalid'),
  app_version: z.string().trim().min(1).max(40, 'push.validation.appVersionInvalid').optional(),
});

// A bad token reads nothing here and is refused by `validate` right after.
const signedInDevice = signedInWith((db, userId, c) => {
  const p = tokenParam.safeParse(c.req.param()).data;
  return p && knownDeviceRead(db, userId, p.token);
});

export const pushTokenRoutes = new Hono<AppEnv>()
  .put(
    '/:token',
    signedInDevice.guard,
    validate('param', tokenParam),
    platformRateLimit('push-tokens', '10/min'),
    validate('json', registerBody),
    async (c) =>
      c.json(await registerDeviceToken(c.env, getAuth(c).userId, c.req.valid('param').token, c.req.valid('json'), signedInDevice.of(c))),
  )
  .delete(
    '/:token',
    requireAuth({ pendingTerms: true }),
    validate('param', tokenParam),
    platformRateLimit('push-tokens', '10/min'),
    noBody(),
    async (c) => {
      await unregisterDeviceToken(c.env, getAuth(c).userId, c.req.valid('param').token);
      return c.body(null, 204);
    },
  );
