/**
 * Learning alerts (T-ALT-01 to 05, SDD §22.23). Rules per course (alert_settings, defaults all on), evaluated
 * by the daily cron (jobs/learningAlerts.ts) from the same D1 data as the statistics — only `closed`, non-deleted
 * units count and anonymous activities are never attributed (D-05):
 *   consecutive_absence  the student's latest N counted sheets were all `absent` (value = the streak)
 *   absence_rate         absent / the student's counted sheets, in %, above the threshold once min_sheets counted
 *   answer_rate          answered / the course's last N closed attributed questions, in %, below the threshold;
 *                        students who joined after the oldest of those questions closed are not judged yet
 *   grade                weighted course grade (services/grades, SDD §22.19) below the threshold
 *   overdue_homework     published assignments past due, set after the student joined, with no submission
 * A sheet the student has no record on (taken before they joined) does not count, as in the grade.
 *
 * One row per (course, student, rule): while the condition holds the row is only refreshed, so a student is
 * never alerted twice for the same rule. The first run that no longer sees it sets cleared_at; a later run that
 * sees it again re-opens the row as a new episode (status open, handled fields reset, note kept) and notifies.
 * New alerts of a run are pushed to the course staff as one count; students never see alerts.
 */
import { and, asc, desc, eq, inArray, isNull, sql } from 'drizzle-orm';
import {
  alertSettings,
  courseMembers,
  courses,
  createDb,
  deviceTokens,
  learningAlerts,
  schools,
  users,
  type Database,
  type Statement,
  raw,
  runBatch,
  rowsOf,
} from '../../db';
import type { Env } from '../../env';
import { type Cursor, decodeCursor } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { inList, jsonRows } from '../../lib/sql';
import { now } from '../../lib/time';
import { ALERT_RULES, alertConfig, DEFAULT_ALERT_CONFIG, type AlertConfig, type AlertRule, type AlertStatus } from '../../schemas/alerts';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { GRADE_CLASS_PAGE, gradePage } from '../grades/grades';
import { notifyCourseChanged } from '../live/liveClient';
import { enqueueDeliveries } from '../notify/push';
import { notifyCourseStaff } from '../notify/inbox';
import { applicableItems } from '../stats/applicable';
import { attributedResponses, countedStudents } from '../roster/counted';
import { localized, type UiLocale } from '../../lib/localeText';
import { localeOf } from '../accounts/users';

const round1 = (n: number) => Math.round(n * 10) / 10;

// ── settings ────────────────────────────────────────────

export interface AlertSettings extends AlertConfig {
  department: string | null;
  rev: number;
  updated_at: number | null;
}

export function parseAlertConfig(raw: string | null | undefined): AlertConfig {
  if (raw === null || raw === undefined) return DEFAULT_ALERT_CONFIG;
  try {
    const parsed = alertConfig.safeParse(JSON.parse(raw));
    return parsed.success ? parsed.data : DEFAULT_ALERT_CONFIG;
  } catch {
    return DEFAULT_ALERT_CONFIG;
  }
}

export async function getAlertSettings(env: Env, courseId: string): Promise<AlertSettings> {
  const db = createDb(env.UNICOU_DB);
  const [[row], [course]] = await runBatch(db, [
    db.select().from(alertSettings).where(eq(alertSettings.courseId, courseId)).limit(1),
    db.select({ department: courses.department }).from(courses).where(eq(courses.id, courseId)).limit(1),
  ]);
  return {
    ...parseAlertConfig(row?.configJson),
    department: course?.department ?? null,
    rev: row?.rev ?? 0,
    updated_at: row?.updatedAt ?? null,
  };
}

/** Optimistic lock on `rev` (0 = no row yet); 409 common.errConflict with current_rev. */
export async function putAlertSettings(
  env: Env,
  courseId: string,
  actorId: string,
  input: AlertConfig & { rev: number; department?: string | null | undefined },
  meta: RequestMeta = {},
): Promise<AlertSettings> {
  const db = createDb(env.UNICOU_DB);
  const { rev, department, ...rest } = input;
  const config = alertConfig.parse(rest);
  const t = now();
  const values = { configJson: JSON.stringify(config), updatedBy: actorId, updatedAt: t };
  const [written] =
    rev === 0
      ? await db
          .insert(alertSettings)
          .values({ courseId, ...values, rev: 1 })
          .onConflictDoNothing()
          .returning({ rev: alertSettings.rev })
      : await db
          .update(alertSettings)
          .set({ ...values, rev: sql`${alertSettings.rev} + 1` })
          .where(and(eq(alertSettings.courseId, courseId), eq(alertSettings.rev, rev)))
          .returning({ rev: alertSettings.rev });
  if (!written) throw new AppError('common.errConflict', { extra: { current_rev: (await getAlertSettings(env, courseId)).rev } });
  const writes = [];
  if (department !== undefined)
    writes.push(
      db
        .update(courses)
        .set({ department: department === null || department === '' ? null : department, updatedAt: t })
        .where(eq(courses.id, courseId)),
    );
  await runBatch(db, [
    auditInsert(db, { actorId, courseId, action: 'alert.settings', targetType: 'course', targetId: courseId, details: config, ...meta }),
    ...writes,
  ]);
  return getAlertSettings(env, courseId);
}

