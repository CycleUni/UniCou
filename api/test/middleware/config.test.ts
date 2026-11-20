import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { ConfigError, normaliseOrigin, parseOriginConfig } from '../../src/lib/origins';
import { API, testEnv } from '../helpers/app';

const base = {
  ENVIRONMENT: 'staging',
  API_ORIGIN: 'https://api.example',
  APP_ORIGINS: '',
  WEB_AUTH_MODE: 'cookie',
  SMOKE_ENABLED: '0',
} as const;

describe('normaliseOrigin', () => {
  it.each([
    ['https://App.Example', 'https://app.example'],
    ['https://app.example:443', 'https://app.example'],
    ['https://app.example:8443', 'https://app.example:8443'],
    [' https://app.example ', 'https://app.example'],
  ])('%s → %s', (input, expected) => {
    expect(normaliseOrigin(input, { allowLocalHttp: false })).toBe(expected);
  });

  it.each([
    '*',
    'https://*.example',
    'http://app.example',
    'https://app.example/',
    'https://app.example/app',
    'app.example',
    'https://u:p@app.example',
    'https://app.example?x=1',
  ])('rejects %s', (input) => {
    expect(() => normaliseOrigin(input, { allowLocalHttp: false })).toThrow(ConfigError);
  });

  it('allows http://localhost only when local http is allowed', () => {
    expect(normaliseOrigin('http://localhost:8080', { allowLocalHttp: true })).toBe('http://localhost:8080');
    expect(() => normaliseOrigin('http://localhost:8080', { allowLocalHttp: false })).toThrow(ConfigError);
  });
});

describe('parseOriginConfig (SDD §4.3 startup checks)', () => {
  it('parses a comma-separated allowlist', () => {
    const cfg = parseOriginConfig({ ...base, APP_ORIGINS: 'https://a.example, https://B.example' });
    expect([...cfg.appOrigins]).toEqual(['https://a.example', 'https://b.example']);
    expect([...cfg.allowed]).toEqual(['https://api.example', 'https://a.example', 'https://b.example']);
  });

  it('treats an empty allowlist as CORS disabled', () => {
    expect(parseOriginConfig(base).appOrigins.size).toBe(0);
  });

  it('rejects APP_ORIGINS equal to API_ORIGIN', () => {
    expect(() => parseOriginConfig({ ...base, APP_ORIGINS: 'https://API.example' })).toThrow(/API_ORIGIN/);
  });

  it('rejects SMOKE_ENABLED=1 in production', () => {
    expect(() => parseOriginConfig({ ...base, ENVIRONMENT: 'production', SMOKE_ENABLED: '1' })).toThrow(/SMOKE_ENABLED/);
  });

  it('rejects unknown WEB_AUTH_MODE', () => {
    expect(() => parseOriginConfig({ ...base, WEB_AUTH_MODE: 'token' as 'cookie' })).toThrow(/WEB_AUTH_MODE/);
  });
});

describe('configGuard fails closed', () => {
  it.each([
    ['wildcard APP_ORIGINS', { APP_ORIGINS: '*' }],
    [
      'non-https APP_ORIGINS in staging',
      { ENVIRONMENT: 'staging' as const, API_ORIGIN: 'https://api.example', APP_ORIGINS: 'http://app.example' },
    ],
    ['smoke in production', { ENVIRONMENT: 'production' as const, API_ORIGIN: 'https://api.example', APP_ORIGINS: '', SMOKE_ENABLED: '1' }],
  ])('503 on %s', async (_name, overrides) => {
    const res = await app.request(`${API}/api/v1/health`, {}, testEnv(overrides));
    expect(res.status).toBe(503);
    const body = await res.json<{ error: { code: string; request_id: string } }>();
    expect(body.error.code).toBe('common.errUnavailable');
    expect(res.headers.get('X-Content-Type-Options')).toBe('nosniff');
  });
});
