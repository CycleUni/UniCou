import { d1 } from '../pg';
/** The MCP server's gateway (docs/11-mcp-server.md §2, §3): opening, checking, renewing and calling, and who is refused. */
import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { env as testBindings } from 'cloudflare:workers';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { Env } from '../../src/env';
import { signJwt, verifyJwt } from '../../src/lib/jwt';
import { POLICY } from '../../src/lib/policy';
import { nowSeconds, setClock } from '../../src/lib/time';
import type { UniAuthRpc, UniAuthUser } from '../../src/lib/uniauth';
import {
  MCP_ADMIN_GRANT_TTL,
  MCP_GRANT_TTL,
  MCP_SCOPES,
  type McpCallInput,
  type McpGatewayRpc,
  type McpKind,
  type McpScope,
} from '../../src/mcp/contract';
import { mcpGateway } from '../../src/mcp/gateway';
import { mcpCallsOf, mcpScopeAllows } from '../../src/mcp/scope';
import { signIdentity, signTicket, type IdentityExtra, type TicketExtra } from '../../src/mcp/ticket';
import { currentTermsVersion } from '../../src/services/accounts/termsVersion';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createSchool, createUser, type TestUser } from '../helpers/fixtures';

const ok = <T>(data: T) => Promise.resolve({ ok: true as const, data });
const HOUR = 3_600_000;

const au = (u: { id: string; email: string }, over: Partial<UniAuthUser> = {}): UniAuthUser => ({
  id: u.id,
  email: u.email,
  emailVerified: true,
  username: null,
  displayName: 'Ua Person',
  givenName: null,
  familyName: null,
  avatarUrl: null,
  locale: 'en',
  tokenVersion: 3,
  profileVersion: 1,
  hasPassword: true,
  passkeyRequired: false,
  ...over,
});

type Stub = Partial<Record<keyof UniAuthRpc, unknown>>;
const mcpEnv = (rpc: Stub = {}, over: Partial<Env> = {}): Env =>
  testEnv({ AUTH_BACKEND: 'uniauth', MCP_ENABLED: '1', UNICOU_AUTH: rpc as unknown as UniAuthRpc, ...over });

/** One RPC on a gateway of its own, with its background work finished. */
async function rpc<T>(e: Env, fn: (g: McpGatewayRpc) => Promise<T>): Promise<T> {
  const ctx = createExecutionContext();
  const r = await fn(mcpGateway(e, ctx));
  await waitOnExecutionContext(ctx);
  return r;
}

const signInBody = { code: 'one-time-code', codeVerifier: 'v'.repeat(43), redirectUri: 'https://unicou.app/mcp/callback' };

interface SignIn {
  user?: Partial<UniAuthUser>;
  consentsRequired?: string[];
  ctx?: { authTime: number; amr: string[]; passkeyAt?: number };
  env?: Partial<Env>;
}
const signIn = (u: { id: string; email: string }, s: SignIn = {}) =>
  rpc(
    mcpEnv(
      {
        exchangeCode: () =>
          ok({ user: au(u, s.user), consentsRequired: s.consentsRequired ?? [], ctx: s.ctx ?? { authTime: Date.now(), amr: ['pwd'] } }),
      },
      s.env,
    ),
    (g) => g.signIn(signInBody),
  );
const open = (identity: string, scopes: readonly string[], env: Partial<Env> = {}) =>
  rpc(mcpEnv({}, env), (g) => g.open({ identity, scopes: [...scopes], clientName: 'Test client', clientIp: '203.0.113.7' }));
/** Both steps, as after a consent page where these scopes were ticked. */
const connect = async (u: { id: string; email: string }, scopes: readonly string[], s: SignIn = {}) => {
  const who = await signIn(u, s);
  return who.ok ? open(who.data.identity, scopes, s.env) : who;
};
const kindsOf = async (u: { id: string; email: string }) => {
  const who = await signIn(u);
  return who.ok ? who.data.kinds : who.code;
};
const identityFor = (u: { id: string }, over: Partial<IdentityExtra> = {}) =>
  signIdentity(testEnv(), u.id, { tv: 0, at: nowSeconds(), ua: { authTokenVersion: 3, authCheckedAt: Date.now() }, ...over });

type Scopes = McpKind | readonly McpScope[];
/** A role stands for all of its scopes. */
const scopesFor = (s: Scopes): McpScope[] => [...(typeof s === 'string' ? MCP_SCOPES[s] : s)];
const CLASSROOM: McpScope[] = [...MCP_SCOPES.student, ...MCP_SCOPES.teacher];

/** A ticket without the sign-in. */
const ticketFor = (u: { id: string }, scopes: Scopes, over: Partial<TicketExtra> = {}, exp = nowSeconds() + 3600) =>
  signTicket(
    testEnv(),
    u.id,
    {
      gid: crypto.randomUUID(),
      scopes: scopesFor(scopes),
      tv: 0,
      at: nowSeconds(),
      st: nowSeconds(),
      ua: { authTokenVersion: 3, authCheckedAt: Date.now() },
      ...over,
    },
    exp,
  );

const via = async (u: { id: string }, scopes: Scopes, input: Partial<McpCallInput> & { path: string }, e = mcpEnv()) => {
  const ticket = await ticketFor(u, scopes);
  return rpc(e, (g) => g.call(ticket, { scopes: scopesFor(scopes), method: 'GET', ...input }));
};
const status = async (...a: Parameters<typeof via>) => {
  const r = await via(...a);
  return r.ok ? r.data.status : r.code;
};

