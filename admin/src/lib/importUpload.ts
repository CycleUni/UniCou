/**
 * Sends a file's rows (SDD §22.117): at most 500 a request and two requests at a time. A request that found no server, or a server that
 * asked to wait, is sent again; sending rows twice changes nothing, so the upload goes on from where it stopped.
 */
import { api, ApiError } from './api';
import type { UploadRow } from './importColumns';

/** The API's limits: rows of a request, and bytes of its body (256 KB). */
export const CHUNK_ROWS = 500;
export const CHUNK_BYTES = 240 * 1024;
const PARALLEL = 2;
const TRIES = 8;
const BACKOFF_MAX = 30_000;

export function chunks(rows: readonly UploadRow[]): UploadRow[][] {
  const out: UploadRow[][] = [];
  const encoder = new TextEncoder();
  let chunk: UploadRow[] = [];
  let bytes = 0;
  for (const row of rows) {
    const size = encoder.encode(JSON.stringify(row)).length + 1;
    if (chunk.length > 0 && (chunk.length >= CHUNK_ROWS || bytes + size > CHUNK_BYTES)) {
      out.push(chunk);
      chunk = [];
      bytes = 0;
    }
    chunk.push(row);
    bytes += size;
  }
  if (chunk.length > 0) out.push(chunk);
  return out;
}

export interface Waits {
  sleep: (ms: number) => Promise<void>;
  /** Resolves once the browser has a network again. */
  online: () => Promise<void>;
}

const browser: Waits = {
  sleep: (ms) => new Promise((r) => setTimeout(r, ms)),
  online: () => (navigator.onLine ? Promise.resolve() : new Promise((r) => addEventListener('online', () => r(), { once: true }))),
};

/** Calls [send] until it answers, for what a moment's wait may mend; anything else is thrown at once. */
export async function retried<T>(send: () => Promise<T>, waits: Waits = browser): Promise<T> {
  let failed = 0;
  let throttled = 0;
  for (;;) {
    await waits.online();
    try {
      return await send();
    } catch (e) {
      if (!(e instanceof ApiError)) throw e;
      // The rate limit of the rows: waiting is all it takes, and is no failure.
      if (e.status === 429 && throttled++ < 100) {
        await waits.sleep(Math.max(1, e.retryAfter) * 1000);
        continue;
      }
      if (!(e.status === 0 || e.status === 408 || e.status >= 500) || ++failed >= TRIES) throw e;
      await waits.sleep(Math.min(BACKOFF_MAX, 1000 * 2 ** (failed - 1)));
    }
  }
}

/** The upload of one run's rows; [send] again after a failure sends only what did not arrive. */
export function rowUpload(path: string, rows: readonly UploadRow[], progress: (done: number, total: number) => void, waits?: Waits) {
  const left = new Set(chunks(rows));
  let done = 0;
  return {
    async send(): Promise<void> {
      const queue = [...left];
      let failed = false;
      const worker = async () => {
        for (let chunk = queue.shift(); chunk !== undefined && !failed; chunk = queue.shift()) {
          const body = chunk;
          try {
            await retried(() => api('PUT', `${path}/rows`, { rows: body }), waits);
          } catch (e) {
            failed = true;
            throw e;
          }
          left.delete(chunk);
          done += chunk.length;
          progress(done, rows.length);
        }
      };
      progress(done, rows.length);
      // Both are waited for: none may still be writing when the caller offers to try again.
      const ran = await Promise.allSettled(Array.from({ length: PARALLEL }, worker));
      const refused = ran.find((r) => r.status === 'rejected');
      if (refused !== undefined) throw refused.reason;
    },
  };
}
