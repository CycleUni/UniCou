import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { Env } from '../../src/env';
import { configWarnings, logConfigWarningsOnce } from '../../src/lib/envCheck';

const prod = (over: Partial<Env> = {}): Env => ({ ...env, ENVIRONMENT: 'production', APP_ORIGINS: '', ...over });

afterEach(() => vi.restoreAllMocks());

describe('configWarnings', () => {
  it('is empty outside production, whatever the values', () => {
    for (const environment of ['development', 'test', 'staging'] as const) {
      expect(configWarnings({ ...env, ENVIRONMENT: environment, SECRET_KEY: 'x', TURNSTILE_SITE_KEY: 'TODO_X' })).toEqual([]);
    }
  });

  it('is empty for a sound production configuration', () => {
    expect(configWarnings(prod())).toEqual([]);
  });

  it('flags a short or missing SECRET_KEY without printing it', () => {
    const short = configWarnings(prod({ SECRET_KEY: 'short-secret' }));
    expect(short).toHaveLength(1);
    expect(short[0]).toContain('SECRET_KEY');
    expect(short[0]).not.toContain('short-secret');
    expect(configWarnings(prod({ SECRET_KEY: undefined }))).toHaveLength(1);
  });

  it('flags an empty or TODO_ placeholder TURNSTILE_SITE_KEY', () => {
    expect(configWarnings(prod({ TURNSTILE_SITE_KEY: 'TODO_TURNSTILE_SITE_KEY' }))).toEqual([
      expect.stringContaining('TURNSTILE_SITE_KEY'),
    ]);
    expect(configWarnings(prod({ TURNSTILE_SITE_KEY: ' ' }))).toHaveLength(1);
  });

  it('reports what the fail-closed origin check refuses (http origin, bad mode) without throwing', () => {
    expect(configWarnings(prod({ APP_ORIGINS: 'http://example.com' }))).toEqual([expect.stringContaining('APP_ORIGINS')]);
    expect(configWarnings(prod({ WEB_AUTH_MODE: 'weird' as never }))).toEqual([expect.stringContaining('WEB_AUTH_MODE')]);
    expect(configWarnings(prod({ SMOKE_ENABLED: '1' }))).toEqual([expect.stringContaining('SMOKE_ENABLED')]);
  });
});

describe('logConfigWarningsOnce', () => {
  it('logs each warning at fatal level once per env object and never throws', () => {
    const spy = vi.spyOn(console, 'error').mockImplementation(() => undefined);
    const e = prod({ TURNSTILE_SITE_KEY: 'TODO_X' });
    logConfigWarningsOnce(e);
    logConfigWarningsOnce(e);
    expect(spy).toHaveBeenCalledTimes(1);
    expect(JSON.parse(String(spy.mock.calls[0]?.[0]))).toMatchObject({ level: 'fatal', msg: 'configuration warning' });
    expect(() => {
      logConfigWarningsOnce({ ENVIRONMENT: 'production' } as unknown as Env);
    }).not.toThrow();
  });
});
