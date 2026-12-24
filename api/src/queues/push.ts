/**
 * UNICOU_PUSH_QUEUE consumer (SDD §14.2, §14.3; C-FBK-01, D-18; docs/runbook-push.md §7). See services/notify/push.ts
 * for the message contract. Per message:
 *  fanout  → one read: dedupe(event key), course visible? ref still there? → recipients (active students with a
 *            device token, preference allows, not the actor, not online for live events) → `deliver` messages of
 *            PUSH_CHUNK recipients → record dedupe.
 *  deliver → drop what has outlived its TTL → one read: dedupe(message key and item keys) and the recipients' devices,
 *            re-checking account state and push switches → FCM, at most PUSH_SENDS_PER_INVOCATION
 *            requests per run (Workers free plan: 50 outbound requests per invocation):
 *              sent                         → done
 *              UNREGISTERED / token INVALID → token deleted (one statement per message)
 *              401                          → access token minted again once per run, that device tried again
 *              429 / 5xx / timeout / 403    → a retry message for just those devices after exponential backoff
 *                                             (Retry-After when longer), up to PUSH_MAX_ATTEMPTS and never past the TTL
 *              other 4xx                    → dropped, token kept
 *            devices beyond the budget go on at once in a continuation message → record dedupe.
 *  live_end → each device showing that run of the question (iOS Live Activity / Android Live Update): FCM end
 *            message within the same budget; ended rows go in one statement; the rest go on in a follow-up message
 *            (after a backoff when FCM was busy, up to PUSH_MAX_ATTEMPTS).
 * Retries are new messages, so the queue's own retries (max_retries, then unicou-push-dlq) only cover a consumer that
 * throws; the DLQ consumer logs and reports what lands there.
 * Not configured (no FCM_SERVICE_ACCOUNT) → ack and log. Logs carry ids and statuses only, never tokens.
 */
import { and, eq, exists, inArray, isNull, sql } from 'drizzle-orm';
import { activities, announcements, courseMembers, courses, createDb, deviceTokens, queueDedupe, users, type Database } from '../db';
import { read, readTogether, runRead, type Read } from '../db/read';
import type { Env } from '../env';
import { sha256Hex } from '../lib/crypto';
import { log } from '../lib/log';
import { captureError } from '../lib/sentry';
import { forEachLimit } from '../lib/concurrency';
import { now } from '../lib/time';
import { deleteInvalidTokens, sendableTokensStmt } from '../services/notify/deviceTokens';
import {
  dropCachedAccessToken,
  FcmAuthError,
  fcmDepsFromEnv,
  getAccessToken,
  sendFcmMessage,
  sendToToken,
  type FcmDeps,
  type FcmResult,
} from '../services/notify/fcm';
import { dropLiveActivityRows, liveEndFcmMessage, liveEndTargets, type LiveEndTarget } from '../services/notify/liveActivities';
import { onlineUserIds } from '../services/live/liveClient';
import {
  backoffSeconds,
  deliverChunks,
  eventKey,
  ONLINE_EXCLUDED,
  PUSH_MAX_ATTEMPTS,
  PUSH_SENDS_PER_INVOCATION,
  pushAllowed,
  pushContent,
  pushDelivery,
  pushMessage,
  sendPushMessages,
  type DeliverItem,
  type DeliverMessage,
  type FanoutMessage,
  type LiveEndMessage,
} from '../services/notify/push';

/** Outbound requests in flight at once (a Worker may have six connections waiting for response headers). */
const SEND_CONCURRENCY = 6;
/** This many retryable answers in a row: FCM is having trouble, so the rest of the run waits like a retry. */
const TROUBLE_AFTER = 6;
/** Queues delays a message 12 hours at most; the TTLs keep retries far shorter anyway. */
const MAX_DELAY_SECONDS = 43_200;

const tokenHash = async (token: string) => (await sha256Hex(token)).slice(0, 16);

/** Which of `keys` are already recorded; read together with what the message needs. A failed read is retried by the queue. */
function seenRead(db: Database, keys: readonly string[]): Read<Set<string>> {
  if (keys.length === 0) return read([], () => new Set());
  const seen = db
    .select({ key: queueDedupe.key })
    .from(queueDedupe)
    .where(inArray(queueDedupe.key, [...keys]));
  return read([seen], ([rows]) => new Set(rows.map((r) => r.key)));
}