// ── evaluation ──────────────────────────────────────────

export interface Candidate {
  user_id: string;
  rule: AlertRule;
  value: number;
  threshold: number;
}

export interface AttendanceRow {
  user_id: string;
  status: 'on_time' | 'late' | 'absent' | 'leave';
  /** When the sheet was taken; newest first is the order the rules read. */
  at: number;
}

/** Rows grouped by student, in the order they came. */
export function byUser<T extends { user_id: string }>(rows: readonly T[]): Map<string, T[]> {
  const out = new Map<string, T[]>();
  for (const r of rows) {
    const list = out.get(r.user_id) ?? [];
    list.push(r);
    out.set(r.user_id, list);
  }
  return out;
}

/** Pure: attendance rules over one course's counted records. */
export function attendanceCandidates(rows: readonly AttendanceRow[], config: AlertConfig): Candidate[] {
  const out: Candidate[] = [];
  for (const [user_id, list] of byUser(rows)) {
    list.sort((a, b) => b.at - a.at);
    if (config.consecutive_absence.enabled) {
      let streak = 0;
      while (streak < list.length && list[streak]?.status === 'absent') streak++;
      if (streak >= config.consecutive_absence.count)
        out.push({ user_id, rule: 'consecutive_absence', value: streak, threshold: config.consecutive_absence.count });
    }
    if (config.absence_rate.enabled && list.length >= config.absence_rate.min_sheets) {
      const pct = round1((list.filter((r) => r.status === 'absent').length / list.length) * 100);
      if (pct > config.absence_rate.percent)
        out.push({ user_id, rule: 'absence_rate', value: pct, threshold: config.absence_rate.percent });
    }
  }
  return out;
}

interface Student {
  user_id: string;
  joined_at: number;
}

async function activeStudents(db: Database, courseId: string): Promise<Student[]> {
  return db
    .select({ user_id: courseMembers.userId, joined_at: courseMembers.createdAt })
    .from(courseMembers)
    .where(countedStudents(courseId));
}

/** The counted students' records on the course's counted sheets (of `userIds` only, when given), newest first. */
export function attendanceRows(db: Database, courseId: string, userIds?: readonly string[]) {
  return rowsOf<AttendanceRow & { id: string; title: string }>(
    db,
    sql`
    SELECT ar.user_id AS user_id, ar.status AS status, s.id AS id, s.title AS title,
           COALESCE(s.opened_at, s.scheduled_open_at, s.created_at) AS at
    FROM attendance_records ar
    JOIN attendance_sessions s ON s.id = ar.attendance_id
    JOIN course_members ON course_members.course_id = s.course_id AND course_members.user_id = ar.user_id
    WHERE s.course_id = ${courseId} AND s.status = 'closed' AND s.deleted_at IS NULL AND ${countedStudents(courseId)}
      ${userIds === undefined ? sql`` : sql`AND ${inList(sql.raw('ar.user_id'), userIds)}`}
    ORDER BY at DESC`,
  );
}

/** The last closed attributed items each student had to answer: what the answer-rate rule reads. */
export interface RecentAnswerSet {
  /** Items of ordinary units. */
  itemIds: string[];
  /** Exams with draw groups, taken whole. */
  drawnUnitIds: string[];
  /** Items each student had to answer; under `recent` means there are not enough questions to judge yet. */
  total: number;
  /** When the oldest unit taken closed: students who joined later are not judged. */
  oldest: number;
}

/**
 * Items per student (applicable.ts, SDD §22.32.2 #6): walking units newest first, an ordinary unit gives its items one by one
 * (newest first, as before) and an exam with draw groups is taken whole with its items per student, so every student has the
 * same denominator: `recent`, or a little more when a drawn exam is the last unit taken.
 */