const question = { items: [{ type: 'single', prompt: '1+1?', options: [{ label: '2', is_correct: true }, { label: '3' }] }] };
async function classroom() {
  const teacher = await createUser({ role: 'teacher' });
  const ta = await createUser();
  const student = await createUser();
  const cid = await createCourse(teacher);
  await addMember(cid, ta, 'ta');
  await addMember(cid, student, 'student', 1);
  const headers = await bearer(teacher);
  const make = async (path: string, body: unknown) => {
    const res = await call('POST', `/courses/${cid}/${path}`, { headers, body });
    expect(res.status, await res.clone().text()).toBe(201);
    return (await res.json<{ id: string }>()).id;
  };
  // Closed at once: its records are stored, and opening it started a class session.
  const sheet = await make('attendance', { mode: 'quick' });
  expect((await call('POST', `/attendance/${sheet}/close`, { headers })).status).toBe(200);
  const day = (ms: number) => new Date(Date.now() + ms).toISOString().slice(0, 10);
  const session = await d1.prepare('SELECT id FROM class_sessions WHERE course_id = ?').bind(cid).first<{ id: string }>();
  const did = await make('discussions', { title: 'Topic' });
  const drop = async (path: string, by = headers) => {
    expect((await call('DELETE', path, { headers: by })).status, path).toBe(204);
  };
  /** One of each kind, deleted: by its resource. */
  const deleted = {
    activities: await make('activities', question),
    assignments: await make('assignments', { title: 'Essay' }),
    folders: await make('folders', { name: 'Week 1' }),
    announcements: await make('announcements', { title: 'Hello', body: 'World' }),
    discussions: await make('discussions', { title: 'Topic' }),
  };
  for (const [resource, id] of Object.entries(deleted)) await drop(`/${resource}/${id}`);
  // The student's own to put back.
  const own = await bearer(student);
  const said = await call('POST', `/discussions/${did}/replies`, { headers: own, body: { body: 'Hi' } });
  const { id: deletedReply } = await said.json<{ id: string }>();
  await drop(`/discussions/${did}/replies/${deletedReply}`, own);
  return {
    cid,
    teacher,
    ta,
    student,
    sheet,
    session: session?.id ?? '',
    schedule: await make('attendance-schedules', {
      mode: 'quick',
      start_date: day(86_400_000),
      end_date: day(14 * 86_400_000),
      weekdays: [0, 1, 2, 3, 4, 5, 6],
      time_of_day: '08:10',
    }),
    aid: await make('activities', question),
    exam: await make('activities', { items: question.items.map((i) => ({ ...i, points: 10 })), kind: 'exam', title: 'Midterm' }),
    hid: await make('assignments', { title: 'Essay', status: 'published' }),
    nid: await make('announcements', { title: 'Hello', body: 'World' }),
    did,
    deleted,
    deletedReply,
  };
}

let restore: (() => void) | undefined;
const at = (ms: number) => {
  restore?.();
  restore = setClock(() => ms);
};
afterEach(() => {
  restore?.();
  restore = undefined;
  vi.restoreAllMocks();
});

describe('settings', () => {
  it('on only with MCP_ENABLED "1" and CycleUni accounts', async () => {
    const of = (over: Partial<Env>) => rpc(mcpEnv({}, over), (g) => g.settings());
    expect(await of({ ADMIN_PASSKEY_REQUIRED: '1' })).toEqual({ enabled: true, adminPasskeyRequired: true });
    expect(await of({ MCP_ENABLED: '0' })).toEqual({ enabled: false, adminPasskeyRequired: false });
    expect(await of({ MCP_ENABLED: 'true' })).toMatchObject({ enabled: false });
    expect(await of({ AUTH_BACKEND: 'local' })).toMatchObject({ enabled: false });
  });

  it('has no other method the MCP server could call', () => {
    const g = mcpGateway(mcpEnv(), createExecutionContext());
    expect(Object.keys(g).sort()).toEqual(['call', 'check', 'open', 'renew', 'settings', 'signIn']);
  });
});

