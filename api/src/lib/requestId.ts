/**
 * Log-only request id. Taken from the caller (`x-request-id`, else Cloudflare's `cf-ray`) or made here, put on every
 * log line of the request and on the response as `X-Request-Id`, and handed to the queue messages the request produces
 * as `traceId`, so one request can be followed through the logs. Never stored: no database column, no table.
 */
import { AsyncLocalStorage } from 'node:async_hooks';

const store = new AsyncLocalStorage<string>();

/** An id a client or proxy sent is only used when it is short and plain; anything else would be log injection. */
const SAFE = /^[A-Za-z0-9._-]{8,64}$/;

export function pickRequestId(headers: Headers): string {
  const given = headers.get('x-request-id') ?? headers.get('cf-ray');
  return given !== null && SAFE.test(given) ? given : crypto.randomUUID();
}

export function runWithRequestId<T>(id: string, fn: () => T): T {
  return store.run(id, fn);
}

export function currentRequestId(): string | undefined {
  return store.getStore();
}

/** `{ traceId }` for a queue message, or nothing outside a request. */
export function traceField(): { traceId?: string } {
  const id = store.getStore();
  return id === undefined ? {} : { traceId: id };
}
