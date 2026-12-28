/**
 * One per user: the Home page's live channel (SDD §22.10). Courses live in their own CourseLive; Home spans all
 * of a user's courses, so CourseLive tells each member's UserLive when something on Home may have changed
 * (an attendance sheet or activity opened or closed) and every open Home socket of that user gets a
 * `home.changed` nudge. Most nudges carry the row to add or the id to remove, already filtered for this member the
 * way GET /me/home filters it (homeNudge.ts); a bare one (course id and kind only) makes Home re-read GET /me/home.
 * The same channel also carries the notification center (services/notify/inbox.ts): a new inbox row is pushed as
 * `notification.created` with the row itself, and marking one (or all) read on any device is pushed as
 * `notification.read`, so every open socket lights or clears its unread dot without re-reading GET /notifications.
 * With no socket open, a nudge costs nothing.
 *
 * Every nudge is a Durable Object request, and most of a class sits in the course a nudge comes from. A copy of the App that
 * is the only one with Home open (`alone` in its snapshot, `home.alone` when that changes) says so on its course sockets, and
 * CourseLive then puts `home.changed` there instead (Attachment.home in CourseLive.ts). With Home open twice, the other
 * device needs the nudge, so it comes here.
 */
import { DurableObject } from 'cloudflare:workers';
import type { Env } from '../../env';
import type { HomeLive } from '../../services/home/home';
import { POLICY } from '../../lib/policy';
import { now as clockNow } from '../../lib/time';
import type { HomeHint } from './homeHints';
import { attNumber, CLOSE, makeRoomForSocket, readAttachment, SUBPROTOCOL } from './protocol';
import { wsAllow, wsRatePersist, type WindowState } from './policies/wsRate';

interface Attachment {
  uid: string;
  /** `hello.device_id`: this running copy of the App. Null before its hello, and from an App that sends none. */
  device: string | null;
  connectedAt: number;
  expiresAt: number;
  rate: WindowState;
}

/**
 * An attachment as older code may have left it (readAttachment in protocol.ts): identity and expiry cannot be
 * defaulted — a socket without them is closed and redials — while a missing connect time only makes it the
 * oldest socket when room is made for a new one.
 */
function parseAttachment(raw: Record<string, unknown>): Attachment | null {
  const { uid } = raw;
  const expiresAt = attNumber(raw.expiresAt);
  if (typeof uid !== 'string' || uid === '' || expiresAt === null) return null;
  const rawRate = typeof raw.rate === 'object' && raw.rate !== null ? (raw.rate as Record<string, unknown>) : null;
  const rate: WindowState = {
    start: attNumber(rawRate?.start) ?? 0,
    count: attNumber(rawRate?.count) ?? 0,
  };
  return { uid, device: typeof raw.device === 'string' ? raw.device : null, connectedAt: attNumber(raw.connectedAt) ?? 0, expiresAt, rate };
}

/** What changed (`attendance` or `activity`), and how: add / replace a row, remove one, or (no `op`) re-read Home. */
export type HomeNudge =
  | { course_id: string; kind: 'attendance' | 'activity' }
  | { course_id: string; kind: 'attendance' | 'activity'; op: 'upsert'; item: HomeLive }
  | { course_id: string; kind: 'attendance' | 'activity'; op: 'remove'; id: string };

/** One notification-center row, the same shape GET /notifications lists (NotificationJson in inbox.ts). */
export interface NotificationLiveItem {
  id: string;
  kind: string;
  course_id: string | null;
  course_name: string | null;
  course_color: string | null;
  ref_id: string | null;
  title: string;
  body: string | null;
  created_at: number;
  read_at: number | null;
  link: string;
}

/** DO name for a user. */
export const userLiveName = (userId: string) => `user:${userId}`;

