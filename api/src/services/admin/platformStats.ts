/**
 * Platform statistics for the admin console (docs/04-admin.md; the analyses are modelled on UniBooks'
 * routes/admin/stats.ts: time series, a period funnel and semester cohorts). Aggregate counts only — never per-user or
 * per-answer data. A school admin sees their own school: people by users.school_id, courses by courseScope.ts.
 * Public-play guests are never people here, sample courses never courses, and what was deleted is not counted.
 */
import { sql, type SQL } from 'drizzle-orm';
import { createDb, rowsOf, type Database } from '../../db';
import type { Env } from '../../env';
import { countedCourse } from './courseScope';
import { median, periodStart, ratio, roundHalfEven, SeriesBuckets, termIndex, termLabel, termStart } from './statsTime';

export interface StatsScope {
  /** null = the whole platform. */
  schoolId: string | null;
}

const notGuest = (userCol: SQL) => sql`NOT EXISTS (SELECT 1 FROM guests g WHERE g.id = ${userCol})`;
/** Course `c` counts: a live, real course of the school. */
const courseInScope = (s: StatsScope) => countedCourse(sql`c`, s.schoolId);
const userInScope = (s: StatsScope, col: SQL) =>
  s.schoolId === null ? sql`TRUE` : sql`EXISTS (SELECT 1 FROM users su WHERE su.id = ${col} AND su.school_id = ${s.schoolId})`;

/**
 * Which of the contiguous periods starting at `starts` (ascending) holds `at`: 1 for the first, 0 before it; the last start is the
 * end of the last period, so `starts.length` means after it. A binary search per row, where a join against the bounds compared every
 * row with every period.
 */
const periodOf = (at: SQL, starts: readonly number[]) => sql`width_bucket(${at}, ${`{${starts.join(',')}}`}::bigint[])`;

/**
 * Per query of `queries` (each yielding `at`, epoch ms) and per bucket, how many rows fall in it — counted in the database against
 * the bounds, so one row per bucket comes back instead of every record of up to a year. All in one statement.
 */
async function bucketCounts(db: Database, buckets: SeriesBuckets, queries: readonly SQL[]): Promise<Map<string, number>[]> {
  const bounds = buckets.buckets;
  const starts = [...bounds.map((b) => b.start), buckets.end];
  const counts = queries.map(
    (rows, k) => sql`SELECT ${sql.raw(String(k))} AS k, ${periodOf(sql`x.at`, starts)} AS i, COUNT(*) AS n FROM (${rows}) x GROUP BY 2`,
  );
  const out = await db.execute<{ k: number; i: number; n: number }>(sql.join(counts, sql` UNION ALL `));
  const maps = queries.map(() => new Map<string, number>());
  for (const r of out) {
    const bucket = bounds[r.i - 1];
    if (bucket) maps[r.k]?.set(bucket.label, r.n);
  }
  return maps;
}

export const SERIES_KEYS = ['new_users', 'new_courses', 'activities_run', 'answers', 'attendance_sessions', 'check_ins'] as const;

