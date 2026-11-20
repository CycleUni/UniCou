import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { isUuid } from '../../src/lib/ids';
import { API, testEnv } from '../helpers/app';

describe('requestId', () => {
  it('mints a UUIDv7 when the client sends none', async () => {
    const res = await app.request(`${API}/api/v1/health`, {}, testEnv());
    const id = res.headers.get('X-Request-Id') ?? '';
    expect(isUuid(id)).toBe(true);
    expect(id[14]).toBe('7');
  });

  it('echoes a valid client UUID (lowercased)', async () => {
    const mine = '0190F5C4-8A2B-7C3D-9E4F-0123456789AB';
    const res = await app.request(`${API}/api/v1/health`, { headers: { 'X-Request-Id': mine } }, testEnv());
    expect(res.headers.get('X-Request-Id')).toBe(mine.toLowerCase());
  });

  it.each(['abc', '<script>', 'x'.repeat(500)])('replaces an invalid client id %#', async (bad) => {
    const res = await app.request(`${API}/api/v1/health`, { headers: { 'X-Request-Id': bad } }, testEnv());
    const id = res.headers.get('X-Request-Id') ?? '';
    expect(id).not.toBe(bad);
    expect(isUuid(id)).toBe(true);
  });

  it('is present on error responses and matches the body', async () => {
    const res = await app.request(`${API}/api/v1/nope`, {}, testEnv());
    expect(res.status).toBe(404);
    const body = await res.json<{ error: { request_id: string } }>();
    expect(body.error.request_id).toBe(res.headers.get('X-Request-Id'));
  });
});
