/**
 * /api/v1/courses/{cid}/live* (SDD §6.2 #5, §9.2 live connection, §9.4).
 * WebSocket auth: a 20 s `ws` ticket travels in Sec-WebSocket-Protocol (never the query string); the
 * Worker re-checks membership, then forwards a fresh internal request whose only identity is the
 * Worker-built Actor header — no client header reaches the DO.
 */
import { Hono, type Context } from 'hono';
import { z } from 'zod';
import type { AppEnv } from '../env';
import { headerJson, isStaffRole, SUBPROTOCOL, type Actor } from '../durable-objects/live/protocol';
import { AppError } from '../lib/errors';
import { JwtError, signJwt, verifyJwt } from '../lib/jwt';
import { POLICY } from '../lib/policy';
import { getAuth, requireAuth } from '../middleware/auth';
import { getCourse, MEMBER, requireCourseRole } from '../middleware/courseRole';
import { bindingLimit, platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { params } from '../schemas/common';
import { loadAuthUser } from '../services/accounts/users';
import { loadVisibleCourseAccess } from '../services/courses/membership';
import { liveStub, unwrap } from '../services/live/liveClient';
import { findUserById } from '../services/accounts/users';
import { userLiveName } from '../durable-objects/live/UserLive';
import { markHomeLive } from '../services/live/homePresence';
import { uiLocale } from '../lib/localeText';
import { localeOf } from '../services/activities/activities';

interface TicketExtra {
  cid: string;
  /** users.token_version at issue: "log out everywhere" / password change also kills tickets still alive. */
  tv: number;
}

interface HomeTicketExtra {
  scope: 'home';
  tv: number;
}

const TICKET_PREFIX = 'ticket.';

/** A socket ticket: the protocols to dial with, good for `expires_in` seconds. */
export interface LiveTicket {
  ticket: string;
  expires_in: number;
  protocols: string[];
}

async function liveTicket(c: Context<AppEnv>, extra: TicketExtra | HomeTicketExtra): Promise<LiveTicket> {
  const ttl = POLICY.WS_TICKET_TTL / 1000;
  const ticket = await signJwt(c.env.SECRET_KEY, 'ws', getAuth(c).userId, extra, { ttlSeconds: ttl });
  return { ticket, expires_in: ttl, protocols: [SUBPROTOCOL, `${TICKET_PREFIX}${ticket}`] };
}

/** A course socket ticket for the signed-in member. Opening a course (`GET /courses/{cid}?open=true`) hands one out too. */
export function courseTicket(c: Context<AppEnv>, cid: string): Promise<LiveTicket> {
  return liveTicket(c, { cid, tv: getAuth(c).tokenVersion });
}

/** A home socket ticket for the signed-in user. GET /me/home hands one out too, so opening Home costs no extra request. */
export function homeTicket(c: Context<AppEnv>): Promise<LiveTicket> {
  return liveTicket(c, { scope: 'home', tv: getAuth(c).tokenVersion });
}

export function parseSubprotocols(header: string | undefined): { hasV1: boolean; ticket: string | null } {
  const parts = (header ?? '')
    .split(',')
    .map((p) => p.trim())
    .filter(Boolean);
  const t = parts.find((p) => p.startsWith(TICKET_PREFIX));
  return { hasV1: parts.includes(SUBPROTOCOL), ticket: t ? t.slice(TICKET_PREFIX.length) : null };
}

export const liveRoutes = new Hono<AppEnv>()
  .get('/:cid/live', requireAuth(), validate('param', params.cid), requireCourseRole(MEMBER), async (c) => {
    const course = getCourse(c);
    const userId = getAuth(c).userId;
    // One column for a student (the neutral exam title renders in their locale); staff see stored titles as-is.
    const locale = isStaffRole(course.role) ? undefined : await localeOf(c.env, userId);
    const actor: Actor = { userId, courseRole: course.role, displayName: '', ...(locale === undefined ? {} : { locale }) };
    c.header('Cache-Control', 'private, no-store');
    return c.json(unwrap(await liveStub(c.env, course.courseId).snapshot(actor)));
  })

  .post(
    '/:cid/live/ticket',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(MEMBER),
    platformRateLimit('live-ticket', '30/min'),
    noBody(),
    async (c) => c.json(await courseTicket(c, getCourse(c).courseId)),
  )

  .get('/:cid/live/ws', validate('param', z.object({ cid: params.cid.shape.cid })), async (c) => {
    if (c.req.header('Upgrade')?.toLowerCase() !== 'websocket')
      throw new AppError('common.errValidation', { extra: { fields: { Upgrade: 'live.validation.upgradeRequired' } } });
    const { hasV1, ticket } = parseSubprotocols(c.req.header('Sec-WebSocket-Protocol'));
    if (!hasV1 || ticket === null) throw new AppError('live.errTicketInvalid');
    const cid = c.req.valid('param').cid;
    let claims;
    try {
      claims = await verifyJwt<TicketExtra>(c.env.SECRET_KEY, 'ws', ticket);
    } catch (e) {
      if (e instanceof JwtError) throw new AppError('live.errTicketInvalid');
      throw e;
    }
    if (claims.cid !== cid) throw new AppError('live.errTicketInvalid');
    // A ticket is a signed token and may be replayed until it expires: bound how often one person can dial.
    await bindingLimit(c.env, '30/min', `live-ws:${claims.sub}`);
    // One read of the account: it is checked here and also gives the name the course sees (every dial and redial
    // of every student comes through here).
    const [user, access] = await Promise.all([findUserById(c.env, claims.sub), loadVisibleCourseAccess(c.env, cid, claims.sub)]);
    if (user === null || user.is_banned || !user.is_active) throw new AppError('common.errForbidden');
    if (claims.tv !== user.token_version) throw new AppError('live.errTicketInvalid');
    if (access === null) throw new AppError('common.errForbidden');
    // The account read above already carries users.locale: the DO stores it on the socket attachment, so no
    // message (and no old client hello) ever has to supply or look it up again.
    const actor: Actor = { userId: user.id, courseRole: access.role, displayName: user.display_name, locale: uiLocale(user.locale) };
    const internal = new Request('https://course-live.internal/ws', {
      headers: { Upgrade: 'websocket', 'X-UniCou-Actor': headerJson(actor), 'X-UniCou-Course': cid },
    });
    const upgraded = await liveStub(c.env, cid).fetch(internal);
    // Re-wrap: the DO's 101 response has immutable headers, but the global middleware (request id,
    // secure headers, CORS) must still decorate it.
    return new Response(null, { status: upgraded.status, webSocket: upgraded.webSocket, headers: new Headers(upgraded.headers) });
  });

/**
 * /api/v1/me/live* — the Home page's channel (one UserLive per user, SDD §22.10). Same ticket scheme as the
 * course channel; a home ticket carries `scope: home` and no course, so it never opens a course socket and
 * a course ticket never opens this one.
 */
export const userLiveRoutes = new Hono<AppEnv>()
  .post('/ticket', requireAuth(), platformRateLimit('live-ticket', '30/min'), noBody(), async (c) => c.json(await homeTicket(c)))
  .get('/ws', async (c) => {
    if (c.req.header('Upgrade')?.toLowerCase() !== 'websocket')
      throw new AppError('common.errValidation', { extra: { fields: { Upgrade: 'live.validation.upgradeRequired' } } });
    const { hasV1, ticket } = parseSubprotocols(c.req.header('Sec-WebSocket-Protocol'));
    if (!hasV1 || ticket === null) throw new AppError('live.errTicketInvalid');
    let claims;
    try {
      claims = await verifyJwt<Partial<HomeTicketExtra & TicketExtra>>(c.env.SECRET_KEY, 'ws', ticket);
    } catch (e) {
      if (e instanceof JwtError) throw new AppError('live.errTicketInvalid');
      throw e;
    }
    if (claims.scope !== 'home' || claims.cid !== undefined) throw new AppError('live.errTicketInvalid');
    await bindingLimit(c.env, '30/min', `live-ws:${claims.sub}`);
    const user = await loadAuthUser(c.env, claims.sub);
    if (user === null || user.isBanned || !user.isActive) throw new AppError('common.errForbidden');
    if (claims.tv !== user.tokenVersion) throw new AppError('live.errTicketInvalid');
    const internal = new Request('https://user-live.internal/ws', { headers: { Upgrade: 'websocket', 'X-UniCou-User': user.id } });
    const upgraded = await c.env.UNICOU_USER_LIVE.get(c.env.UNICOU_USER_LIVE.idFromName(userLiveName(user.id))).fetch(internal);
    if (upgraded.status === 101) await markHomeLive(c.env, user.id);
    return new Response(null, { status: upgraded.status, webSocket: upgraded.webSocket, headers: new Headers(upgraded.headers) });
  });
