/**
 * Lock-screen "question open" pilot: an iOS Live Activity / Android Live Update for an open question.
 *
 * The App starts it on the device itself, when a student sees an open question they have not answered, and tells the
 * server which device shows it (PUT /activities/{aid}/live-activity/{device_token}; on iOS with the Live Activity's own
 * ActivityKit push token). When the question closes — by the teacher, the timer or the end of class — CourseLive enqueues
 * one `live_end` message; the push consumer ends it on every such device through FCM (PUSH_SENDS_PER_INVOCATION per
 * run, the rest in a follow-up message; a busy FCM is tried again after a backoff) (iOS: `apns.live_activity_token`
 * with `event: end`; Android: a data-only `activity_end` message the App's messaging service turns into a cancel) and
 * drops the rows. Answering ends it on the device, which removes its row. Rows are for ids only: never answers.
 */
import { traceField } from '../../lib/requestId';
import { and, eq, inArray, ne, sql } from 'drizzle-orm';
import { createDb, deviceTokens, liveActivityDevices, writtenRows } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { log } from '../../lib/log';
import { now } from '../../lib/time';
import { loadActivity } from '../activities/activities';
import type { LiveEndMessage } from './push';

/** A row left behind (a lost `live_end`) is dropped after this; iOS ends a Live Activity after 8 hours anyway. */
export const LIVE_ACTIVITY_ROW_TTL = 12 * 3_600_000;

/**
 * D1's status trails CourseLive by a moment (the outbox writes it), so a device may still register right after the
 * close. Ending a little later ends that device too.
 */
export const LIVE_END_DELAY_SEC = 10;

/** Best-effort: a failed enqueue never fails the close (Android drops it itself; iOS keeps it at 0:00 until the App syncs). */
export async function enqueueLiveEnd(env: Env, m: Omit<LiveEndMessage, 'v' | 'kind'>): Promise<void> {
  if (!env.FCM_SERVICE_ACCOUNT) return;
  try {
    await env.UNICOU_PUSH_QUEUE.send({ v: 1, kind: 'live_end', ...traceField(), ...m } satisfies LiveEndMessage, {
      contentType: 'json',
      delaySeconds: LIVE_END_DELAY_SEC,
    });
  } catch (e) {
    log('warn', { msg: 'push.live_end_enqueue_failed', activity_id: m.activity_id, err: String(e) });
  }
}

/** The device shows this run of the question. Only the user's own device, only while the question is open. */
export async function registerLiveActivity(
  env: Env,
  userId: string,
  activityId: string,
  deviceToken: string,
  input: { run_no: number; apns_token?: string | undefined },
): Promise<{ activity_id: string; run_no: number }> {
  const a = await loadActivity(env, activityId);
  // Only while answering is open: once closing has begun the end message is already on its way.
  // Exams and peer reviews never go on the lock screen (the App leaves them out, and nothing would end them).
  if (a.row.status !== 'open' || a.row.run_no !== input.run_no || a.row.kind === 'exam' || a.row.kind === 'peer')
    throw new AppError('live.errClosed');
  const t = now();
  // One statement: the device must be the user's own (else nothing is inserted: 404), and rows left behind are swept. The
  // lock-screen question is an iOS Live Activity or an Android Live Update; a browser has neither. A repeat without a token
  // (the App restarted and asks iOS for it again) keeps the token of the same run; a new run is a new Live Activity, so an
  // older run's token goes.
  const res = await createDb(env.UNICOU_DB).execute(sql`
    WITH swept AS (
      DELETE FROM live_activity_devices
       WHERE created_at < ${t - LIVE_ACTIVITY_ROW_TTL} AND NOT (device_token = ${deviceToken} AND activity_id = ${activityId})
    )
    INSERT INTO live_activity_devices AS l (device_token, activity_id, run_no, user_id, apns_token, created_at)
    SELECT d.token, ${activityId}::text, ${input.run_no}::bigint, d.user_id,
           CASE WHEN d.platform = 'ios' THEN ${input.apns_token ?? null}::text END, ${t}::bigint
      FROM device_tokens d
     WHERE d.token = ${deviceToken} AND d.user_id = ${userId} AND d.platform <> 'web'
    ON CONFLICT (device_token, activity_id) DO UPDATE SET
      run_no = excluded.run_no,
      user_id = excluded.user_id,
      apns_token = CASE WHEN excluded.run_no = l.run_no THEN COALESCE(excluded.apns_token, l.apns_token) ELSE excluded.apns_token END,
      created_at = excluded.created_at`);
  if (writtenRows(res) === 0) throw new AppError('common.errNotFound');
  return { activity_id: activityId, run_no: input.run_no };
}

