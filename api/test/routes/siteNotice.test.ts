import { DOWN } from '../pg';
import { d1 } from '../pg';
/** Site notice and public status (SDD §22.50.2). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { _resetCacheMemo, bumpVersion } from '../../src/lib/cache';
import { nowSeconds } from '../../src/lib/time';
import { issueSession } from '../../src/services/accounts/sessions';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';

const platformAdmin = () => createUser({ role: 'admin' });
const status = async () => (await call('GET', '/status')).json<{ status: string; notice: Record<string, unknown> | null }>();

describe('site notice', () => {
  it('publish → everyone sees it; republish gets a new id; withdraw → gone; all audited', async () => {
    const admin = await platformAdmin();
    const headers = await bearer(admin);
    expect(await status()).toEqual({ status: 'ok', notice: null, sso_schools: [] });

    const put = await call('PUT', '/admin/site-notice', { headers, body: { level: 'warning', message_zh: ' 週六凌晨維護 ' } });
    expect(put.status).toBe(200);
    const first = (await put.json<{ notice: { id: string } }>()).notice;
    const seen = await call('GET', '/status');
    expect(seen.headers.get('Cache-Control')).toBe('public, max-age=30');
    const body = await seen.json<{ status: string; notice: Record<string, unknown> }>();
    expect(Object.keys(body)).toEqual(['status', 'notice', 'sso_schools']);
    expect(body.notice).toMatchObject({ id: first.id, level: 'warning', message_zh: '週六凌晨維護', message_en: '', ends_at: null });
    expect(Object.keys(body.notice).sort()).toEqual(['ends_at', 'id', 'level', 'message_en', 'message_zh', 'published_at']);

    const again = await call('PUT', '/admin/site-notice', { headers, body: { level: 'info', message_zh: '完成' } });
    expect((await again.json<{ notice: { id: string } }>()).notice.id).not.toBe(first.id);

    expect((await call('DELETE', '/admin/site-notice', { headers })).status).toBe(204);
    expect((await status()).notice).toBeNull();
    expect((await call('DELETE', '/admin/site-notice', { headers })).status).toBe(204);

    const { results } = await d1
      .prepare(`SELECT action FROM audit_events WHERE actor_id = ? AND action LIKE 'site_notice.%' ORDER BY id`)
      .bind(admin.id)
      .all<{ action: string }>();
    expect(results.map((r) => r.action)).toEqual(['site_notice.publish', 'site_notice.publish', 'site_notice.withdraw']);
  });

  it('an ended notice is not shown, and one cannot be published already ended', async () => {
    const headers = await bearer(await platformAdmin());
    const past = await call('PUT', '/admin/site-notice', { headers, body: { level: 'info', message_zh: 'x', ends_at: Date.now() - 1 } });
    expect(past.status).toBe(400);
    expect(await errCode(past)).toBe('common.errValidation');
    await call('PUT', '/admin/site-notice', { headers, body: { level: 'info', message_zh: 'x', ends_at: Date.now() + 60_000 } });
    expect((await status()).notice).not.toBeNull();
    await d1
      .prepare(
        `UPDATE platform_settings SET value_json = (jsonb_set(value_json::jsonb, '{ends_at}', '1'::jsonb))::text WHERE key = 'site.notice'`,
      )
      .run();
    await bumpVersion(env, 'site-notice'); // a raw UPDATE skips the cache bump that publish does
    expect((await status()).notice).toBeNull();
    // The admin still sees what is stored.
    expect((await (await call('GET', '/admin/site-notice', { headers })).json<{ notice: unknown }>()).notice).not.toBeNull();
  });

  it('rides on GET /me and the refresh answer exactly as /status shows it, and damage there never fails them', async () => {
    const admin = await platformAdmin();
    const headers = await bearer(admin);
    const u = await createUser();
    let token = (await issueSession(env, u.id, 0, 'native')).refreshToken;
    const seen = async () => {
      const me = await call('GET', '/me', { headers: await bearer(u) });
      expect(me.status).toBe(200);
      const refreshed = await call('POST', '/auth/refresh', { body: { refresh_token: token }, browser: false });
      expect(refreshed.status).toBe(200);
      const body = await refreshed.json<{ refresh_token: string; user: Record<string, unknown> }>();
      token = body.refresh_token;
      const mine = await me.json<Record<string, unknown>>();
      expect(body.user).toEqual(mine);
      expect(mine).toHaveProperty('site_notice');
      return mine.site_notice;
    };
    expect(await seen()).toBeNull();
    await call('PUT', '/admin/site-notice', { headers, body: { level: 'warning', message_zh: '維護', message_en: 'Maintenance' } });
    const { notice } = await status();
    expect(notice).not.toBeNull();
    expect(await seen()).toEqual(notice);

    const store = (json: string) => d1.prepare(`UPDATE platform_settings SET value_json = ? WHERE key = 'site.notice'`).bind(json).run();
    for (const damaged of [JSON.stringify({ ...notice, ends_at: 1 }), 'not json', 'null']) {
      await store(damaged);
      expect(await seen(), damaged).toBeNull();
    }
  });

  it('says degraded, and nothing else, when the database cannot be read', async () => {
    const broken = testEnv({
      UNICOU_DB: { connectionString: DOWN } as unknown as Hyperdrive,
    });
    _resetCacheMemo(); // as in an isolate whose copy ran out: the version check is what finds D1 down
    const res = await call('GET', '/status', { env: broken });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ status: 'degraded', notice: null, sso_schools: [] });
  });

  it('platform admins only, with a recent sign-in', async () => {
    const school = await createUser({ role: 'admin', adminScope: 'school' });
    const body = { level: 'info', message_zh: 'x' };
    expect((await call('PUT', '/admin/site-notice', { headers: await bearer(school), body })).status).toBe(403);
    const stale = await bearer(await platformAdmin(), { authTime: nowSeconds() - 3600 });
    const res = await call('PUT', '/admin/site-notice', { headers: stale, body });
    expect(await errCode(res)).toBe('auth.errRecentSignInRequired');
  });
});
