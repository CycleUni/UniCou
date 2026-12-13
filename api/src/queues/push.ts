/**
 * UNICOU_PUSH_QUEUE consumer (SDD §14.2, §14.3; C-FBK-01, D-18). See services/notify/push.ts for the message
 * contract. Per message:
 *  fanout  → dedupe(event key) → course visible? ref still there? → recipients (active students with a
 *            device token, preference allows, not the actor, not online for live events) → sendBatch
 *            `deliver` messages → record dedupe.
 *  deliver → dedupe(push:<event>:<ref>:<uid>) → each device token: FCM send; UNREGISTERED /
 *            INVALID_ARGUMENT → delete the token; 429/5xx/timeout → retry the message (tokens already
 *            sent are remembered per token so a retry does not repeat them) → record dedupe.
 *  live_end → each device showing that run of the question (iOS Live Activity / Android Live Update): FCM end
 *            message; the row goes once FCM took it (or the token is dead); 429/5xx → retry the rest.
 * Not configured (no FCM_SERVICE_ACCOUNT) → ack and log. Logs carry ids and statuses only, never tokens.
 */
import { and, eq, exists, isNull, sql } from 'drizzle-orm';
import { activities, announcements, courseMembers, courses, createDb, deviceTokens, users, type Database } from '../db';
import type { Env } from '../env';
import { sha256Hex } from '../lib/crypto';
import { log } from '../lib/log';
import { deleteInvalidToken, tokensOf } from '../services/notify/deviceTokens';
import {
  dropCachedAccessToken,
  FcmAuthError,
  fcmDepsFromEnv,
  getAccessToken,
  sendFcmMessage,
  sendToToken,
  type FcmDeps,
} from '../services/notify/fcm';
import { dropLiveActivityRow, liveEndFcmMessage, liveEndTargets } from '../services/notify/liveActivities';
import { onlineUserIds } from '../services/live/liveClient';
import {
  eventKey,
  ONLINE_EXCLUDED,
  pushAllowed,
  pushContent,
  pushMessage,
  type DeliverMessage,
  type FanoutMessage,
  type LiveEndMessage,
} from '../services/notify/push';
import { now } from '../lib/time';
import { alreadyProcessed, markProcessed } from './dedupe';

async function seen(env: Env, key: string): Promise<boolean> {
  try {
    return await alreadyProcessed(env, key);
  } catch (e) {
    log('warn', { msg: 'push.dedupe_read_failed', err: String(e) });
    return false;
  }
}

async function remember(env: Env, key: string): Promise<void> {
  try {
    await markProcessed(env, key);
  } catch (e) {
    log('warn', { msg: 'push.dedupe_write_failed', err: String(e) });
  }
}

async function refTitle(db: Database, m: FanoutMessage): Promise<{ title: string } | undefined> {
  const t = m.event === 'announcement' ? announcements : activities;
  const [row] = await db
    .select({ title: t.title })
    .from(t)
    .where(and(eq(t.id, m.ref_id), eq(t.courseId, m.course_id), isNull(t.deletedAt)))
    .limit(1);
  return row;
}