/** New accounts and courses, activities run, answers handed in, roll calls and check-ins per day (per hour for days=1). */
export async function timeseries(env: Env, scope: StatsScope, days: number, now = Date.now()) {
  const db = createDb(env.UNICOU_DB);
  const buckets = new SeriesBuckets(days, now);
  const since = buckets.start;
  const queries: Record<(typeof SERIES_KEYS)[number], SQL> = {
    new_users: sql`SELECT u.created_at AS at FROM users u
      WHERE u.deleted_at IS NULL AND u.created_at >= ${since} AND ${notGuest(sql`u.id`)}
        AND ${scope.schoolId === null ? sql`TRUE` : sql`u.school_id = ${scope.schoolId}`}`,
    new_courses: sql`SELECT c.created_at AS at FROM courses c WHERE c.created_at >= ${since} AND ${courseInScope(scope)}`,
    activities_run: sql`SELECT a.opened_at AS at FROM activities a JOIN courses c ON c.id = a.course_id
      WHERE a.deleted_at IS NULL AND a.opened_at >= ${since} AND ${courseInScope(scope)}`,
    answers: sql`SELECT s.submitted_at AS at FROM submissions s JOIN activities a ON a.id = s.activity_id JOIN courses c ON c.id = a.course_id
      WHERE a.deleted_at IS NULL AND s.submitted_at >= ${since} AND ${notGuest(sql`s.user_id`)} AND ${courseInScope(scope)}`,
    attendance_sessions: sql`SELECT t.opened_at AS at FROM attendance_sessions t JOIN courses c ON c.id = t.course_id
      WHERE t.deleted_at IS NULL AND t.opened_at >= ${since} AND ${courseInScope(scope)}`,
    check_ins: sql`SELECT r.checked_in_at AS at FROM attendance_records r JOIN attendance_sessions t ON t.id = r.attendance_id
      JOIN courses c ON c.id = t.course_id WHERE t.deleted_at IS NULL AND r.checked_in_at >= ${since} AND ${courseInScope(scope)}`,
  };
  const maps = await bucketCounts(
    db,
    buckets,
    SERIES_KEYS.map((k) => queries[k]),
  );
  const series = buckets.labels.map((date) => {
    const point: Record<string, string | number> = { date };
    SERIES_KEYS.forEach((k, i) => (point[k] = maps[i]?.get(date) ?? 0));
    return point;
  });
  const totals = Object.fromEntries(SERIES_KEYS.map((k, i) => [k, [...(maps[i]?.values() ?? [])].reduce((s, n) => s + n, 0)]));
  return { school_id: scope.schoolId, days, unit: buckets.unit, since, totals, series };
}

/** A query's rows as one JSON value, so that several unrelated queries travel as one statement. */
const asJson = (q: SQL, name: string) => sql`(SELECT COALESCE(json_agg(q), '[]'::json)::text FROM (${q}) q) AS ${sql.identifier(name)}`;
const n = (v: unknown) => Number(v ?? 0) || 0;

/**
 * The period's teaching funnel (the counterpart of UniBooks' /stats/growth): how many courses were used, by how many
 * teachers and students, how attendance went, how many students answer an activity they could answer, how quickly
 * activities are answered, and how assignments are handed in.
 */
