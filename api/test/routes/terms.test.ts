/** Terms of Service / Privacy Policy consent (migration 0014): nothing but the consent flow works until accepted. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode, testEnv } from '../helpers/app';
import { acceptTermsFor, bearer, createUser } from '../helpers/fixtures';

const consents = (userId: string) =>
  env.UNICOU_DB.prepare('SELECT version, accepted_at FROM user_consents WHERE user_id = ? ORDER BY version')
    .bind(userId)
    .all<{ version: string; accepted_at: number }>()
    .then((r) => r.results);

describe('terms consent', () => {
  it('blocks the API until the current version is accepted, then records version and time', async () => {
    const u = await createUser({ termsAccepted: false });
    const h = await bearer(u);
    expect(await errCode(await call('GET', '/me/home', { headers: h }))).toBe('auth.errTermsRequired');
    expect((await call('GET', '/me/home', { headers: h })).status).toBe(403);

    const me = await call('GET', '/me', { headers: h });
    expect(me.status).toBe(200);
    expect((await me.json<{ terms: unknown }>()).terms).toEqual({ version: POLICY.TERMS_VERSION, accepted_at: null });

    const before = Date.now();
    const res = await call('POST', '/me/terms', { headers: h, body: { version: POLICY.TERMS_VERSION } });
    expect(res.status).toBe(200);
    const body = await res.json<{ terms: { version: string; accepted_at: number } }>();
    expect(body.terms.version).toBe(POLICY.TERMS_VERSION);
    expect(body.terms.accepted_at).toBeGreaterThanOrEqual(before);
    expect(await consents(u.id)).toEqual([{ version: POLICY.TERMS_VERSION, accepted_at: body.terms.accepted_at }]);

    expect((await call('GET', '/me/home', { headers: h })).status).toBe(200);
  });

  it('accepting again keeps the first time; an old version is refused', async () => {
    const u = await createUser({ termsAccepted: false });
    const h = await bearer(u);
    expect(await errCode(await call('POST', '/me/terms', { headers: h, body: { version: '2000-01-01' } }))).toBe('auth.errTermsOutdated');
    expect(await consents(u.id)).toEqual([]);
    await call('POST', '/me/terms', { headers: h, body: { version: POLICY.TERMS_VERSION } });
    const [first] = await consents(u.id);
    await call('POST', '/me/terms', { headers: h, body: { version: POLICY.TERMS_VERSION } });
    expect(await consents(u.id)).toEqual([first]);
    const audits = await env.UNICOU_DB.prepare(
      `SELECT COUNT(*) AS n FROM audit_events WHERE actor_id = ? AND action = 'account.terms_accept'`,
    )
      .bind(u.id)
      .first<{ n: number }>();
    expect(audits?.n).toBe(1);
  });

  it('a consent to an earlier version does not count (the terms changed)', async () => {
    const u = await createUser({ termsAccepted: false });
    await acceptTermsFor(u, '2000-01-01');
    const h = await bearer(u);
    expect(await errCode(await call('GET', '/me/timetable', { headers: h }))).toBe('auth.errTermsRequired');
    const me = await (await call('GET', '/me', { headers: h })).json<{ terms: { accepted_at: number | null } }>();
    expect(me.terms.accepted_at).toBeNull();
  });

  it('sign-out and account deletion still work without consent', async () => {
    const u = await createUser({ termsAccepted: false });
    expect((await call('POST', '/auth/logout', { headers: await bearer(u) })).status).toBe(204);
    expect((await call('DELETE', '/me', { headers: await bearer(u) })).status).toBe(204);
  });

  it('needs a session', async () => {
    expect((await call('POST', '/me/terms', { body: { version: POLICY.TERMS_VERSION } })).status).toBe(401);
  });
});

describe('GET /config terms links', () => {
  it('serves the document URLs and version from vars', async () => {
    const res = await call('GET', '/config', {
      env: testEnv({ PRIVACY_URL: 'https://legal.example/privacy', TERMS_URL: ' https://legal.example/terms ' }),
    });
    const body = await res.json<Record<string, unknown>>();
    expect(body).toMatchObject({
      privacy_url: 'https://legal.example/privacy',
      terms_url: 'https://legal.example/terms',
      terms_version: POLICY.TERMS_VERSION,
    });
  });
});
