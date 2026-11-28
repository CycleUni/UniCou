import { env } from 'cloudflare:workers';
import type { Env } from '../../src/env';

export const API = 'http://localhost:8787';
export const APP_ORIGIN = 'http://localhost:8080';

/** A fresh env object (fresh origin-config memo) with overrides. */
export function testEnv(overrides: Partial<Env> = {}): Env {
  return { ...env, ...overrides };
}

import { createExecutionContext, waitOnExecutionContext } from 'cloudflare:test';
import { app } from '../../src/app';

export interface CallOpts {
  body?: unknown;
  headers?: Record<string, string>;
  env?: Env;
  /** Browser-like call from the App origin (default true). */
  browser?: boolean;
}

/** Call the real app at /api/v1<path>. */
export async function call(method: string, path: string, opts: CallOpts = {}): Promise<Response> {
  const headers: Record<string, string> = {
    ...(opts.browser === false ? {} : { Origin: APP_ORIGIN, 'Sec-Fetch-Site': 'same-site' }),
    ...opts.headers,
  };
  const init: RequestInit = { method, headers };
  if (opts.body !== undefined) {
    headers['Content-Type'] = 'application/json';
    init.body = JSON.stringify(opts.body);
  }
  const ctx = createExecutionContext();
  const res = await app.request(`${API}/api/v1${path}`, init, opts.env ?? testEnv(), ctx);
  await waitOnExecutionContext(ctx);
  return res;
}

export async function errCode(res: Response): Promise<string> {
  return (await res.clone().json<{ error: { code: string } }>()).error.code;
}

/** Fake UNICOU_EMAIL_QUEUE that records messages. */
export function fakeEmailQueue() {
  const sent: unknown[] = [];
  const queue = {
    send: (body: unknown) => {
      sent.push(body);
      return Promise.resolve();
    },
    sendBatch: (msgs: Iterable<{ body: unknown }>) => {
      for (const m of msgs) sent.push(m.body);
      return Promise.resolve();
    },
  } as unknown as Queue;
  return { sent, queue };
}

/** Parse Set-Cookie headers into name → raw attribute string. */
export function setCookies(res: Response): Map<string, string> {
  const out = new Map<string, string>();
  for (const line of res.headers.getSetCookie()) {
    const name = line.slice(0, line.indexOf('='));
    out.set(name, line);
  }
  return out;
}

export function cookieValue(setCookieLine: string | undefined): string {
  if (setCookieLine === undefined) return '';
  const first = setCookieLine.split(';')[0] ?? '';
  return first.slice(first.indexOf('=') + 1);
}
