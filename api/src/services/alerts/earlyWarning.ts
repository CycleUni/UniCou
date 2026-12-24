/**
 * Week-4 early-warning draft and the tutor hand-off sheet (P1-28, SDD §22.60). It sits on the learning alerts
 * (§22.23): same course rules and thresholds, same "whose work counts", plus one signal of its own (correct rate), and
 * every reason carries the records behind it.
 *
 * It is a draft: computed when staff open it, nothing is scheduled, pushed or written to learning_alerts. A teacher
 * confirms or excludes each student; only confirmed students go on the sheet they hand to the tutor.
 * Anonymous activities and peer reviews are never read (D-05). Auditing students and removed students never appear.
 * The `grade` rule is left out: a weighted total cannot be traced to particular records, and in week 4 it is mostly
 * the same attendance and answers counted again.
 */
import { notifyCourseChanged } from '../live/liveClient';
import { and, eq, sql } from 'drizzle-orm';
import { alertSettings, courseMembers, courses, createDb, users, type Database, runBatch } from '../../db';
import { earlyWarningReviews } from '../../db/earlyWarning';
import { read, readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { toCsv } from '../../lib/csv';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { writeTogether } from '../../lib/writeTogether';
import type { AlertConfig, AlertRule } from '../../schemas/alerts';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { attributedResponses, countedStudents } from '../roster/counted';
import { inAnswersOf, inClosedActivities } from '../stats/scope';
import {
  answeredOf,
  byUser,
  NO_ANSWERS,
  parseAlertConfig,
  ruleCandidates,
  ruleRowsRead,
  type Candidate,
  type SheetRow,
  type Student,
} from './alerts';
import { localized, type UiLocale } from '../../lib/localeText';
import { localeOf } from '../accounts/users';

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

interface WrongAnswers {
  user_id: string;
  /** Of the student's latest marked answers: how many, and how many right. */
  marked: number;
  right: number;
  id: string;
  title: string;
  at: number;
}

/**
 * The activities behind the correct-rate rule (one student's, with `userId`): of each student whose latest auto-marked answers are
 * mostly wrong, those they got wrong, newest first. `right * 100 < below * marked` is the rule itself: with at most
 * CORRECT_RATE.recent answers no rate lies between that and the rounded one `correctRateReasons` compares.
 */
function wrongAnswersRead(db: Database, courseId: string, userId?: string): Read<WrongAnswers[]> {
  const marked = attributedResponses(
    sql`r.item_id AS item_id, r.is_correct AS ok, a.id AS id, COALESCE(a.closed_at, a.status_changed_at) AS at`,
    sql`a.course_id = ${courseId} AND a.status = 'closed' AND a.deleted_at IS NULL AND a.anonymous = 0 AND a.kind <> 'peer'
      AND r.is_correct IS NOT NULL
      ${
        userId === undefined
          ? sql`AND ${inClosedActivities(sql.raw('r.activity_id'), courseId)}`
          : sql`AND COALESCE(g.user_id, r.user_id) = ${userId} AND ${inAnswersOf(sql.raw('r.id'), courseId, userId)}`
      }`,
  );
  const latest = sql`(SELECT m.*, ROW_NUMBER() OVER (PARTITION BY u COLLATE "C" ORDER BY at DESC, item_id DESC) AS n FROM (${marked}) AS m)`;
  const rows = db
    .select({
      user_id: sql<string>`l.u`,
      marked: sql<number>`l.marked`,
      right: sql<number>`l.ok_count`,
      id: sql<string>`act.id`,
      title: sql<string>`act.title`,
      at: sql<number>`l.at`,
    })
    .from(
      sql`(SELECT DISTINCT u, id, at, ok, COUNT(*) OVER (PARTITION BY u) AS marked, SUM(ok) OVER (PARTITION BY u) AS ok_count
           FROM ${latest} AS x WHERE n <= ${CORRECT_RATE.recent}) AS l
      JOIN course_members ON course_members.user_id = l.u
      JOIN activities act ON act.id = l.id`,
    )
    .where(
      and(
        sql`l.ok = 0 AND l.marked >= ${CORRECT_RATE.min} AND l.ok_count * 100 < ${CORRECT_RATE.below} * l.marked`,
        countedStudents(courseId),
      ),
    )
    .orderBy(sql`l.at DESC, l.id DESC`);
  return read([rows], ([list]) => list);
}

/** Pure: students whose latest auto-marked answers are mostly wrong, with the activities they got wrong. */
function correctRateReasons(rows: readonly WrongAnswers[]): Map<string, Reason> {
  const out = new Map<string, Reason>();
  for (const [userId, list] of byUser(rows)) {
    const [{ marked, right }] = list as [WrongAnswers];
    const pct = Math.round((right / marked) * 1000) / 10;
    out.set(
      userId,
      reason(
        'correct_rate',
        pct,
        CORRECT_RATE.below,
        marked,
        list.map((r) => ({ type: 'activity', id: r.id, title: r.title, at: r.at })),
      ),
    );
  }
  return out;
}

/** All that the reasons of the course (or of `userId`) are worked out from, except the answered counts; null: alerts are off. */
function evidenceRead(db: Database, courseId: string, config: AlertConfig, t: number, userId?: string) {
  if (!config.enabled) return read([], () => null);
  return readTogether({
    rules: ruleRowsRead(db, courseId, config, t, userId),
    wrong: wrongAnswersRead(db, courseId, userId),
  });
}
type Evidence = ReturnType<ReturnType<typeof evidenceRead>['of']>;

/** What the rules say right now, per student (`userId` only, when given: `students` is then that one). */
async function currentReasons(
  db: Database,
  courseId: string,
  config: AlertConfig,
  found: Evidence,
  students: readonly Student[],
  userId?: string,
): Promise<Map<string, Reason[]>> {
  const out = new Map<string, Reason[]>();
  if (found === null) return out;
  const { answers } = found.rules;
  const answered = answers === null ? NO_ANSWERS : await answeredOf(db, courseId, answers, config.answer_rate.recent, students, userId);
  const sheets = byUser(found.rules.attendance);
  const late = byUser(found.rules.overdue);
  /** The value, its total and the records of one rule that fired. */
  const add = (c: Candidate, rule: EarlyWarningRule, total: number | null, records: readonly EvidenceRecord[]) =>
    out.set(c.user_id, [...(out.get(c.user_id) ?? []), reason(rule, c.value, c.threshold, total, records)]);
  const sheet = (r: SheetRow): EvidenceRecord => ({ type: 'attendance', id: r.id, title: r.title, at: r.at });
  for (const c of ruleCandidates(students, config, found.rules, answered)) {
    const history = sheets.get(c.user_id) ?? [];
    if (c.rule === 'consecutive_absence') {
      add(c, c.rule, null, history.slice(0, c.value).map(sheet));
    } else if (c.rule === 'absence_rate') {
      add(c, c.rule, history.length, history.filter((r) => r.status === 'absent').map(sheet));
    } else if (c.rule === 'answer_rate' && answers !== null) {
      // The activities among the rule's recent questions that the student left (partly) unanswered.
      const done = answered.get(c.user_id) ?? {};
      const missed = answers.units.filter((u) => (done[u.id] ?? 0) < u.needed);
      add(
        c,
        c.rule,
        answers.total,
        missed.map((u) => ({ type: 'activity', id: u.id, title: u.title, at: u.at })),
      );
    } else if (c.rule === 'overdue_homework') {
      const rows = late.get(c.user_id) ?? [];
      add(
        c,
        c.rule,
        null,
        rows.map((r) => ({ type: 'assignment', id: r.id, title: r.title, at: r.at })),
      );
    }
  }
  for (const [userId, r] of correctRateReasons(found.wrong)) out.set(userId, [...(out.get(userId) ?? []), r]);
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

/** The course's counted students (or the one of them, `userId`) with any decision made about them. */
function studentsWithReviews(db: Database, courseId: string, userId?: string) {
  return db
    .select({
      user_id: courseMembers.userId,
      joined_at: courseMembers.createdAt,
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
    .where(and(countedStudents(courseId), userId === undefined ? undefined : eq(courseMembers.userId, userId)))
    .orderBy(sql`${courseMembers.studentNo} IS NULL`, courseMembers.studentNo, courseMembers.seatNo, courseMembers.userId);
}

type StudentReview = Awaited<ReturnType<typeof studentsWithReviews>>[number];

function toStudent(row: StudentReview, current: readonly Reason[]): EarlyWarningStudent {
  const { reasons_json, joined_at: _joined, ...rest } = row;
  const decided = reasons_json === null ? null : parseReasons(reasons_json);
  return {
    ...rest,
    reasons: decided ?? [...current],
    new_rules: decided === null ? [] : current.map((r) => r.rule).filter((rule) => !decided.some((d) => d.rule === rule)),
  };
}

/** When the course's first countable record happened: there is no term calendar, so weeks are counted from here. */
function firstRecordRead(db: Database, courseId: string, t: number): Read<number | null> {
  const first = db.select({ at: sql<number | null>`MIN(f.at)` }).from(sql`(
      SELECT MIN(COALESCE(opened_at, scheduled_open_at, created_at)) AS at FROM attendance_sessions
        WHERE course_id = ${courseId} AND status = 'closed' AND deleted_at IS NULL
      UNION ALL
      SELECT MIN(COALESCE(closed_at, status_changed_at)) FROM activities
        WHERE course_id = ${courseId} AND status = 'closed' AND deleted_at IS NULL AND anonymous = 0
      UNION ALL
      SELECT MIN(due_at) FROM assignments
        WHERE course_id = ${courseId} AND status IN ('published', 'closed') AND deleted_at IS NULL AND due_at < ${t}
    ) AS f`);
  return read([first], ([[row]]) => row?.at ?? null);
}

/** The course's alert rules; rides the sign-in check (routes/earlyWarning.ts). */
export function alertConfigRead(db: Database, courseId: string): Read<AlertConfig> {
  const row = db.select({ json: alertSettings.configJson }).from(alertSettings).where(eq(alertSettings.courseId, courseId)).limit(1);
  return read([row], ([[found]]) => parseAlertConfig(found?.json));
}

/** Everyone the rules point at now, plus everyone already decided. Waiting first, most reasons first. */
export async function earlyWarningDraft(env: Env, courseId: string, config: AlertConfig, t: number = now()) {
  const db = createDb(env.UNICOU_DB);
  const { rows, since, evidence } = await runRead(
    db,
    readTogether({
      rows: read([studentsWithReviews(db, courseId)], ([list]) => list),
      since: firstRecordRead(db, courseId, t),
      evidence: evidenceRead(db, courseId, config, t),
    }),
  );
  const current = await currentReasons(db, courseId, config, evidence, rows);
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

/** What a decision about `userId` starts from: the student as stored, the course's rules and who decides; rides the sign-in check. */
export function decisionRead(db: Database, courseId: string, userId: string, actorId: string) {
  return readTogether({
    student: read([studentsWithReviews(db, courseId, userId)], ([[row]]) => row),
    config: alertConfigRead(db, courseId),
    actorName: read(
      [db.select({ name: users.displayName }).from(users).where(eq(users.id, actorId)).limit(1)],
      ([[actor]]) => actor?.name ?? null,
    ),
  });
}
type DecisionStart = ReturnType<ReturnType<typeof decisionRead>['of']>;

/**
 * Confirm, exclude, or take back (null). The reasons are kept as they stand now, so the sheet says what the teacher
 * saw even after the student's numbers move. The same decision again only changes the note; excluding drops it.
 * Only a new decision works the student's reasons out again: the reply to a take-back or a note edit carries the reasons last
 * decided on. 404 for anyone who is not a counted student of the course;
 * 409 earlyWarning.errNotListed when no rule points at them and they were never decided.
 */
export async function decideEarlyWarning(
  env: Env,
  courseId: string,
  userId: string,
  actorId: string,
  input: { decision: 'confirmed' | 'excluded' | null; note?: string | null | undefined },
  start: DecisionStart,
  meta: RequestMeta = {},
): Promise<EarlyWarningStudent> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const row = start.student;
  if (!row) throw new AppError('common.errNotFound');
  const stored = row.reasons_json === null ? [] : parseReasons(row.reasons_json);
  const note = input.decision === 'excluded' ? null : input.note === undefined ? row.note : input.note === '' ? null : input.note;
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
  let after: StudentReview;
  if (input.decision === null) {
    await writeTogether(db, [db.delete(earlyWarningReviews).where(mine), audit]);
    after = { ...row, decision: null, note: null, reasons_json: null, decided_at: null, decided_by_name: null };
  } else if (row.decision === input.decision) {
    // Same decision again (an edited note): what the teacher confirmed, and who and when, stay as they were.
    if (note !== row.note) await writeTogether(db, [db.update(earlyWarningReviews).set({ note }).where(mine), audit]);
    after = { ...row, note };
  } else {
    const evidence = await runRead(db, evidenceRead(db, courseId, start.config, t, userId));
    const current = (await currentReasons(db, courseId, start.config, evidence, [row], userId)).get(userId) ?? [];
    const reasons = current.length > 0 ? current : stored;
    if (reasons.length === 0) throw new AppError('earlyWarning.errNotListed');
    const values = { decision: input.decision, reasonsJson: JSON.stringify(reasons), note, decidedBy: actorId, decidedAt: t };
    await writeTogether(db, [
      db
        .insert(earlyWarningReviews)
        .values({ id: uuidv7(t), courseId, userId, ...values })
        .onConflictDoUpdate({ target: [earlyWarningReviews.courseId, earlyWarningReviews.userId], set: values }),
      audit,
    ]);
    after = {
      ...row,
      decision: input.decision,
      note,
      reasons_json: values.reasonsJson,
      decided_at: t,
      decided_by_name: start.actorName,
    };
  }
  await notifyCourseChanged(env, courseId, { scope: 'alerts', audience: 'staff', id: userId });
  // Nothing is new against the reasons just decided on; a student taken back shows the ones last decided on.
  return toStudent(after, after.reasons_json === null ? stored : []);
}

// ── the tutor hand-off sheet ────────────────────────────

/** Dates on the sheet are Taipei dates. */
const day = (t: number) => new Date(t + 8 * 3_600_000).toISOString().slice(0, 10);

function reasonText(r: Reason, locale: UiLocale = 'zh-TW'): string {
  // Record titles are teacher-written and pass through as given; only the frame is localized.
  const head = localized(
    locale,
    {
      consecutive_absence: `連續缺席 ${r.value} 次`,
      absence_rate: `缺席率 ${r.value}%（${r.total ?? 0} 次點名中缺席 ${r.record_count} 次）`,
      answer_rate: `最近 ${r.total ?? 0} 題作答率 ${r.value}%`,
      correct_rate: `最近 ${r.total ?? 0} 題答對率 ${r.value}%`,
      overdue_homework: `作業逾期未繳 ${r.value} 份`,
    },
    {
      consecutive_absence: `${r.value} consecutive absences`,
      absence_rate: `Absence rate ${r.value}% (absent ${r.record_count} of ${r.total ?? 0} attendance sheets)`,
      answer_rate: `Response rate ${r.value}% on the latest ${r.total ?? 0} questions`,
      correct_rate: `Correct rate ${r.value}% on the latest ${r.total ?? 0} questions`,
      overdue_homework: `${r.value} overdue assignments not submitted`,
    },
  )[r.rule];
  const shown = r.records.slice(0, 5).map((x) => `${day(x.at)} ${x.title}`.trim());
  if (shown.length === 0) return head;
  const more = r.record_count > shown.length ? localized(locale, `等 ${r.record_count} 筆`, ` (${r.record_count} records in total)`) : '';
  return localized(locale, `${head}：${shown.join('、')}${more}`, `${head}: ${shown.join(', ')}${more}`);
}

/**
 * The confirmed students as CSV, with only what a tutor needs to follow up: who, why, what the teacher adds, and who
 * confirmed it when. Students who have since left the course or become auditors are dropped. Audited by count.
 * 409 earlyWarning.errNothingConfirmed when there is nobody to hand over.
 */
export async function earlyWarningHandoff(env: Env, courseId: string, actorId: string, meta: RequestMeta = {}): Promise<string> {
  const db = createDb(env.UNICOU_DB);
  // The sheet is generated in the requesting operator's locale.
  const locale = await localeOf(env, actorId);
  const [rows, [course]] = await runBatch(db, [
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
    localized(
      locale,
      ['課程', '學期', '學號', '姓名', '需要關心的原因', '教師說明', '確認日期', '確認教師'],
      ['Course', 'Semester', 'Student no.', 'Name', 'Reason for concern', 'Teacher note', 'Confirmation date', 'Confirmed by'],
    ),
    ...confirmed.map((r) => [
      course.title,
      course.semester ?? '',
      r.student_no ?? '',
      r.display_name,
      parseReasons(r.reasons_json ?? '')
        .map((r) => reasonText(r, locale))
        .join(localized(locale, '；', '; ')),
      r.note ?? '',
      r.decided_at === null ? '' : day(r.decided_at),
      r.decided_by_name ?? '',
    ]),
  ]);
}