/** Records `keys` in one statement, only after the work (SDD §14.3). */
async function remember(db: Database, keys: readonly string[]): Promise<void> {
  if (keys.length === 0) return;
  try {
    const t = now();
    await db
      .insert(queueDedupe)
      .values(keys.map((key) => ({ key, createdAt: t })))
      .onConflictDoNothing();
  } catch (e) {
    log('warn', { msg: 'push.dedupe_write_failed', err: String(e) });
  }
}

/** The course (live, visible to students), the announcement or question, and the active students who have a device. */
function fanoutRead(db: Database, m: FanoutMessage) {
  const t = m.event === 'announcement' ? announcements : activities;
  const ref = db
    .select({ title: t.title })
    .from(t)
    .where(and(eq(t.id, m.ref_id), eq(t.courseId, m.course_id), isNull(t.deletedAt)))
    .limit(1);
  const course = db
    .select({ title: courses.title })
    .from(courses)
    .where(and(eq(courses.id, m.course_id), isNull(courses.deletedAt), eq(courses.visibleToStudents, true)))
    .limit(1);
  const students = db
    .select({ id: users.id, locale: users.locale, notify_prefs_json: users.notifyPrefsJson })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        eq(courseMembers.courseId, m.course_id),
        eq(courseMembers.courseRole, 'student'),
        eq(courseMembers.status, 'active'),
        isNull(users.deletedAt),
        eq(users.isActive, true),
        eq(users.isBanned, false),
        exists(
          db
            .select({ x: sql`1` })
            .from(deviceTokens)
            .where(eq(deviceTokens.userId, users.id)),
        ),
      ),
    );
  return read([course, ref, students], ([[c], [r], people]) => ({ course: c, ref: r, students: people }));
}

type FanoutRows = ReturnType<ReturnType<typeof fanoutRead>['of']>;

/** Recipients of a course event: active students of a live, student-visible course who have a device. */
export async function fanoutRecipients(env: Env, m: FanoutMessage, rows?: FanoutRows): Promise<DeliverItem[]> {
  const db = createDb(env.UNICOU_DB);
  const { course, ref, students: results } = rows ?? (await runRead(db, fanoutRead(db, m)));
  if (!course || !ref) return [];
  const online = ONLINE_EXCLUDED[m.event] && results.length > 0 ? await onlineUserIds(env, m.course_id) : new Set<string>();
  return results
    .filter((u) => u.id !== m.actor_id && !online.has(u.id) && pushAllowed(u.notify_prefs_json, m.event))
    .map((u) => ({
      event: m.event,
      user_id: u.id,
      course_id: m.course_id,
      ref_id: m.ref_id,
      locale: u.locale === 'en' ? 'en' : 'zh-TW',
      course_title: course.title,
      ref_title: ref.title,
    }));
}

async function handleFanout(env: Env, message: Message, m: FanoutMessage): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const key = eventKey(m);
  const base = { event: m.event, course_id: m.course_id, message_id: message.id };
  const { seen, rows } = await runRead(db, readTogether({ seen: seenRead(db, [key]), rows: fanoutRead(db, m) }));
  if (seen.has(key)) {
    log('info', { msg: 'push.fanout_duplicate', ...base });
    message.ack();
    return;
  }
  const items = await fanoutRecipients(env, m, rows);
  // Deterministic chunk keys: a fanout that runs again after a crash re-sends chunks that the consumer then skips.
  const chunks = deliverChunks(items, { at: m.at, keyOf: (i) => `${key}#${i}` });
  await sendPushMessages(env.UNICOU_PUSH_QUEUE, chunks);
  await remember(db, [key]);
  log('info', { msg: 'push.fanout', recipients: items.length, messages: chunks.length, ...base });
  message.ack();
}

/**
 * One consumer run: one access token for the whole batch (minted again at most once, after a 401) and the run's budget
 * of FCM requests. PUSH_SENDS_PER_INVOCATION leaves room under the 50 for the OAuth requests.
 */
class FcmSession {
  /** Shared by the sends in flight, so concurrent first sends mint (or read the cache) once. */
  private token: Promise<string> | null = null;
  private current: string | null = null;
  private reminted = false;
  budget = PUSH_SENDS_PER_INVOCATION;
  constructor(readonly deps: FcmDeps) {}
  async accessToken(): Promise<string> {
    // A failed mint stays failed for this run: every send waits like a retry instead of asking Google again.
    this.token ??= getAccessToken(this.deps).then((t) => (this.current = t));
    return this.token;
  }
  /** After a 401: true when a fresh token may be tried (once per run). */
  async remint(rejected: string): Promise<boolean> {
    if (this.current !== rejected) return true; // another send already minted a new one
    if (this.reminted) return false;
    this.reminted = true;
    this.token = null;
    this.current = null;
    await dropCachedAccessToken(this.deps);
    return true;
  }
}

