import { Hono } from 'hono';
import { describe, expect, it, vi } from 'vitest';
import { app } from '../../src/app';
import type { AppEnv } from '../../src/env';
import { AppError } from '../../src/lib/errors';
import { errorHandler, notFound } from '../../src/middleware/error';
import { API, testEnv } from '../helpers/app';

type ErrBody = { error: { code: string; stack?: string; [k: string]: unknown } };

function harness() {
  const h = new Hono<AppEnv>();
  h.get('/app-error', () => {
    throw new AppError('common.errThrottled', { extra: { wait: 12 }, headers: { 'Retry-After': '12' } });
  });
  h.get('/boom', () => {
    throw new Error('secret internals');
  });
  h.get('/wrapped', () => {
    const pg = Object.assign(new Error('connection timed out'), { name: 'PostgresError', code: '57P01' });
    throw new Error('Failed query: select 1\nparams: secret-param', { cause: pg });
  });
  h.notFound(notFound);
  h.onError(errorHandler);
  return h;
}

describe('errorHandler / notFound (SDD §9.1)', () => {
  it('serialises AppError with code, extra and headers (no request id)', async () => {
    const res = await harness().request('/app-error', {}, testEnv());
    expect(res.status).toBe(429);
    expect(res.headers.get('Retry-After')).toBe('12');
    const body = await res.json<ErrBody>();
    expect(body.error.code).toBe('common.errThrottled');
    expect(body.error.wait).toBe(12);
    expect(body.error).not.toHaveProperty('request_id');
    expect(res.headers.get('X-Request-Id')).toBeNull();
  });

  it('maps unknown errors to 500 common.errInternal, stack only outside staging/production', async () => {
    const dev = await harness().request('/boom', {}, testEnv({ EXPOSE_STACK: '1' }));
    expect(dev.status).toBe(500);
    const devBody = await dev.json<ErrBody>();
    expect(devBody.error.code).toBe('common.errInternal');
    expect(devBody.error.stack).toContain('secret internals');

    // ENVIRONMENT=development alone is not enough: the stack needs EXPOSE_STACK=1 (a local .dev.vars may set it: unset here).
    const quiet = await harness().request('/boom', {}, testEnv({ ENVIRONMENT: 'development', EXPOSE_STACK: undefined }));
    expect(JSON.stringify(await quiet.json())).not.toContain('secret internals');

    const prod = await harness().request('/boom', {}, testEnv({ ENVIRONMENT: 'production', EXPOSE_STACK: undefined }));
    const prodBody = await prod.json<ErrBody>();
    expect(prodBody.error.code).toBe('common.errInternal');
    expect(JSON.stringify(prodBody)).not.toContain('secret internals');
  });

  it('logs what a wrapper hides (the cause chain with its Postgres code), never the response body', async () => {
    const log = vi.spyOn(console, 'error').mockImplementation(() => undefined);
    try {
      const res = await harness().request('/wrapped', {}, testEnv({ ENVIRONMENT: 'production' }));
      expect(res.status).toBe(500);
      const logged = JSON.parse(String(log.mock.calls[0]?.[0])) as { cause?: string[] };
      expect(logged.cause).toEqual(['PostgresError [57P01]: connection timed out']);
      expect(JSON.stringify(await res.json())).not.toContain('timed out');
    } finally {
      log.mockRestore();
    }
  });

  it.each(['/', '/app', '/api', '/api/v2/health', '/apiv1/health', '/health'])('serves 404 outside /api/v1: %s', async (path) => {
    const res = await app.request(`${API}${path}`, {}, testEnv());
    expect(res.status).toBe(404);
    expect((await res.json<ErrBody>()).error.code).toBe('common.errNotFound');
  });

  it('serves /api/v1/health', async () => {
    const res = await app.request(`${API}/api/v1/health`, {}, testEnv());
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ status: 'ok' });
  });
});