describe('signing in', () => {
  it('says who it is and what they may approve, and opens nothing', async () => {
    const u = await createUser();
    const r = await signIn(u);
    if (!r.ok) throw new Error(r.code);
    expect(r.data).toMatchObject({ userId: u.id, displayName: 'Ua Person', locale: 'en', kinds: ['me', 'student'] });
    const none = "SELECT COUNT(*) AS n FROM audit_events WHERE actor_id = ? AND action = 'auth.mcp_connect'";
    expect(await d1.prepare(none).bind(u.id).first()).toEqual({ n: 0 });
    // Neither a ticket nor an access token.
    expect(await rpc(mcpEnv(), (g) => g.check(r.data.identity))).toEqual({ ok: false, code: 'revoked' });
    const res = await call('GET', '/courses', { headers: { Authorization: `Bearer ${r.data.identity}` } });
    expect(res.status).toBe(401);
  });

  it('offers the roles the account has now', async () => {
    expect(await kindsOf(await createUser())).toEqual(['me', 'student']);
    expect(await kindsOf(await createUser({ role: 'teacher' }))).toEqual(['me', 'teacher']);
    expect(await kindsOf(await createUser({ role: 'admin' }))).toEqual(['me', 'admin']);
    // A school admin without a school administers nothing.
    expect(await kindsOf(await createUser({ role: 'admin', adminScope: 'school' }))).toEqual(['me', 'student']);
    expect(await kindsOf(await createUser({ role: 'admin', adminScope: 'school', schoolId: await createSchool() }))).toEqual([
      'me',
      'admin',
    ]);

    const c = await classroom();
    expect(await kindsOf(c.student)).toEqual(['me', 'student']);
    expect(await kindsOf(c.ta)).toEqual(['me', 'student', 'teacher']);
    const all = await createUser({ role: 'admin' });
    await addMember(c.cid, all, 'student', 7);
    await createCourse(all);
    expect(await kindsOf(all)).toEqual(['me', 'student', 'teacher', 'admin']);
    await d1.prepare('UPDATE courses SET deleted_at = 1 WHERE id = ?').bind(c.cid).run();
    expect(await kindsOf(c.ta)).toEqual(['me', 'student']);
  });

  it('refuses banned, deactivated and unconfirmed accounts, and terms not accepted', async () => {
    expect(await signIn(await createUser({ banned: true }))).toEqual({ ok: false, code: 'account_disabled' });
    expect(await signIn(await createUser({ active: false }))).toEqual({ ok: false, code: 'account_disabled' });
    const u = await createUser();
    expect(await signIn(u, { user: { emailVerified: false } })).toEqual({ ok: false, code: 'account_disabled' });
    expect(await signIn(u, { consentsRequired: ['terms'] })).toEqual({ ok: false, code: 'terms_required' });
    // Accepted at CycleUni during this very sign-in.
    expect(await signIn(await createUser({ termsAccepted: false }))).toMatchObject({ ok: true });
  });

  it('names a bad code and an outage; what is wrong with the request is refused before the code is spent', async () => {
    vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    const exchangeCode = vi.fn(() => Promise.resolve({ ok: false as const, code: 'auth.errInvalidCode' }));
    const refused = async (over: object, code: string, env = mcpEnv({ exchangeCode })) => {
      expect(await rpc(env, (g) => g.signIn({ ...signInBody, ...over }))).toEqual({ ok: false, code });
    };
    await refused({}, 'invalid_code');
    expect(exchangeCode).toHaveBeenCalledTimes(1);
    await refused({ extra: 1 }, 'forbidden');
    await refused({ redirectUri: 'x' }, 'forbidden');
    await refused({ code: '' }, 'invalid_code');
    await refused({}, 'disabled', mcpEnv({ exchangeCode }, { MCP_ENABLED: '0' }));
    await refused({}, 'disabled', mcpEnv({ exchangeCode }, { AUTH_BACKEND: 'local' }));
    expect(exchangeCode).toHaveBeenCalledTimes(1);
    await refused({}, 'unavailable', mcpEnv({ exchangeCode: () => Promise.reject(new Error('net')) }));
  });
});

describe('opening', () => {
  it('a student connection: a ticket, no session, an audit entry', async () => {
    const u = await createUser();
    const signedInAt = Date.now() - 2 * HOUR;
    const r = await connect(u, ['student:read'], { ctx: { authTime: signedInAt, amr: ['pwd'] } });
    if (!r.ok) throw new Error(r.code);
    expect(r.data).toMatchObject({ userId: u.id, displayName: 'Ua Person', locale: 'en' });
    expect(Math.abs(r.data.expiresAt - nowSeconds() - MCP_GRANT_TTL)).toBeLessThan(30);
    const t = await verifyJwt<TicketExtra>(testBindings.SECRET_KEY, 'mcp', r.data.ticket);
    // auth_time is seconds, though UniAuth says milliseconds.
    expect(t).toMatchObject({ sub: u.id, scopes: ['student:read'], tv: 0, at: Math.floor(signedInAt / 1000) });
    expect(t.ua.authTokenVersion).toBe(3);
    expect(t.exp).toBe(r.data.expiresAt);
    expect(await d1.prepare('SELECT COUNT(*) AS n FROM refresh_tokens WHERE user_id = ?').bind(u.id).first()).toEqual({ n: 0 });
    const entry = await d1
      .prepare("SELECT target_id, details_json, ip FROM audit_events WHERE actor_id = ? AND action = 'auth.mcp_connect'")
      .bind(u.id)
      .first<{ target_id: string; details_json: string; ip: string }>();
    expect(entry).toMatchObject({ target_id: t.gid, ip: '203.0.113.7' });
    expect(JSON.parse(entry?.details_json ?? '')).toEqual({ scopes: ['student:read'], client: 'Test client' });
    expect(await rpc(mcpEnv(), (g) => g.check(r.data.ticket))).toEqual({ ok: true, data: { userId: u.id } });
  });

  it('only with scopes of roles the account has at that moment', async () => {
    const no = { ok: false, code: 'role_not_allowed' };
    const c = await classroom();
    expect(await connect(c.ta, CLASSROOM)).toMatchObject({ ok: true });
    expect(await connect(c.student, ['student:read', 'teacher:read'])).toEqual(no);
    expect(await connect(c.teacher, ['teacher:read', 'admin:read'])).toEqual(no);
    expect(await connect(await createUser({ role: 'admin', adminScope: 'school' }), ['admin:read'])).toEqual(no);
    // The course disappeared while the consent page was open.
    const identity = await identityFor(c.ta);
    await d1.prepare('UPDATE courses SET deleted_at = 1 WHERE id = ?').bind(c.cid).run();
    expect(await open(identity, ['teacher:read'])).toEqual(no);
  });

  it('judges the account again, and takes only a sign-in of ours that is still fresh', async () => {
    const u = await createUser();
    const set = (sql: string) => d1.prepare(`UPDATE users SET ${sql} WHERE id = ?`).bind(u.id).run();
    const code = async (identity: string, env: Partial<Env> = {}) => {
      const r = await open(identity, ['student:read'], env);
      return r.ok ? 'ok' : r.code;
    };
    const good = await identityFor(u);
    expect(await code(good)).toBe('ok');
    expect(await code(good, { MCP_ENABLED: '0' })).toBe('disabled');
    for (const bad of ['', 'garbage', `${good}x`, await ticketFor(u, 'student')]) expect(await code(bad)).toBe('invalid_code');
    at(Date.now() + 16 * 60_000);
    expect(await code(good)).toBe('invalid_code');
    restore?.();
    await set('is_banned = 1');
    expect(await code(good)).toBe('account_disabled');
    await set('is_banned = 0, token_version = token_version + 1');
    expect(await code(good)).toBe('invalid_code');
    expect(await code(await identityFor(await createUser({ termsAccepted: false })))).toBe('terms_required');
  });

  it('refuses scopes that are not ours, none at all, and malformed input', async () => {
    const identity = await identityFor(await createUser());
    for (const scopes of [[], ['student:read', 'offline_access'], ['root']]) {
      expect(await open(identity, scopes)).toEqual({ ok: false, code: 'forbidden' });
    }
    const extra = { identity, scopes: ['student:read'], clientName: 'x', extra: 1 };
    expect(await rpc(mcpEnv(), (g) => g.open(extra))).toEqual({ ok: false, code: 'forbidden' });
  });

  it('any admin scope makes the whole connection short', async () => {
    const admin = await createUser({ role: 'admin' });
    await createCourse(admin);
    const ttl = async (scopes: McpScope[]) => {
      const r = await connect(admin, scopes);
      if (!r.ok) throw new Error(r.code);
      return r.data.expiresAt - nowSeconds();
    };
    expect(Math.abs((await ttl(['teacher:read'])) - MCP_GRANT_TTL)).toBeLessThan(30);
    expect(Math.abs((await ttl(['teacher:read', 'admin:people'])) - MCP_ADMIN_GRANT_TTL)).toBeLessThan(30);
  });

  it('admin scopes with ADMIN_PASSKEY_REQUIRED=1: a fresh passkey, which then opens the admin API', async () => {
    const admin = await createUser({ role: 'admin' });
    await createCourse(admin);
    const env = { ADMIN_PASSKEY_REQUIRED: '1' };
    const old = Date.now() - POLICY.SECOND_FACTOR_TTL - 60_000;
    const no = { ok: false, code: 'passkey_required' };
    expect(await connect(admin, ['admin:read'], { env })).toEqual(no);
    // Google is enough for the console (startUniauthSession), not for an AI tool's connection.
    expect(await connect(admin, ['admin:read'], { env, ctx: { authTime: Date.now(), amr: ['google'] } })).toEqual(no);
    expect(await connect(admin, ['admin:read'], { env, ctx: { authTime: old, amr: ['passkey'] } })).toEqual(no);
    // Without admin scopes an administrator connects like any teacher.
    expect(await connect(admin, ['teacher:read'], { env })).toMatchObject({ ok: true });

    // One used 10 of its 12 hours ago: the connection ends with it, not after 8 hours.
    const usedAt = Date.now() - 10 * HOUR;
    const r = await connect(admin, ['admin:read'], { env, ctx: { authTime: usedAt, amr: ['passkey'] } });
    if (!r.ok) throw new Error(r.code);
    expect(r.data.expiresAt).toBe(Math.floor((usedAt + POLICY.SECOND_FACTOR_TTL) / 1000));
    const input = { scopes: ['admin:read'], method: 'GET' as const, path: '/admin/overview' };
    expect(await rpc(mcpEnv({}, env), (g) => g.call(r.data.ticket, input))).toMatchObject({ ok: true, data: { status: 200 } });
    // A ticket of another connection has no passkey behind it.
    expect(await status(admin, 'admin', { path: '/admin/overview' }, mcpEnv({}, env))).toBe(403);
  });
});