export async function recentAnswerSet(db: Database, courseId: string, recent: number): Promise<RecentAnswerSet> {
  const units = await db.execute<{ activity_id: string; run_no: number; closed_at: number; per_student: number; drawn: number }>(sql`
    SELECT a.id AS activity_id, a.run_no AS run_no, COALESCE(a.closed_at, a.status_changed_at) AS closed_at,
      ${applicableItems(sql`a.id`)} AS per_student,
      (SELECT COUNT(*) FROM activity_items d WHERE d.activity_id = a.id AND d.draw_group IS NOT NULL) AS drawn
    FROM activities a
    WHERE a.course_id = ${courseId} AND a.status = 'closed' AND a.deleted_at IS NULL AND a.anonymous = 0 AND a.kind <> 'peer'
    ORDER BY closed_at DESC, a.id DESC
    LIMIT ${recent}`);
  const plainIds = units.filter((u) => u.drawn === 0).map((u) => u.activity_id);
  const plainItems =
    plainIds.length === 0
      ? []
      : await db.execute<{ id: string; activity_id: string }>(sql`
    SELECT i.id AS id, i.activity_id AS activity_id FROM activity_items i
    WHERE ${inList(sql.raw('i.activity_id'), plainIds)} ORDER BY i.sort DESC, i.id DESC`);
  const set: RecentAnswerSet = { itemIds: [], drawnUnitIds: [], total: 0, oldest: Number.POSITIVE_INFINITY };
  for (const u of units) {
    if (set.total >= recent) break;
    set.oldest = Math.min(set.oldest, u.closed_at);
    if (u.drawn > 0) {
      set.drawnUnitIds.push(u.activity_id);
      set.total += u.per_student;
      continue;
    }
    for (const i of plainItems) {
      if (i.activity_id !== u.activity_id || set.total >= recent) continue;
      set.itemIds.push(i.id);
      set.total++;
    }
  }
  return set;
}

/** answered / the last `recent` items (recentAnswerSet, read here unless `answers` already holds it), per eligible student, in %. */
async function answerRateCandidates(
  db: Database,
  courseId: string,
  students: readonly Student[],
  config: AlertConfig,
  answers?: RecentAnswerSet,
): Promise<Candidate[]> {
  if (!config.answer_rate.enabled || students.length === 0) return [];
  const { recent, percent } = config.answer_rate;
  const set = answers ?? (await recentAnswerSet(db, courseId, recent));
  if (set.total < recent) return [];
  const eligible = students.filter((s) => s.joined_at <= set.oldest);
  if (eligible.length === 0) return [];
  const answered = await db.execute<{ user_id: string; n: number }>(sql`
    SELECT u AS user_id, COUNT(DISTINCT item_id) AS n FROM (${attributedResponses(
      sql`r.item_id AS item_id`,
      sql`${inList(sql.raw('r.item_id'), set.itemIds)} OR ${inList(sql.raw('r.activity_id'), set.drawnUnitIds)}`,
    )}) GROUP BY u`);
  const by = new Map(answered.map((r) => [r.user_id, r.n]));
  const out: Candidate[] = [];
  for (const s of eligible) {
    const pct = round1(((by.get(s.user_id) ?? 0) / set.total) * 100);
    if (pct < percent) out.push({ user_id: s.user_id, rule: 'answer_rate', value: pct, threshold: percent });
  }
  return out;
}

async function gradeCandidates(env: Env, courseId: string, config: AlertConfig): Promise<Candidate[]> {
  if (!config.grade.enabled) return [];
  const out: Candidate[] = [];
  let cursor: Cursor | undefined;
  for (;;) {
    const page = await gradePage(env, courseId, { cursor, limit: GRADE_CLASS_PAGE });
    for (const r of page.results)
      if (r.total !== null && r.total < config.grade.below)
        out.push({ user_id: r.user_id, rule: 'grade', value: r.total, threshold: config.grade.below });
    if (page.next_cursor === null) break;
    cursor = decodeCursor(page.next_cursor) ?? undefined;
    if (cursor === undefined) break;
  }
  return out;
}

/**
 * The overdue rule's condition: published assignments past due at `t`, set after the counted student joined, with nothing
 * handed in (of `userIds` only, when given). Newest due first.
 */
export function overdueRows(db: Database, courseId: string, t: number, userIds?: readonly string[]) {
  return db.execute<{ user_id: string; id: string; title: string; at: number }>(sql`
    SELECT course_members.user_id AS user_id, a.id AS id, a.title AS title, a.due_at AS at
    FROM course_members
    JOIN assignments a ON a.course_id = course_members.course_id AND a.status IN ('published', 'closed') AND a.deleted_at IS NULL
      AND a.due_at IS NOT NULL AND a.due_at < ${t} AND a.due_at > course_members.created_at
    LEFT JOIN assignment_submissions sub ON sub.assignment_id = a.id AND sub.user_id = course_members.user_id
    WHERE ${countedStudents(courseId)} AND sub.user_id IS NULL
      ${userIds === undefined ? sql`` : sql`AND ${inList(sql.raw('course_members.user_id'), userIds)}`}
    ORDER BY a.due_at DESC, a.id DESC`);
}

async function overdueCandidates(db: Database, courseId: string, t: number, config: AlertConfig): Promise<Candidate[]> {
  if (!config.overdue_homework.enabled) return [];
  const { count } = config.overdue_homework;
  return [...byUser(await overdueRows(db, courseId, t))]
    .filter(([, list]) => list.length >= count)
    .map(([user_id, list]) => ({ user_id, rule: 'overdue_homework' as const, value: list.length, threshold: count }));
}

