import { d1 } from '../pg';
/** School review pack (SDD §22.44): follows this deployment's settings and the policy values; no secrets inside. */
import { strFromU8, unzipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import type { Env } from '../../src/env';
import { resolveUiLocale } from '../../src/lib/localeText';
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
  CF_WEB_ANALYTICS: '',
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
    expect(enabled(withVars({}))).toEqual(['Cloudflare', 'Neon', 'Google Identity Services 腳本']);
    const on = enabled(
      withVars({
        AUTH_BACKEND: 'uniauth',
        TURNSTILE_SITE_KEY: '0x4AAA',
        GOOGLE_CLIENT_ID: 'x.apps.googleusercontent.com',
        APPLE_CLIENT_IDS: 'com.example.app',
        FCM_SERVICE_ACCOUNT: JSON.stringify({ client_email: 'a@b.c', private_key: 'k' }),
        GA_MEASUREMENT_ID: 'G-TEST',
        CLARITY_PROJECT_ID: 'abc',
        CF_WEB_ANALYTICS: '1',
        SENTRY_DSN: 'https://k@o.ingest.sentry.io/1',
      }),
    );
    expect(on).toHaveLength(processors(withVars({})).length);
  });

  it('describes the storage and deletion this version has (SDD §22.76)', () => {
    for (const locale of ['zh-TW', 'en'] as const) {
      const html = renderReviewPack(withVars({}), 0, locale);
      expect(html).not.toMatch(/\bD1\b|Time Travel|軟刪除|soft delete/);
      expect(html).toContain('Neon');
      const text = retentionRows(locale)
        .map((r) => r.retention)
        .join('\n');
      expect(text).toContain(String(POLICY.HW_FILE_RETENTION_DAYS));
    }
    // Passwords are UniAuth's when it is on.
    expect(renderReviewPack(withVars({ AUTH_BACKEND: 'uniauth' }), 0)).not.toContain('PBKDF2');
    expect(renderReviewPack(withVars({}), 0)).toContain('PBKDF2');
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
    await d1
      .prepare(
        `INSERT INTO audit_events (id, actor_id, action, ip, ua, created_at) VALUES ('a1', 'u1', 'course.create', '203.0.113.9', 'UA/1', 1)`,
      )
      .run();
    expect(Object.keys(unzipSync(await reviewPackZip(testEnv(), { includeAudit: false })))).toEqual(['unicou-review-pack.html']);
    const files = unzipSync(await reviewPackZip(testEnv(), { includeAudit: true }));
    const csv = strFromU8(files['audit-log.csv'] ?? new Uint8Array());
    expect(csv).toContain('course.create');
    expect(csv).not.toContain('203.0.113.9');
    expect(csv).not.toContain('UA/1');
  });

  it('renders the whole pack in English, with no Chinese left in the template frame', () => {
    const html = renderReviewPack(withVars({ GA_MEASUREMENT_ID: 'G-TEST' }), 0, 'en');
    expect(html).toContain('<html lang="en">');
    expect(html).toContain('<title>UniCou Data Review Pack</title>');
    expect(html).toContain('1. Data flows');
    expect(html).toContain('2. Personal data categories and retention periods');
    expect(html).toContain('3. Sub-processor list');
    expect(html).toContain('4. Data return and destruction process');
    expect(html).toContain('not a compliance statement');
    expect(html).toContain('pending legal review');
    expect(html).toContain('7. Thirty-minute POC acceptance checklist');
    expect(html).toContain('Contact: [To be completed]');
    expect(html).toContain('Google Analytics 4');
    // The frame, tables, and footnotes are fully translated; only user-written content could carry Chinese, and none is in this fixture.
    expect(html).not.toMatch(/[\u3400-\u9fff\uf900-\ufaff]/);
    expect(JSON.stringify(processors(withVars({}), 'en'))).not.toMatch(/[\u3400-\u9fff\uf900-\ufaff]/);
    const retention = retentionRows('en')
      .map((r) => r.retention)
      .join('\n');
    expect(retention).toContain(`${POLICY.AUDIT_RETENTION_DAYS} days`);
    expect(retention).not.toMatch(/[\u3400-\u9fff\uf900-\ufaff]/);
  });

  it('defaults to the Chinese pack, and localizes the audit CSV header in the zip', async () => {
    expect(renderReviewPack(withVars({}), 0)).toBe(renderReviewPack(withVars({}), 0, 'zh-TW'));
    expect(renderReviewPack(withVars({}), 0)).toContain('UniCou 資料審查包');
    const files = unzipSync(await reviewPackZip(testEnv(), { includeAudit: true, locale: 'en' }));
    expect(strFromU8(files['unicou-review-pack.html'] ?? new Uint8Array())).toContain('UniCou Data Review Pack');
    expect(strFromU8(files['audit-log.csv'] ?? new Uint8Array())).toContain('Time (UTC)');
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

    const n = await d1.prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE action = 'admin.trust_pack_download'`).first<{
      n: number;
    }>();
    expect(n?.n).toBe(2);
  });

  it('GET /admin/trust-pack follows the account locale, not Accept-Language', async () => {
    const packHtml = async (res: Response) =>
      strFromU8(unzipSync(new Uint8Array(await res.arrayBuffer()))['unicou-review-pack.html'] ?? new Uint8Array());

    // An English account gets the English pack even when the browser asks for Chinese.
    const english = await createUser({ role: 'admin', locale: 'en' });
    const enRes = await call('GET', '/admin/trust-pack', {
      headers: { ...(await bearer(english)), 'Accept-Language': 'zh-TW,zh;q=0.9' },
    });
    expect(enRes.status).toBe(200);
    const enHtml = await packHtml(enRes);
    expect(enHtml).toContain('<html lang="en">');
    expect(enHtml).toContain('UniCou Data Review Pack');

    // A Chinese account gets the Chinese pack even when the browser asks for English.
    const chinese = await createUser({ role: 'admin', locale: 'zh-TW' });
    const zhRes = await call('GET', '/admin/trust-pack', {
      headers: { ...(await bearer(chinese)), 'Accept-Language': 'en-US,en;q=0.9' },
    });
    expect(zhRes.status).toBe(200);
    const zhHtml = await packHtml(zhRes);
    expect(zhHtml).toContain('UniCou 資料審查包');
    expect(zhHtml).not.toContain('UniCou Data Review Pack');
  });

  it('resolves the pack locale as account, then Accept-Language, then Traditional Chinese', () => {
    // The account preference wins over the header in both directions.
    expect(resolveUiLocale('en', 'zh-TW,zh;q=0.9')).toBe('en');
    expect(resolveUiLocale('zh-TW', 'en-US,en;q=0.9')).toBe('zh-TW');
    // No account preference (signed out or no stored value): the header decides.
    // The route itself requires an admin sign-in, so this branch is the fallback only.
    expect(resolveUiLocale(null, 'en-US,en;q=0.9')).toBe('en');
    expect(resolveUiLocale(undefined, 'zh-TW,zh;q=0.9')).toBe('zh-TW');
    expect(resolveUiLocale(null, 'zh-TW;q=0.8,en;q=0.9')).toBe('en');
    // Neither source names a supported language: Traditional Chinese.
    expect(resolveUiLocale(null, undefined)).toBe('zh-TW');
    expect(resolveUiLocale(null, 'fr-FR,fr;q=0.9')).toBe('zh-TW');
  });
});