/** Recipients of a course event: active students of a live, student-visible course who have a device. */
export async function fanoutRecipients(env: Env, m: FanoutMessage): Promise<DeliverMessage[]> {
  const db = createDb(env.UNICOU_DB);
  const [course] = await db
    .select({ title: courses.title })
    .from(courses)
    .where(and(eq(courses.id, m.course_id), isNull(courses.deletedAt), eq(courses.visibleToStudents, true)))
    .limit(1);
  if (!course) return [];
  const ref = await refTitle(db, m);
  if (!ref) return [];
  const results = await db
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
  const online = ONLINE_EXCLUDED[m.event] && results.length > 0 ? await onlineUserIds(env, m.course_id) : new Set<string>();
  const base = eventKey(m);
  return results
    .filter((u) => u.id !== m.actor_id && !online.has(u.id) && pushAllowed(u.notify_prefs_json, m.event))
    .map((u) => ({
      v: 1,
      kind: 'deliver',
      dedupe_key: `${base}:${u.id}`,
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
  const key = eventKey(m);
  const base = { event: m.event, course_id: m.course_id, message_id: message.id };
  if (await seen(env, key)) {
    log('info', { msg: 'push.fanout_duplicate', ...base });
    message.ack();
    return;
  }
  const deliveries = await fanoutRecipients(env, m);
  for (let i = 0; i < deliveries.length; i += 100) {
    await env.UNICOU_PUSH_QUEUE.sendBatch(deliveries.slice(i, i + 100).map((body) => ({ body, contentType: 'json' as const })));
  }
  await remember(env, key);
  log('info', { msg: 'push.fanout', recipients: deliveries.length, ...base });
  message.ack();
}

/** Per-batch FCM session: one access token for the whole batch, re-minted after a 401. */
class FcmSession {
  private token: string | null = null;
  constructor(readonly deps: FcmDeps) {}
  async accessToken(): Promise<string> {
    this.token ??= await getAccessToken(this.deps);
    return this.token;
  }
  async invalidate(): Promise<void> {
    this.token = null;
    await dropCachedAccessToken(this.deps);
  }
}

async function handleDeliver(env: Env, session: FcmSession, message: Message, m: DeliverMessage): Promise<void> {
  const base = { event: m.event, user_id: m.user_id, message_id: message.id, attempts: message.attempts };
  if (await seen(env, m.dedupe_key)) {
    log('info', { msg: 'push.duplicate', ...base });
    message.ack();
    return;
  }
  const tokens = await tokensOf(env, m.user_id);
  if (tokens.length === 0) {
    log('info', { msg: 'push.no_device', ...base });
    message.ack();
    return;
  }
  let access: string;
  try {
    access = await session.accessToken();
  } catch (e) {
    log('warn', { msg: 'push.oauth_failed', http_status: e instanceof FcmAuthError ? e.status : null, ...base });
    message.retry();
    return;
  }
  const content = pushContent(m);
  const sentNow: string[] = [];
  let retry = null as { delaySeconds?: number } | null;
  let sent = 0;
  let removed = 0;
  for (const { token } of tokens) {
    const tokenKey = `${m.dedupe_key}:${(await sha256Hex(token)).slice(0, 16)}`;
    if (message.attempts > 1 && (await seen(env, tokenKey))) continue; // sent on an earlier attempt
    const r = await sendToToken(session.deps, access, token, content);
    if (r.kind === 'sent') {
      sent++;
      sentNow.push(tokenKey);
    } else if (r.kind === 'invalid_token') {
      await deleteInvalidToken(env, token);
      removed++;
      log('info', { msg: 'push.token_removed', reason: r.reason, ...base });
    } else if (r.kind === 'auth') {
      await session.invalidate();
      retry = {};
      break;
    } else if (r.kind === 'retry') {
      const prev: { delaySeconds?: number } = retry ?? {};
      retry = r.retryAfterSec !== undefined ? { delaySeconds: Math.max(prev.delaySeconds ?? 0, r.retryAfterSec) } : prev;
      log('warn', { msg: 'push.retry', http_status: r.status, ...base });
    } else {
      log('warn', { msg: 'push.rejected', http_status: r.status, ...base });
    }
  }
  if (retry !== null) {
    for (const k of sentNow) await remember(env, k);
    message.retry(retry);
    return;
  }
  await remember(env, m.dedupe_key);
  log('info', { msg: 'push.sent', devices: sent, removed, ...base });
  message.ack();
}

async function handleLiveEnd(env: Env, session: FcmSession, message: Message, m: LiveEndMessage): Promise<void> {
  const base = { activity_id: m.activity_id, run: m.run, message_id: message.id, attempts: message.attempts };
  const targets = await liveEndTargets(env, m);
  if (targets.length === 0) {
    message.ack();
    return;
  }
  let access: string;
  try {
    access = await session.accessToken();
  } catch (e) {
    log('warn', { msg: 'push.oauth_failed', http_status: e instanceof FcmAuthError ? e.status : null, ...base });
    message.retry();
    return;
  }
  let retry = null as { delaySeconds?: number } | null;
  let ended = 0;
  for (const target of targets) {
    // An iOS device that never sent its Live Activity's push token: nothing to send to; iOS ends it at its stale date.
    if (target.platform === 'ios' && target.apnsToken === null) {
      await dropLiveActivityRow(env, target.deviceToken, m.activity_id);
      continue;
    }
    const r = await sendFcmMessage(session.deps, access, liveEndFcmMessage(target, m.activity_id, now()));
    if (r.kind === 'sent' || r.kind === 'drop') {
      if (r.kind === 'sent') ended++;
      else log('warn', { msg: 'push.live_end_rejected', http_status: r.status, ...base });
      await dropLiveActivityRow(env, target.deviceToken, m.activity_id);
    } else if (r.kind === 'invalid_token') {
      // On iOS the message goes to the Live Activity's own token, which dies with the Live Activity (ended,
      // dismissed, stale): only its row goes, and regular pushes find out about the device token themselves.
      if (target.platform === 'ios') await dropLiveActivityRow(env, target.deviceToken, m.activity_id);
      else await deleteInvalidToken(env, target.deviceToken); // cascades to its row
    } else if (r.kind === 'auth') {
      await session.invalidate();
      retry = {};
      break;
    } else {
      retry = r.retryAfterSec !== undefined ? { delaySeconds: Math.max(retry?.delaySeconds ?? 0, r.retryAfterSec) } : (retry ?? {});
    }
  }
  if (retry !== null) {
    message.retry(retry);
    return;
  }
  log('info', { msg: 'push.live_end', devices: ended, ...base });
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
      else if (parsed.data.kind === 'live_end') await handleLiveEnd(env, session, message, parsed.data);
      else await handleDeliver(env, session, message, parsed.data);
    } catch (e) {
      log('error', { msg: 'push.unexpected', message_id: message.id, err: e instanceof Error ? e.name : 'unknown' });
      message.retry();
    }
  }
}