/** Every rule that currently fires in the course. `answers`: the course's recentAnswerSet, when the caller already has it. */
export async function courseCandidates(
  env: Env,
  courseId: string,
  config: AlertConfig,
  t: number = now(),
  answers?: RecentAnswerSet,
): Promise<Candidate[]> {
  const db = createDb(env.UNICOU_DB);
  const students = await activeStudents(db, courseId);
  if (students.length === 0) return [];
  const att =
    config.consecutive_absence.enabled || config.absence_rate.enabled
      ? attendanceCandidates(await attendanceRows(db, courseId), config)
      : [];
  const [answer, grade, overdue] = await Promise.all([
    answerRateCandidates(db, courseId, students, config, answers),
    gradeCandidates(env, courseId, config),
    overdueCandidates(db, courseId, t, config),
  ]);
  return [...att, ...answer, ...grade, ...overdue];
}

export interface EvaluateReport {
  fired: number;
  /** New alerts and re-opened episodes: what the staff are told about. */
  created: number;
  cleared: number;
  notified: number;
}

const VALUE_KEYS = ['id:text', 'value:double precision', 'threshold:double precision'];

/** One statement per kind of change, however many alerts it covers: a course costs the same whether 3 or 300 students are alerted. */
function alertWrites(
  db: Database,
  courseId: string,
  t: number,
  w: {
    added: readonly { id: string; user_id: string; rule: AlertRule; value: number; threshold: number }[];
    reopened: readonly { id: string; value: number; threshold: number }[];
    still: readonly { id: string; value: number; threshold: number }[];
    cleared: readonly string[];
  },
): Statement[] {
  const writes: Statement[] = [];
  if (w.added.length > 0)
    writes.push(
      raw(sql`
        INSERT INTO learning_alerts (id, course_id, user_id, rule, value, threshold, triggered_at, checked_at, created_at, updated_at)
        SELECT j.id, ${courseId}, j.user_id, j.rule, j.value, j.threshold, ${t}, ${t}, ${t}, ${t}
        FROM ${jsonRows(JSON.stringify(w.added), 'j', [...VALUE_KEYS, 'user_id:text', 'rule:text'])}`),
    );
  if (w.reopened.length > 0)
    writes.push(
      raw(sql`
        UPDATE learning_alerts a
        SET status = 'open', value = j.value, threshold = j.threshold, triggered_at = ${t}, checked_at = ${t}, cleared_at = NULL,
            handled_by = NULL, handled_at = NULL, care_sent_at = NULL, episode = a.episode + 1, rev = a.rev + 1, updated_at = ${t}
        FROM ${jsonRows(JSON.stringify(w.reopened), 'j', VALUE_KEYS)} WHERE a.id = j.id`),
    );
  if (w.still.length > 0)
    writes.push(
      raw(sql`
        UPDATE learning_alerts a SET value = j.value, threshold = j.threshold, checked_at = ${t}
        FROM ${jsonRows(JSON.stringify(w.still), 'j', VALUE_KEYS)} WHERE a.id = j.id`),
    );
  if (w.cleared.length > 0)
    writes.push(
      db
        .update(learningAlerts)
        .set({ clearedAt: t, rev: sql`${learningAlerts.rev} + 1`, updatedAt: t })
        .where(inList(learningAlerts.id, w.cleared)),
    );
  return writes;
}

