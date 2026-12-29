/**
 * Exam countdown and review plan (P1-22, SDD §22.52.3). Dates a student can already see: the exam dates they wrote
 * down themselves, their own make-up periods, and the due dates of published assignments. A teacher's scheduled exam
 * is not among them: students are not shown it before it opens. Titles and times only, never a question.
 */
import { and, asc, count, eq, gt, isNull, lt, ne } from 'drizzle-orm';
import { activities, assignments, courseMembers, courses, createDb, examWindows, type Database } from '../../db';
import { read, readTogether } from '../../db/read';
import { studyExams } from '../../db/review';
import type { Env } from '../../env';
import { versionsRead } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { localized, type UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { withStudentTitles } from '../activities/titles';
import { buildCalendar } from '../calendar/ics';
import { listMyCourses, userCoursesNs } from '../courses/courses';
import { SCHOOL_PERIODS_NS } from '../periods/periods';
import { personalEntriesRead } from '../timetable/personal';
import { daysLeft, planSessions, sameDay, type PlanEvent } from './plan';
import { reminderJson, reminderRead } from './reminders';

type StudyEvent = PlanEvent & { course_title: string | null };

function upcomingRead(db: Database, userId: string, at: number, includeAssignments = true) {
  const until = at + POLICY.STUDY_HORIZON;
  /** The caller is an active student of a course that shows itself to students. */
  const myCourse = and(
    eq(courseMembers.courseId, courses.id),
    eq(courseMembers.userId, userId),
    eq(courseMembers.courseRole, 'student'),
    eq(courseMembers.status, 'active'),
    eq(courses.visibleToStudents, true),
    isNull(courses.deletedAt),
    isNull(courses.archivedAt),
  );
  const ownStmt = db
    .select({ id: studyExams.id, title: studyExams.title, at: studyExams.examAt })
    .from(studyExams)
    .where(and(eq(studyExams.userId, userId), gt(studyExams.examAt, at), lt(studyExams.examAt, until)))
    .orderBy(asc(studyExams.examAt));
  const dueStmt = db
    .select({ id: assignments.id, title: assignments.title, at: assignments.dueAt, course_title: courses.title })
    .from(assignments)
    .innerJoin(courses, eq(courses.id, assignments.courseId))
    .innerJoin(courseMembers, myCourse)
    .where(and(ne(assignments.status, 'draft'), isNull(assignments.deletedAt), gt(assignments.dueAt, at), lt(assignments.dueAt, until)));
  const makeupStmt = db
    .select({
      id: activities.id,
      kind: activities.kind,
      title: activities.title,
      at: examWindows.makeupStartsAt,
      course_title: courses.title,
    })
    .from(examWindows)
    .innerJoin(activities, and(eq(activities.id, examWindows.activityId), eq(activities.runNo, examWindows.runNo)))
    .innerJoin(courses, eq(courses.id, activities.courseId))
    .innerJoin(courseMembers, myCourse)
    .where(
      and(
        eq(examWindows.userId, userId),
        isNull(activities.deletedAt),
        gt(examWindows.makeupStartsAt, at),
        lt(examWindows.makeupStartsAt, until),
      ),
    );
  if (!includeAssignments) {
    return read([ownStmt, makeupStmt] as const, ([own, makeups]) => ({
      own,
      due: [] as { id: string; title: string; at: number | null; course_title: string }[],
      makeups,
    }));
  }
  return read([ownStmt, dueStmt, makeupStmt] as const, ([own, due, makeups]) => ({ own, due, makeups }));
}

type Upcoming = ReturnType<ReturnType<typeof upcomingRead>['of']>;

/** What was read, by date; a make-up's title is the neutral one a student may see (one more statement when there is one). */
async function eventsOf(db: Database, { own, due, makeups }: Upcoming, locale: UiLocale): Promise<StudyEvent[]> {
  return [
    ...own.map((e) => ({ ...e, kind: 'exam' as const, course_title: null })),
    ...due.map((a) => ({ id: a.id, kind: 'assignment' as const, title: a.title, at: a.at as number, course_title: a.course_title })),
    ...(await withStudentTitles(db, makeups, locale)).map((m) => ({
      id: m.id,
      kind: 'makeup' as const,
      title: m.title,
      at: m.at as number,
      course_title: m.course_title,
    })),
  ].sort((a, b) => a.at - b.at);
}

/** The weekly classes a session must not fall on: the student's courses that are not over, and the classes they added by hand. */
async function timetable(env: Env, userId: string, personal: PlanRows['personal'], at: number) {
  const mine = await listMyCourses(env, userId);
  return [...mine.filter((c) => c.ends_at === null || at < c.ends_at).flatMap((c) => c.meetings), ...personal.entries];
}

/**
 * The sessions are placed from the start of today, so that one already past this evening does not move to another
 * hour and `examToday` still knows today was a study day.
 */
const startOfToday = (at: number) => Math.floor((at + 8 * 3_600_000) / 86_400_000) * 86_400_000 - 8 * 3_600_000;

/** All that a plan is made of but the course list, whose versions it brings (as Home's); rides the sign-in check. */
export function planRead(db: Database, userId: string) {
  return readTogether({
    versions: versionsRead(db, [userCoursesNs(userId), SCHOOL_PERIODS_NS]),
    upcoming: upcomingRead(db, userId, now()),
    personal: personalEntriesRead(db, userId),
    reminder: reminderRead(db, userId),
  });
}
type PlanRows = ReturnType<ReturnType<typeof planRead>['of']>;

async function build(env: Env, userId: string, locale: UiLocale, { upcoming, personal, reminder }: PlanRows) {
  const at = now();
  const events = await eventsOf(createDb(env.UNICOU_DB), upcoming, locale);
  const busy = await timetable(env, userId, personal, at);
  return { at, events, reminder: reminderJson(reminder), sessions: planSessions(events, busy, reminder.hour, startOfToday(at)) };
}

/**
 * The nearest exam date (not an assignment): Home's countdown, without building the plan around it. The read rides
 * Home's first statement; the answer is made from it with the locale the sign-in check loaded.
 */
export function nearestExamRead(db: Database, userId: string) {
  const at = now();
  const found = upcomingRead(db, userId, at, false);
  return {
    statements: found.statements,
    of: (rows: readonly unknown[]) => async (locale: UiLocale) => {
      const e = (await eventsOf(db, found.of(rows), locale)).find((x) => x.kind !== 'assignment');
      return e === undefined ? null : { ...e, days_left: daysLeft(e.at, at) };
    },
  };
}

export async function studyPlan(env: Env, userId: string, locale: UiLocale, rows: PlanRows) {
  const { at, events, sessions, reminder } = await build(env, userId, locale, rows);
  return {
    // The study reminder rides along: the study page asks for the plan and the queue, nothing else.
    reminder,
    events: events.map((e) => ({ ...e, days_left: daysLeft(e.at, at) })),
    sessions: sessions.filter((s) => s.end_at > at),
  };
}

/** The exam a session is planned for today, for the reminder; assignments have their own place on Home. */
export async function examToday(
  env: Env,
  userId: string,
  locale: UiLocale,
  rows: PlanRows,
): Promise<{ title: string; days_left: number } | null> {
  // No exam date, no plan to make: assignments alone never answer here.
  if (rows.upcoming.own.length === 0 && rows.upcoming.makeups.length === 0) return null;
  const { at, events, sessions } = await build(env, userId, locale, rows);
  const today = sessions.find((s) => sameDay(s.start_at, at));
  const exam = events.find((e) => e.id === today?.event_id && e.kind !== 'assignment');
  return exam === undefined ? null : { title: exam.title, days_left: daysLeft(exam.at, at) };
}

/** The sessions still ahead and the dates themselves, as a calendar file to import. */
export async function studyPlanCalendar(env: Env, userId: string, locale: UiLocale, rows: PlanRows): Promise<string> {
  const { at, events, sessions } = await build(env, userId, locale, rows);
  const t = now();
  const plan = { events, sessions: sessions.filter((s) => s.end_at > at) };
  return buildCalendar({
    name: localized(locale, 'UniCou 複習計畫', 'UniCou review plan'),
    stamp: t,
    term: { start: t, end: t + POLICY.STUDY_HORIZON },
    events: [
      ...plan.sessions.map((s) => ({
        kind: 'instant' as const,
        uid: `study-${s.event_id}-${s.start_at}@unicou`,
        summary: localized(locale, `複習：${s.title}`, `Review: ${s.title}`),
        at: s.start_at,
        end: s.end_at,
      })),
      ...plan.events.map((e) => ({
        kind: 'instant' as const,
        uid: `study-date-${e.id}@unicou`,
        summary: e.title,
        at: e.at,
        description: e.course_title,
      })),
    ],
  });
}

export async function addStudyExam(env: Env, userId: string, input: { title: string; exam_at: number }) {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const [{ n } = { n: 0 }] = await db
    .select({ n: count() })
    .from(studyExams)
    .where(and(eq(studyExams.userId, userId), gt(studyExams.examAt, t)));
  if (n >= POLICY.STUDY_EXAMS_MAX) throw new AppError('review.errTooManyExams');
  const row = { id: uuidv7(), userId, title: input.title, examAt: input.exam_at, createdAt: t };
  await db.insert(studyExams).values(row);
  return { id: row.id, title: row.title, exam_at: row.examAt };
}

export async function deleteStudyExam(env: Env, userId: string, id: string): Promise<void> {
  const gone = await createDb(env.UNICOU_DB)
    .delete(studyExams)
    .where(and(eq(studyExams.id, id), eq(studyExams.userId, userId)))
    .returning({ id: studyExams.id });
  if (gone.length === 0) throw new AppError('common.errNotFound');
}
