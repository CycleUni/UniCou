import type { McpResult } from '../../api/src/mcp/contract';

/** An RPC that throws (the API is being deployed, or overloaded) is the same to us as one that answers `unavailable`. */
export async function ask<T>(rpc: Promise<McpResult<T>>): Promise<McpResult<T>> {
  try {
    return await rpc;
  } catch {
    log({ event: 'api_unavailable' });
    return { ok: false, code: 'unavailable' };
  }
}

/** The only way this Worker logs. Never pass arguments, content, URLs, tokens, codes or tickets. */
export function log(fields: Record<string, string | number>): void {
  console.log(JSON.stringify(fields));
}
