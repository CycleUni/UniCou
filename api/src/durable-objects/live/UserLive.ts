/**
 * One per user: the Home page's live channel (SDD §22.10). Courses live in their own CourseLive; Home spans all
 * of a user's courses, so CourseLive tells each member's UserLive when something on Home may have changed
 * (an attendance sheet or activity opened or closed) and every open Home socket of that user gets a
 * `home.changed` nudge. Most nudges carry the row to add or the id to remove, already filtered for this member the
 * way GET /me/home filters it (homeNudge.ts); a bare one (course id and kind only) makes Home re-read GET /me/home.
 * With no socket open, a nudge costs nothing.
 */
import { DurableObject } from 'cloudflare:workers';
import type { Env } from '../../env';
import type { HomeLive } from '../../services/home/home';
import { POLICY } from '../../lib/policy';
import { now as clockNow } from '../../lib/time';
import type { HomeHint } from './homeHints';
import { CLOSE, makeRoomForSocket, SUBPROTOCOL } from './protocol';

interface Attachment {
  uid: string;
  connectedAt: number;
  expiresAt: number;
}

/** What changed (`attendance` or `activity`), and how: add / replace a row, remove one, or (no `op`) re-read Home. */
export type HomeNudge =
  | { course_id: string; kind: 'attendance' | 'activity' }
  | { course_id: string; kind: 'attendance' | 'activity'; op: 'upsert'; item: HomeLive }
  | { course_id: string; kind: 'attendance' | 'activity'; op: 'remove'; id: string };

/** DO name for a user. */
export const userLiveName = (userId: string) => `user:${userId}`;

export class UserLive extends DurableObject<Env> {
  /** Upgrade forwarded by the Worker after the ticket check; the user id comes from the Worker, never the client. */
  override fetch(request: Request): Response {
    if (request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') return new Response(null, { status: 426 });
    const uid = request.headers.get('X-UniCou-User');
    if (uid === null || uid === '') return new Response(null, { status: 400 });
    const pair = new WebSocketPair();
    const [client, server] = [pair[0], pair[1]];
    // The DO is one person's, so every socket here is theirs.
    makeRoomForSocket(this.ctx.getWebSockets(), (ws) => (ws.deserializeAttachment() as Attachment).connectedAt, POLICY.LIVE_CONN_PER_USER);
    this.ctx.acceptWebSocket(server);
    const t = clockNow();
    server.serializeAttachment({
      uid,
      connectedAt: t,
      expiresAt: t + POLICY.LIVE_CONN_MAX_AGE - Math.floor(Math.random() * POLICY.LIVE_CONN_AGE_JITTER),
    } satisfies Attachment);
    return new Response(null, { status: 101, webSocket: client, headers: { 'Sec-WebSocket-Protocol': SUBPROTOCOL } });
  }

  override webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): void {
    const t = clockNow();
    if (this.expired(ws, t)) return;
    if (typeof message !== 'string' || message.length > 2048) return;
    let type: unknown;
    try {
      type = (JSON.parse(message) as { type?: unknown }).type;
    } catch {
      return;
    }
    // `hello` (every (re)connect): an empty snapshot — Home reloads itself after a reconnect.
    if (type === 'hello') this.send(ws, 'snapshot', {}, t);
    else if (type === 'ping') this.send(ws, 'pong', {}, t);
  }

  override webSocketClose(): void {
    // Hibernation API: nothing to clean up.
  }

  /**
   * Called by CourseLive; a no-op when the user has no Home open. `hints` (homeHints.ts) are what happened in the course
   * for someone outside it: ONE `home.hint` frame carries all of them, so a window's worth costs the socket one message.
   * A type an older App does not know is ignored by it.
   */
  notify(nudges: HomeNudge[], hints: HomeHint[] = []): void {
    const t = clockNow();
    for (const ws of this.ctx.getWebSockets()) {
      if (this.expired(ws, t)) continue;
      for (const n of nudges) this.send(ws, 'home.changed', n, t);
      if (hints.length > 0) this.send(ws, 'home.hint', { hints }, t);
    }
  }

  /**
   * Called by the friends service when a request to this user was made, accepted or withdrawn: one `friends.changed` frame (no
   * data) so an open App re-reads its friends list once. A no-op when no socket is open (the common case), no storage.
   */
  friendsChanged(): void {
    const t = clockNow();
    for (const ws of this.ctx.getWebSockets()) {
      if (!this.expired(ws, t)) this.send(ws, 'friends.changed', {}, t);
    }
  }

  /** Connections are re-authorised periodically (a banned user's socket must not live forever). */
  private expired(ws: WebSocket, t: number): boolean {
    const att = ws.deserializeAttachment() as Attachment | null;
    if (att !== null && t < att.expiresAt) return false;
    try {
      ws.close(CLOSE.EXPIRED, 'expired');
    } catch {
      // already closing
    }
    return true;
  }

  private send(ws: WebSocket, type: string, data: unknown, ts: number): void {
    try {
      ws.send(JSON.stringify({ v: 1, type, seq: 0, ts, data }));
    } catch {
      // socket already closing
    }
  }
}