describe('the ticket', () => {
  it('forged, changed, expired or of another type: revoked, for every method', async () => {
    const u = await createUser();
    const good = await ticketFor(u, 'student');
    const [h = '', p = '', s = ''] = good.split('.');
    const claims = JSON.parse(atob(p.replaceAll('-', '+').replaceAll('_', '/'))) as object;
    const encode = (o: object) => btoa(JSON.stringify(o)).replaceAll('+', '-').replaceAll('/', '_').replaceAll('=', '');
    const extra = { gid: 'g', scopes: ['student:read'], tv: 0, at: 1, st: 1, ua: {} };
    const bad: unknown[] = [
      'garbage',
      '',
      null,
      `${h}.${encode({ ...claims, scopes: ['admin:read'] })}.${s}`,
      `${h}.${encode({ ...claims, exp: 9_999_999_999 })}.${s}`,
      await ticketFor(u, 'student', {}, nowSeconds() - 1),
      await signJwt('another-secret-0123456789abcdef-0123456789', 'mcp', u.id, extra, { ttlSeconds: 60 }),
      await signJwt(testBindings.SECRET_KEY, 'access', u.id, extra, { ttlSeconds: 60 }),
      await signJwt(testBindings.SECRET_KEY, 'refresh', u.id, extra, { ttlSeconds: 60 }),
      await signJwt(testBindings.SECRET_KEY, 'mcp_identity', u.id, extra, { ttlSeconds: 60 }),
    ];
    const no = { ok: false, code: 'revoked' };
    expect(await rpc(mcpEnv(), (g) => g.check(good))).toMatchObject({ ok: true });
    for (const t of bad as string[]) {
      expect(await rpc(mcpEnv(), (g) => g.check(t))).toEqual(no);
      expect(await rpc(mcpEnv(), (g) => g.renew(t))).toEqual(no);
      expect(await rpc(mcpEnv(), (g) => g.call(t, { scopes: ['student:read'], method: 'GET', path: '/courses' }))).toEqual(no);
    }
  });

  it('is no access token', async () => {
    const res = await call('GET', '/courses', { headers: { Authorization: `Bearer ${await ticketFor(await createUser(), 'student')}` } });
    expect(res.status).toBe(401);
  });

  it('ends at once: ban, deactivation, deletion, sign-out everywhere, the switch; an admin also when demoted', async () => {
    const both = async (u: TestUser, kind: McpKind, path: string, e = mcpEnv()) => {
      const ticket = await ticketFor(u, kind);
      const c = await rpc(e, (g) => g.check(ticket));
      return [c.ok ? 'ok' : c.code, await status(u, kind, { path }, e)];
    };
    const set = (u: TestUser, sql: string) => d1.prepare(`UPDATE users SET ${sql} WHERE id = ?`).bind(u.id).run();
    const student = () => createUser();
    let u = await student();
    expect(await both(u, 'student', '/courses')).toEqual(['ok', 200]);
    expect(await both(u, 'student', '/courses', mcpEnv({}, { MCP_ENABLED: '0' }))).toEqual(['disabled', 'disabled']);
    await set(u, 'token_version = token_version + 1');
    expect(await both(u, 'student', '/courses')).toEqual(['revoked', 'revoked']);
    await set((u = await student()), 'is_banned = 1');
    expect(await both(u, 'student', '/courses')).toEqual(['account_disabled', 'account_disabled']);
    await set((u = await student()), 'is_active = 0');
    expect(await both(u, 'student', '/courses')).toEqual(['account_disabled', 'account_disabled']);
    await set((u = await student()), 'deleted_at = 1');
    expect(await both(u, 'student', '/courses')).toEqual(['account_disabled', 'revoked']);
    await set((u = await createUser({ role: 'admin' })), "role = 'teacher'");
    expect(await both(u, 'admin', '/admin/overview')).toEqual(['role_not_allowed', 403]);
  });
});

