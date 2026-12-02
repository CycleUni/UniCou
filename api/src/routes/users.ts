/** /api/v1/users (SDD §22.13): the public profile behind a username link, signed in or not. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { optionalAuth } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { handleParam } from '../schemas/friends';
import { publicProfile } from '../services/friends/friends';

export const userRoutes = new Hono<AppEnv>()
  // GET /users/@{username}: Hono has no literal prefix inside a segment, so the `@` is matched by the pattern.
  // Rate-limited per user, or per IP for signed-out visitors (a public endpoint, like /public/*).
  .get(
    '/:handle{(?:@|%40)[^/]+}',
    optionalAuth(),
    platformRateLimit('public-profile', '60/min'),
    validate('param', handleParam),
    async (c) => {
      // The answer depends on who asks (relationship, friends-only timetable): never cached by shared caches.
      c.header('Cache-Control', 'private, no-store');
      return c.json(await publicProfile(c.env, c.get('auth')?.userId ?? null, c.req.valid('param').handle));
    },
  );
