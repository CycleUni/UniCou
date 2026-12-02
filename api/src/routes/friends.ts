/** /api/v1/me/friends (SDD §22.13): friend code, requests, friends and their timetables. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { friendParam, friendRequestBody } from '../schemas/friends';
import { acceptFriend, friendCodeOf, friendTimetable, listFriends, removeFriend, requestFriend } from '../services/friends/friends';

export const friendRoutes = new Hono<AppEnv>()
  .use('*', async (c, next) => {
    await next();
    c.header('Cache-Control', 'private, no-store');
  })
  .get('/', requireAuth(), async (c) => c.json(await listFriends(c.env, getAuth(c).userId)))
  .post('/code/reset', requireAuth(), platformRateLimit('friend-code', '10/min'), noBody(), async (c) =>
    c.json({ code: await friendCodeOf(c.env, getAuth(c).userId, true) }),
  )
  // Guessing codes is the only way to reach a stranger: a tight per-user limit.
  .post('/requests', requireAuth(), platformRateLimit('friend-request', '10/min'), validate('json', friendRequestBody), async (c) =>
    c.json(await requestFriend(c.env, getAuth(c).userId, c.req.valid('json').code)),
  )
  .post('/:uid/accept', requireAuth(), platformRateLimit('me-update', '30/min'), validate('param', friendParam), noBody(), async (c) => {
    await acceptFriend(c.env, getAuth(c).userId, c.req.valid('param').uid);
    return c.body(null, 204);
  })
  .delete('/:uid', requireAuth(), platformRateLimit('me-update', '30/min'), validate('param', friendParam), noBody(), async (c) => {
    await removeFriend(c.env, getAuth(c).userId, c.req.valid('param').uid);
    return c.body(null, 204);
  })
  .get('/:uid/timetable', requireAuth(), validate('param', friendParam), async (c) =>
    c.json(await friendTimetable(c.env, getAuth(c).userId, c.req.valid('param').uid)),
  );
