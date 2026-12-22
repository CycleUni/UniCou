/**
 * Idempotency-Key (SDD §7 #33, §9.1): a UUID. `requireIdempotencyKey()` for endpoints where it is required
 * (answers, exam submission, check-in, peer review). Replay/mismatch handling lives with the writer
 * (the CourseLive DO keeps `(user_id, key)` for IDEMPOTENCY_TTL).
 */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { isUuid } from '../lib/ids';
import { validationError } from './validate';

export const IDEMPOTENCY_HEADER = 'Idempotency-Key';
export const REPLAYED_HEADER = 'Idempotent-Replayed';

export const requireIdempotencyKey = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const key = c.req.header(IDEMPOTENCY_HEADER);
  if (key === undefined || key === '') throw new AppError('common.errIdempotencyRequired');
  if (!isUuid(key)) throw validationError({ 'Idempotency-Key': 'common.validation.idempotencyKeyFormat' });
  c.set('idemKey', key.toLowerCase());
  await next();
};

/** For endpoints where the key is optional (e.g. POST /courses/{cid}/quick): validated when present. */
export const optionalIdempotencyKey = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const key = c.req.header(IDEMPOTENCY_HEADER);
  if (key !== undefined && key !== '') {
    if (!isUuid(key)) throw validationError({ 'Idempotency-Key': 'common.validation.idempotencyKeyFormat' });
    c.set('idemKey', key.toLowerCase());
  }
  await next();
};
