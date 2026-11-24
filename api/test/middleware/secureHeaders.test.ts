import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { API, testEnv } from '../helpers/app';

describe('secureHeaders (SDD §7 #31)', () => {
  it('sets the API security headers', async () => {
    const res = await app.request(`${API}/api/v1/health`, {}, testEnv());
    const h = res.headers;
    expect(h.get('Content-Security-Policy')).toBe("default-src 'none'; frame-ancestors 'none'");
    expect(h.get('Strict-Transport-Security')).toContain('max-age=');
    expect(h.get('X-Content-Type-Options')).toBe('nosniff');
    expect(h.get('Referrer-Policy')).toBe('strict-origin-when-cross-origin');
    expect(h.get('X-Frame-Options')).toBe('DENY');
    expect(h.get('Cross-Origin-Resource-Policy')).toBe('same-site');
    expect(h.get('Permissions-Policy')).toBe('geolocation=(self), camera=(self)');
    expect(h.get('Cross-Origin-Embedder-Policy')).toBeNull();
  });

  it('also applies to 404 and error responses', async () => {
    const res = await app.request(`${API}/elsewhere`, {}, testEnv());
    expect(res.status).toBe(404);
    expect(res.headers.get('X-Content-Type-Options')).toBe('nosniff');
    expect(res.headers.get('Cross-Origin-Resource-Policy')).toBe('same-site');
  });

  it('uses CORP cross-origin for /api/v1/files/* only in bearer mode', async () => {
    const bearer = testEnv({ WEB_AUTH_MODE: 'bearer' });
    const files = await app.request(`${API}/api/v1/files/x`, {}, bearer);
    expect(files.headers.get('Cross-Origin-Resource-Policy')).toBe('cross-origin');
    const other = await app.request(`${API}/api/v1/health`, {}, bearer);
    expect(other.headers.get('Cross-Origin-Resource-Policy')).toBe('same-site');
    const cookieFiles = await app.request(`${API}/api/v1/files/x`, {}, testEnv());
    expect(cookieFiles.headers.get('Cross-Origin-Resource-Policy')).toBe('same-site');
  });
});
