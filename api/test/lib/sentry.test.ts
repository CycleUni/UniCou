/** What leaves for Sentry (SDD §22.76): the error and the route, never an address, a body, a cookie or a person's details. */
import type { ErrorEvent } from '@sentry/cloudflare';
import { afterEach, describe, expect, it, vi } from 'vitest';
import { captureError, sentryOptions, withErrorReports } from '../../src/lib/sentry';
import { testEnv } from '../helpers/app';

describe('sentryOptions.beforeSend', () => {
  it('keeps the method, the user id and the tags only', async () => {
    const event: ErrorEvent = {
      type: undefined,
      transaction: 'GET /api/v1/calendar/feed-secret.ics',
      tags: { route: '/api/v1/calendar/:file' },
      user: { id: 'u1', email: 'a@school.edu', ip_address: '203.0.113.9' },
      request: {
        method: 'GET',
        url: 'https://x.example/api/v1/calendar/feed-secret.ics?q=Wang',
        query_string: 'q=Wang',
        headers: { cookie: 'c' },
        cookies: { c: '1' },
        data: '{"student_no":"S1"}',
      },
      breadcrumbs: [{ category: 'fetch', data: { url: 'https://school.example/api?cursor=secret' } }],
    };
    const sent = await sentryOptions(testEnv()).beforeSend?.(event, {});
    expect(sent).toEqual({
      type: undefined,
      tags: { route: '/api/v1/calendar/:file' },
      user: { id: 'u1' },
      request: { method: 'GET' },
      breadcrumbs: [{ category: 'fetch', data: { url: 'https://school.example/api' } }],
    });
  });
});

describe('errors of a request', () => {
  afterEach(() => vi.unstubAllGlobals());

  /** Answers one request with [respond]; what went to Sentry, one text per envelope. */
  async function reported(respond: () => Promise<Response>, headers: Record<string, string> = {}, dsn = 'https://key@sentry.example/1') {
    const sent: string[] = [];
    vi.stubGlobal('fetch', (_url: string, init: { body: string | Uint8Array }) => {
      sent.push(typeof init.body === 'string' ? init.body : new TextDecoder().decode(init.body));
      return Promise.resolve(new Response('{}'));
    });
    const later: Promise<unknown>[] = [];
    const ctx = { waitUntil: (p: Promise<unknown>) => void later.push(p), passThroughOnException: () => undefined, props: {} };
    const request = new Request('https://x.example/api/v1/calendar/feed-secret.ics?q=Wang', { headers });
    const answer = await withErrorReports(request, { ...testEnv(), SENTRY_DSN: dsn }, ctx as unknown as ExecutionContext, respond).catch(
      (e: unknown) => e,
    );
    for (let n = 0; n < later.length; n++) await later[n];
    return { sent, answer };
  }
  const ok = () => Promise.resolve(new Response('ok'));

  it('reports a captured error with its route, level and user, behind the response', async () => {
    const { sent, answer } = await reported(() => {
      captureError(new Error('captured one'), { route: '/calendar/:file', userId: 'u1', level: 'warning', tags: { reason: 'db' } });
      return ok();
    });
    expect((answer as Response).status).toBe(200);
    expect(sent).toHaveLength(1);
    const event = JSON.parse(sent[0]?.split('\n')[2] ?? '') as ErrorEvent;
    expect(event.exception?.values?.[0]?.value).toBe('captured one');
    expect(event).toMatchObject({ tags: { route: '/calendar/:file', reason: 'db' }, user: { id: 'u1' }, level: 'warning' });
    expect(sent[0]).not.toMatch(/feed-secret|Wang/);
  });

  it('reports what nothing caught, and still throws it', async () => {
    const { sent, answer } = await reported(() => Promise.reject(new Error('uncaught one')));
    expect(answer).toMatchObject({ message: 'uncaught one' });
    expect(sent).toHaveLength(1);
    expect(sent[0]).toContain('uncaught one');
  });

  it('sends nothing for a request without an error, whatever its trace header asks', async () => {
    const trace = { 'sentry-trace': `${'a'.repeat(32)}-${'b'.repeat(16)}-1` };
    expect((await reported(ok, trace)).sent).toEqual([]);
    // With 0 the SDK obeys that header; only leaving it out turns traces off.
    expect(sentryOptions(testEnv())).not.toHaveProperty('tracesSampleRate');
  });

  it('sends nothing without a DSN', async () => {
    const { sent } = await reported(
      () => {
        captureError(new Error('disabled one'), {});
        return ok();
      },
      {},
      '',
    );
    expect(sent).toEqual([]);
  });
});