/** Reconcile one course's alert rows with its candidates (see the file comment), then notify the staff. */
export async function evaluateCourse(env: Env, courseId: string, t: number = now()): Promise<EvaluateReport> {
  const db = createDb(env.UNICOU_DB);
  const [[settingsRow], [course]] = await runBatch(db, [
    db.select({ configJson: alertSettings.configJson }).from(alertSettings).where(eq(alertSettings.courseId, courseId)).limit(1),
    db
      .select({ title: courses.title })
      .from(courses)
      .where(and(eq(courses.id, courseId), isNull(courses.deletedAt), isNull(courses.archivedAt)))
      .limit(1),
  ]);
  const config = parseAlertConfig(settingsRow?.configJson);
  const report: EvaluateReport = { fired: 0, created: 0, cleared: 0, notified: 0 };
  if (!course || !config.enabled) return report;

  const candidates = await courseCandidates(env, courseId, config, t);
  report.fired = candidates.length;
  const existing = await db
    .select({ id: learningAlerts.id, user_id: learningAlerts.userId, rule: learningAlerts.rule, cleared_at: learningAlerts.clearedAt })
    .from(learningAlerts)
    .where(eq(learningAlerts.courseId, courseId));
  const key = (u: string, r: string) => `${u}:${r}`;
  const rows = new Map(existing.map((r) => [key(r.user_id, r.rule), r]));
  const seen = new Set<string>();
  const added: { id: string; user_id: string; rule: AlertRule; value: number; threshold: number }[] = [];
  const reopened: { id: string; value: number; threshold: number }[] = [];
  const still: { id: string; value: number; threshold: number }[] = [];
  const fresh = new Set<string>();
  for (const { user_id, rule, value, threshold } of candidates) {
    const k = key(user_id, rule);
    seen.add(k);
    const row = rows.get(k);
    if (row && row.cleared_at === null) {
      still.push({ id: row.id, value, threshold });
      continue;
    }
    if (row) reopened.push({ id: row.id, value, threshold });
    else added.push({ id: uuidv7(t), user_id, rule, value, threshold });
    fresh.add(user_id);
  }
  const cleared = existing.filter((r) => r.cleared_at === null && !seen.has(key(r.user_id, r.rule))).map((r) => r.id);
  report.cleared = cleared.length;
  await runBatch(db, alertWrites(db, courseId, t, { added, reopened, still, cleared }));
  report.created = fresh.size;
  if (fresh.size > 0) {
    // Notification center: every staff member gets the inbox row (count only, never who); notifyStaff is the push.
    const day = new Date(t + 8 * 3_600_000).toISOString().slice(0, 10);
    await notifyCourseStaff(env, courseId, {
      kind: 'learning_alert',
      text: { template: 'learning_alert', count: fresh.size },
      dedupeKey: `learning_alert:${courseId}:${day}`,
      push: false,
    });
    report.notified = await notifyStaff(env, db, courseId, course.title, fresh.size, t);
  }
  if (report.created > 0 || report.cleared > 0) await notifyCourseChanged(env, courseId, { scope: 'alerts', audience: 'staff' });
  return report;
}

/** One `alert` push per staff member with a device; dedupe per course, day and person. */
async function notifyStaff(env: Env, db: Database, courseId: string, title: string, count: number, t: number): Promise<number> {
  if (!env.FCM_SERVICE_ACCOUNT) return 0;
  const staff = await db
    .select({ id: users.id, locale: users.locale })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        eq(courseMembers.courseId, courseId),
        inArray(courseMembers.courseRole, ['owner', 'ta']),
        eq(courseMembers.status, 'active'),
        isNull(users.deletedAt),
        eq(users.isActive, true),
        sql`EXISTS (SELECT 1 FROM ${deviceTokens} WHERE ${deviceTokens.userId} = ${users.id})`,
      ),
    );
  const day = new Date(t + 8 * 3_600_000).toISOString().slice(0, 10);
  const ok = await enqueueDeliveries(
    env,
    staff.map((u) => ({
      dedupe_key: `push:alert:${courseId}:${day}:${u.id}`,
      event: 'alert' as const,
      user_id: u.id,
      course_id: courseId,
      ref_id: courseId,
      locale: u.locale === 'en' ? ('en' as const) : ('zh-TW' as const),
      course_title: title,
      ref_title: '',
      count,
    })),
  );
  return ok ? staff.length : 0;
}

// ── staff list and handling ─────────────────────────────

export interface AlertRow {
  id: string;
  user_id: string;
  display_name: string;
  student_no: string | null;
  seat_no: number | null;
  rule: AlertRule;
  value: number;
  threshold: number;
  status: AlertStatus;
  note: string | null;
  triggered_at: number;
  checked_at: number;
  cleared_at: number | null;
  handled_at: number | null;
  handled_by_name: string | null;
  care_sent_at: number | null;
  episode: number;
  rev: number;
}

const handler = sql<string | null>`(SELECT h.display_name FROM users h WHERE h.id = ${learningAlerts.handledBy})`;

function rowSelect(db: Database) {
  return db
    .select({
      id: learningAlerts.id,
      user_id: learningAlerts.userId,
      display_name: users.displayName,
      student_no: courseMembers.studentNo,
      seat_no: courseMembers.seatNo,
      rule: learningAlerts.rule,
      value: learningAlerts.value,
      threshold: learningAlerts.threshold,
      status: learningAlerts.status,
      note: learningAlerts.note,
      triggered_at: learningAlerts.triggeredAt,
      checked_at: learningAlerts.checkedAt,
      cleared_at: learningAlerts.clearedAt,
      handled_at: learningAlerts.handledAt,
      handled_by_name: handler,
      care_sent_at: learningAlerts.careSentAt,
      episode: learningAlerts.episode,
      rev: learningAlerts.rev,
    })
    .from(learningAlerts)
    .innerJoin(users, eq(users.id, learningAlerts.userId))
    .leftJoin(courseMembers, and(eq(courseMembers.courseId, learningAlerts.courseId), eq(courseMembers.userId, learningAlerts.userId)));
}

const LIST_CAP = 1000;