describe('renew', () => {
  const checked = (over: Record<string, unknown> = {}) =>
    vi.fn(() => ok({ status: 'ok', tokenVersion: 3, consentsOutdated: false, ...over }));

  it('asks UniAuth, starts the unused time anew, keeps the connection id, and stamps the answer', async () => {
    const u = await createUser();
    const ticket = await ticketFor(u, 'teacher', { gid: 'grant-1', ua: { authTokenVersion: 3, authCheckedAt: 1 } }, nowSeconds() + 5000);
    const checkSession = checked({ user: au(u, { displayName: 'New Name' }) });
    const r = await rpc(mcpEnv({ checkSession }), (g) => g.renew(ticket));
    if (!r.ok) throw new Error(r.code);
    expect(checkSession).toHaveBeenCalledWith({ userId: u.id });
    expect(r.data).toMatchObject({ userId: u.id, displayName: 'New Name' });
    expect(Math.abs(r.data.expiresAt - nowSeconds() - MCP_GRANT_TTL)).toBeLessThan(30);
    const t = await verifyJwt<TicketExtra>(testBindings.SECRET_KEY, 'mcp', r.data.ticket);
    expect(t).toMatchObject({ gid: 'grant-1', exp: r.data.expiresAt, scopes: MCP_SCOPES.teacher });
    expect(t.ua.authCheckedAt).toBeGreaterThan(1);
  });

  it('a password change, a lock or a deletion there ends it; an outage only past the grace period', async () => {
    for (const m of ['warn', 'log'] as const) vi.spyOn(console, m).mockImplementation(() => undefined);
    const u = await createUser();
    const renew = async (checkSession: unknown, over: Partial<TicketExtra> = {}, scopes: Scopes = 'student') => {
      const ticket = await ticketFor(u, scopes, over);
      const r = await rpc(mcpEnv({ checkSession }), (g) => g.renew(ticket));
      return r.ok ? 'ok' : r.code;
    };
    expect(await renew(checked())).toBe('ok');
    expect(await renew(checked({ tokenVersion: 4 }))).toBe('revoked');
    expect(await renew(checked({ status: 'locked' }))).toBe('account_disabled');
    expect(await renew(checked({ status: 'deleted' }))).toBe('account_disabled');
    const down = () => Promise.reject(new Error('net'));
    expect(await renew(down)).toBe('ok');
    expect(await renew(down, { ua: { authTokenVersion: 3, authCheckedAt: Date.now() - 7 * HOUR } })).toBe('unavailable');
    const admin = checked();
    expect(await renew(admin, {}, 'admin')).toBe('revoked');
    expect(await renew(admin, {}, ['teacher:read', 'admin:audit'])).toBe('revoked');
    expect(admin).not.toHaveBeenCalled();
  });
});

