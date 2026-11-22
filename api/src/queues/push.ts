/**
 * PUSH_QUEUE consumer (SDD §14.2, §14.3; C-FBK-01, D-18). See services/notify/push.ts for the message
 * contract. Per message:
 *  fanout  → dedupe(event key) → course visible? ref still there? → recipients (active students with a
 *            device token, preference allows, not the actor, not online for live events) → sendBatch
 *            `deliver` messages → record dedupe.
 *  deliver → dedupe(push:<event>:<ref>:<uid>) → each device token: FCM send; UNREGISTERED /
 *            INVALID_ARGUMENT → delete the token; 429/5xx/timeout → retry the message (tokens already
 *            sent are remembered per token so a retry does not repeat them) → record dedupe.
 * Not configured (no FCM_SERVICE_ACCOUNT) → ack and log. Logs carry ids and statuses only, never tokens.
 */
import type { Env } from '../env';
import { sha256Hex } from '../lib/crypto';
import { log } from '../lib/log';
import { deleteInvalidToken, tokensOf } from '../services/notify/deviceTokens';
import { dropCachedAccessToken, FcmAuthError, fcmDepsFromEnv, getAccessToken, sendToToken, type FcmDeps } from '../services/notify/fcm';
import { onlineUserIds } from '../services/live/liveClient';
import {
  eventKey,
  ONLINE_EXCLUDED,
  pushAllowed,
  pushContent,
  pushMessage,
  type DeliverMessage,
  type FanoutMessage,
  type PushEvent,
} from '../services/notify/push';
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

const REF_TITLE: Record<PushEvent, string> = {
  announcement: `SELECT title FROM announcements WHERE id = ? AND course_id = ? AND deleted_at IS NULL`,
  attendance: `SELECT title FROM attendance_sessions WHERE id = ? AND course_id = ? AND deleted_at IS NULL`,
  activity: `SELECT title FROM activities WHERE id = ? AND course_id = ? AND deleted_at IS NULL`,
};

/** Recipients of a course event: active students of a live, student-visible course who have a device. */
export async function fanoutRecipients(env: Env, m: FanoutMessage): Promise<DeliverMessage[]> {
  const course = await env.DB.prepare(`SELECT title FROM courses WHERE id = ? AND deleted_at IS NULL AND visible_to_students = 1`)
    .bind(m.course_id)
    .first<{ title: string }>();
  if (course === null) return [];
  const ref = await env.DB.prepare(REF_TITLE[m.event]).bind(m.ref_id, m.course_id).first<{ title: string }>();
  if (ref === null) return [];
  const { results } = await env.DB.prepare(
    `SELECT u.id, u.locale, u.notify_prefs_json FROM course_members cm JOIN users u ON u.id = cm.user_id
      WHERE cm.course_id = ? AND cm.course_role = 'student' AND cm.status = 'active'
        AND u.deleted_at IS NULL AND u.is_active = 1 AND u.is_banned = 0
        AND EXISTS (SELECT 1 FROM device_tokens dt WHERE dt.user_id = u.id)`,
  )
    .bind(m.course_id)
    .all<{ id: string; locale: 'zh-TW' | 'en'; notify_prefs_json: string | null }>();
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
    await env.PUSH_QUEUE.sendBatch(deliveries.slice(i, i + 100).map((body) => ({ body, contentType: 'json' as const })));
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
      else await handleDeliver(env, session, message, parsed.data);
    } catch (e) {
      log('error', { msg: 'push.unexpected', message_id: message.id, err: e instanceof Error ? e.name : 'unknown' });
      message.retry();
    }
  }
}
