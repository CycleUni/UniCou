/**
 * Whether an exam's monitoring data is complete (SDD §22.28, table exam_monitor_beats): the App sends a `beat` about every
 * minute, and time without any report while the student could write is missing once it passes POLICY.EXAM_MONITOR_GAP_MS.
 * All times are the server's. Missing data is shown, never called suspicious.
 */
import { and, eq, sql, type SQL } from 'drizzle-orm';
import { createDb, examMonitorBeats, type Database } from '../../db';
import type { ExamTiming, PersonalWindow } from '../../durable-objects/live/policies/exam';
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import type { ActivityRow } from '../activities/activities';

/** `to` of a span without a known end. */
const NO_END = Number.MAX_SAFE_INTEGER;

/** A time in which a student could write, [from, to). */
interface Span {
  from: number;
  to: number;
}

export type MonitoredRun = Pick<
  ActivityRow,
  | 'id'
  | 'course_id'
  | 'run_no'
  | 'status'
  | 'opened_at'
  | 'ends_at'
  | 'closed_at'
  | 'status_changed_at'
  | 'duration_sec'
  | 'general_ended_at'
  | 'makeup_base_json'
  | 'settings_json'
>;

/** When a student may write in this run: the class period with their extension, and their make-up. Without the hand-in grace.
 * `own`: the time counts from their own start (SDD §22.94), so each ends at their own deadline if that comes first. */
export function writableSpans(
  r: Pick<MonitoredRun, 'status' | 'opened_at' | 'ends_at' | 'closed_at' | 'status_changed_at' | 'general_ended_at'>,
  personal: PersonalWindow | null,
  t: number,
  own?: ExamTiming['own'],
): Span[] {
  const started = own?.started_at ?? null;
  const ownEnd = started === null || own?.duration_ms == null ? NO_END : started + own.duration_ms + (personal?.extra_ms ?? 0);
  const running = r.status === 'open';
  const classEnd = r.general_ended_at ?? r.ends_at ?? r.closed_at;
  const spans: Span[] = [];
  if (r.opened_at !== null)
    spans.push({
      from: r.opened_at,
      to: Math.min(classEnd === null ? NO_END : classEnd + (personal?.extra_ms ?? 0), r.closed_at ?? (running ? NO_END : t), ownEnd),
    });
  if (personal?.makeup_starts_at != null && personal.makeup_ends_at !== null)
    spans.push({
      from: personal.makeup_starts_at,
      to: Math.min(
        personal.makeup_ends_at,
        r.status === 'closed' ? r.status_changed_at : NO_END,
        started !== null && started >= personal.makeup_starts_at ? ownEnd : NO_END,
      ),
    });
  const out: Span[] = [];
  for (const s of spans.filter((x) => x.to > x.from).sort((a, b) => a.from - b.from)) {
    const last = out[out.length - 1];
    if (last !== undefined && s.from <= last.to) last.to = Math.max(last.to, s.to);
    else out.push({ ...s });
  }
  return out;
}

/** How much of [from, to) the student could write in. */
const writableMs = (spans: Span[], from: number, to: number): number =>
  spans.reduce((n, s) => n + Math.max(0, Math.min(s.to, to) - Math.max(s.from, from)), 0);

const missing = (ms: number): number => (ms > POLICY.EXAM_MONITOR_GAP_MS ? ms : 0);

/** The moment a leave noted at `at` stops counting: the hand-in or the end of the time it was in; null = still running. */
export function leaveEnd(spans: Span[], at: number, handedInAt: number | null, r: Pick<MonitoredRun, 'status'>, t: number): number | null {
  const end = Math.min(spans.find((s) => s.to > at)?.to ?? at, handedInAt ?? NO_END);
  if (end > t) return r.status === 'open' ? null : t;
  return Math.max(at, end);
}

export type BeatRow = typeof examMonitorBeats.$inferSelect;

export const beatRows = (db: Database, activityId: string, runNo: number) =>
  db
    .select()
    .from(examMonitorBeats)
    .where(and(eq(examMonitorBeats.activityId, activityId), eq(examMonitorBeats.runNo, runNo)));

/**
 * One accepted report: moves the newest sign of life and adds the time since the last one if it is a gap. One atomic
 * statement, so two devices reporting at once count a gap once. Gaps count only for an App that has sent a beat.
 */
