/**
 * Best-effort background execution via Hono's `executionCtx.waitUntil`.
 * Falls back to awaiting inline when called outside an HTTP request context (e.g. unit tests or DOs).
 */
import { getContext } from 'hono/context-storage';
import { withDb } from '../db';
import type { AppEnv } from '../env';
import { log } from './log';

function runTask(work: () => Promise<unknown>, label: string): Promise<void> {
  const safe = async (): Promise<void> => {
    try {
      await work();
    } catch (e: unknown) {
      log('warn', { msg: 'background.failed', label, err: e instanceof Error ? e.message : String(e) });
    }
  };
  try {
    getContext<AppEnv>().executionCtx.waitUntil(safe());
    return Promise.resolve();
  } catch {
    return safe();
  }
}

/** Schedule non-DB work (e.g. DO notifications) after the HTTP response. */
export function runInBackground(fn: () => Promise<unknown>, label: string): Promise<void> {
  return runTask(fn, label);
}

/** Schedule DB work after the HTTP response inside a fresh `withDb` scope. */
export function runInBackgroundWithDb(fn: () => Promise<unknown>, label: string): Promise<void> {
  return runTask(() => withDb(undefined, fn), label);
}
