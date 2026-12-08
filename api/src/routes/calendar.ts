/**
 * Personal calendar subscription (C-FBK-03; SDD §22.29):
 *  - /api/v1/me/calendar-feed — the owner's switch: GET (state + link), POST (turn on / reset the link),
 *    PATCH (include assignment due dates), DELETE (turn off).
 *  - /api/v1/calendar/{token}.ics — the feed itself, no sign-in (calendar apps fetch it from their own servers).
 *    `text/calendar`, cacheable for 15 minutes by the client, ETag / 304, limited per link and per IP.
 */
import { type Context, Hono } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { sha256Hex } from '../lib/crypto';
import { AppError } from '../lib/errors';
import { ConfigError, getOriginConfig, selfOrigin } from '../lib/origins';
import { getAuth, requireAuth } from '../middleware/auth';
import { bindingLimit, clientIp, platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { createOrResetFeed, deleteFeed, FEED_TOKEN, getFeed, renderFeed, updateFeed } from '../services/calendar/feed';

const createBody = z.object({ include_assignments: z.boolean().optional() });
const patchBody = z.object({ include_assignments: z.boolean() });
const fileParam = z.object({ file: z.string().max(64) });

/** The origin the link is built on: the one the app reached the API at (the Worker serves App and API on one origin). */
function originOf(c: Context<AppEnv>): string {
  const cfg = getOriginConfig(c.env);
  const self = cfg instanceof ConfigError ? null : selfOrigin(c.req.raw, cfg);
  return self ?? new URL(c.req.url).origin;
}

export const meCalendarRoutes = new Hono<AppEnv>()
  .get('/', requireAuth(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getFeed(c.env, getAuth(c).userId, originOf(c)));
  })
  .post('/', requireAuth(), platformRateLimit('calendar-feed', '10/min'), validate('json', createBody), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await createOrResetFeed(c.env, getAuth(c).userId, originOf(c), c.req.valid('json')));
  })
  .patch('/', requireAuth(), platformRateLimit('calendar-feed', '10/min'), validate('json', patchBody), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await updateFeed(c.env, getAuth(c).userId, originOf(c), c.req.valid('json')));
  })
  .delete('/', requireAuth(), platformRateLimit('calendar-feed', '10/min'), noBody(), async (c) => {
    await deleteFeed(c.env, getAuth(c).userId);
    return c.body(null, 204);
  });

export const calendarFeedRoutes = new Hono<AppEnv>().get('/:file', validate('param', fileParam), async (c) => {
  const m = /^(.+)\.ics$/.exec(c.req.valid('param').file);
  const token = m?.[1] ?? '';
  if (!FEED_TOKEN.test(token)) throw new AppError('calendar.errFeedNotFound');
  // Calendar services poll from shared addresses, so the tight limit is per link; the IP limit only stops floods.
  await bindingLimit(c.env, '10/min', `calendar-ics:${(await sha256Hex(token)).slice(0, 32)}`);
  await bindingLimit(c.env, '120/min', `calendar-ics-ip:${clientIp(c)}`);
  const { body } = await renderFeed(c.env, token);
  // DTSTAMP moves with the clock (the hour); the ETag covers the rest, so it changes only when the content does.
  const etag = `"${(await sha256Hex(body.replace(/^DTSTAMP:[^\r\n]*\r\n/gm, ''))).slice(0, 32)}"`;
  c.header('Cache-Control', 'private, max-age=900');
  c.header('ETag', etag);
  c.header('X-Robots-Tag', 'noindex, nofollow');
  c.header('Referrer-Policy', 'no-referrer');
  const inm = c.req.header('If-None-Match');
  if (inm !== undefined && inm.split(',').some((v) => v.trim().replace(/^W\//, '') === etag)) return c.body(null, 304);
  c.header('Content-Type', 'text/calendar; charset=utf-8');
  c.header('Content-Disposition', 'inline; filename="unicou.ics"');
  return c.body(body);
});
