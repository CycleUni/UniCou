/**
 * Early-warning draft 第 4 週早期預警草稿 and the tutor hand-off sheet (P1-28, SDD §22.60). It sits on the learning alerts
 * (§22.23): same course rules and thresholds, same "whose work counts", plus one signal of its own (correct rate), and
 * every reason carries the records behind it.
 *
 * It is a draft: computed when staff open it, nothing is scheduled, pushed or written to learning_alerts. A teacher
 * confirms or excludes each student; only confirmed students go on the sheet they hand to the tutor.
 * Anonymous activities and peer reviews are never read (D-05). 試聽生 and removed students never appear.
 * The `grade` rule is left out: a weighted total cannot be traced to particular records, and in week 4 it is mostly
 * the same attendance and answers counted again.
 */
import { and, eq, sql } from 'drizzle-orm';
import { courseMembers, courses, createDb, users, type Database } from '../../db';
import { earlyWarningReviews } from '../../db/earlyWarning';
import type { Env } from '../../env';
import { toCsv } from '../../lib/csv';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { inList } from '../../lib/sql';
import { now } from '../../lib/time';
import type { AlertConfig, AlertRule } from '../../schemas/alerts';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { countedStudents } from '../roster/counted';
import { applicableItems } from '../stats/applicable';
import { courseCandidates, getAlertSettings, recentAnswerSet } from './alerts';

/** Correct rate over the student's latest `recent` auto-marked answers, judged once there are `min` of them. */
export const CORRECT_RATE = { recent: 10, min: 5, below: 40 } as const;
/** Records kept per reason (newest first); `record_count` still says how many there are. */
const RECORD_CAP = 20;
const WEEK_MS = 7 * 86_400_000;

export type EarlyWarningRule = Exclude<AlertRule, 'grade'> | 'correct_rate';
const RULE_ORDER: EarlyWarningRule[] = ['consecutive_absence', 'absence_rate', 'answer_rate', 'correct_rate', 'overdue_homework'];

export interface EvidenceRecord {
  type: 'attendance' | 'activity' | 'assignment';
  id: string;
  title: string;
  /** When the sheet was taken, the activity closed, or the assignment was due. */
  at: number;
}

export interface Reason {
  rule: EarlyWarningRule;
  value: number;
  threshold: number;
  /** What the value is out of: sheets (attendance), questions (answer and correct rate); null where it is a count. */
  total: number | null;
  record_count: number;
  records: EvidenceRecord[];
}

const reason = (
  rule: EarlyWarningRule,
  value: number,
  threshold: number,
  total: number | null,
  records: readonly EvidenceRecord[],
): Reason => ({ rule, value, threshold, total, record_count: records.length, records: records.slice(0, RECORD_CAP) });

// ── the records behind each rule ────────────────────────

function byUser<T extends { user_id: string }>(rows: readonly T[]): Map<string, T[]> {
  const out = new Map<string, T[]>();
  for (const r of rows) out.set(r.user_id, [...(out.get(r.user_id) ?? []), r]);
  return out;
}

async function attendanceHistory(db: Database, courseId: string, userIds: string[]) {
  const rows = await db.all<{ user_id: string; status: string; id: string; title: string; at: number }>(sql`
    SELECT ar.user_id AS user_id, ar.status AS status, s.id AS id, s.title AS title,
           COALESCE(s.opened_at, s.scheduled_open_at, s.created_at) AS at
    FROM attendance_records ar
    JOIN attendance_sessions s ON s.id = ar.attendance_id
    WHERE s.course_id = ${courseId} AND s.status = 'closed' AND s.deleted_at IS NULL
      AND ${inList(sql.raw('ar.user_id'), userIds)}
    ORDER BY at DESC`);
  return byUser(rows);
}

