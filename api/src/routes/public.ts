/** /api/v1/public/* (public play): join by code and answer without signing in. */
import { Hono, type MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { headerJson, SUBPROTOCOL, type Actor } from '../durable-objects/live/protocol';
import { AppError } from '../lib/errors';
import { JwtError, signJwt, verifyJwt } from '../lib/jwt';
import { uiLocale } from '../lib/localeText';
import { POLICY } from '../lib/policy';
import { REPLAYED_HEADER, requireIdempotencyKey } from '../middleware/idempotency';
import { ipRateLimit, platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import * as z from 'zod';
import { uuid } from '../schemas/common';
import { publicAnswerBody, publicJoinBody } from '../schemas/public';
import { liveStub } from '../services/live/liveClient';
import { joinPublic, nextPublicActivity, publicView, requireGuest, requireGuestById, submitPublicAnswer } from '../services/public/public';
import { parseSubprotocols } from './live';

/** Guests send their token in this header (never in the URL). */
export const GUEST_TOKEN_HEADER = 'X-Guest-Token';

const aidParam = z.object({ aid: uuid });

/**
 * Resolve the guest of `:aid` before any per-subject limit, so limits count per guest (`u:<guest id>`),
 * not per IP: a whole classroom answers from behind one campus NAT. apiThrottle still caps each IP.
 */
const guestAuth = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const guest = await requireGuest(c.env, c.req.param('aid') ?? '', c.req.header(GUEST_TOKEN_HEADER));
  c.set('guest', guest);
  c.set('userId', guest.id);
  await next();
};

/** Guest WebSocket tickets name the one activity (`aid`); course tickets carry `cid` and never verify here. */
interface GuestTicketExtra {
  aid: string;
}

const currentGuest = (c: { get: (k: 'guest') => AppEnv['Variables']['guest'] }) => {
  const g = c.get('guest');
  if (g === undefined) throw new Error('guestAuth not mounted');
  return g;
};

export const publicRoutes = new Hono<AppEnv>()
  .post('/join', ipRateLimit('public-join', '300/min'), validate('json', publicJoinBody), async (c) =>
    c.json(
      await joinPublic(
        c.env,
        c.req.valid('json'),
        c.req.header('CF-Connecting-IP'),
        // Guests have no stored locale: the first Accept-Language tag decides (only English selects English).
        uiLocale(c.req.header('Accept-Language')?.split(/[-,;]/)[0]?.trim().toLowerCase()),
      ),
    ),
  )
  // The token alone says which class this guest follows (a question's own id is not needed, nor is it still open).
  .get('/next', async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await nextPublicActivity(c.env, c.req.header(GUEST_TOKEN_HEADER)));
  })
  .get('/activities/:aid', validate('param', aidParam), guestAuth(), platformRateLimit('public-read', '120/min'), async (c) => {
    const aid = c.req.valid('param').aid;
    c.header('Cache-Control', 'private, no-store');
    return c.json(await publicView(c.env, aid, currentGuest(c)));
  })
  // Guests have no course socket: a ticketed socket on the course's live channel that only ever hears
  // `{activity_id}` nudges for this activity (CourseLive `guestOf`), so the page re-reads instead of polling.
  .post(
    '/activities/:aid/ticket',
    validate('param', aidParam),
    guestAuth(),
    platformRateLimit('public-ticket', '30/min'),
    noBody(),
    async (c) => {
      const ttl = POLICY.WS_TICKET_TTL / 1000;
      const aid = c.req.valid('param').aid;
      const ticket = await signJwt(c.env.SECRET_KEY, 'ws', currentGuest(c).id, { aid } satisfies GuestTicketExtra, { ttlSeconds: ttl });
      return c.json({ ticket, expires_in: ttl, protocols: [SUBPROTOCOL, `ticket.${ticket}`] });
    },
  )
  .get('/activities/:aid/ws', validate('param', aidParam), async (c) => {
    if (c.req.header('Upgrade')?.toLowerCase() !== 'websocket')
      throw new AppError('common.errValidation', { extra: { fields: { Upgrade: 'live.validation.upgradeRequired' } } });
    const { hasV1, ticket } = parseSubprotocols(c.req.header('Sec-WebSocket-Protocol'));
    if (!hasV1 || ticket === null) throw new AppError('live.errTicketInvalid');
    const aid = c.req.valid('param').aid;
    let claims;
    try {
      claims = await verifyJwt<Partial<GuestTicketExtra>>(c.env.SECRET_KEY, 'ws', ticket);
    } catch (e) {
      if (e instanceof JwtError) throw new AppError('live.errTicketInvalid');
      throw e;
    }
    if (claims.aid !== aid) throw new AppError('live.errTicketInvalid');
    const guest = await requireGuestById(c.env, aid, claims.sub);
    // The socket never shows names (guests only get nudges), so no display name crosses the header.
    const actor: Actor = { userId: guest.id, courseRole: 'student', displayName: '' };
    const internal = new Request('https://course-live.internal/ws', {
      headers: {
        Upgrade: 'websocket',
        'X-UniCou-Actor': headerJson(actor),
        'X-UniCou-Course': guest.courseId,
        'X-UniCou-Guest-Activity': aid,
      },
    });
    const upgraded = await liveStub(c.env, guest.courseId).fetch(internal);
    return new Response(null, { status: upgraded.status, webSocket: upgraded.webSocket, headers: new Headers(upgraded.headers) });
  })
  .post(
    '/activities/:aid/responses',
    validate('param', aidParam),
    guestAuth(),
    platformRateLimit('public-answer', '30/min'),
    requireIdempotencyKey(),
    validate('json', publicAnswerBody),
    async (c) => {
      const aid = c.req.valid('param').aid;
      const result = await submitPublicAnswer(c.env, aid, currentGuest(c), c.req.valid('json'), c.get('idemKey') ?? '');
      if (result.replayed) c.header(REPLAYED_HEADER, 'true');
      const { replayed: _r, ...body } = result;
      return c.json(body);
    },
  );