/** Staff list: open first, newest first. Cleared alerts only on request. Counts cover still-active alerts. */
export async function listAlerts(env: Env, courseId: string, q: { status?: AlertStatus | undefined; include_cleared: boolean }) {
  const db = createDb(env.UNICOU_DB);
  const [results, counts] = await runBatch(db, [
    rowSelect(db)
      .where(
        and(
          eq(learningAlerts.courseId, courseId),
          q.status === undefined ? undefined : eq(learningAlerts.status, q.status),
          q.include_cleared ? undefined : isNull(learningAlerts.clearedAt),
        ),
      )
      .orderBy(sql`${learningAlerts.status} = 'open' DESC`, desc(learningAlerts.triggeredAt), asc(learningAlerts.id))
      .limit(LIST_CAP),
    db
      .select({ status: learningAlerts.status, n: sql<number>`COUNT(*)` })
      .from(learningAlerts)
      .where(and(eq(learningAlerts.courseId, courseId), isNull(learningAlerts.clearedAt)))
      .groupBy(learningAlerts.status),
  ]);
  const by = Object.fromEntries(counts.map((c) => [c.status, c.n]));
  return {
    results: results as AlertRow[],
    counts: { open: by.open ?? 0, cared: by.cared ?? 0, resolved: by.resolved ?? 0 },
  };
}

async function alertOf(db: Database, courseId: string, alertId: string): Promise<AlertRow> {
  const [row] = await rowSelect(db)
    .where(and(eq(learningAlerts.id, alertId), eq(learningAlerts.courseId, courseId)))
    .limit(1);
  if (!row) throw new AppError('common.errNotFound');
  return row;
}

/** Mark cared / resolved / open again, and the note. Optimistic lock on rev (409 common.errConflict). */
export async function patchAlert(
  env: Env,
  courseId: string,
  alertId: string,
  actorId: string,
  input: { rev: number; status?: AlertStatus | undefined; note?: string | null | undefined },
  meta: RequestMeta = {},
): Promise<AlertRow> {
  const db = createDb(env.UNICOU_DB);
  const current = await alertOf(db, courseId, alertId);
  const t = now();
  const statusChanged = input.status !== undefined && input.status !== current.status;
  const [written] = await db
    .update(learningAlerts)
    .set({
      ...(input.status !== undefined ? { status: input.status } : {}),
      ...(input.note !== undefined ? { note: input.note === '' ? null : input.note } : {}),
      ...(statusChanged ? (input.status === 'open' ? { handledBy: null, handledAt: null } : { handledBy: actorId, handledAt: t }) : {}),
      rev: sql`${learningAlerts.rev} + 1`,
      updatedAt: t,
    })
    .where(and(eq(learningAlerts.id, alertId), eq(learningAlerts.rev, input.rev)))
    .returning({ rev: learningAlerts.rev });
  if (!written) throw new AppError('common.errConflict', { extra: { current_rev: current.rev } });
  await auditInsert(db, {
    actorId,
    courseId,
    action: 'alert.update',
    targetType: 'learning_alert',
    targetId: alertId,
    details: { status: input.status ?? current.status, note_changed: input.note !== undefined },
    ...meta,
  });
  await notifyCourseChanged(env, courseId, { scope: 'alerts', audience: 'staff', id: alertId });
  return alertOf(db, courseId, alertId);
}

/**
 * One care message per episode, pushed to the student (who must still be in the course and have a device:
 * 409 alerts.errNoDevice otherwise, so the teacher knows to reach out another way). Push must be configured
 * (503 common.errUnavailable). An open alert becomes `cared`. The message is not stored: it goes to the student only.
 */
export async function sendCare(
  env: Env,
  courseId: string,
  alertId: string,
  actorId: string,
  message: string,
  meta: RequestMeta = {},
): Promise<AlertRow> {
  const db = createDb(env.UNICOU_DB);
  const current = await alertOf(db, courseId, alertId);
  if (current.care_sent_at !== null) throw new AppError('alerts.errCareAlreadySent');
  if (!env.FCM_SERVICE_ACCOUNT) throw new AppError('common.errUnavailable');
  const [student] = await db
    .select({ locale: users.locale, title: courses.title })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .innerJoin(courses, eq(courses.id, courseMembers.courseId))
    .where(
      and(
        eq(courseMembers.courseId, courseId),
        eq(courseMembers.userId, current.user_id),
        eq(courseMembers.status, 'active'),
        isNull(users.deletedAt),
        sql`EXISTS (SELECT 1 FROM ${deviceTokens} WHERE ${deviceTokens.userId} = ${users.id})`,
      ),
    )
    .limit(1);
  if (!student) throw new AppError('alerts.errNoDevice');
  const t = now();
  // Claim first so two taps cannot both send.
  const [claimed] = await db
    .update(learningAlerts)
    .set({
      careSentAt: t,
      ...(current.status === 'open' ? { status: 'cared' as const, handledBy: actorId, handledAt: t } : {}),
      rev: sql`${learningAlerts.rev} + 1`,
      updatedAt: t,
    })
    .where(and(eq(learningAlerts.id, alertId), isNull(learningAlerts.careSentAt)))
    .returning({ id: learningAlerts.id });
  if (!claimed) throw new AppError('alerts.errCareAlreadySent');
  const sent = await enqueueDeliveries(env, [
    {
      dedupe_key: `push:care:${alertId}:${current.episode}:${current.user_id}`,
      event: 'care',
      user_id: current.user_id,
      course_id: courseId,
      ref_id: alertId,
      locale: student.locale === 'en' ? 'en' : 'zh-TW',
      course_title: student.title,
      ref_title: message,
    },
  ]);
  if (!sent) {
    await db.update(learningAlerts).set({ careSentAt: null }).where(eq(learningAlerts.id, alertId));
    throw new AppError('common.errUnavailable');
  }
  await auditInsert(db, {
    actorId,
    courseId,
    action: 'alert.care',
    targetType: 'learning_alert',
    targetId: alertId,
    details: { length: message.length },
    ...meta,
  });
  await notifyCourseChanged(env, courseId, { scope: 'alerts', audience: 'staff', id: alertId });
  return alertOf(db, courseId, alertId);
}

