import { Hono } from 'hono';
import { describe, expect, it } from 'vitest';
import { z } from 'zod';
import type { AppEnv } from '../../src/env';
import { readCapped } from '../../src/lib/body';
import { AppError } from '../../src/lib/errors';
import { POLICY } from '../../src/lib/policy';
import { errorHandler } from '../../src/middleware/error';
import { requestId } from '../../src/middleware/requestId';
import { validate } from '../../src/middleware/validate';
import { testEnv } from '../helpers/app';

type ErrBody = { error: { code: string; fields?: Record<string, string>; max_bytes?: number } };

const bodySchema = z.object({
  title: z.string().min(1, 'courses.validation.titleRequired'),
  count: z.number().int().max(10),
});

const h = new Hono<AppEnv>()
  .use('*', requestId())
  .post('/json', validate('json', bodySchema), (c) => c.json(c.req.valid('json')))
  .post('/submission', validate('json', z.object({ blob: z.string() }), { limit: 'submission' }), (c) =>
    c.json({ n: c.req.valid('json').blob.length }),
  )
  .post('/optional', validate('json', z.object({ token: z.string().optional() }), { optional: true }), (c) => c.json(c.req.valid('json')))
  .get('/query', validate('query', z.object({ limit: z.coerce.number().int().max(100) })), (c) => c.json(c.req.valid('query')))
  .get('/items/:id', validate('param', z.object({ id: z.uuid() })), (c) => c.json(c.req.valid('param')));
h.onError(errorHandler);

const env = testEnv();
const post = (path: string, body: string, ct = 'application/json') =>
  h.request(path, { method: 'POST', body, headers: { 'Content-Type': ct } }, env);

describe('validate (zod, SDD §7 #16)', () => {
  it('optional body: an empty JSON-typed body is treated as {} (dio sends the header without a body)', async () => {
    const res = await post('/optional', '');
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({});
    expect((await post('/optional', '{"token":"x"}')).status).toBe(200);
    expect((await post('/optional', '{bad')).status).toBe(400);
    // Required bodies still reject emptiness.
    expect((await post('/json', '')).status).toBe(400);
  });

  it('passes parsed data to the handler', async () => {
    const res = await post('/json', JSON.stringify({ title: 'Calculus', count: 3 }));
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ title: 'Calculus', count: 3 });
  });

  it('reports i18n keys per field, falling back to common.validation.<code>', async () => {
    const res = await post('/json', JSON.stringify({ title: '', count: 'x' }));
    expect(res.status).toBe(400);
    const body = await res.json<ErrBody>();
    expect(body.error.code).toBe('common.errValidation');
    expect(body.error.fields).toEqual({ title: 'courses.validation.titleRequired', count: 'common.validation.invalid_type' });
  });

  it('rejects malformed JSON', async () => {
    const res = await post('/json', '{"title":');
    expect(res.status).toBe(400);
    expect((await res.json<ErrBody>()).error.fields).toEqual({ _: 'common.validation.invalidJson' });
  });

  it('rejects a non-JSON content type with 415', async () => {
    const res = await post('/json', 'title=x', 'application/x-www-form-urlencoded');
    expect(res.status).toBe(415);
  });

  it('rejects bodies over JSON_BODY_MAX with 413 while streaming', async () => {
    const big = JSON.stringify({ title: 'x'.repeat(POLICY.JSON_BODY_MAX), count: 1 });
    const res = await post('/json', big);
    expect(res.status).toBe(413);
    expect((await res.json<ErrBody>()).error).toMatchObject({ code: 'common.errPayloadTooLarge', max_bytes: POLICY.JSON_BODY_MAX });
  });

  it('uses the larger submission cap when asked', async () => {
    const res = await post('/submission', JSON.stringify({ blob: 'x'.repeat(100 * 1024) }));
    expect(res.status).toBe(200);
  });

  it('validates query and path params', async () => {
    expect((await h.request('/query?limit=5', {}, env)).status).toBe(200);
    expect((await h.request('/query?limit=500', {}, env)).status).toBe(400);
    expect((await h.request('/items/0190f5c4-8a2b-7c3d-9e4f-0123456789ab', {}, env)).status).toBe(200);
    const bad = await h.request('/items/not-a-uuid', {}, env);
    expect(bad.status).toBe(404); // SDD §9.1: malformed path ids → common.errNotFound
  });
});

describe('readCapped', () => {
  const stream = (chunks: number[]) =>
    new ReadableStream<Uint8Array>({
      start(ctrl) {
        for (const n of chunks) ctrl.enqueue(new Uint8Array(n));
        ctrl.close();
      },
    });

  it('concatenates chunks under the cap', async () => {
    const r = new Request('http://x/', { method: 'POST', body: stream([3, 4, 5]), duplex: 'half' } as RequestInit);
    expect((await readCapped(r, 12)).byteLength).toBe(12);
  });

  it('aborts once the streamed total exceeds the cap (no Content-Length)', async () => {
    const r = new Request('http://x/', { method: 'POST', body: stream([8, 8]), duplex: 'half' } as RequestInit);
    await expect(readCapped(r, 10)).rejects.toBeInstanceOf(AppError);
  });

  it('rejects early on a declared Content-Length over the cap', async () => {
    const r = new Request('http://x/', { method: 'POST', body: 'abc', headers: { 'Content-Length': '999' } });
    await expect(readCapped(r, 10)).rejects.toMatchObject({ code: 'common.errPayloadTooLarge' });
  });

  it('returns empty for a bodiless request', async () => {
    expect((await readCapped(new Request('http://x/'), 10)).byteLength).toBe(0);
  });
});
