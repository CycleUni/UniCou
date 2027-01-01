/**
 * The page before an exam: who the student is signed in as, which exam this is and until when they may write. Reading it
 * never starts the paper, draws its questions or quotes one, so it needs no Safe Exam Browser either.
 */
import { and, eq } from 'drizzle-orm';
import { activities, courseMembers, courses, createDb, users, type Database } from '../../db';
import { read, readTogether, runRead } from '../../db/read';
import {
  addedSecOf,
  examSettingsOf,
  extraMsOf,
  latestEndFor,
  paperShape,
  type ExamTimingRule,
} from '../../durable-objects/live/policies/exam';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import type { UiLocale } from '../../lib/localeText';
import { activityRead, found, isLive, localeOf, type ActivityRow } from '../activities/activities';
import { viewerTitle } from '../activities/titles';
import { myPaperUnopened } from './exams';
import { effectiveExamSettings, noLimitsRead } from './limits';
import { makeupToOpen, myWindowRead } from './windows';

/** `ready`: the student may start now and has not; `unavailable`: not their time (the paper's own page says why). */
export type ExamEntryState = 'ready' | 'started' | 'submitted' | 'unavailable';

export interface ExamEntry {
  state: ExamEntryState;
  run_no: number;
  title: string;
  course_title: string;
  display_name: string;
  student_no: string | null;
  email: string;
  /** What this student will get: with draw groups, not the whole pool. */
  question_count: number;
  /** The student's own deadline (null = none, not their time, or `ready` on a `personal` exam: it is set by the start). */
  ends_at: number | null;
  /** SDD §22.94: whether the time counts from the student's own start. */
  timing: ExamTimingRule;
  /** The length for this student, their extension and added time included (null = no limit). */
  duration_sec: number | null;
  /** `personal`: the latest end for this student: the class end plus their extension, in a make-up its end (null = none). */
  latest_end_at: number | null;
  monitor: boolean;
  /** The page's limits as they apply to this student (services/exams/limits.ts). */
  monitor_fullscreen: boolean;
  cover_on_blur: boolean;
  watermark: boolean;
}

/** The exam's length as stored, time added in this run included. */
const ownLength = (r: ActivityRow) => (r.duration_sec === null ? null : r.duration_sec + addedSecOf(r.settings_json));

const whoRead = (db: Database, activityId: string, userId: string) =>
  read(
    [
      db
        .select({
          display_name: users.displayName,
          email: users.email,
          student_no: courseMembers.studentNo,
          course_title: courses.title,
          archived_at: courses.archivedAt,
          deleted_at: courses.deletedAt,
        })
        .from(activities)
        .innerJoin(courseMembers, and(eq(courseMembers.courseId, activities.courseId), eq(courseMembers.userId, userId)))
        .innerJoin(courses, eq(courses.id, activities.courseId))
        .innerJoin(users, eq(users.id, userId))
        .where(eq(activities.id, activityId))
        .limit(1),
    ],
    ([rows]) => rows[0] ?? null,
  );

export const examEntryRead = (db: Database, id: string, userId: string) =>
  readTogether({
    activity: activityRead(db, id),
    window: myWindowRead(db, id, userId),
    who: whoRead(db, id, userId),
    noLimits: noLimitsRead(db, id, userId),
  });

export type ExamEntryLoaded = ReturnType<ReturnType<typeof examEntryRead>['of']>;

export async function examEntry(
  env: Env,
  id: string,
  view: { courseId: string; userId: string; studentHistory: boolean; locale?: UiLocale },
  preloaded?: ExamEntryLoaded,
): Promise<ExamEntry | { state: 'not_exam' }> {
  const got = preloaded ?? (await runRead(createDb(env.UNICOU_DB), examEntryRead(createDb(env.UNICOU_DB), id, view.userId)));
  const a = found(got.activity);
  const r = a.row;
  const window = r.kind === 'exam' ? got.window : null;
  // As the paper itself (getActivityFor): what a student cannot see yet, or no longer, is not there.
  if (!isLive(r.status) && !(r.status === 'closed' && (view.studentHistory || window !== null))) throw new AppError('common.errNotFound');
  if (r.kind !== 'exam') return { state: 'not_exam' };
  const who = found(got.who);
  const paper = await myPaperUnopened(env, a, view.userId, window);
  const handedIn = paper.submission !== null && paper.submission.status !== 'in_progress';
  // A make-up whose time has come opens with the student's first read of the paper, so it can be started already, unless
  // startMakeup (exams/windows.ts) would refuse it.
  const due =
    window !== null &&
    makeupToOpen(r, window) &&
    r.first_revealed_at == null &&
    who.archived_at === null &&
    who.deleted_at === null &&
    !(handedIn && r.allow_revise !== 1);
  const canStart = due || (paper.open && r.status === 'open');
  const settings = effectiveExamSettings(examSettingsOf(r.settings_json), got.noLimits);
  const personal = settings.timing === 'personal';
  const length = paper.time?.duration_sec ?? ownLength(r);
  const extra = window === null ? null : extraMsOf(window, r.duration_sec);
  const state = paper.submission !== null ? (handedIn ? 'submitted' : 'started') : canStart ? 'ready' : 'unavailable';
  const inMakeup = due || paper.window?.state === 'makeup';
  // Live the DO knows it; a make-up that is due has not opened there yet.
  const latestEnd =
    paper.time !== undefined && !due
      ? paper.time.latest_end_at
      : latestEndFor(
          { endsAt: r.ends_at ?? settings.latest_end_at, generalEndedAt: r.general_ended_at ?? null },
          window === null ? null : { extra_ms: extra, makeup_starts_at: window.makeup_starts_at, makeup_ends_at: window.makeup_ends_at },
          inMakeup,
        );
  const endsAt = due ? window.makeup_ends_at : paper.open ? (paper.window?.ends_at ?? null) : null;
  return {
    state,
    run_no: r.run_no,
    title: viewerTitle(
      'student',
      r,
      a.items.map((i) => i.prompt),
      view.locale ?? (await localeOf(env, view.userId)),
    ),
    course_title: who.course_title,
    display_name: who.display_name,
    student_no: who.student_no,
    email: who.email,
    question_count: paperShape(a.items, settings.draw_groups).items_per_student,
    ends_at: personal && state === 'ready' ? null : endsAt,
    timing: settings.timing,
    duration_sec: length === null ? null : length + Math.round((extra ?? 0) / 1000),
    latest_end_at: personal ? latestEnd : null,
    monitor: settings.monitor,
    monitor_fullscreen: settings.monitor_fullscreen,
    cover_on_blur: settings.cover_on_blur,
    watermark: settings.watermark,
  };
}