describe('call', () => {
  it('says when new terms have to be accepted first, and goes on once they are', async () => {
    const u = await createUser({ termsAccepted: false });
    expect(await status(u, 'student', { path: '/courses' })).toBe('terms_required');
    await d1
      .prepare('INSERT INTO user_consents (user_id, version, accepted_at) VALUES (?, ?, ?)')
      .bind(u.id, await currentTermsVersion(mcpEnv()), Date.now())
      .run();
    expect(await status(u, 'student', { path: '/courses' })).toBe(200);
  });

  it('needs the scope in the ticket and in the token presented now', async () => {
    const c = await classroom();
    const path = `/courses/${c.cid}/members`;
    const all = [...MCP_SCOPES.teacher];
    const narrow = await ticketFor(c.teacher, 'teacher', { scopes: ['teacher:read'] });
    const wide = await ticketFor(c.teacher, 'teacher');
    const of = (ticket: string, scopes: string[]) => rpc(mcpEnv(), (g) => g.call(ticket, { scopes, method: 'GET', path }));
    expect(await of(wide, all)).toMatchObject({ ok: true, data: { status: 200 } });
    expect(await of(narrow, all)).toEqual({ ok: false, code: 'forbidden' });
    expect(await of(wide, ['teacher:read'])).toEqual({ ok: false, code: 'forbidden' });
    expect(await of(wide, ['admin:people'])).toEqual({ ok: false, code: 'forbidden' });
  });

  it('refuses odd paths, the live ticket and friends queries, and malformed input', async () => {
    const c = await classroom();
    const q = (over: Partial<McpCallInput> & { path: string }) => status(c.teacher, 'teacher', over);
    const course = `/courses/${c.cid}`;
    for (const path of [
      `${course}?open=true`,
      `${course}#x`,
      `${course}/../../me`,
      `//courses`,
      `/courses/%2e%2e/me`,
      `/courses\\x`,
      'courses',
      '/me',
      `${course}/live/ticket`,
    ]) {
      expect(await q({ path }), path).toBe('forbidden');
    }
    expect(await q({ path: course, query: { open: 'true' } })).toBe('forbidden');
    expect(await status(c.student, 'student', { path: '/me/timetable', query: { friends: '1' } })).toBe('forbidden');
    expect(await status(c.student, 'student', { path: '/me/timetable' })).toBe(200);
    // Teachers add classes by hand too; the friends list stays out for them as well.
    expect(await status(c.teacher, 'teacher', { path: '/me/timetable' })).toBe(200);
    expect(await status(c.teacher, 'teacher', { path: '/me/timetable', query: { friends: '1' } })).toBe('forbidden');
    expect(await q({ path: course, method: 'DELETE' })).toBe('forbidden');
    expect(await q({ path: course, idempotencyKey: 'not-a-uuid' })).toBe('forbidden');
    expect(await q({ path: course, clientIp: '1.2.3.4, evil' })).toBe('forbidden');
  });

  it('passes the API’s own answer on: data, query, 403, 404 and validation errors', async () => {
    const c = await classroom();
    const list = await via(c.teacher, 'teacher', { path: `/courses/${c.cid}/activities`, query: { kind: 'exam' } });
    expect(list).toMatchObject({ ok: true, data: { status: 200, body: { results: [{ id: c.exam }] } } });
    expect(await status(await createUser({ role: 'teacher' }), 'teacher', { path: `/courses/${c.cid}` })).toBe(404);
    const bad = await via(c.teacher, 'teacher', { path: `/courses/${c.cid}/activities`, query: { limit: 'x' } });
    expect(bad).toMatchObject({ ok: true, data: { status: 400, body: { error: { code: 'common.errValidation' } } } });
  });

  it('an answer that is too big comes back as 413, not in part', async () => {
    const c = await classroom();
    // Three bytes a character: 100 of these are well past the cap.
    await d1
      .prepare(
        `INSERT INTO assignments (id, course_id, title, body, status, created_by, created_at, updated_at)
         SELECT gen_random_uuid()::text, ?, 'Big', repeat('文', 3000), 'published', ?, 1, 1 FROM generate_series(1, 100)`,
      )
      .bind(c.cid, c.teacher.id)
      .run();
    expect(await via(c.teacher, 'teacher', { path: `/courses/${c.cid}/assignments` })).toMatchObject({
      ok: true,
      data: { status: 413, body: { error: { code: 'common.errPayloadTooLarge' } } },
    });
  });

  it('writes drafts only: questions and assignments, whatever status is asked; no exam, no peer review without teacher:content', async () => {
    const c = await classroom();
    const DRAFT = MCP_SCOPES.teacher.filter((scope) => scope !== 'teacher:content');
    const post = (path: string, body: Record<string, unknown>, over: Partial<McpCallInput> = {}) =>
      via(c.ta, DRAFT, { method: 'POST', path: `/courses/${c.cid}/${path}`, body, ...over });
    for (const body of [question, { ...question, status: 'ready' }, { ...question, kind: 'set', status: 'ready', open_at: 1 }]) {
      expect(await post('activities', body)).toMatchObject({ ok: true, data: { status: 201, body: { status: 'draft' } } });
    }
    expect(await post('activities', { ...question, kind: 'exam', title: 'Final' })).toEqual({ ok: false, code: 'forbidden' });
    expect(await post('activities', { kind: 'peer', peer: {} })).toEqual({ ok: false, code: 'forbidden' });
    const exam = {
      method: 'POST',
      path: `/courses/${c.cid}/activities`,
      body: { ...question, kind: 'exam', title: 'Final', status: 'ready' },
    } as const;
    expect(await via(c.ta, 'teacher', exam)).toMatchObject({ ok: true, data: { status: 201, body: { kind: 'exam', status: 'draft' } } });

    const key = crypto.randomUUID();
    const hw = () => post('assignments', { title: 'HW', status: 'published' }, { idempotencyKey: key });
    const first = await hw();
    expect(first).toMatchObject({ ok: true, data: { status: 201, body: { status: 'draft' } } });
    expect(await hw()).toEqual(first);
    const entry = await d1
      .prepare('SELECT ua FROM audit_events WHERE course_id = ? AND actor_id = ? ORDER BY id DESC LIMIT 1')
      .bind(c.cid, c.ta.id)
      .first();
    expect(entry).toEqual({ ua: 'UniCou-MCP' });
  });

  it('a student writes down an exam date of their own', async () => {
    const u = await createUser();
    const body = { title: 'Midterm', exam_at: Date.now() + 86_400_000 };
    expect(await status(u, 'student', { method: 'POST', path: '/me/study-exams', body })).toBe(201);
    expect(await via(u, 'student', { path: '/me/study-plan' })).toMatchObject({
      ok: true,
      data: { status: 200, body: { events: [{ title: 'Midterm' }] } },
    });
  });
});