// ── school statistics (admin) ───────────────────────────

export interface AlertCourseStat {
  course_id: string;
  title: string;
  semester: string | null;
  department: string | null;
  owner_name: string;
  school_name: string | null;
  students: number;
  alerted_students: number;
  alerts: number;
  by_rule: Record<AlertRule, number>;
  cared: number;
  resolved: number;
  /** (cared + resolved) / alerts, 0..1. */
  handled_rate: number | null;
}

export interface AlertDepartmentStat {
  department: string | null;
  courses: number;
  students: number;
  alerted_students: number;
  alerts: number;
  by_rule: Record<AlertRule, number>;
  cared: number;
  resolved: number;
  handled_rate: number | null;
}

const zeroRules = (): Record<AlertRule, number> => Object.fromEntries(ALERT_RULES.map((r) => [r, 0])) as Record<AlertRule, number>;
const rate = (handled: number, total: number) => (total === 0 ? null : Math.round((handled / total) * 1000) / 1000);

/**
 * Alerts triggered in the last `days` days, per course and per department (for the school's alert report). `schoolId`
 * confines it to courses whose owner belongs to the school (null = every school, platform admins).
 */
export async function alertStats(env: Env, q: { days: number; schoolId: string | null }) {
  const db = createDb(env.UNICOU_DB);
  const since = now() - q.days * 86_400_000;
  const schoolFilter = q.schoolId === null ? sql`1 = 1` : sql`o.school_id = ${q.schoolId}`;
  const rows = await db.execute<{
    course_id: string;
    title: string;
    semester: string | null;
    department: string | null;
    owner_name: string;
    school_name: string | null;
    rule: AlertRule;
    status: AlertStatus;
    n: number;
  }>(sql`
    SELECT c.id AS course_id, c.title AS title, c.semester AS semester, c.department AS department,
           o.display_name AS owner_name, sc.name AS school_name, la.rule AS rule, la.status AS status, COUNT(*) AS n
    FROM learning_alerts la
    JOIN courses c ON c.id = la.course_id AND c.deleted_at IS NULL
    JOIN users o ON o.id = c.owner_id
    LEFT JOIN ${schools} sc ON sc.id = o.school_id
    WHERE la.triggered_at >= ${since} AND ${schoolFilter}
    GROUP BY c.id, o.display_name, sc.name, la.rule, la.status`);
  const courseIds = [...new Set(rows.map((r) => r.course_id))];
  const [students, alerted] =
    courseIds.length === 0
      ? [[], []]
      : await Promise.all([
          db
            .select({ course_id: courseMembers.courseId, n: sql<number>`COUNT(*)` })
            .from(courseMembers)
            .where(
              and(
                inArray(courseMembers.courseId, courseIds),
                eq(courseMembers.courseRole, 'student'),
                eq(courseMembers.status, 'active'),
                eq(courseMembers.auditing, false),
              ),
            )
            .groupBy(courseMembers.courseId),
          db
            .select({ course_id: learningAlerts.courseId, n: sql<number>`COUNT(DISTINCT ${learningAlerts.userId})` })
            .from(learningAlerts)
            .where(and(inArray(learningAlerts.courseId, courseIds), sql`${learningAlerts.triggeredAt} >= ${since}`))
            .groupBy(learningAlerts.courseId),
        ]);
  const studentsBy = new Map(students.map((r) => [r.course_id, r.n]));
  const alertedBy = new Map(alerted.map((r) => [r.course_id, r.n]));
  const byCourse = new Map<string, AlertCourseStat>();
  for (const r of rows) {
    let s = byCourse.get(r.course_id);
    if (!s) {
      s = {
        course_id: r.course_id,
        title: r.title,
        semester: r.semester,
        department: r.department,
        owner_name: r.owner_name,
        school_name: r.school_name,
        students: studentsBy.get(r.course_id) ?? 0,
        alerted_students: alertedBy.get(r.course_id) ?? 0,
        alerts: 0,
        by_rule: zeroRules(),
        cared: 0,
        resolved: 0,
        handled_rate: null,
      };
      byCourse.set(r.course_id, s);
    }
    s.alerts += r.n;
    s.by_rule[r.rule] += r.n;
    if (r.status === 'cared') s.cared += r.n;
    if (r.status === 'resolved') s.resolved += r.n;
  }
  const courseStats = [...byCourse.values()]
    .map((s) => ({ ...s, handled_rate: rate(s.cared + s.resolved, s.alerts) }))
    .sort((a, b) => b.alerts - a.alerts || a.title.localeCompare(b.title));
  const byDept = new Map<string, AlertDepartmentStat>();
  for (const c of courseStats) {
    const k = c.department ?? '';
    let d = byDept.get(k);
    if (!d) {
      d = {
        department: c.department,
        courses: 0,
        students: 0,
        alerted_students: 0,
        alerts: 0,
        by_rule: zeroRules(),
        cared: 0,
        resolved: 0,
        handled_rate: null,
      };
      byDept.set(k, d);
    }
    d.courses++;
    d.students += c.students;
    d.alerted_students += c.alerted_students;
    d.alerts += c.alerts;
    for (const r of ALERT_RULES) d.by_rule[r] += c.by_rule[r];
    d.cared += c.cared;
    d.resolved += c.resolved;
  }
  const departments = [...byDept.values()]
    .map((d) => ({ ...d, handled_rate: rate(d.cared + d.resolved, d.alerts) }))
    .sort((a, b) => b.alerts - a.alerts);
  const sum = (f: (c: AlertCourseStat) => number) => courseStats.reduce((a, c) => a + f(c), 0);
  const totals = {
    courses: courseStats.length,
    alerted_students: sum((c) => c.alerted_students),
    alerts: sum((c) => c.alerts),
    cared: sum((c) => c.cared),
    resolved: sum((c) => c.resolved),
    handled_rate: rate(
      sum((c) => c.cared + c.resolved),
      sum((c) => c.alerts),
    ),
  };
  return { days: q.days, since, totals, departments, courses: courseStats };
}