interface Send {
  item: DeliverItem;
  token: string;
}

/** What is left of a message after this run: devices to retry later, devices to go on with now. */
interface Leftover {
  retry: Map<DeliverItem, string[]>;
  retryAfterSec: number;
  rest: Map<DeliverItem, string[]>;
}

function add(m: Map<DeliverItem, string[]>, item: DeliverItem, token: string): void {
  const list = m.get(item);
  if (list === undefined) m.set(item, [token]);
  else list.push(token);
}

/** The items again, each limited to the devices still owed (by hash, never the token). */
async function withOnly(m: Map<DeliverItem, string[]>): Promise<DeliverItem[]> {
  const out: DeliverItem[] = [];
  for (const [item, tokens] of m) out.push({ ...item, only: await Promise.all(tokens.map(tokenHash)) });
  return out;
}

/** One FCM request (budget already taken), minting the access token again once after a 401. */
async function sendWith(session: FcmSession, send: (access: string) => Promise<FcmResult>): Promise<FcmResult> {
  let access: string;
  try {
    access = await session.accessToken();
  } catch (e) {
    log('warn', { msg: 'push.oauth_failed', http_status: e instanceof FcmAuthError ? e.status : null });
    return { kind: 'retry', status: 0 };
  }
  const r = await send(access);
  if (r.kind !== 'auth' || session.budget <= 0 || !(await session.remint(access))) return r;
  session.budget--;
  try {
    return await send(await session.accessToken());
  } catch (e) {
    log('warn', { msg: 'push.oauth_failed', http_status: e instanceof FcmAuthError ? e.status : null });
    return { kind: 'retry', status: 0 };
  }
}

const sendOne = (session: FcmSession, s: Send, at: number) =>
  sendWith(session, (access) => sendToToken(session.deps, access, s.token, pushContent(s.item), pushDelivery(s.item, at)));

async function sendAll(session: FcmSession, sends: Send[], at: number, left: Leftover, dead: string[]): Promise<number> {
  let sent = 0;
  let trouble = 0;
  const queue = [...sends];
  const take = (): Send | undefined => {
    if (queue.length === 0 || session.budget <= 0 || trouble >= TROUBLE_AFTER) return undefined;
    session.budget--;
    return queue.shift();
  };
  const worker = async () => {
    for (let s = take(); s !== undefined; s = take()) {
      const r = await sendOne(session, s, at);
      const ids = { event: s.item.event, user_id: s.item.user_id };
      if (r.kind === 'sent') {
        sent++;
        trouble = 0;
      } else if (r.kind === 'invalid_token') {
        dead.push(s.token);
        log('info', { msg: 'push.token_removed', reason: r.reason, ...ids });
      } else if (r.kind === 'retry' || r.kind === 'auth') {
        trouble++;
        if (r.kind === 'retry' && r.retryAfterSec !== undefined) left.retryAfterSec = Math.max(left.retryAfterSec, r.retryAfterSec);
        add(left.retry, s.item, s.token);
        log('warn', { msg: 'push.retry', http_status: r.status, ...ids });
      } else {
        log('warn', { msg: 'push.rejected', http_status: r.status, ...ids });
      }
    }
  };
  await Promise.all(Array.from({ length: Math.min(SEND_CONCURRENCY, queue.length) }, worker));
  // Not tried this run: past the budget it goes on at once, after trouble it waits like a retry.
  for (const s of queue) add(trouble >= TROUBLE_AFTER ? left.retry : left.rest, s.item, s.token);
  return sent;
}

