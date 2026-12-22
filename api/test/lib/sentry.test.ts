/** What leaves for Sentry (SDD §22.76): the error and the route, never an address, a body, a cookie or a person's details. */
import type { ErrorEvent, EventHint } from '@sentry/cloudflare';
import { describe, expect, it } from 'vitest';
import { sentryOptions } from '../../src/lib/sentry';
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
    const sent = await sentryOptions(testEnv()).beforeSend?.(event, {} as EventHint);
    expect(sent).toEqual({
      type: undefined,
      tags: { route: '/api/v1/calendar/:file' },
      user: { id: 'u1' },
      request: { method: 'GET' },
      breadcrumbs: [{ category: 'fetch', data: { url: 'https://school.example/api' } }],
    });
  });
});
