/** /api/v1/public/* (public play): join by code and answer without signing in. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { POLICY } from '../lib/policy';
import { REPLAYED_HEADER, requireIdempotencyKey } from '../middleware/idempotency';
import { clientIp, platformRateLimit, rateLimit } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { z } from 'zod';
import { uuid } from '../schemas/common';
import { publicAnswerBody, publicJoinBody } from '../schemas/public';
import { joinPublic, publicView, requireGuest, submitPublicAnswer } from '../services/public/public';

/** Guests send their token in this header (never in the URL). */
export const GUEST_TOKEN_HEADER = 'X-Guest-Token';

const aidParam = z.object({ aid: uuid });
const byIp = (c: Parameters<typeof clientIp>[0]) => `ip:${clientIp(c)}`;

export const publicRoutes = new Hono<AppEnv>()
  .post('/join', rateLimit('public-join', POLICY.PUBLIC_JOIN_LIMIT, byIp), validate('json', publicJoinBody), async (c) =>
    c.json(await joinPublic(c.env, c.req.valid('json'), c.req.header('CF-Connecting-IP'))),
  )
  .get('/activities/:aid', validate('param', aidParam), platformRateLimit('public-read', '120/min'), async (c) => {
    const aid = c.req.valid('param').aid;
    const guest = await requireGuest(c.env, aid, c.req.header(GUEST_TOKEN_HEADER));
    c.header('Cache-Control', 'private, no-store');
    return c.json(await publicView(c.env, aid, guest));
  })
  .post(
    '/activities/:aid/responses',
    validate('param', aidParam),
    platformRateLimit('public-answer', '30/min'),
    requireIdempotencyKey(),
    validate('json', publicAnswerBody),
    async (c) => {
      const aid = c.req.valid('param').aid;
      const guest = await requireGuest(c.env, aid, c.req.header(GUEST_TOKEN_HEADER));
      const result = await submitPublicAnswer(c.env, aid, guest, c.req.valid('json'), c.get('idemKey') ?? '');
      if (result.replayed) c.header(REPLAYED_HEADER, 'true');
      const { replayed: _r, ...body } = result;
      return c.json(body);
    },
  );
