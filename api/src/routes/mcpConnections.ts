/** /api/v1/me/mcp-connections: the caller's own AI tool connections (docs/11-mcp-server.md §2.4). No MCP scope reaches it. */
import { Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { recordDisconnect } from '../mcp/connections';
import { endMcpConnection, mcpConnections } from '../mcp/site';
import { getAuth, requireAuth } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { requestMeta } from './helpers';

const idParam = z.object({ gid: z.string().regex(/^[A-Za-z0-9_-]{1,64}$/, 'common.validation.invalidId') });

export const mcpConnectionRoutes = new Hono<AppEnv>()
  .get('/', requireAuth(), platformRateLimit('mcp-connections', '30/min'), async (c) => {
    const { userId, tokenVersion } = getAuth(c);
    c.header('Cache-Control', 'private, no-store');
    return c.json({ results: await mcpConnections(c.env, c.executionCtx as ExecutionContext, userId, tokenVersion) });
  })
  .delete('/:gid', requireAuth(), validate('param', idParam), platformRateLimit('mcp-connections', '30/min'), noBody(), async (c) => {
    const { userId } = getAuth(c);
    const { gid } = c.req.valid('param');
    // Somebody else's id is not found: the store is only ever asked under the caller's own.
    if (!(await endMcpConnection(c.env, c.executionCtx as ExecutionContext, userId, gid))) throw new AppError('common.errNotFound');
    await recordDisconnect(c.env, userId, gid, requestMeta(c));
    return c.body(null, 204);
  });