async function handleDeliver(env: Env, session: FcmSession, message: Message, m: DeliverMessage): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const base = { message_id: message.id, attempt: m.attempt, items: m.items.length, event: m.items[0]?.event };
  const itemKeys = m.items.flatMap((i) => (i.dedupe_key === undefined ? [] : [i.dedupe_key]));
  const t = now();
  const live = m.items.filter((i) => pushDelivery(i, m.at).expiresAt > t);
  const userIds = live.map((i) => i.user_id);
  const { seen, devices } = await runRead(
    db,
    readTogether({
      seen: seenRead(db, m.key === undefined ? itemKeys : [m.key, ...itemKeys]),
      devices: userIds.length === 0 ? read([], () => []) : read([sendableTokensStmt(db, userIds)], ([rows]) => rows),
    }),
  );
  if (m.key !== undefined && seen.has(m.key)) {
    log('info', { msg: 'push.duplicate', ...base });
    message.ack();
    return;
  }
  if (live.length < m.items.length) log('info', { msg: 'push.expired', count: m.items.length - live.length, ...base });
  const items = live.filter((i) => i.dedupe_key === undefined || !seen.has(i.dedupe_key));
  const hashes = new Map<string, string>();
  if (items.some((i) => i.only !== undefined)) for (const d of devices) hashes.set(d.token, await tokenHash(d.token));
  const sends: Send[] = [];
  for (const item of items) {
    const only = item.only === undefined ? null : new Set(item.only);
    for (const d of devices)
      if (
        d.user_id === item.user_id &&
        pushAllowed(d.prefs, item.event) &&
        // Notification center: the inbox push switch, re-checked at send time like the per-kind switches.
        (item.event !== 'inbox' || d.push_enabled !== false) &&
        (only === null || only.has(hashes.get(d.token) ?? ''))
      )
        sends.push({ item, token: d.token });
  }

  const left: Leftover = { retry: new Map(), retryAfterSec: 0, rest: new Map() };
  const dead: string[] = [];
  const sent = sends.length === 0 ? 0 : await sendAll(session, sends, m.at, left, dead);
  await deleteInvalidTokens(db, dead);

  const nextKey = () => `push:x:${crypto.randomUUID()}`;
  if (left.rest.size > 0)
    await sendPushMessages(
      env.UNICOU_PUSH_QUEUE,
      deliverChunks(await withOnly(left.rest), { at: m.at, attempt: m.attempt, keyOf: nextKey }),
    );
  const delaySeconds = Math.min(MAX_DELAY_SECONDS, Math.max(backoffSeconds(m.attempt), left.retryAfterSec));
  let gaveUp = 0;
  if (left.retry.size > 0) {
    const later = (await withOnly(left.retry)).filter((i) => {
      const ok = m.attempt < PUSH_MAX_ATTEMPTS && pushDelivery(i, m.at).expiresAt > t + delaySeconds * 1000;
      if (!ok) gaveUp++;
      return ok;
    });
    await sendPushMessages(env.UNICOU_PUSH_QUEUE, deliverChunks(later, { at: m.at, attempt: m.attempt + 1, keyOf: nextKey }), delaySeconds);
  }
  if (gaveUp > 0) log('warn', { msg: 'push.gave_up', recipients: gaveUp, ...base });

  // An item whose every device is done (sent, removed, rejected or given up) is recorded; the others ride on a follow-up.
  const pending = new Set([...left.rest.keys(), ...(gaveUp > 0 ? [] : left.retry.keys())]);
  const done = items.flatMap((i) => (i.dedupe_key !== undefined && !pending.has(i) ? [i.dedupe_key] : []));
  await remember(db, m.key === undefined ? done : [m.key, ...done]);
  log('info', {
    msg: 'push.sent',
    devices: sent,
    removed: dead.length,
    retry: left.retry.size - gaveUp,
    continued: left.rest.size,
    ...(left.retry.size > gaveUp ? { delay_s: delaySeconds } : {}),
    ...base,
  });
  message.ack();
}