/** Idempotent: the device no longer shows it (answered, or dismissed by the student). */
export async function unregisterLiveActivity(env: Env, userId: string, activityId: string, deviceToken: string): Promise<void> {
  await createDb(env.UNICOU_DB)
    .delete(liveActivityDevices)
    .where(
      and(
        eq(liveActivityDevices.deviceToken, deviceToken),
        eq(liveActivityDevices.activityId, activityId),
        eq(liveActivityDevices.userId, userId),
      ),
    );
}

export interface LiveEndTarget {
  deviceToken: string;
  platform: 'ios' | 'android';
  apnsToken: string | null;
}

/** Devices that show this run of the question. */
export async function liveEndTargets(env: Env, m: LiveEndMessage): Promise<LiveEndTarget[]> {
  return (
    createDb(env.UNICOU_DB)
      .select({ deviceToken: liveActivityDevices.deviceToken, platform: deviceTokens.platform, apnsToken: liveActivityDevices.apnsToken })
      .from(liveActivityDevices)
      .innerJoin(deviceTokens, eq(deviceTokens.token, liveActivityDevices.deviceToken))
      .where(and(eq(liveActivityDevices.activityId, m.activity_id), eq(liveActivityDevices.runNo, m.run), ne(deviceTokens.platform, 'web')))
      // A browser never registers a Live Activity (registration refuses it), so the cast only narrows the type.
      .then((rows) => rows as LiveEndTarget[])
  );
}

/** This run's rows only, in one statement: a device may have registered the next run of the question meanwhile. */
export async function dropLiveActivityRows(env: Env, tokens: readonly string[], m: LiveEndMessage): Promise<void> {
  if (tokens.length === 0) return;
  await createDb(env.UNICOU_DB)
    .delete(liveActivityDevices)
    .where(
      and(
        inArray(liveActivityDevices.deviceToken, [...tokens]),
        eq(liveActivityDevices.activityId, m.activity_id),
        eq(liveActivityDevices.runNo, m.run),
      ),
    );
}

/**
 * The FCM v1 message that ends it on one device. iOS: sent to the Live Activity's push token, with the final
 * `content-state` (no timer), dismissed at once (app/ios/Runner/QuestionActivityAttributes.swift); an iOS row without
 * that token is dropped before (queues/push.ts), as nothing could end it.
 * Android: data only, high priority, so the App's messaging service runs even in the background and cancels it.
 */
export function liveEndFcmMessage(target: LiveEndTarget, activityId: string, nowMs: number) {
  const seconds = Math.floor(nowMs / 1000);
  if (target.platform === 'ios' && target.apnsToken !== null)
    return {
      message: {
        token: target.deviceToken,
        apns: {
          live_activity_token: target.apnsToken,
          headers: { 'apns-priority': '10', 'apns-push-type': 'liveactivity' },
          payload: { aps: { timestamp: seconds, event: 'end', 'content-state': {}, 'dismissal-date': seconds } },
        },
      },
    };
  return {
    message: {
      token: target.deviceToken,
      data: { v: '1', type: 'activity_end', activity_id: activityId },
      android: { priority: 'HIGH' },
    },
  };
}
