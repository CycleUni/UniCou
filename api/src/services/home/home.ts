/**
 * GET /me/home (SDD §22.10): one request for the App's home page. The course set is listMyCourses
 * (active memberships, undeleted and unarchived courses — SDD §22.11, students only see visible courses — T-CRS-06), so every list
 * below is limited to courses the per-course endpoints would let the caller read. Each list comes from a
 * statement owned by its domain service; all of them run in one db.batch. `done` asks the CourseLive DO
 * only for student courses that actually have something open (at most HOME_LIVE_COURSES_MAX). Students do not
 * see open attendance sheets whose teacher unticked `show_on_home`; staff always see their own.
 */
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { openActivitiesStmt } from '../activities/activities';
import { latestAcrossStmt, unreadAcrossStmt } from '../announcements/announcements';
import { staffTodoStmt, studentTodoStmt } from '../assignments/assignments';
import { openSheetsStmt } from '../attendance/attendance';
import { listMyCourses, type MyCourse } from '../courses/courses';
import { taipeiWeekday } from '../courses/meetings';
import type { CourseRole } from '../courses/membership';
import { doneUnitIds } from '../live/liveClient';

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
}

const isStaff = (r: CourseRole) => r !== 'student';

export async function homeSummary(env: Env, userId: string): Promise<Home> {
  const t = now();
  const courses = await listMyCourses(env, userId);
  const byId = new Map<string, MyCourse>(courses.map((c) => [c.id, c]));
  const title = (cid: string) => byId.get(cid)?.title ?? '';
  const role = (cid: string): CourseRole => byId.get(cid)?.role ?? 'student';

  const weekday = taipeiWeekday(t);
  const today: HomeToday[] = courses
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
        })),
    )
    .sort(
      (a, b) =>
        a.start_time.localeCompare(b.start_time) || a.end_time.localeCompare(b.end_time) || a.course_title.localeCompare(b.course_title),
    );

  if (courses.length === 0) return { server_now: t, live: [], today, todo: [], announcements: [], unread_count: 0 };

  const ids = courses.map((c) => c.id);
  const studentIds = courses.filter((c) => !isStaff(c.role)).map((c) => c.id);
  const staffIds = courses.filter((c) => isStaff(c.role)).map((c) => c.id);
  const N = POLICY.HOME_LIST_MAX;
  const [sheets, acts, ann, unread, studentTodo, staffTodo] = await env.DB.batch([
    openSheetsStmt(env, ids, staffIds, POLICY.HOME_LIVE_MAX),
    openActivitiesStmt(env, ids, POLICY.HOME_LIVE_MAX),
    latestAcrossStmt(env, ids, userId, N),
    unreadAcrossStmt(env, ids, userId),
    studentTodoStmt(env, studentIds, userId, t, N),
    staffTodoStmt(env, staffIds, t - POLICY.HOME_REVIEW_WINDOW, N),
  ]);

  type SheetRow = { id: string; course_id: string; title: string; status: string; opened_at: number | null; closes_at: number | null };
  type ActRow = {
    id: string;
    course_id: string;
    kind: string;
    title: string;
    status: string;
    opened_at: number | null;
    ends_at: number | null;
  };
  const live: HomeLive[] = [
    ...((sheets?.results ?? []) as SheetRow[]).map((r) => ({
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
    ...((acts?.results ?? []) as ActRow[]).map((r) => ({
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

  type TodoRow = { id: string; course_id: string; title: string; due_at: number | null; submitted_count?: number; roster_count?: number };
  const todo: HomeTodo[] = [
    ...((studentTodo?.results ?? []) as TodoRow[]).map((r) => ({
      kind: 'submit' as const,
      course_id: r.course_id,
      course_title: title(r.course_id),
      assignment_id: r.id,
      title: r.title,
      due_at: r.due_at,
    })),
    ...((staffTodo?.results ?? []) as TodoRow[]).map((r) => ({
      kind: 'review' as const,
      course_id: r.course_id,
      course_title: title(r.course_id),
      assignment_id: r.id,
      title: r.title,
      due_at: r.due_at,
      submitted_count: r.submitted_count ?? 0,
      roster_count: r.roster_count ?? 0,
    })),
  ]
    .sort((a, b) => (a.due_at ?? 9e15) - (b.due_at ?? 9e15))
    .slice(0, N);

  type AnnRow = { id: string; course_id: string; title: string; published_at: number; is_read: number };
  const announcements = ((ann?.results ?? []) as AnnRow[]).map((r) => ({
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
    unread_count: (unread?.results[0] as { n: number } | undefined)?.n ?? 0,
  };
}