export class UserLive extends DurableObject<Env> {
  /** Rate windows not yet persisted to their socket attachment (see wsRatePersist). */
  private readonly rateMem = new WeakMap<WebSocket, WindowState>();

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    // Heartbeats never wake the object: the same fixed pair as CourseLive (SDD §10.8). The App sends no ping
    // today and reads no pong; a raw `ping` is answered `pong` by the runtime, with no timestamp to parse.
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair('ping', 'pong'));
  }

  /** Upgrade forwarded by the Worker after the ticket check; the user id comes from the Worker, never the client. */
  override fetch(request: Request): Response {
    if (request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') return new Response(null, { status: 426 });
    const uid = request.headers.get('X-UniCou-User');
    if (uid === null || uid === '') return new Response(null, { status: 400 });
    const pair = new WebSocketPair();
    const [client, server] = [pair[0], pair[1]];
    // The DO is one person's, so every socket here is theirs.
    makeRoomForSocket(
      this.ctx.getWebSockets(),
      (ws) => readAttachment(ws, parseAttachment)?.connectedAt ?? Number.NEGATIVE_INFINITY,
      POLICY.LIVE_CONN_PER_USER,
    );
    this.ctx.acceptWebSocket(server);
    const t = clockNow();
    server.serializeAttachment({
      uid,
      device: null,
      connectedAt: t,
      expiresAt: t + POLICY.LIVE_CONN_MAX_AGE - Math.floor(Math.random() * POLICY.LIVE_CONN_AGE_JITTER),
      rate: { start: t, count: 0 },
    } satisfies Attachment);
    return new Response(null, { status: 101, webSocket: client, headers: { 'Sec-WebSocket-Protocol': SUBPROTOCOL } });
  }

  override webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): void {
    const t = clockNow();
    const att = readAttachment(ws, parseAttachment);
    if (att === null) return;
    if (t >= att.expiresAt) {
      try {
        ws.close(CLOSE.EXPIRED, 'expired');
      } catch {
        // already closing
      }
      return;
    }
    const rate = wsAllow(this.rateMem.get(ws) ?? att.rate, t);
    att.rate = rate.state;
    this.rateMem.set(ws, rate.state);
    if (!rate.allowed) {
      try {
        ws.close(CLOSE.RATE, 'rate limited');
      } catch {
        // already closing
      }
      return;
    }
    if (wsRatePersist(att.rate)) ws.serializeAttachment(att);
    if (typeof message !== 'string' || message.length > 2048) return;
    let msg: { type?: unknown; data?: { device_id?: unknown } | null } | null;
    try {
      msg = JSON.parse(message) as typeof msg;
    } catch {
      return;
    }
    // `hello` (every (re)connect): a snapshot without content — Home reloads itself after a reconnect. A heartbeat is the
    // raw `ping` the auto-response answers (constructor); a JSON `ping` frame is not part of the protocol.
    if (msg?.type !== 'hello') return;
    const device = msg.data?.device_id;
    att.device = typeof device === 'string' ? device.slice(0, 64) : null;
    ws.serializeAttachment(att);
    const { open, alone } = this.copies();
    this.send(ws, 'snapshot', { alone }, t);
    if (!alone) for (const other of open) if (other !== ws) this.send(other, 'home.alone', { alone }, t);
  }

  /** The open sockets but `closing`, and whether they are all one copy of the App (one that does not say which counts as another). */
  private copies(closing?: WebSocket): { open: WebSocket[]; alone: boolean } {
    const open = this.ctx.getWebSockets().filter((ws) => ws !== closing && ws.readyState === WebSocket.OPEN);
    const devices = open.map((ws) => readAttachment(ws, parseAttachment)?.device ?? null);
    return { open, alone: devices.length > 0 && devices[0] !== null && devices.every((d) => d === devices[0]) };
  }

  /** Close every open Home socket of this user (revocation, ban, deletion). */
  kick(code: 4001 | 4003 = CLOSE.FORBIDDEN): number {
    let n = 0;
    const reason = code === CLOSE.EXPIRED ? 'expired' : 'forbidden';
    for (const ws of this.ctx.getWebSockets()) {
      try {
        ws.close(code, reason);
        n++;
      } catch {
        // already closing
      }
    }
    return n;
  }

  /** Hibernation API: nothing to clean up, but the copy that is left may be the only one now. */
  override webSocketClose(closed: WebSocket): void {
    const { open, alone } = this.copies(closed);
    if (alone) for (const ws of open) this.send(ws, 'home.alone', { alone }, clockNow());
  }

  /**
   * Called by CourseLive; a no-op when the user has no Home open. `hints` (homeHints.ts) are what happened in the course
   * for someone outside it: ONE `home.hint` frame carries all of them, so a window's worth costs the socket one message.
   * A type an older App does not know is ignored by it.
   */
  notify(nudges: HomeNudge[], hints: HomeHint[] = []): void {
    const t = clockNow();
    // Every socket of this user gets the same frames: serialize once, not once per socket.
    const frames = nudges.map((n) => this.frame('home.changed', n, t));
    if (hints.length > 0) frames.push(this.frame('home.hint', { hints }, t));
    this.broadcast(frames, t);
  }

  /**
   * Called by notifyMany after the inbox row lands; a no-op when the user has no socket open. Every kind is
   * pushed, inbox-only ones included, and neither push_enabled nor sitting an exam holds it: this is the App
   * updating itself, not an FCM push. The row travels whole, so the App can prepend it and light the dot.
   */
  notifyNotification(item: NotificationLiveItem): void {
    const t = clockNow();
    this.broadcast([this.frame('notification.created', { item }, t)], t);
  }

  /**
   * Called after a mark-read lands, so the user's other devices clear the dot too (the marking device gets it
   * as well and treats it as already done). `id` null means read-all.
   */
  notifyNotificationRead(id: string | null): void {
    const t = clockNow();
    this.broadcast([this.frame('notification.read', { id, all: id === null }, t)], t);
  }

  /**
   * Called by the friends service when a request to this user was made, accepted or withdrawn: one `friends.changed` frame (no
   * data) so an open App re-reads its friends list once. A no-op when no socket is open (the common case), no storage.
   */
  friendsChanged(): void {
    const t = clockNow();
    this.broadcast([this.frame('friends.changed', {}, t)], t);
  }

  /** Connections are re-authorized periodically (a banned user's socket must not live forever). */
  private expired(ws: WebSocket, t: number): boolean {
    // A bad attachment is already logged and closed by readAttachment; only a valid but stale one closes here.
    const att = readAttachment(ws, parseAttachment);
    if (att === null) return true;
    if (t < att.expiresAt) return false;
    try {
      ws.close(CLOSE.EXPIRED, 'expired');
    } catch {
      // already closing
    }
    return true;
  }

  private frame(type: string, data: unknown, ts: number): string {
    return JSON.stringify({ v: 1, type, seq: 0, ts, data });
  }

  /** Send already-serialized frames to every live socket of this user. */
  private broadcast(frames: string[], t: number): void {
    if (frames.length === 0) return;
    for (const ws of this.ctx.getWebSockets()) {
      if (this.expired(ws, t)) continue;
      for (const f of frames) this.sendFrame(ws, f);
    }
  }

  private send(ws: WebSocket, type: string, data: unknown, ts: number): void {
    this.sendFrame(ws, this.frame(type, data, ts));
  }

  private sendFrame(ws: WebSocket, frame: string): void {
    try {
      ws.send(frame);
    } catch {
      // socket already closing
    }
  }
}
