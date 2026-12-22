import { Hono } from 'hono';
import { describe, expect, it, vi } from 'vitest';
import { app } from '../../src/app';
import type { AppEnv } from '../../src/env';
import { AppError } from '../../src/lib/errors';
import { defaultCacheControl } from '../../src/middleware/cacheControl';
import { errorHandler, notFound } from '../../src/middleware/error';
import { API, testEnv } from '../helpers/app';

function harness() {
  const h = new Hono<AppEnv>();
  h.use('*', defaultCacheControl());
  h.get('/plain', (c) => c.json({ ok: true }));
  h.post('/token', (c) => c.json({ ticket: 'secret' }));
  h.get('/public', (c) => {
    c.header('Cache-Control', 'public, max-age=300, stale-while-revalidate=3600');
    return c.json({ ok: true });
  });
  h.get('/file', () => new Response('file-bytes', { headers: { 'Cache-Control': 'private, max-age=300' } }));
  h.get('/stats', (c) => {
    c.header('Cache-Control', 'private, no-store');
    c.header('Vary', 'Cookie, Authorization');
    return c.json({ ok: true });
  });
  h.get('/public-then-throw', (c) => {
    c.header('Cache-Control', 'public, max-age=60');
    throw new AppError('common.errNotFound');
  });
  h.get('/boom', () => {
    throw new Error('secret internals');
  });
  h.get('/ws', () => {
    const pair = new WebSocketPair();
    return new Response(null, { status: 101, webSocket: pair[1] });
  });
  h.notFound(notFound);
  h.onError(errorHandler);
  return h;
}

describe('defaultCacheControl', () => {
  it('defaults responses without a Cache-Control to private, no-store', async () => {
    const h = harness();
    expect((await h.request('/plain', {}, testEnv())).headers.get('Cache-Control')).toBe('private, no-store');
    const token = await h.request('/token', { method: 'POST' }, testEnv());
    expect(token.headers.get('Cache-Control')).toBe('private, no-store');
  });

  it('keeps an explicit Cache-Control: public, private file, and viewer statistics', async () => {
    const h = harness();
    expect((await h.request('/public', {}, testEnv())).headers.get('Cache-Control')).toBe(
      'public, max-age=300, stale-while-revalidate=3600',
    );
    const file = await h.request('/file', {}, testEnv());
    expect(file.headers.get('Cache-Control')).toBe('private, max-age=300');
    expect(await file.text()).toBe('file-bytes');
    const stats = await h.request('/stats', {}, testEnv());
    expect(stats.headers.get('Cache-Control')).toBe('private, no-store');
    expect(stats.headers.get('Vary')).toBe('Cookie, Authorization');
  });

  it('covers error and not-found responses, forcing no-store over a preset public header', async () => {
    const h = harness();
    const preset = await h.request('/public-then-throw', {}, testEnv());
    expect(preset.status).toBe(404);
    expect(preset.headers.get('Cache-Control')).toBe('private, no-store');
    const missing = await h.request('/missing', {}, testEnv());
    expect(missing.status).toBe(404);
    expect(missing.headers.get('Cache-Control')).toBe('private, no-store');
    const log = vi.spyOn(console, 'error').mockImplementation(() => undefined);
    try {
      const boom = await h.request('/boom', {}, testEnv());
      expect(boom.status).toBe(500);
      expect(boom.headers.get('Cache-Control')).toBe('private, no-store');
    } finally {
      log.mockRestore();
    }
  });

  it('leaves a WebSocket upgrade (101) alone', async () => {
    const res = await harness().request('/ws', {}, testEnv());
    expect(res.status).toBe(101);
    expect(res.headers.get('Cache-Control')).toBeNull();
    expect(res.webSocket).not.toBeNull();
  });

  it('on the real app: public endpoints keep theirs, personalised and 404 get the default', async () => {
    const config = await app.request(`${API}/api/v1/config`, {}, testEnv());
    expect(config.headers.get('Cache-Control')).toBe('public, max-age=300, stale-while-revalidate=3600');
    const periods = await app.request(`${API}/api/v1/periods`, {}, testEnv());
    expect(periods.headers.get('Cache-Control')).toBe('public, max-age=60, stale-while-revalidate=300');
    const status = await app.request(`${API}/api/v1/status`, {}, testEnv());
    expect(status.headers.get('Cache-Control')).toBe('public, max-age=30');
    const health = await app.request(`${API}/api/v1/health`, {}, testEnv());
    expect(health.headers.get('Cache-Control')).toBe('no-store');
    // Unauthenticated personalised read: the 401 error response is no-store too.
    const courses = await app.request(`${API}/api/v1/courses`, {}, testEnv());
    expect(courses.status).toBe(401);
    expect(courses.headers.get('Cache-Control')).toBe('private, no-store');
    const missing = await app.request(`${API}/elsewhere`, {}, testEnv());
    expect(missing.status).toBe(404);
    expect(missing.headers.get('Cache-Control')).toBe('private, no-store');
  });
});
