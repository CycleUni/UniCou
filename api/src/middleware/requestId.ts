/** X-Request-Id (SDD §7 #32): accept a client UUID, otherwise mint a UUIDv7. Runs first in the chain. */
import type { MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { isUuid, uuidv7 } from '../lib/ids';

export const REQUEST_ID_HEADER = 'X-Request-Id';

export const requestId = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const incoming = c.req.header(REQUEST_ID_HEADER);
  const id = incoming !== undefined && isUuid(incoming) ? incoming.toLowerCase() : uuidv7();
  c.set('requestId', id);
  await next();
  c.res.headers.set(REQUEST_ID_HEADER, id);
};
