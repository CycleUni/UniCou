/**
 * What was changed through an AI tool (docs/11-mcp-server.md §8):
 *  - GET  /ai-changes?course_id=       of a course, or without one the person's own things
 *  - PUT  /ai-changes/dismissals       close the notice of one kind of thing
 *  - POST /ai-changes/{iid}/undo       take one back
 */
import { Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getAuth, requireAuth, signedInWith } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { aiChangesRead } from '../mcp/changesList';
import { MCP_TARGETS } from '../mcp/rules/types';
import { params, uuid } from '../schemas/common';

const listQuery = z.object({ course_id: uuid.optional() });
const dismissBody = z.object({
  course_id: uuid.nullable().default(null),
  target: z.enum(MCP_TARGETS),
  /** `created_at` of the newest change that was shown. */
  until: z.number().int().positive(),
});

// The gateway imports the app, and the app this file.
const changes = () => import('../mcp/changes');

const signedInList = signedInWith((db, userId, c) => {
  const q = listQuery.safeParse(c.req.query()).data;
  return q && aiChangesRead(db, userId, q.course_id);
});

export const aiChangeRoutes = new Hono<AppEnv>()
  .get('/', signedInList.guard, validate('query', listQuery), (c) => {
    const list = signedInList.of(c);
    if (list === null) throw new AppError('common.errNotFound');
    c.header('Cache-Control', 'private, no-store');
    return c.json(list);
  })
  .put('/dismissals', requireAuth(), platformRateLimit('ai-changes', '60/min'), validate('json', dismissBody), async (c) => {
    const { course_id, target, until } = c.req.valid('json');
    await (await changes()).dismissAiChanges(c.env, getAuth(c).userId, course_id, target, until);
    return c.body(null, 204);
  })
  .post('/:iid/undo', requireAuth(), platformRateLimit('ai-changes', '60/min'), validate('param', params.iid), noBody(), async (c) => {
    const { userId, authTime, family, tokenVersion } = getAuth(c);
    const session = { auth_time: authTime, fam: family, tv: tokenVersion };
    const clientIp = c.req.header('CF-Connecting-IP');
    const by = { env: c.env, ctx: c.executionCtx as ExecutionContext, userId, session, clientIp };
    await (await changes()).undoAiChange(by, c.req.valid('param').iid);
    return c.body(null, 204);
  });
