import { env } from 'cloudflare:workers';
import type { Env } from '../../src/env';
import type { DeliverItem } from '../../src/services/notify/push';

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

/**
 * Limits count in fixed windows cut on the clock, so a test that spends a whole budget fails when a window ends halfway.
 * Wait for the next window when less than `needMs` of this one is left.
 */
export async function roomInWindow(windowMs: number, needMs = 5000): Promise<void> {
  const left = windowMs - (Date.now() % windowMs);
  if (left < needMs) await new Promise((r) => setTimeout(r, left + 50));
}

export async function errCode(res: Response): Promise<string> {
  return (await res.clone().json<{ error: { code: string } }>()).error.code;
}

/** A fake Queue producer that records messages. */
/**
 * What producers queued for push, one entry per recipient: each `deliver` message's items (with `kind: 'deliver'`),
 * other messages as they are.
 */
export function pushItems(sent: readonly unknown[]): (DeliverItem & { kind: string })[] {
  return sent.flatMap((m) => {
    const d = m as { kind?: string; items?: DeliverItem[] };
    return d.kind === 'deliver' && d.items !== undefined
      ? d.items.map((i) => ({ kind: 'deliver', ...i }))
      : [m as DeliverItem & { kind: string }];
  });
}

export function fakeQueue() {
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

/** Adds classes to the caller's own timetable, one request each. */
export async function addPersonalEntries(headers: Record<string, string>, entries: readonly Record<string, unknown>[]): Promise<void> {
  for (const body of entries) {
    const res = await call('POST', '/me/timetable/entries', { headers, body });
    if (res.status !== 201) throw new Error(`timetable entry: ${res.status} ${await res.text()}`);
  }
}
