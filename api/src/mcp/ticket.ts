/**
 * The ticket of an MCP connection (docs/11-mcp-server.md §2.1): a JWT of its own type that the MCP server stores and hands back.
 * It says who, which server, which scopes and until when, so the MCP server can only act for people who approved it. Nothing is
 * stored here: "sign out everywhere" and bans are found by re-reading the account.
 */
import type { Env } from '../env';
import { JwtError, signJwt, verifyJwt, type Claims } from '../lib/jwt';
import type { SessionStamp } from '../services/accounts/uniauthSession';
import type { McpKind, McpScope } from './contract';

export interface TicketExtra {
  kind: McpKind;
  /** The connection's id: the `fam` of the access tokens made from it, so an admin's passkey is recorded against it. */
  gid: string;
  scopes: McpScope[];
  /** users.token_version when it was opened. */
  tv: number;
  /** Epoch seconds of the interactive sign-in at CycleUni. */
  at: number;
  /** Epoch seconds the connection was opened (a renewal keeps it, `iat` moves). */
  st: number;
  /** UniAuth's token version and its last answer (epoch ms), as a refresh family records them. */
  ua: SessionStamp;
}
export type Ticket = Claims<TicketExtra>;

/** [exp] epoch seconds: a renewal passes the one it had, so a connection never outlives its first term. */
export const signTicket = (env: Env, userId: string, t: TicketExtra, exp: number): Promise<string> =>
  signJwt(env.SECRET_KEY, 'mcp', userId, t, { exp });

/** The ticket's contents; null when it is forged, changed, expired or another kind of token. */
export async function readTicket(env: Env, token: unknown): Promise<Ticket | null> {
  if (typeof token !== 'string') return null;
  try {
    return await verifyJwt<TicketExtra>(env.SECRET_KEY, 'mcp', token);
  } catch (e) {
    if (e instanceof JwtError) return null;
    throw e;
  }
}