describe('the role in each course', () => {
  /** Every allowlisted call about one course, with this classroom's ids. */
  const rows = (kind: 'student' | 'teacher', c: Awaited<ReturnType<typeof classroom>>) =>
    MCP_SCOPES[kind]
      .flatMap((s) => mcpCallsOf(s))
      // What changes or deletes something has tests of its own.
      .filter(
        ([method, path]) =>
          path.includes('{id}') && (method === 'GET' || /^\/courses\/\{id\}\/(activities|assignments|announcements)$/.test(path)),
      )
      .map(([method, path]) => {
        const [, gone] = /^\/(\w+)\/\{id\}\/deleted$/.exec(path) ?? [];
        if (gone !== undefined) return { method, path: path.replace('{id}', c.deleted[gone as keyof typeof c.deleted]), body: {} };
        const id = path.startsWith('/courses')
          ? c.cid
          : path.startsWith('/assignments')
            ? c.hid
            : path.startsWith('/announcements')
              ? c.nid
              : path.startsWith('/discussions')
                ? c.did
                : path.startsWith('/attendance-schedules')
                  ? c.schedule
                  : path.startsWith('/attendance')
                    ? c.sheet
                    : /\/(exam-stats|windows|monitor)$/.test(path)
                      ? c.exam
                      : c.aid;
        // A second id names a student (a message thread, an attendance record), a class session or a deleted reply.
        const second = path.includes('/class-sessions/') ? c.session : path.endsWith('/deleted') ? c.deletedReply : c.student.id;
        return { method, path: path.replace('{id}', id).replace('{id}', second), body: { ...question, title: 'T' } };
      });

  it('teacher scopes: owner and TA pass every route, a student of the course none (their open questions least of all)', async () => {
    const c = await classroom();
    expect((await call('POST', `/activities/${c.aid}/open`, { headers: await bearer(c.teacher) })).status).toBe(200);
    // Any member may read it in the App…
    expect((await call('GET', `/activities/${c.aid}`, { headers: await bearer(c.student) })).status).toBe(200);
    for (const r of rows('teacher', c)) {
      expect.soft([r.path, await status(c.student, 'teacher', r)]).toEqual([r.path, 403]);
      const seen = await status(c.ta, 'teacher', r);
      // 409: allowed, but these two only have figures once the run is closed.
      const fine = /\/(exam-stats|item-analysis)$/.test(r.path) ? [409] : [200, 201, 202];
      expect.soft(fine, `${r.method} ${r.path}: ${seen}`).toContain(seen);
    }
  });

  it('student scopes: students only, not the course’s teacher or TA', async () => {
    const c = await classroom();
    await d1.prepare('UPDATE courses SET student_history_enabled = 1 WHERE id = ?').bind(c.cid).run();
    for (const r of rows('student', c)) {
      expect.soft([r.path, await status(c.teacher, 'student', r)]).toEqual([r.path, 403]);
      expect.soft([r.path, await status(c.ta, 'student', r)]).toEqual([r.path, 403]);
      // The grade stays hidden until the course shows it; an activity that is not released is not there.
      const seen = r.path.endsWith('/me/grade') ? 403 : r.path.startsWith('/activities') ? 404 : 200;
      expect.soft([r.path, await status(c.student, 'student', r)]).toEqual([r.path, seen]);
    }
  });

  it('a TA who is a student elsewhere works only in the course they assist', async () => {
    const mine = await classroom();
    const other = await classroom();
    await addMember(other.cid, mine.ta, 'student', 2);
    expect(await status(mine.ta, 'teacher', { path: `/activities/${mine.aid}` })).toBe(200);
    expect(await status(mine.ta, 'teacher', { path: `/activities/${other.aid}` })).toBe(403);
    expect(await status(mine.ta, 'student', { path: `/courses/${other.cid}` })).toBe(200);
    const third = await classroom();
    expect(await status(mine.ta, 'teacher', { path: `/activities/${third.aid}` })).toBe(404);
  });

  it('one connection with every scope: in each course only those of the role held there', async () => {
    const mine = await classroom();
    const other = await classroom();
    await addMember(other.cid, mine.ta, 'student', 2);
    for (const c of [mine, other]) await d1.prepare('UPDATE courses SET student_history_enabled = 1 WHERE id = ?').bind(c.cid).run();
    expect((await call('POST', `/activities/${other.aid}/open`, { headers: await bearer(other.teacher) })).status).toBe(200);
    // The routes both roles have scopes for.
    const shared = (r: { method: string; path: string }) =>
      r.method === 'GET' && mcpScopeAllows(MCP_SCOPES.student, 'GET', r.path) && mcpScopeAllows(MCP_SCOPES.teacher, 'GET', r.path);
    const reached = (r: { path: string }, s: unknown) => [r.path, s === 403 ? 403 : 'reached'];
    for (const r of rows('teacher', other)) {
      expect.soft(reached(r, await status(mine.ta, CLASSROOM, r))).toEqual([r.path, shared(r) ? 'reached' : 403]);
    }
    for (const r of rows('student', mine).filter((x) => !shared(x))) {
      expect.soft([r.path, await status(mine.ta, CLASSROOM, r)]).toEqual([r.path, 403]);
    }
    // Staff of the course read one announcement since teacher:messages lists it.
    expect(await status(mine.ta, CLASSROOM, { path: `/announcements/${mine.nid}` })).toBe(200);
    for (const r of rows('teacher', mine)) expect.soft(reached(r, await status(mine.ta, CLASSROOM, r))).toEqual([r.path, 'reached']);
    // Drafts of the other course stay out of the lists both roles can read.
    const draft = await call('POST', `/courses/${other.cid}/assignments`, {
      headers: await bearer(other.teacher),
      body: { title: 'DRAFT' },
    });
    expect(draft.status).toBe(201);
    expect(JSON.stringify(await via(mine.ta, CLASSROOM, { path: `/courses/${other.cid}/assignments` }))).not.toContain('DRAFT');
  });

  it('nothing a student gets holds a question, open or not', async () => {
    const c = await classroom();
    const secret = 'SECRET-PROMPT';
    await d1.prepare('UPDATE courses SET student_history_enabled = 1 WHERE id = ?').bind(c.cid).run();
    await d1.prepare('UPDATE activity_items SET prompt = ? WHERE activity_id IN (?, ?)').bind(secret, c.aid, c.exam).run();
    await d1.prepare('UPDATE activities SET title = ? WHERE id IN (?, ?)').bind(secret, c.aid, c.exam).run();
    const headers = await bearer(c.teacher);
    for (const id of [c.aid, c.exam]) expect((await call('POST', `/activities/${id}/open`, { headers })).status).toBe(200);
    const hidden = await call('POST', `/courses/${c.cid}/assignments`, { headers, body: { title: secret } });
    expect(hidden.status).toBe(201);
    const paths = ['/courses', '/me/timetable', '/me/study-plan', ...rows('student', c).map((r) => r.path)];
    // Also when the connection holds teacher scopes, for a course taught elsewhere.
    const calls = [
      ...paths.map((path) => ({ scopes: scopesFor('student'), path })),
      ...[...paths, ...rows('teacher', c).flatMap((r) => (r.method === 'GET' ? [r.path] : []))].map((path) => ({
        scopes: CLASSROOM,
        path,
      })),
    ];
    for (const { scopes, path } of calls) {
      const r = await via(c.student, scopes, { path });
      expect(r.ok, path).toBe(true);
      expect(JSON.stringify(r), path).not.toContain(secret);
    }
  });
});