/** The activities among the answer-rate rule's recent questions that each student left (partly) unanswered. */
async function missedActivities(db: Database, courseId: string, recent: number, userIds: string[]) {
  const set = await recentAnswerSet(db, courseId, recent);
  const where = sql`(${inList(sql.raw('i.id'), set.itemIds)} OR ${inList(sql.raw('a.id'), set.drawnUnitIds)})`;
  const items = await db.all<{ item_id: string; id: string; title: string; at: number; per_student: number }>(sql`
    SELECT i.id AS item_id, a.id AS id, a.title AS title, COALESCE(a.closed_at, a.status_changed_at) AS at,
           ${applicableItems(sql`a.id`)} AS per_student
    FROM activity_items i JOIN activities a ON a.id = i.activity_id
    WHERE a.course_id = ${courseId} AND ${where}
    ORDER BY at DESC, a.id DESC`);
  const drawn = new Set(set.drawnUnitIds);
  const units = new Map<string, { record: EvidenceRecord; needed: number }>();
  for (const i of items) {
    const u = units.get(i.id) ?? { record: { type: 'activity' as const, id: i.id, title: i.title, at: i.at }, needed: 0 };
    u.needed = drawn.has(i.id) ? i.per_student : u.needed + 1;
    units.set(i.id, u);
  }
  const answered = await db.all<{ user_id: string; id: string; n: number }>(sql`
    SELECT u AS user_id, activity_id AS id, COUNT(DISTINCT item_id) AS n FROM (
      SELECT COALESCE(g.user_id, r.user_id) AS u, r.item_id AS item_id, r.activity_id AS activity_id
      FROM responses r
      JOIN activities a ON a.id = r.activity_id AND a.run_no = r.run_no
      LEFT JOIN activity_group_snapshots g ON r.group_id IS NOT NULL AND g.activity_id = r.activity_id
        AND g.run_no = r.run_no AND g.group_id = r.group_id
      WHERE ${inList(sql.raw('r.item_id'), set.itemIds)} OR ${inList(sql.raw('r.activity_id'), set.drawnUnitIds)}
    ) WHERE ${inList(sql.raw('u'), userIds)} GROUP BY u, activity_id`);
  const done = new Map(answered.map((r) => [`${r.user_id}:${r.id}`, r.n]));
  return {
    total: set.total,
    of: (userId: string) => [...units.values()].filter((u) => (done.get(`${userId}:${u.record.id}`) ?? 0) < u.needed).map((u) => u.record),
  };
}

/** Students whose latest auto-marked answers are mostly wrong, with the activities they got wrong. */
async function correctRateReasons(db: Database, courseId: string): Promise<Map<string, Reason>> {
  const rows = await db.all<{ user_id: string; ok: number; id: string; title: string; at: number }>(sql`
    WITH marked AS (
      SELECT COALESCE(g.user_id, r.user_id) AS u, r.item_id AS item_id, r.is_correct AS ok, a.id AS id, a.title AS title,
             COALESCE(a.closed_at, a.status_changed_at) AS at
      FROM responses r
      JOIN activities a ON a.id = r.activity_id AND a.run_no = r.run_no
      LEFT JOIN activity_group_snapshots g ON r.group_id IS NOT NULL AND g.activity_id = r.activity_id
        AND g.run_no = r.run_no AND g.group_id = r.group_id
      WHERE a.course_id = ${courseId} AND a.status = 'closed' AND a.deleted_at IS NULL AND a.anonymous = 0 AND a.kind <> 'peer'
        AND r.is_correct IS NOT NULL
    ), latest AS (
      SELECT marked.*, ROW_NUMBER() OVER (PARTITION BY u ORDER BY at DESC, item_id DESC) AS n FROM marked
    )
    SELECT l.u AS user_id, l.ok AS ok, l.id AS id, l.title AS title, l.at AS at
    FROM latest l
    JOIN course_members cm ON cm.course_id = ${courseId} AND cm.user_id = l.u
    WHERE l.n <= ${CORRECT_RATE.recent} AND cm.course_role = 'student' AND cm.status = 'active' AND cm.auditing = 0
    ORDER BY l.at DESC, l.id DESC`);
  const out = new Map<string, Reason>();
  for (const [userId, list] of byUser(rows)) {
    if (list.length < CORRECT_RATE.min) continue;
    const pct = Math.round((list.filter((r) => r.ok === 1).length / list.length) * 1000) / 10;
    if (pct >= CORRECT_RATE.below) continue;
    const wrong = new Map(
      list.filter((r) => r.ok !== 1).map((r) => [r.id, { type: 'activity' as const, id: r.id, title: r.title, at: r.at }]),
    );
    out.set(userId, reason('correct_rate', pct, CORRECT_RATE.below, list.length, [...wrong.values()]));
  }
  return out;
}