async function handleLiveEnd(env: Env, session: FcmSession, message: Message, m: LiveEndMessage): Promise<void> {
  const attempt = m.attempt ?? 1;
  const base = { activity_id: m.activity_id, run: m.run, message_id: message.id, attempt };
  const targets = await liveEndTargets(env, m);
  // An iOS device that never sent its Live Activity's push token: nothing to send to; iOS ends it at its stale date.
  const silent = (d: LiveEndTarget) => d.platform === 'ios' && d.apnsToken === null;
  const done = targets.filter(silent).map((d) => d.deviceToken);
  const sendable = targets.filter((d) => !silent(d));
  const batchNow = sendable.slice(0, Math.max(0, session.budget));
  session.budget -= batchNow.length;
  const dead: string[] = [];
  const st = { busy: false, retryAfterSec: 0, ended: 0 };
  await forEachLimit(batchNow, SEND_CONCURRENCY, async (target) => {
    const r = await sendWith(session, (access) => sendFcmMessage(session.deps, access, liveEndFcmMessage(target, m.activity_id, now())));
    if (r.kind === 'sent' || r.kind === 'drop') {
      if (r.kind === 'sent') st.ended++;
      else log('warn', { msg: 'push.live_end_rejected', http_status: r.status, ...base });
      done.push(target.deviceToken);
    } else if (r.kind === 'invalid_token') {
      // On iOS the message goes to the Live Activity's own token, which dies with the Live Activity (ended,
      // dismissed, stale): only its row goes, and regular pushes find out about the device token themselves.
      if (target.platform === 'ios') done.push(target.deviceToken);
      else dead.push(target.deviceToken); // deleting the device cascades to its row
    } else {
      st.busy = true;
      if (r.kind === 'retry' && r.retryAfterSec !== undefined) st.retryAfterSec = Math.max(st.retryAfterSec, r.retryAfterSec);
    }
  });
  await dropLiveActivityRows(env, done, m);
  await deleteInvalidTokens(createDb(env.UNICOU_DB), dead);
  // Whatever is left keeps its row: one follow-up covers it (at once past the budget, after a backoff when FCM was busy).
  const left = sendable.length - batchNow.length;
  if (st.busy && attempt >= PUSH_MAX_ATTEMPTS) log('warn', { msg: 'push.gave_up', ...base });
  else if (st.busy || left > 0) {
    const delaySeconds = st.busy ? Math.min(MAX_DELAY_SECONDS, Math.max(backoffSeconds(attempt), st.retryAfterSec)) : 0;
    const next: LiveEndMessage = { ...m, attempt: st.busy ? attempt + 1 : attempt };
    await env.UNICOU_PUSH_QUEUE.send(next, { contentType: 'json', ...(delaySeconds > 0 ? { delaySeconds } : {}) });
  }
  log('info', { msg: 'push.live_end', devices: st.ended, left, busy: st.busy, ...base });
  message.ack();
}

export async function handlePushBatch(batch: MessageBatch, env: Env, deps: FcmDeps | null = fcmDepsFromEnv(env)): Promise<void> {
  if (deps === null) {
    log('warn', { msg: 'push.not_configured', size: batch.messages.length });
    batch.ackAll();
    return;
  }
  const session = new FcmSession(deps);
  // Sequential: precise per-message retry and dedupe (SDD §14.3).
  for (const message of batch.messages) {
    const parsed = pushMessage.safeParse(message.body);
    if (!parsed.success) {
      log('error', { msg: 'push.invalid_message', message_id: message.id });
      message.ack();
      continue;
    }
    try {
      if (parsed.data.kind === 'fanout') await handleFanout(env, message, parsed.data);
      else if (session.budget <= 0) {
        // This run's FCM budget is spent: pass the message on unchanged instead of using up one of its queue retries.
        await env.UNICOU_PUSH_QUEUE.send(parsed.data, { contentType: 'json' });
        message.ack();
      } else if (parsed.data.kind === 'live_end') await handleLiveEnd(env, session, message, parsed.data);
      else await handleDeliver(env, session, message, parsed.data);
    } catch (e) {
      log('error', { msg: 'push.unexpected', message_id: message.id, err: e instanceof Error ? e.name : 'unknown' });
      message.retry({ delaySeconds: backoffSeconds(message.attempts) });
    }
  }
}

/**
 * unicou-push-dlq: messages whose consumer threw on every try (max_retries). There is nothing left to send; each one is
 * logged with its ids and the batch is reported once, so the cause shows up instead of the queue quietly expiring them.
 */
export function handlePushDeadLetters(batch: MessageBatch): void {
  for (const message of batch.messages) {
    const parsed = pushMessage.safeParse(message.body);
    const d = parsed.success ? parsed.data : null;
    log('error', {
      msg: 'push.dead_letter',
      message_id: message.id,
      kind: d?.kind ?? 'invalid',
      event: d === null ? undefined : d.kind === 'fanout' ? d.event : d.kind === 'deliver' ? d.items[0]?.event : 'live_end',
      course_id: d?.kind === 'fanout' || d?.kind === 'live_end' ? d.course_id : undefined,
      items: d?.kind === 'deliver' ? d.items.length : undefined,
    });
  }
  captureError(new Error(`push: ${batch.messages.length} message(s) reached the dead-letter queue`), { route: 'queue:push-dlq' });
  batch.ackAll();
}
