import { env } from 'cloudflare:workers';
import { Hono } from 'hono';
import { describe, expect, it, vi } from 'vitest';
import type { AppEnv } from '../../src/env';
import { currentRequestId, traceField } from '../../src/lib/requestId';
import { observe } from '../../src/middleware/observe';

function app() {
  const a = new Hono<AppEnv>();
  a.use('*', observe());
  a.get('/x', (c) => c.json({ id: currentRequestId(), trace: traceField() }));
  return a;
}

describe('observe: log-only request id', () => {
  it('makes an id, sets X-Request-Id, and shows it to code running inside the request', async () => {
    vi.spyOn(console, 'log').mockImplementation(() => undefined);
    const res = await app().request('/x', {}, env);
    const id = res.headers.get('X-Request-Id');
    expect(id).toMatch(/^[0-9a-f-]{36}$/);
    expect(await res.json()).toEqual({ id, trace: { traceId: id } });
  });

  it('reuses a plain incoming x-request-id, falls back to cf-ray, and refuses odd values', async () => {
    vi.spyOn(console, 'log').mockImplementation(() => undefined);
    const a = app();
    expect((await a.request('/x', { headers: { 'x-request-id': 'abc-12345678' } }, env)).headers.get('X-Request-Id')).toBe('abc-12345678');
    expect((await a.request('/x', { headers: { 'cf-ray': '8a1b2c3d4e5f-TPE' } }, env)).headers.get('X-Request-Id')).toBe(
      '8a1b2c3d4e5f-TPE',
    );
    const odd = (await a.request('/x', { headers: { 'x-request-id': 'a b\tc <script>' } }, env)).headers.get('X-Request-Id');
    expect(odd).toMatch(/^[0-9a-f-]{36}$/);
  });

  it('there is no id outside a request, so queue messages made by jobs carry none', () => {
    expect(currentRequestId()).toBeUndefined();
    expect(traceField()).toEqual({});
  });
});