describe('administrators', () => {
  it('every admin row answers for a platform admin; a school admin sees one school and no audit log', async () => {
    const [own, foreign] = [await createSchool(), await createSchool()];
    const teacherAt = (schoolId: string) => createUser({ role: 'teacher', schoolId });
    const [mine, theirs] = [await teacherAt(own), await teacherAt(foreign)];
    const [ownCourse, foreignCourse] = [await createCourse(mine), await createCourse(theirs)];
    const platform = await createUser({ role: 'admin' });
    const school = await createUser({ role: 'admin', adminScope: 'school', schoolId: own });
    // The reads of admin:manage differ by rank and name other things than courses: manage.test.ts.
    const scopes = MCP_SCOPES.admin.filter((s) => s !== 'admin:manage');
    for (const [method, path] of scopes.flatMap((s) => mcpCallsOf(s)).filter(([m]) => m === 'GET')) {
      const p = path.replace('{id}', ownCourse);
      expect.soft([p, await status(platform, 'admin', { method, path: p })]).toEqual([p, 200]);
      expect.soft([p, await status(school, 'admin', { method, path: p })]).toEqual([p, p === '/admin/audit' ? 403 : 200]);
    }
    expect(await status(school, 'admin', { path: `/admin/courses/${foreignCourse}` })).toBe(404);
    const users = JSON.stringify(await via(school, 'admin', { path: '/admin/users' }));
    expect(users).toContain(mine.id);
    expect(users).not.toContain(theirs.id);
    expect(await status(school, 'admin', { path: '/admin/stats/engagement', query: { school_id: foreign } })).toBe(403);
  });
});

/** The second layer: what the API does with such an access token when the gateway's own checks are not there. */
describe('an access token with the mcp claim, without the gateway', () => {
  const token = async (u: { id: string }, mcp: unknown) => ({
    Authorization: `Bearer ${await signJwt(testBindings.SECRET_KEY, 'access', u.id, { auth_time: nowSeconds(), fam: crypto.randomUUID(), tv: 0, mcp }, { ttlSeconds: 60 })}`,
  });

  it('reaches its scopes’ calls and nothing else', async () => {
    const c = await classroom();
    const headers = await token(c.teacher, { scopes: ['teacher:read'] });
    expect((await call('GET', `/activities/${c.aid}`, { headers })).status).toBe(200);
    for (const [method, path] of [
      ['GET', '/me'],
      ['GET', `/courses/${c.cid}?open=true`],
      ['HEAD', `/courses/${c.cid}`],
      ['GET', `/courses/${c.cid}/members`],
      ['POST', `/courses/${c.cid}/activities`],
      ['POST', `/activities/${c.aid}/open`],
      ['DELETE', `/activities/${c.aid}`],
      ['POST', `/courses/${c.cid}/live/ticket`],
      ['POST', '/auth/logout-all'],
    ] as const) {
      const res = await call(method, path, { headers, ...(method === 'POST' ? { body: {} } : {}) });
      expect.soft([method, path, res.status]).toEqual([method, path, 403]);
    }
    const student = await token(c.student, { scopes: ['teacher:read'] });
    expect((await call('GET', `/activities/${c.aid}`, { headers: student })).status).toBe(403);
  });

  it('a claim we do not write, or MCP switched off: 403', async () => {
    const u = await createUser();
    const good = { scopes: ['student:read'] };
    expect((await call('GET', '/courses', { headers: await token(u, good) })).status).toBe(200);
    for (const bad of [null, {}, { scopes: [] }, { scopes: ['student:read', 'root'] }]) {
      const res = await call('GET', '/courses', { headers: await token(u, bad) });
      expect([res.status, await errCode(res)]).toEqual([403, 'common.errForbidden']);
    }
    const off = await call('GET', '/courses', { headers: await token(u, good), env: testEnv({ MCP_ENABLED: '0' }) });
    expect(off.status).toBe(403);
  });

  it('an ordinary session is not touched by any of it, MCP on or off', async () => {
    const c = await classroom();
    for (const MCP_ENABLED of ['1', '0']) {
      const env = testEnv({ MCP_ENABLED });
      const get = async (u: { id: string }, path: string) => (await call('GET', path, { headers: await bearer(u), env })).status;
      expect(await get(c.teacher, '/me')).toBe(200);
      expect(await get(c.teacher, `/courses/${c.cid}/members`)).toBe(200);
      expect(await get(c.student, `/courses/${c.cid}?open=true`)).toBe(200);
    }
  });

  it('a call token is short: the gateway’s own expires after a minute', async () => {
    const u = await createUser();
    const headers = await token(u, { scopes: ['student:read'] });
    at(Date.now() + 61_000);
    expect((await call('GET', '/courses', { headers })).status).toBe(401);
  });
});
