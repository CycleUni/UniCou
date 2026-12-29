/**
 * GET /me/home (SDD §22.10): one request for the App's home page. The course set is listMyCourses
 * (active memberships, undeleted and unarchived courses — SDD §22.11, students only see visible courses — T-CRS-06), so every list
 * below is limited to courses the per-course endpoints would let the caller read. Each list comes from a
 * statement owned by its domain service; what depends on no course rides the sign-in check (homeRead), the rest is one
 * batch, so Home is two statements, three when the course list is not cached (SDD §22.77). `done` asks the CourseLive DO
 * only for student courses that actually have something open (at most HOME_LIVE_COURSES_MAX). Students do not
 * see open attendance sheets whose teacher unticked `show_on_home`; staff always see their own.
 * The account-level badges (`has_unread`, `friend_requests`) come with it.
 */
import { inArray } from 'drizzle-orm';
import { activityItems, createDb, runBatch, type Database } from '../../db';
import { read, readTogether } from '../../db/read';
import { versionsRead } from '../../lib/cache';
import type { UiLocale } from '../../lib/localeText';
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { openActivities } from '../activities/activities';
import { promptCols, studentTitle, studentTitles } from '../activities/titles';
import { latestAcross, unreadByCourse } from '../announcements/announcements';
import { staffTodo, studentTodo } from '../assignments/assignments';
import { openSheets } from '../attendance/attendance';
import { liveExamTimes, myWindowsSelect, studentExamStatus, windowsOfRuns } from '../exams/windows';
import { listMyCourses, type MyCourse, userCoursesNs } from '../courses/courses';
import { onTimetable } from '../courses/terms';
import { taipeiWeekday } from '../courses/meetings';
import type { CourseRole } from '../courses/membership';
import { doneUnitIds } from '../live/liveClient';
import { incomingRequestCount } from '../friends/friends';
import { hasUnreadQuery } from '../notify/inbox';
import { reviewCountsRead } from '../learning/review';
import { nearestExamRead } from '../learning/studyPlan';
import { SCHOOL_PERIODS_NS } from '../periods/periods';
import { personalEntriesRead } from '../timetable/personal';

export interface HomeLive {
  course_id: string;
  course_title: string;
  kind: 'attendance' | 'activity';
  id: string;
  title: string;
  /** activity kind (question, quick, set, exam, peer); null for attendance. */
  activity_kind: string | null;
  phase: string;
  opened_at: number | null;
  /** attendance: closes_at; activity: ends_at (null = no timer). */
  ends_at: number | null;
  role: CourseRole;
  done: boolean;
}

export interface HomeToday {
  course_id: string;
  course_title: string;
  meeting_id: string;
  period_from: number;
  period_to: number;
  from_label: string;
  to_label: string;
  /** Derived from the course's effective period table (Asia/Taipei `HH:MM`). */
  start_time: string;
  end_time: string;
  location: string | null;
  /** `personal`: a class the user added to their own timetable (course_id is ''); `course` otherwise. */
  kind: 'course' | 'personal';
}

export type HomeTodo =
  | { kind: 'submit'; course_id: string; course_title: string; assignment_id: string; title: string; due_at: number | null }
  | {
      kind: 'review';
      course_id: string;
      course_title: string;
      assignment_id: string;
      title: string;
      due_at: number | null;
      submitted_count: number;
      roster_count: number;
    };

export interface HomeAnnouncement {
  course_id: string;
  course_title: string;
  id: string;
  title: string;
  published_at: number;
  is_read: boolean;
}

export interface Home {
  server_now: number;
  live: HomeLive[];
  today: HomeToday[];
  todo: HomeTodo[];
  announcements: HomeAnnouncement[];
  unread_count: number;
  /** Unread announcements per course (only courses that have some): what the course list's badges start from. */
  course_unread: Record<string, number>;
  /**
   * The notification center's unread dot. Not `unread_count` above (announcements).
   */
  has_unread: boolean;
  /** Friend requests waiting for this user's answer (the App's badge, SDD §22.13). */
  friend_requests: number;
  /** The course list the rest is made from; the route sends it only when asked (`?courses=1`). */
  courses: MyCourse[];
}