export async function engagement(env: Env, scope: StatsScope, days: number, now = Date.now()) {
  const db = createDb(env.UNICOU_DB);
  const since = periodStart(days, now) ?? 0;
  const cs = courseInScope(scope);

  const parts = {
    courses: sql`WITH used AS (
            SELECT a.course_id AS cid, 'a' AS k FROM activities a WHERE a.deleted_at IS NULL AND a.opened_at >= ${since}
            UNION ALL SELECT t.course_id, 't' FROM attendance_sessions t WHERE t.deleted_at IS NULL AND t.opened_at >= ${since}
            UNION ALL SELECT x.course_id, 'h' FROM assignments x WHERE x.deleted_at IS NULL AND x.status <> 'draft' AND x.created_at >= ${since}
          )
          SELECT
            (SELECT COUNT(*) FROM courses c WHERE c.archived_at IS NULL AND ${cs}) AS total,
            COUNT(DISTINCT c.id) AS used,
            COUNT(DISTINCT CASE WHEN u.k = 'a' THEN c.id END) AS with_activity,
            COUNT(DISTINCT CASE WHEN u.k = 't' THEN c.id END) AS with_attendance,
            COUNT(DISTINCT c.owner_id) AS teachers
          FROM used u JOIN courses c ON c.id = u.cid WHERE ${cs}`,
    people: sql`WITH p AS (
            SELECT DISTINCT s.user_id AS uid, 'a' AS k FROM submissions s JOIN activities a ON a.id = s.activity_id JOIN courses c ON c.id = a.course_id
              WHERE a.deleted_at IS NULL AND s.submitted_at >= ${since} AND ${cs}
            UNION ALL SELECT DISTINCT r.user_id, 't' FROM attendance_records r JOIN attendance_sessions t ON t.id = r.attendance_id
              JOIN courses c ON c.id = t.course_id WHERE t.deleted_at IS NULL AND r.checked_in_at >= ${since} AND ${cs}
            UNION ALL SELECT DISTINCT m.user_id, 'h' FROM assignment_submissions m JOIN assignments x ON x.id = m.assignment_id
              JOIN courses c ON c.id = x.course_id WHERE x.deleted_at IS NULL AND m.submitted_at >= ${since} AND ${cs}
          )
          SELECT COUNT(DISTINCT uid) AS students,
            COUNT(DISTINCT CASE WHEN k = 'a' THEN uid END) AS answering,
            COUNT(DISTINCT CASE WHEN k = 't' THEN uid END) AS checking_in,
            COUNT(DISTINCT CASE WHEN k = 'h' THEN uid END) AS submitting
          FROM p WHERE NOT EXISTS (SELECT 1 FROM guests g WHERE g.id = p.uid)`,
    attendance: sql`SELECT r.status AS status, COUNT(*) AS n FROM attendance_records r JOIN attendance_sessions t ON t.id = r.attendance_id
          JOIN courses c ON c.id = t.course_id
          WHERE t.deleted_at IS NULL AND t.status = 'closed' AND t.opened_at >= ${since} AND ${cs}
          GROUP BY r.status`,
    // Respondents ÷ the course's active students when the run opened, over the period's closed individual runs.
    answering: sql`SELECT COUNT(*) AS runs, COALESCE(SUM(x.respondents), 0) AS respondents, COALESCE(SUM(x.eligible), 0) AS eligible FROM (
            SELECT
              (SELECT COUNT(DISTINCT s.user_id) FROM submissions s WHERE s.activity_id = a.id AND s.run_no = a.run_no AND s.submitted_at IS NOT NULL) AS respondents,
              (SELECT COUNT(*) FROM course_members m WHERE m.course_id = a.course_id AND m.course_role = 'student'
                 AND m.created_at <= a.opened_at AND (m.removed_at IS NULL OR m.removed_at > a.opened_at)) AS eligible
            FROM activities a JOIN courses c ON c.id = a.course_id
            WHERE a.deleted_at IS NULL AND a.status = 'closed' AND a.answer_mode = 'individual' AND a.public_enabled = 0
              AND a.opened_at >= ${since} AND ${cs}
          ) x`,
    assignments: sql`SELECT COUNT(*) AS submissions,
            COALESCE(SUM(CASE WHEN x.due_at IS NOT NULL AND m.submitted_at <= x.due_at THEN 1 ELSE 0 END), 0) AS on_time,
            COALESCE(SUM(CASE WHEN x.due_at IS NOT NULL THEN 1 ELSE 0 END), 0) AS with_due
          FROM assignment_submissions m JOIN assignments x ON x.id = m.assignment_id JOIN courses c ON c.id = x.course_id
          WHERE x.deleted_at IS NULL AND m.submitted_at >= ${since} AND ${cs}`,
    // Seconds from a run opening to each answer; capped sample so a year of data stays one bounded query.
    latency: sql`SELECT (s.submitted_at - a.opened_at) / 1000.0 AS sec FROM submissions s JOIN activities a ON a.id = s.activity_id
          JOIN courses c ON c.id = a.course_id
          WHERE a.deleted_at IS NULL AND s.submitted_at >= ${since} AND s.run_no = a.run_no AND a.opened_at IS NOT NULL AND s.submitted_at >= a.opened_at AND ${cs}
          ORDER BY s.submitted_at DESC LIMIT 5000`,
  };
  const [row = {}] = await rowsOf<Partial<Record<keyof typeof parts, string>>>(
    db,
    sql`SELECT ${sql.join(
      Object.entries(parts).map(([name, q]) => asJson(q, name)),
      sql`, `,
    )}`,
  );
  const rowsIn = <T>(name: keyof typeof parts) => JSON.parse(row[name] ?? '[]') as T[];
  const first = <T>(name: keyof typeof parts) => (rowsIn<T>(name)[0] ?? {}) as Partial<T>;
  const courses = first<{ total: number; used: number; with_activity: number; with_attendance: number; teachers: number }>('courses');
  const people = first<{ students: number; answering: number; checking_in: number; submitting: number }>('people');
  const attendance = rowsIn<{ status: string; n: number }>('attendance');
  const answering = first<{ runs: number; respondents: number; eligible: number }>('answering');
  const assignments = first<{ submissions: number; on_time: number; with_due: number }>('assignments');
  const latency = rowsIn<{ sec: number }>('latency');

  const att = { on_time: 0, late: 0, absent: 0, leave: 0 };
  for (const r of attendance) if (r.status in att) att[r.status as keyof typeof att] = n(r.n);
  const marked = att.on_time + att.late + att.absent + att.leave;
  const secs = latency.map((r) => n(r.sec));
  const med = median(secs);

  return {
    school_id: scope.schoolId,
    days,
    since: since || null,
    courses: {
      active: n(courses.total),
      used: n(courses.used),
      with_activity: n(courses.with_activity),
      with_attendance: n(courses.with_attendance),
      usage_rate: ratio(n(courses.used), n(courses.total)),
      teachers: n(courses.teachers),
    },
    students: {
      participating: n(people.students),
      answering: n(people.answering),
      checking_in: n(people.checking_in),
      submitting: n(people.submitting),
    },
    attendance: {
      ...att,
      marked,
      present_rate: ratio(att.on_time + att.late, marked),
      late_rate: ratio(att.late, marked),
      absent_rate: ratio(att.absent, marked),
    },
    answering: {
      runs: n(answering.runs),
      respondents: n(answering.respondents),
      eligible: n(answering.eligible),
      response_rate: ratio(n(answering.respondents), n(answering.eligible)),
      median_seconds: med === null ? null : roundHalfEven(med, 1),
      sample: secs.length,
    },
    assignments: {
      submissions: n(assignments.submissions),
      on_time: n(assignments.on_time),
      on_time_rate: ratio(n(assignments.on_time), n(assignments.with_due)),
    },
  };
}

