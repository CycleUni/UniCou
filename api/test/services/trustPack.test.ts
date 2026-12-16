/** School review pack (SDD §22.44): follows this deployment's settings and the policy values; no secrets inside. */
import { env } from 'cloudflare:workers';
import { strFromU8, unzipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import type { Env } from '../../src/env';
import { POLICY } from '../../src/lib/policy';
import { processors, renderReviewPack, retentionRows, reviewPackZip } from '../../src/services/admin/trustPack';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createSchool, createUser } from '../helpers/fixtures';

const OFF: Partial<Env> = {
  AUTH_BACKEND: 'local',
  TURNSTILE_SITE_KEY: '',
  GOOGLE_CLIENT_ID: '',
  APPLE_CLIENT_IDS: '',
  APPLE_SERVICES_ID: '',
  FCM_SERVICE_ACCOUNT: '',
  GA_MEASUREMENT_ID: '',
  CLARITY_PROJECT_ID: '',
  SENTRY_DSN: '',
  SUPPORT_EMAIL: '',
};
const withVars = (vars: Partial<Env>): Env => ({ ...testEnv(), ...OFF, ...vars });
const enabled = (e: Env) =>
  processors(e)
    .filter((p) => p.enabled)
    .map((p) => p.name.split('（')[0]);

describe('review pack', () => {
  it('lists only what this deployment turns on', () => {
    // Cloudflare hosts everything; the Web App always loads Google's sign-in script.
    expect(enabled(withVars({}))).toEqual(['Cloudflare', 'Google Identity Services 腳本']);
    const on = enabled(
      withVars({
        AUTH_BACKEND: 'uniauth',
        TURNSTILE_SITE_KEY: '0x4AAA',
        GOOGLE_CLIENT_ID: 'x.apps.googleusercontent.com',
        APPLE_CLIENT_IDS: 'com.example.app',
        FCM_SERVICE_ACCOUNT: JSON.stringify({ client_email: 'a@b.c', private_key: 'k' }),
        GA_MEASUREMENT_ID: 'G-TEST',
        CLARITY_PROJECT_ID: 'abc',
        SENTRY_DSN: 'https://k@o.ingest.sentry.io/1',
      }),
    );
    expect(on).toHaveLength(processors(withVars({})).length);
  });

  it('names every third-party host the server code calls', () => {
    const hosts = processors(withVars({})).flatMap((p) => p.hosts);
    // The https:// literals api/src fetches (school systems are configured per school and described separately).
    for (const h of [
      'api.cloudflare.com',
      'challenges.cloudflare.com',
      'www.googleapis.com',
      'appleid.apple.com',
      'fcm.googleapis.com',
      'oauth2.googleapis.com',
    ])
      expect(hosts).toContain(h);
  });

  it('takes the retention periods from the policy table', () => {
    const text = retentionRows()
      .map((r) => r.retention)
      .join('\n');
    expect(text).toContain(`${POLICY.AUDIT_RETENTION_DAYS} 天`);
    expect(text).toContain(`${POLICY.EXPORT_RETENTION_DAYS} 天`);
    expect(text).toContain(`${POLICY.ATT_GPS_RETENTION_DAYS} 天`);
  });

  it('never prints setting values, and marks what is not filled in', () => {
    const html = renderReviewPack(withVars({ SENTRY_DSN: 'https://secretkey@sentry.example/1', GA_MEASUREMENT_ID: 'G-HIDDEN' }), 0);
    expect(html).not.toContain('secretkey');
    expect(html).not.toContain('G-HIDDEN');
    expect(html).toContain('聯絡窗口：【待填】');
    expect(html).toContain('待法務審閱');
    expect(html).toContain('非合規聲明');
  });

  it('puts the audit log in only when asked, without IP addresses', async () => {
    await env.UNICOU_DB.prepare(
      `INSERT INTO audit_events (id, actor_id, action, ip, ua, created_at) VALUES ('a1', 'u1', 'course.create', '203.0.113.9', 'UA/1', 1)`,
    ).run();
    expect(Object.keys(unzipSync(await reviewPackZip(testEnv(), { includeAudit: false })))).toEqual(['unicou-review-pack.html']);
    const files = unzipSync(await reviewPackZip(testEnv(), { includeAudit: true }));
    const csv = strFromU8(files['audit-log.csv'] ?? new Uint8Array());
    expect(csv).toContain('course.create');
    expect(csv).not.toContain('203.0.113.9');
    expect(csv).not.toContain('UA/1');
  });

  it('GET /admin/trust-pack: a zip for admins, the audit log for platform admins only, and the download is audited', async () => {
    const platform = await createUser({ role: 'admin' });
    const school = await createUser({ role: 'admin', adminScope: 'school', schoolId: await createSchool() });

    const res = await call('GET', '/admin/trust-pack?include_audit=true', { headers: await bearer(platform) });
    expect(res.status).toBe(200);
    expect(res.headers.get('Content-Type')).toBe('application/zip');
    expect(Object.keys(unzipSync(new Uint8Array(await res.arrayBuffer())))).toContain('audit-log.csv');

    expect((await call('GET', '/admin/trust-pack', { headers: await bearer(school) })).status).toBe(200);
    const refused = await call('GET', '/admin/trust-pack?include_audit=true', { headers: await bearer(school) });
    expect(refused.status).toBe(403);
    expect(await errCode(refused)).toBe('common.errForbidden');

    const n = await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE action = 'admin.trust_pack_download'`).first<{
      n: number;
    }>();
    expect(n?.n).toBe(2);
  });
});