const isStaff = (r: CourseRole) => r !== 'student';

/** What Home needs that no course list decides: it rides the sign-in check, the versions of the course list too. */
export function homeRead(db: Database, userId: string) {
  return readTogether({
    versions: versionsRead(db, [userCoursesNs(userId), SCHOOL_PERIODS_NS]),
    personal: personalEntriesRead(db, userId),
    friends: read([incomingRequestCount(db, userId)], ([[row]]) => row?.n ?? 0),
    unreadDot: read([hasUnreadQuery(db, userId)], ([[row]]) => (row?.has_unread ?? 0) !== 0),
    review: reviewCountsRead(db, userId),
    exam: nearestExamRead(db, userId),
  });
}
type HomeRead = ReturnType<ReturnType<typeof homeRead>['of']>;

export async function homeSummary(env: Env, userId: string, viewerLocale: UiLocale, own: HomeRead): Promise<Home> {
  const t = now();
  const courses = await listMyCourses(env, userId);
  const byId = new Map<string, MyCourse>(courses.map((c) => [c.id, c]));
  const title = (cid: string) => byId.get(cid)?.title ?? '';
  const role = (cid: string): CourseRole => byId.get(cid)?.role ?? 'student';

  const weekday = taipeiWeekday(t);
  // Hand-added classes count as today's classes too (SDD §22.13).
  const personal = own.personal.entries.filter((e) => e.weekday === weekday);
  const today: HomeToday[] = [
    ...personal.map((e): HomeToday => ({
      course_id: '',
      course_title: e.title,
      meeting_id: e.id,
      period_from: e.period_from,
      period_to: e.period_to,
      from_label: e.from_label,
      to_label: e.to_label,
      start_time: e.start_time,
      end_time: e.end_time,
      location: e.location,
      kind: 'personal',
    })),
    // A course of a term that has not begun is on no timetable yet (SDD §22.62).
    ...courses
      .filter((c) => onTimetable(c, t))
      .flatMap((c) =>
        c.meetings
          .filter((m) => m.weekday === weekday)
          .map((m) => ({
            course_id: c.id,
            course_title: c.title,
            meeting_id: m.id,
            period_from: m.period_from,
            period_to: m.period_to,
            from_label: m.from_label,
            to_label: m.to_label,
            start_time: m.start_time,
            end_time: m.end_time,
            location: m.location,
            kind: 'course' as const,
          })),
      ),
  ].sort(
    (a, b) =>
      a.start_time.localeCompare(b.start_time) || a.end_time.localeCompare(b.end_time) || a.course_title.localeCompare(b.course_title),
  );

  if (courses.length === 0) {
    return {
      server_now: t,
      live: [],
      today,
      todo: [],
      announcements: [],
      unread_count: 0,
      course_unread: {},
      has_unread: own.unreadDot,
      friend_requests: own.friends,
      courses,
    };
  }

  const ids = courses.map((c) => c.id);
  const studentIds = courses.filter((c) => !isStaff(c.role)).map((c) => c.id);
  const staffIds = courses.filter((c) => isStaff(c.role)).map((c) => c.id);
  const N = POLICY.HOME_LIST_MAX;
  const db = createDb(env.UNICOU_DB);
  const [sheets, acts, ann, unreadBy, studentRows, staffRows] = await runBatch(db, [
    openSheets(db, ids, staffIds, POLICY.HOME_LIVE_MAX),
    openActivities(db, ids, POLICY.HOME_LIVE_MAX),
    latestAcross(db, ids, userId, N),
    unreadByCourse(db, ids, userId),
    studentTodo(db, studentIds, userId, t, N),
    staffTodo(db, staffIds, t - POLICY.HOME_REVIEW_WINDOW, N),
  ]);

  // T-EXAM-14 (SDD §22.32.3): a student sees an open exam only while it is open for them (their own deadline);
  // during the extension phase or a make-up the rest of the class no longer sees it here.
  const studentExams = acts.filter((r) => r.kind === 'exam' && !isStaff(role(r.course_id)));
  const examIds = studentExams.map((r) => r.id);
  const titleIds = examIds;
  const [[windowFound, promptRows], examTimes] = await Promise.all([
    examIds.length === 0
      ? Promise.resolve([[], []] as const)
      : runBatch(db, [
          myWindowsSelect(db, userId, examIds),
          ...(titleIds.length > 0 ? [db.select(promptCols).from(activityItems).where(inArray(activityItems.activityId, titleIds))] : []),
        ]).then(([w, p]) => [w, p ?? []] as const),
    liveExamTimes(env, studentExams, userId),
  ]);
  const myWindows = windowsOfRuns(studentExams, windowFound);
  const masked = new Map(studentTitles(studentExams, promptRows, viewerLocale).map((r) => [r.id, r.title]));
  const shown = acts.flatMap((r) => {
    if (isStaff(role(r.course_id))) return [r];
    // Same title as the live channel sends a student (placeholders quoted, P1-6), so a nudged row and a re-read agree.
    if (r.kind !== 'exam') return [{ ...r, title: studentTitle(r.kind, r.title, [], viewerLocale) }];
    const v = studentExamStatus(r, myWindows.get(r.id) ?? null, t, examTimes.get(r.id));
    return v === null || v.status !== 'open' ? [] : [{ ...r, title: masked.get(r.id) ?? r.title, ends_at: v.my_ends_at ?? r.ends_at }];
  });

  const live: HomeLive[] = [
    ...sheets.map((r) => ({
      course_id: r.course_id,
      course_title: title(r.course_id),
      kind: 'attendance' as const,
      id: r.id,
      title: r.title,
      activity_kind: null,
      phase: r.status,
      opened_at: r.opened_at,
      ends_at: r.closes_at,
      role: role(r.course_id),
      done: false,
    })),
    ...shown.map((r) => ({
      course_id: r.course_id,
      course_title: title(r.course_id),
      kind: 'activity' as const,
      id: r.id,
      title: r.title,
      activity_kind: r.kind,
      phase: r.status,
      opened_at: r.opened_at,
      ends_at: r.ends_at,
      role: role(r.course_id),
      done: false,
    })),
  ]
    .sort((a, b) => (b.opened_at ?? 0) - (a.opened_at ?? 0) || (a.id < b.id ? 1 : -1))
    .slice(0, POLICY.HOME_LIVE_MAX);

  // `done` for students: one DO read per course that has something open (bounded).
  const pending = new Map<string, string[]>();
  for (const l of live) if (l.role === 'student') pending.set(l.course_id, [...(pending.get(l.course_id) ?? []), l.id]);
  const done = await Promise.all(
    [...pending.entries()].slice(0, POLICY.HOME_LIVE_COURSES_MAX).map(([cid, unitIds]) => doneUnitIds(env, cid, userId, unitIds)),
  );
  const doneIds = new Set(done.flatMap((s) => [...s]));
  for (const l of live) l.done = doneIds.has(l.id);

  const todo: HomeTodo[] = [
    ...studentRows.map((r) => ({
      kind: 'submit' as const,
      course_id: r.course_id,
      course_title: title(r.course_id),
      assignment_id: r.id,
      title: r.title,
      due_at: r.due_at,
    })),
    ...staffRows.map((r) => ({
      kind: 'review' as const,
      course_id: r.course_id,
      course_title: title(r.course_id),
      assignment_id: r.id,
      title: r.title,
      due_at: r.due_at,
      submitted_count: r.submitted_count,
      roster_count: r.roster_count,
    })),
  ]
    .sort((a, b) => (a.due_at ?? 9e15) - (b.due_at ?? 9e15))
    .slice(0, N);

  const announcements = ann.map((r) => ({
    course_id: r.course_id,
    course_title: title(r.course_id),
    id: r.id,
    title: r.title,
    published_at: r.published_at,
    is_read: r.is_read === 1,
  }));

  return {
    server_now: t,
    live,
    today,
    todo,
    announcements,
    unread_count: unreadBy.reduce((sum, r) => sum + r.n, 0),
    course_unread: Object.fromEntries(unreadBy.map((r) => [r.course_id, r.n])),
    has_unread: own.unreadDot,
    friend_requests: own.friends,
    courses,
  };
}