export const RETENTION_ROLES = ['student', 'teacher'] as const;
export type RetentionRole = (typeof RETENTION_ROLES)[number];

/**
 * Semester cohorts (UniBooks' /stats/retention): people grouped by the semester of their first activity on UniCou,
 * and how many of each cohort were active again in every later semester. Students are active when they answer, check
 * in or hand in an assignment; teachers when they run an activity or a roll call in a course they own (a sample course proves
 * nothing). Deleting something later does not undo having been active, so deleted rows count here.
 */
export async function retention(env: Env, scope: StatsScope, terms: number, role: RetentionRole, now = Date.now()) {
  const db = createDb(env.UNICOU_DB);
  const current = termIndex(now);
  const first = current - terms + 1;
  const starts = Array.from({ length: terms + 1 }, (_, k) => termStart(first + k));

  const events =
    role === 'student'
      ? sql`SELECT s.user_id AS u, s.submitted_at AS at FROM submissions s WHERE s.submitted_at IS NOT NULL
            UNION ALL SELECT r.user_id, r.checked_in_at FROM attendance_records r WHERE r.checked_in_at IS NOT NULL
            UNION ALL SELECT m.user_id, m.submitted_at FROM assignment_submissions m`
      : sql`SELECT c.owner_id AS u, a.opened_at AS at FROM activities a JOIN courses c ON c.id = a.course_id WHERE a.opened_at IS NOT NULL AND c.is_sample = 0
            UNION ALL SELECT c.owner_id, t.opened_at FROM attendance_sessions t JOIN courses c ON c.id = t.course_id WHERE t.opened_at IS NOT NULL AND c.is_sample = 0`;

  // Only people whose first activity ever is within the semesters shown can be in a cohort; each comes back once per
  // semester they were active in (k = offset from the first semester shown), never once per event.
  const rows = await db.execute<{ u: string; k: number }>(sql`
    WITH ev AS (SELECT x.u AS u, ${periodOf(sql`x.at`, starts)} AS p FROM (${events}) x GROUP BY 1, 2)
    SELECT ev.u AS u, ev.p - 1 AS k
    FROM ev
    WHERE ev.p BETWEEN 1 AND ${terms} AND NOT EXISTS (SELECT 1 FROM ev old WHERE old.u = ev.u AND old.p = 0) AND ${notGuest(sql`ev.u`)} AND ${userInScope(scope, sql`ev.u`)}`);

  const active = new Map<string, Set<number>>();
  for (const { u, k } of rows) {
    const set = active.get(u) ?? new Set<number>();
    set.add(first + k);
    active.set(u, set);
  }
  const cohorts = [];
  for (let term = first; term <= current; term++) {
    const members = [...active.values()].filter((seen) => Math.min(...seen) === term);
    const size = members.length;
    const retained = Array.from({ length: current - term + 1 }, (_, k) => members.filter((seen) => seen.has(term + k)).length);
    cohorts.push({ term: termLabel(term), size, retained, rates: retained.map((r) => ratio(r, size)) });
  }
  return {
    school_id: scope.schoolId,
    role,
    terms: Array.from({ length: terms }, (_, i) => termLabel(first + i)),
    cohorts,
  };
}