export function seenUpsert(
  x: { activityId: string; runNo: number; userId: string; at: number; beat: boolean; handedInAt: number | null },
  spans: Span[],
): SQL {
  const stop = sql`LEAST(${x.at}::bigint, COALESCE(m.handed_in_at, EXCLUDED.handed_in_at, ${NO_END}::bigint))`;
  const missed = sql.join(
    [sql`0`, ...spans.map((s) => sql`GREATEST(0, LEAST(${stop}, ${s.to}::bigint) - GREATEST(m.last_seen_at, ${s.from}::bigint))`)],
    sql` + `,
  );
  return sql`INSERT INTO exam_monitor_beats AS m (activity_id, run_no, user_id, first_seen_at, last_seen_at, beats, handed_in_at)
    VALUES (${x.activityId}, ${x.runNo}, ${x.userId}, ${x.at}::bigint, ${x.at}::bigint, ${x.beat ? 1 : 0}, ${x.handedInAt}::bigint)
    ON CONFLICT (activity_id, run_no, user_id) DO UPDATE SET
      gap_ms = m.gap_ms + CASE WHEN m.beats = 1 AND (${missed}) > ${POLICY.EXAM_MONITOR_GAP_MS}::bigint THEN (${missed}) ELSE 0 END,
      first_seen_at = COALESCE(m.first_seen_at, EXCLUDED.first_seen_at),
      last_seen_at = GREATEST(m.last_seen_at, EXCLUDED.last_seen_at),
      beats = GREATEST(m.beats, EXCLUDED.beats),
      handed_in_at = COALESCE(m.handed_in_at, EXCLUDED.handed_in_at)`;
}

/**
 * The first hand-in of a monitored paper, where gaps and a leave without a return stop. A revision overwrites
 * `submitted_at` and a settled draft sets it to its last save, so neither can stand in for it. Best effort: the paper is
 * already in, and the App's next report notes it too.
 */
export async function noteHandIn(env: Env, activityId: string, runNo: number, userId: string, at: number): Promise<void> {
  try {
    await createDb(env.UNICOU_DB).execute(sql`INSERT INTO exam_monitor_beats AS m (activity_id, run_no, user_id, handed_in_at)
      VALUES (${activityId}, ${runNo}, ${userId}, ${at}::bigint)
      ON CONFLICT (activity_id, run_no, user_id) DO UPDATE SET handed_in_at = COALESCE(m.handed_in_at, EXCLUDED.handed_in_at)`);
  } catch (err) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'exam.monitor_hand_in_failed', activity_id: activityId, err: String(err) }));
  }
}

/** Bulk version of {@link noteHandIn} for deadline collection (one multi-row INSERT per chunk instead of N round trips). */
export async function noteHandIns(
  env: Env,
  activityId: string,
  runNo: number,
  entries: readonly { userId: string; at: number }[],
): Promise<void> {
  if (entries.length === 0) return;
  try {
    const db = createDb(env.UNICOU_DB);
    for (let i = 0; i < entries.length; i += 200) {
      const chunk = entries.slice(i, i + 200);
      const values = sql.join(
        chunk.map(({ userId, at }) => sql`(${activityId}, ${runNo}, ${userId}, ${at}::bigint)`),
        sql`, `,
      );
      await db.execute(sql`INSERT INTO exam_monitor_beats AS m (activity_id, run_no, user_id, handed_in_at)
        VALUES ${values}
        ON CONFLICT (activity_id, run_no, user_id) DO UPDATE SET handed_in_at = COALESCE(m.handed_in_at, EXCLUDED.handed_in_at)`);
    }
  } catch (err) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'exam.monitor_hand_in_failed', activity_id: activityId, err: String(err) }));
  }
}

/**
 * `none`: nothing arrived though the paper was open for over two minutes; `gaps`: some time is missing; `unknown`: an App
 * that sends no beats; `ok`: complete, or nothing to expect (yet).
 */
export type MonitorDataState = 'none' | 'gaps' | 'ok' | 'unknown';

export function dataState(x: {
  spans: Span[];
  /** Null = the paper was not started. */
  startedAt: number | null;
  handedInAt: number | null;
  row: BeatRow | undefined;
  /** The newest stored event or signal (an App older than beats). */
  lastEventAt: number | null;
  now: number;
}): { data: MonitorDataState; gap_ms: number; last_seen_at: number | null } {
  const seen = Math.max(x.row?.lastSeenAt ?? 0, x.lastEventAt ?? 0) || null;
  const end = Math.min(x.now, x.handedInAt ?? NO_END);
  if (seen === null) {
    const open = x.startedAt === null ? 0 : writableMs(x.spans, x.startedAt, end);
    return open > POLICY.EXAM_MONITOR_NO_DATA_MS
      ? { data: 'none', gap_ms: open, last_seen_at: null }
      : { data: 'ok', gap_ms: 0, last_seen_at: null };
  }
  if (x.row?.beats !== 1) return { data: 'unknown', gap_ms: 0, last_seen_at: seen };
  const { firstSeenAt, lastSeenAt, gapMs } = x.row;
  const before = x.startedAt === null || firstSeenAt === null ? 0 : missing(writableMs(x.spans, x.startedAt, Math.min(firstSeenAt, end)));
  const after = lastSeenAt === null ? 0 : missing(writableMs(x.spans, lastSeenAt, end));
  const gap = gapMs + before + after;
  return { data: gap > 0 ? 'gaps' : 'ok', gap_ms: gap, last_seen_at: seen };
}