/** Past-due assignments set after each student joined, with nothing handed in (the overdue rule's condition). */
async function overdueAssignments(db: Database, courseId: string, t: number, userIds: string[]) {
  const rows = await db.all<{ user_id: string; id: string; title: string; at: number }>(sql`
    SELECT cm.user_id AS user_id, a.id AS id, a.title AS title, a.due_at AS at
    FROM course_members cm
    JOIN assignments a ON a.course_id = cm.course_id AND a.status IN ('published', 'closed') AND a.deleted_at IS NULL
      AND a.due_at IS NOT NULL AND a.due_at < ${t} AND a.due_at > cm.created_at
    LEFT JOIN assignment_submissions sub ON sub.assignment_id = a.id AND sub.user_id = cm.user_id
    WHERE cm.course_id = ${courseId} AND sub.user_id IS NULL AND ${inList(sql.raw('cm.user_id'), userIds)}
    ORDER BY a.due_at DESC`);
  return byUser(rows);
}

/** What the rules say right now, per student. */
async function currentReasons(env: Env, courseId: string, config: AlertConfig, t: number): Promise<Map<string, Reason[]>> {
  const out = new Map<string, Reason[]>();
  if (!config.enabled) return out;
  const db = createDb(env.UNICOU_DB);
  const candidates = await courseCandidates(env, courseId, { ...config, grade: { ...config.grade, enabled: false } }, t);
  const ids = (...rules: AlertRule[]) => [...new Set(candidates.filter((c) => rules.includes(c.rule)).map((c) => c.user_id))];
  const absent = ids('consecutive_absence', 'absence_rate');
  const unanswered = ids('answer_rate');
  const overdue = ids('overdue_homework');
  const [sheets, missed, late, wrong] = await Promise.all([
    absent.length > 0 ? attendanceHistory(db, courseId, absent) : null,
    unanswered.length > 0 ? missedActivities(db, courseId, config.answer_rate.recent, unanswered) : null,
    overdue.length > 0 ? overdueAssignments(db, courseId, t, overdue) : null,
    correctRateReasons(db, courseId),
  ]);
  const add = (userId: string, r: Reason) => out.set(userId, [...(out.get(userId) ?? []), r]);
  for (const c of candidates) {
    if (c.rule === 'consecutive_absence' || c.rule === 'absence_rate') {
      const history = sheets?.get(c.user_id) ?? [];
      const rows = c.rule === 'consecutive_absence' ? history.slice(0, c.value) : history.filter((r) => r.status === 'absent');
      add(
        c.user_id,
        reason(
          c.rule,
          c.value,
          c.threshold,
          c.rule === 'absence_rate' ? history.length : null,
          rows.map((r) => ({ type: 'attendance', id: r.id, title: r.title, at: r.at })),
        ),
      );
    } else if (c.rule === 'answer_rate' && missed) {
      add(c.user_id, reason(c.rule, c.value, c.threshold, missed.total, missed.of(c.user_id)));
    } else if (c.rule === 'overdue_homework') {
      const rows = late?.get(c.user_id) ?? [];
      add(
        c.user_id,
        reason(
          c.rule,
          c.value,
          c.threshold,
          null,
          rows.map((r) => ({ type: 'assignment', id: r.id, title: r.title, at: r.at })),
        ),
      );
    }
  }
  for (const [userId, r] of wrong) add(userId, r);
  for (const list of out.values()) list.sort((a, b) => RULE_ORDER.indexOf(a.rule) - RULE_ORDER.indexOf(b.rule));
  return out;
}

// ── the draft ───────────────────────────────────────────

export interface EarlyWarningStudent {
  user_id: string;
  display_name: string;
  student_no: string | null;
  seat_no: number | null;
  /** null = waiting for the teacher. */
  decision: 'confirmed' | 'excluded' | null;
  note: string | null;
  decided_at: number | null;
  decided_by_name: string | null;
  /** Waiting: what the rules say now. Decided: what they said when the teacher decided. */
  reasons: Reason[];
  /** Rules that point at a decided student now and did not when the teacher decided. */
  new_rules: EarlyWarningRule[];
}

function parseReasons(raw: string): Reason[] {
  try {
    const v: unknown = JSON.parse(raw);
    return Array.isArray(v) ? (v as Reason[]) : [];
  } catch {
    return [];
  }
}