export const RULE_LABELS: Record<AlertRule, string> = {
  consecutive_absence: '連續缺席',
  absence_rate: '缺席率過高',
  answer_rate: '作答率過低',
  grade: '平時成績偏低',
  overdue_homework: '作業逾期未繳',
};

/** English rule labels, paired with RULE_LABELS. */
const RULE_LABELS_EN: Record<AlertRule, string> = {
  consecutive_absence: 'Consecutive absences',
  absence_rate: 'High absence rate',
  answer_rate: 'Low response rate',
  grade: 'Low coursework grade',
  overdue_homework: 'Overdue assignments not submitted',
};

/** The alert rule label in the operator's locale. */
export function ruleLabel(rule: AlertRule, locale: UiLocale = 'zh-TW'): string {
  return localized(locale, RULE_LABELS[rule], RULE_LABELS_EN[rule]);
}

/** Export rows in the requesting operator's locale, read from their account. */
export async function alertStatsExportRows(env: Env, actorId: string, stats: Awaited<ReturnType<typeof alertStats>>): Promise<unknown[][]> {
  return alertStatsRows(stats, await localeOf(env, actorId));
}

/** Export rows: one per course (header first), in the operator's locale for the school's report. */
export function alertStatsRows(stats: Awaited<ReturnType<typeof alertStats>>, locale: UiLocale = 'zh-TW'): unknown[][] {
  const header = localized(
    locale,
    ['學校', '系所', '課程', '學期', '授課教師', '修課人數', '預警學生數', '預警次數'],
    ['School', 'Department', 'Course', 'Semester', 'Instructor', 'Students enrolled', 'Students flagged', 'Alerts'],
  );
  const tail = localized(locale, ['已關懷', '已處理', '處理率(%)'], ['Care sent', 'Resolved', 'Handled rate (%)']);
  return [
    [...header, ...ALERT_RULES.map((r) => ruleLabel(r, locale)), ...tail],
    ...stats.courses.map((c) => [
      c.school_name ?? '',
      c.department ?? localized(locale, '未填系所', 'Department not specified'),
      c.title,
      c.semester ?? '',
      c.owner_name,
      c.students,
      c.alerted_students,
      c.alerts,
      ...ALERT_RULES.map((r) => c.by_rule[r]),
      c.cared,
      c.resolved,
      c.handled_rate === null ? '' : Math.round(c.handled_rate * 1000) / 10,
    ]),
  ];
}
