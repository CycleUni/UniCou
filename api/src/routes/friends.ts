/** /api/v1/me/friends (SDD §22.13): requests by username or friend pass, friends and their timetables. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { friendParam, friendRequestBody } from '../schemas/friends';
import {
  acceptFriend,
  friendsRead,
  friendTimetable,
  myFriendPass,
  removeFriend,
  requestFriend,
  usernameRead,
} from '../services/friends/friends';

const signedInFriends = signedInWith(friendsRead);
const signedInUsername = signedInWith(usernameRead);

export const friendRoutes = new Hono<AppEnv>()
  .use('*', async (c, next) => {
    await next();
    c.header('Cache-Control', 'private, no-store');
  })
  .get('/', signedInFriends.guard, (c) => c.json(signedInFriends.of(c)))
  // The QR rotates every 30 s while the page is open: a few per minute, with headroom.
  .get('/pass', signedInUsername.guard, platformRateLimit('friend-pass', '30/min'), async (c) =>
    c.json(await myFriendPass(c.env, getAuth(c).userId, signedInUsername.of(c))),
  )
  // Guessing usernames or passes is the only way to reach a stranger: a tight per-user limit.
  .post('/requests', requireAuth(), platformRateLimit('friend-request', '10/min'), validate('json', friendRequestBody), async (c) =>
    c.json(await requestFriend(c.env, getAuth(c).userId, c.req.valid('json'))),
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