/** The course's counted students with any decision made about them. */
function studentsWithReviews(db: Database, courseId: string) {
  return db
    .select({
      user_id: courseMembers.userId,
      display_name: users.displayName,
      student_no: courseMembers.studentNo,
      seat_no: courseMembers.seatNo,
      decision: earlyWarningReviews.decision,
      note: earlyWarningReviews.note,
      reasons_json: earlyWarningReviews.reasonsJson,
      decided_at: earlyWarningReviews.decidedAt,
      decided_by_name: sql<string | null>`(SELECT h.display_name FROM users h WHERE h.id = ${earlyWarningReviews.decidedBy})`,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .leftJoin(
      earlyWarningReviews,
      and(eq(earlyWarningReviews.courseId, courseMembers.courseId), eq(earlyWarningReviews.userId, courseMembers.userId)),
    )
    .where(countedStudents(courseId))
    .orderBy(sql`${courseMembers.studentNo} IS NULL`, courseMembers.studentNo, courseMembers.seatNo, courseMembers.userId);
}

type StudentReview = Awaited<ReturnType<typeof studentsWithReviews>>[number];

function toStudent(row: StudentReview, current: readonly Reason[]): EarlyWarningStudent {
  const { reasons_json, ...rest } = row;
  const decided = reasons_json === null ? null : parseReasons(reasons_json);
  return {
    ...rest,
    reasons: decided ?? [...current],
    new_rules: decided === null ? [] : current.map((r) => r.rule).filter((rule) => !decided.some((d) => d.rule === rule)),
  };
}

/** When the course's first countable record happened: there is no term calendar, so weeks are counted from here. */
async function firstRecordAt(db: Database, courseId: string, t: number): Promise<number | null> {
  const [row] = await db.all<{ at: number | null }>(sql`
    SELECT MIN(at) AS at FROM (
      SELECT MIN(COALESCE(opened_at, scheduled_open_at, created_at)) AS at FROM attendance_sessions
        WHERE course_id = ${courseId} AND status = 'closed' AND deleted_at IS NULL
      UNION ALL
      SELECT MIN(COALESCE(closed_at, status_changed_at)) FROM activities
        WHERE course_id = ${courseId} AND status = 'closed' AND deleted_at IS NULL AND anonymous = 0
      UNION ALL
      SELECT MIN(due_at) FROM assignments
        WHERE course_id = ${courseId} AND status IN ('published', 'closed') AND deleted_at IS NULL AND due_at < ${t}
    )`);
  return row?.at ?? null;
}

/** Everyone the rules point at now, plus everyone already decided. Waiting first, most reasons first. */
export async function earlyWarningDraft(env: Env, courseId: string, t: number = now()) {
  const db = createDb(env.UNICOU_DB);
  const config = await getAlertSettings(env, courseId);
  const [current, rows, since] = await Promise.all([
    currentReasons(env, courseId, config, t),
    studentsWithReviews(db, courseId),
    firstRecordAt(db, courseId, t),
  ]);
  const students = rows
    .filter((r) => r.decision !== null || current.has(r.user_id))
    .map((r) => toStudent(r, current.get(r.user_id) ?? []))
    .sort((a, b) => Number(a.decision !== null) - Number(b.decision !== null) || (a.decision ? 0 : b.reasons.length - a.reasons.length));
  const count = (d: EarlyWarningStudent['decision']) => students.filter((s) => s.decision === d).length;
  return {
    /** false when the course has switched learning alerts off: no new names, earlier decisions stay. */
    enabled: config.enabled,
    since,
    week: since === null ? null : Math.max(1, Math.floor((t - since) / WEEK_MS) + 1),
    counts: { pending: count(null), confirmed: count('confirmed'), excluded: count('excluded') },
    students,
  };
}

/**
 * Confirm, exclude, or take back (null). The reasons are kept as they stand now, so the sheet says what the teacher
 * saw even after the student's numbers move. The same decision again only changes the note. 404 for anyone who is not a counted student of the course;
 * 409 earlyWarning.errNotListed when no rule points at them and they were never decided.
 */
export async function decideEarlyWarning(
  env: Env,
  courseId: string,
  userId: string,
  actorId: string,
  input: { decision: 'confirmed' | 'excluded' | null; note?: string | null | undefined },
  meta: RequestMeta = {},
): Promise<EarlyWarningStudent> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const rowOf = async () => (await studentsWithReviews(db, courseId)).find((r) => r.user_id === userId);
  const row = await rowOf();
  if (!row) throw new AppError('common.errNotFound');
  const current = (await currentReasons(env, courseId, await getAlertSettings(env, courseId), t)).get(userId) ?? [];
  const audit = auditInsert(db, {
    actorId,
    courseId,
    action: 'early_warning.decide',
    targetType: 'user',
    targetId: userId,
    details: { decision: input.decision },
    ...meta,
  });
  const mine = and(eq(earlyWarningReviews.courseId, courseId), eq(earlyWarningReviews.userId, userId));
  if (input.decision === null) {
    await db.batch([db.delete(earlyWarningReviews).where(mine), audit]);
  } else if (row.decision === input.decision) {
    // Same decision again (an edited note): what the teacher confirmed, and who and when, stay as they were.
    if (input.note !== undefined) {
      const note = input.note === '' ? null : input.note;
      await db.batch([db.update(earlyWarningReviews).set({ note }).where(mine), audit]);
    }
  } else {
    const reasons = current.length > 0 ? current : row.reasons_json === null ? [] : parseReasons(row.reasons_json);
    if (reasons.length === 0) throw new AppError('earlyWarning.errNotListed');
    const note = input.note === undefined ? row.note : input.note === '' ? null : input.note;
    const values = { decision: input.decision, reasonsJson: JSON.stringify(reasons), note, decidedBy: actorId, decidedAt: t };
    await db.batch([
      db
        .insert(earlyWarningReviews)
        .values({ id: uuidv7(t), courseId, userId, ...values })
        .onConflictDoUpdate({ target: [earlyWarningReviews.courseId, earlyWarningReviews.userId], set: values }),
      audit,
    ]);
  }
  const after = await rowOf();
  if (!after) throw new AppError('common.errNotFound');
  return toStudent(after, current);
}

// ── the tutor hand-off sheet ────────────────────────────

/** Dates on the sheet are Taipei dates. */
const day = (t: number) => new Date(t + 8 * 3_600_000).toISOString().slice(0, 10);

function reasonText(r: Reason): string {
  const head = {
    consecutive_absence: `連續缺席 ${r.value} 次`,
    absence_rate: `缺席率 ${r.value}%（${r.total ?? 0} 次點名中缺席 ${r.record_count} 次）`,
    answer_rate: `最近 ${r.total ?? 0} 題作答率 ${r.value}%`,
    correct_rate: `最近 ${r.total ?? 0} 題答對率 ${r.value}%`,
    overdue_homework: `作業逾期未繳 ${r.value} 份`,
  }[r.rule];
  const shown = r.records.slice(0, 5).map((x) => `${day(x.at)} ${x.title}`.trim());
  const more = r.record_count > shown.length ? `等 ${r.record_count} 筆` : '';
  return shown.length === 0 ? head : `${head}：${shown.join('、')}${more}`;
}

/**
 * The confirmed students as CSV, with only what a tutor needs to follow up: who, why, what the teacher adds, and who
 * confirmed it when. Students who have since left the course or become auditors are dropped. Audited by count.
 * 409 earlyWarning.errNothingConfirmed when there is nobody to hand over.
 */
export async function earlyWarningHandoff(env: Env, courseId: string, actorId: string, meta: RequestMeta = {}): Promise<string> {
  const db = createDb(env.UNICOU_DB);
  const [rows, [course]] = await Promise.all([
    studentsWithReviews(db, courseId),
    db.select({ title: courses.title, semester: courses.semester }).from(courses).where(eq(courses.id, courseId)).limit(1),
  ]);
  const confirmed = rows.filter((r) => r.decision === 'confirmed');
  if (!course || confirmed.length === 0) throw new AppError('earlyWarning.errNothingConfirmed');
  await auditInsert(db, {
    actorId,
    courseId,
    action: 'early_warning.export',
    targetType: 'course',
    targetId: courseId,
    details: { students: confirmed.length },
    ...meta,
  });
  return toCsv([
    ['課程', '學期', '學號', '姓名', '需要關心的原因', '教師說明', '確認日期', '確認教師'],
    ...confirmed.map((r) => [
      course.title,
      course.semester ?? '',
      r.student_no ?? '',
      r.display_name,
      parseReasons(r.reasons_json ?? '')
        .map(reasonText)
        .join('；'),
      r.note ?? '',
      r.decided_at === null ? '' : day(r.decided_at),
      r.decided_by_name ?? '',
    ]),
  ]);
}
