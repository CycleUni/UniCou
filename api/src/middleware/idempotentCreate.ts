/**
 * Idempotency-Key for the REST create endpoints (assignments, discussions, courses, ...). Optional: a request without the header
 * is untouched and costs nothing. With one (a UUID, middleware/idempotency.ts), the first request claims `(user_id, key)` in
 * `idempotency_keys`, runs, and stores its 2xx answer; for IDEMPOTENCY_TTL a repeat with the same body gets that answer back
 * (`Idempotent-Replayed: true`) without creating a second row. Cost with a key: two statements (claim, store).
 *  - the same key with another method, path or body → 422 common.errIdempotencyMismatch
 *  - the same key while the first request still runs → 409 common.errConflict (the client retries after a moment)
 *  - a request that fails (not 2xx) releases the key, so fixing the cause and retrying with the same key works
 *  - a claim whose request never finished (crash) can be taken over after CLAIM_STALE_MS
 * Mount it AFTER authentication, validation and the permission checks: only a request that would have been accepted is stored,
 * and the key is private to the user.
 */
import { and, eq, lt, or, isNull, sql } from 'drizzle-orm';
import type { Context, MiddlewareHandler } from 'hono';
import { createDb, idempotencyKeys } from '../db';
import type { AppEnv } from '../env';
import { sha256Hex } from '../lib/crypto';
import { AppError } from '../lib/errors';
import { POLICY } from '../lib/policy';
import { SECOND } from '../lib/time';
import { getAuth } from './auth';
import { IDEMPOTENCY_HEADER, REPLAYED_HEADER, optionalIdempotencyKey } from './idempotency';

/** A claim with no stored answer older than this belongs to a request that died; a retry may take it over. */
export const CLAIM_STALE_MS = 60 * SECOND;

interface Stored {
  contentType: string;
  body: string;
}

/** The validated JSON body re-serialized (validate('json', …) ran before; the raw stream is already consumed). */
function bodyOf(c: Context<AppEnv>): string {
  try {
    return JSON.stringify((c.req as unknown as { valid(target: 'json'): unknown }).valid('json') ?? null);
  } catch {
    return '';
  }
}

export const idempotentCreate = (): MiddlewareHandler<AppEnv> => {
  const validateKey = optionalIdempotencyKey();
  return async (c, next) => {
    if (c.req.header(IDEMPOTENCY_HEADER) === undefined || c.req.header(IDEMPOTENCY_HEADER) === '') return next();
    await validateKey(c, () => Promise.resolve());
    const key = c.get('idemKey');
    if (key === undefined) return next();

    const userId = getAuth(c).userId;
    const hash = await sha256Hex(`${c.req.method} ${new URL(c.req.url).pathname}\n${bodyOf(c)}`);
    const db = createDb(c.env.UNICOU_DB);
    const t = new Date();
    const expiresAt = new Date(t.getTime() + POLICY.IDEMPOTENCY_TTL);

    const claimed = await db
      .insert(idempotencyKeys)
      .values({ userId, key, requestHash: hash, expiresAt })
      .onConflictDoUpdate({
        target: [idempotencyKeys.userId, idempotencyKeys.key],
        set: { requestHash: hash, status: null, response: null, createdAt: t, expiresAt },
        // Only an expired row or a dead claim is taken over; a live one is somebody's answer.
        setWhere: or(
          lt(idempotencyKeys.expiresAt, t),
          and(isNull(idempotencyKeys.status), lt(idempotencyKeys.createdAt, new Date(t.getTime() - CLAIM_STALE_MS))),
        ),
      })
      .returning({ key: idempotencyKeys.key });

    if (claimed.length === 0) {
      const [row] = await db
        .select()
        .from(idempotencyKeys)
        .where(and(eq(idempotencyKeys.userId, userId), eq(idempotencyKeys.key, key)));
      // Released between the claim and this read: let the client retry rather than guess.
      if (row === undefined) throw new AppError('common.errConflict');
      if (row.requestHash !== hash) throw new AppError('common.errIdempotencyMismatch');
      if (row.status === null || row.response === null) throw new AppError('common.errConflict');
      const stored = row.response as Stored;
      return new Response(stored.body, {
        status: row.status,
        headers: { 'Content-Type': stored.contentType, [REPLAYED_HEADER]: 'true' },
      });
    }

    const release = () => db.delete(idempotencyKeys).where(and(eq(idempotencyKeys.userId, userId), eq(idempotencyKeys.key, key)));
    try {
      await next();
    } catch (e) {
      await release();
      throw e;
    }
    const res = c.res;
    if (res.status < 200 || res.status >= 300) {
      await release();
      return;
    }
    const stored: Stored = { contentType: res.headers.get('Content-Type') ?? 'application/json', body: await res.clone().text() };
    await db
      .update(idempotencyKeys)
      .set({ status: res.status, response: sql`${JSON.stringify(stored)}::jsonb` })
      .where(and(eq(idempotencyKeys.userId, userId), eq(idempotencyKeys.key, key)));
  };
};
