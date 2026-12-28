/**
 * Feedback-first reveal and one revision resubmission (P1-26 pilot, SDD §22.61): assignments only, switched on one assignment at a time.
 * While on, a graded student reads the feedback first; the score appears once they pick one line of it to work on and
 * write what they will change (or upload a revised file), once, before the deadline. The teacher may release all
 * scores at any time (the ordinary `scores_released`), and after the deadline every score shows by itself.
 * The original submission is never replaced by a revision.
 */
import { and, eq, isNotNull, isNull, sql } from 'drizzle-orm';
import { assignments, assignmentSubmissions, courseMembers, courses, createDb, type Database, files, users, writtenRows } from '../../db';
import { assignmentRevealReplies, assignmentReveals } from '../../db/reveal';
import { read, readTogether, runRead } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { validationError } from '../../middleware/validate';
import { parseNotifyPrefs } from '../accounts/users';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { auditWhen, oneWrite, wrote } from '../courses/oneWrite';
import { enqueueDeliveries } from '../notify/push';
import { notifyCourseChanged } from '../live/liveClient';
import { effectiveStatus, submissionFileIds } from './assignments';
import { notInOtherAssignment, type Reply, scoreVisible } from './reveal';

const DAY = 86_400_000;
/** The deadline is at most this far ahead. */
export const REVEAL_MAX_MS = 60 * DAY;
/** One reminder per assignment in this long. */
export const REMIND_EVERY_MS = DAY / 4;
export const NOTE_MIN = 20;
export const NOTE_MAX = 200;
/** A note's length in characters (code points), not UTF-16 units: the same count as the App's. */
export const noteLength = (note: string) => Array.from(note).length;

/** The lines of a written feedback; the student picks one to work on. */
export const feedbackPoints = (feedback: string): string[] =>
  feedback
    .split('\n')
    .map((l) => l.trim())
    .filter((l) => l !== '');

/** The assignment and its switch: `until` is null while the feature is off. */
const headCols = {
  id: assignments.id,
  course_id: assignments.courseId,
  title: assignments.title,
  status: assignments.status,
  due_at: assignments.dueAt,
  max_score: assignments.maxScore,
  released: assignments.scoresReleased,
  until: assignmentReveals.untilAt,
  allow_revision: assignmentReveals.allowRevision,
  reminded_at: assignmentReveals.remindedAt,
};

/** Rides the sign-in check, like the reads below; each answer is used after the course role was checked. */
export function revealHeadRead(db: Database, id: string) {
  const head = db
    .select(headCols)
    .from(assignments)
    .leftJoin(assignmentReveals, eq(assignmentReveals.assignmentId, assignments.id))
    .where(and(eq(assignments.id, id), isNull(assignments.deletedAt)))
    .limit(1);
  return read([head], ([[row]]) => row);
}
type Head = ReturnType<ReturnType<typeof revealHeadRead>['of']>;

function found<T>(row: T | undefined): T {
  if (row === undefined) throw new AppError('common.errNotFound');
  return row;
}

/** Submissions of the course's active students, with who they are and what they did with the feedback. */
function roster(db: Database, id: string) {
  const cm = courseMembers;
  const s = assignmentSubmissions;
  const r = assignmentRevealReplies;
  return db
    .select({
      user_id: cm.userId,
      display_name: users.displayName,
      student_no: cm.studentNo,
      seat_no: cm.seatNo,
      score: s.score,
      feedback: s.feedback,
      graded_at: s.gradedAt,
      opened_at: r.openedAt,
      responded_at: r.respondedAt,
      point: r.point,
      note: r.note,
      revision_file_id: r.revisionFileId,
      revision_file_name: files.originalName,
      result: r.result,
    })
    .from(s)
    .innerJoin(assignments, eq(assignments.id, s.assignmentId))
    .innerJoin(
      cm,
      and(eq(cm.courseId, assignments.courseId), eq(cm.userId, s.userId), eq(cm.courseRole, 'student'), eq(cm.status, 'active')),
    )
    .innerJoin(users, eq(users.id, cm.userId))
    .leftJoin(r, and(eq(r.assignmentId, s.assignmentId), eq(r.userId, s.userId)))
    .leftJoin(files, eq(files.id, r.revisionFileId))
    .where(eq(s.assignmentId, id))
    .orderBy(sql`COALESCE(${cm.seatNo}, 1000000000)`, cm.userId);
}

type RosterRow = Awaited<ReturnType<typeof roster>>[number];

/** Graded as this feature needs it: a score and something to read. */
const ready = (r: Pick<RosterRow, 'score' | 'feedback' | 'graded_at'>) =>
  r.graded_at !== null && r.score !== null && feedbackPoints(r.feedback).length > 0;

// ── staff ───────────────────────────────────────────────

/** The switch and the tracking list: not opened / opened with no response / completed. Records stay listed after switching off. */
export const overviewRead = (db: Database, id: string) =>
  readTogether({ head: revealHeadRead(db, id), rows: read([roster(db, id)], ([rows]) => rows) });
type Overview = ReturnType<ReturnType<typeof overviewRead>['of']>;

export function revealOverview(own: Overview) {
  const a = found(own.head);
  const { rows } = own;
  const results = rows
    .filter((r) => r.graded_at !== null || r.opened_at !== null)
    .map((r) => ({
      user_id: r.user_id,
      display_name: r.display_name,
      student_no: r.student_no,
      seat_no: r.seat_no,
      state: r.responded_at !== null ? ('responded' as const) : r.opened_at !== null ? ('opened' as const) : ('not_opened' as const),
      opened_at: r.opened_at,
      responded_at: r.responded_at,
      point: r.point,
      note: r.note ?? '',
      revision_file_id: r.revision_file_id,
      revision_file_name: r.revision_file_name,
      result: r.result,
    }));
  const count = (f: (r: (typeof results)[number]) => boolean) => results.filter(f).length;
  return {
    enabled: a.until !== null,
    until: a.until,
    allow_revision: a.allow_revision ?? false,
    reminded_at: a.reminded_at,
    scores_released: a.released,
    /** Handed in but without a score or written feedback: switching on waits for these. */
    ungraded: rows.filter((r) => !ready(r)).length,
    counts: {
      students: results.length,
      not_opened: count((r) => r.state === 'not_opened'),
      opened: count((r) => r.state === 'opened'),
      responded: count((r) => r.state === 'responded'),
      to_review: count((r) => r.state === 'responded' && r.result === null),
    },
    results,
  };
}

/**
 * Switch on, or change the deadline while it is still running. Switching on needs a scored assignment that no longer takes submissions, whose
 * scores are not released and whose every submission has a score and written feedback.
 */
export async function setReveal(
  env: Env,
  id: string,
  own: Overview,
  actorId: string,
  input: { until: number; allow_revision: boolean },
  meta: RequestMeta,
) {
  const a = found(own.head);
  const t = now();
  const db = createDb(env.UNICOU_DB);
  // Past the deadline every score has been shown: moving it would hide them again.
  if (a.until !== null && t >= a.until) throw new AppError('hw.errRevealClosed');
  if (a.until === null) {
    if (a.max_score === null) throw new AppError('hw.errNoMaxScore');
    if (a.released) throw new AppError('hw.errRevealReleased');
    if (effectiveStatus(a, t) !== 'closed') throw new AppError('hw.errRevealStillOpen');
    const { rows } = own;
    const ungraded = rows.filter((r) => !ready(r)).length;
    if (rows.length === 0 || ungraded > 0) throw new AppError('hw.errRevealUngraded', { extra: { count: ungraded } });
  }
  if (input.until <= t || input.until > t + REVEAL_MAX_MS) throw validationError({ until: 'hw.validation.revealUntil' });
  await oneWrite(db, [
    db
      .insert(assignmentReveals)
      .values({ assignmentId: id, untilAt: input.until, allowRevision: input.allow_revision, enabledBy: actorId, createdAt: t })
      .onConflictDoUpdate({
        target: assignmentReveals.assignmentId,
        set: { untilAt: input.until, allowRevision: input.allow_revision },
      }),
    auditInsert(db, {
      actorId,
      courseId: a.course_id,
      action: 'assignment.reveal_on',
      targetType: 'assignment',
      targetId: id,
      details: input,
      ...meta,
    }),
  ]);
  await notifyCourseChanged(env, a.course_id, { scope: 'assignments', audience: 'both', id });
  return revealOverview({ ...own, head: { ...a, until: input.until, allow_revision: input.allow_revision } });
}

/** Switch off: back to the ordinary release switch. Responses are kept. */
export async function removeReveal(env: Env, id: string, head: Head, actorId: string, meta: RequestMeta): Promise<void> {
  const a = found(head);
  if (a.until === null) return;
  // Past the deadline every score has been shown; switching off would hide them again (release them instead).
  if (now() >= a.until) throw new AppError('hw.errRevealClosed');
  const db = createDb(env.UNICOU_DB);
  await oneWrite(db, [
    db.delete(assignmentReveals).where(eq(assignmentReveals.assignmentId, id)),
    auditInsert(db, { actorId, courseId: a.course_id, action: 'assignment.reveal_off', targetType: 'assignment', targetId: id, ...meta }),
  ]);
  await notifyCourseChanged(env, a.course_id, { scope: 'assignments', audience: 'both', id });
}

/** Whom a reminder goes to: the active students with graded work who have not responded; and the course's title if students see it. */
export function remindRead(db: Database, id: string) {
  const cm = courseMembers;
  const s = assignmentSubmissions;
  const r = assignmentRevealReplies;
  return readTogether({
    head: revealHeadRead(db, id),
    waiting: read(
      [
        db
          .select({ user_id: users.id, locale: users.locale, prefs: users.notifyPrefsJson })
          .from(s)
          .innerJoin(assignments, eq(assignments.id, s.assignmentId))
          .innerJoin(
            cm,
            and(eq(cm.courseId, assignments.courseId), eq(cm.userId, s.userId), eq(cm.courseRole, 'student'), eq(cm.status, 'active')),
          )
          .innerJoin(users, eq(users.id, cm.userId))
          .leftJoin(r, and(eq(r.assignmentId, s.assignmentId), eq(r.userId, s.userId)))
          .where(and(eq(s.assignmentId, id), isNotNull(s.gradedAt), isNull(r.respondedAt))),
      ],
      ([rows]) => rows,
    ),
    course: read(
      [
        db
          .select({ title: courses.title })
          .from(assignments)
          .innerJoin(courses, eq(courses.id, assignments.courseId))
          .where(and(eq(assignments.id, id), eq(courses.visibleToStudents, true)))
          .limit(1),
      ],
      ([[row]]) => row,
    ),
  });
}

/** One push to those who have not responded. The text is the assignment's title: never a score or the feedback. */
export async function remindReveal(
  env: Env,
  id: string,
  own: ReturnType<ReturnType<typeof remindRead>['of']>,
  actorId: string,
  meta: RequestMeta,
) {
  const a = found(own.head);
  const { waiting, course } = own;
  const t = now();
  if (a.until === null || a.status === 'draft') throw new AppError('hw.errRevealOff');
  if (t >= a.until || a.released) throw new AppError('hw.errRevealClosed');
  if (waiting.length === 0) return { students: 0, pushed: false };
  // Students cannot see the course, so nobody is told: the reminder is not spent.
  if (course === undefined) return { students: waiting.length, pushed: false };
  const db = createDb(env.UNICOU_DB);
  const [claimed] = await oneWrite(db, [
    db
      .update(assignmentReveals)
      .set({ remindedAt: t })
      .where(
        and(
          eq(assignmentReveals.assignmentId, id),
          sql`(${assignmentReveals.remindedAt} IS NULL OR ${assignmentReveals.remindedAt} <= ${t - REMIND_EVERY_MS})`,
        ),
      ),
    auditWhen(
      {
        actorId,
        courseId: a.course_id,
        action: 'assignment.reveal_remind',
        targetType: 'assignment',
        targetId: id,
        details: { students: waiting.length },
        ...meta,
      },
      wrote(0),
    ),
  ]);
  if (claimed === 0) throw new AppError('hw.errRevealRemindedRecently');
  const pushed = await enqueueDeliveries(
    env,
    waiting
      .filter((r) => parseNotifyPrefs(r.prefs).score_change)
      .map((r) => ({
        dedupe_key: `push:feedback:${id}:${t}:${r.user_id}`,
        event: 'feedback' as const,
        user_id: r.user_id,
        course_id: a.course_id,
        ref_id: id,
        locale: r.locale === 'en' ? ('en' as const) : ('zh-TW' as const),
        course_title: course.title,
        ref_title: a.title,
      })),
  );
  return { students: waiting.length, pushed };
}

/** Accept / decline a response. It records the teacher's decision only; any score change is an ordinary regrade. */
export async function resolveReply(
  env: Env,
  id: string,
  courseId: string,
  userId: string,
  actorId: string,
  result: 'accepted' | 'rejected',
  meta: RequestMeta,
) {
  const db = createDb(env.UNICOU_DB);
  const r = assignmentRevealReplies;
  const t = now();
  const [resolved] = await oneWrite(db, [
    db
      .update(r)
      .set({ result, resolvedBy: actorId, resolvedAt: t })
      .where(and(eq(r.assignmentId, id), eq(r.userId, userId), isNotNull(r.respondedAt))),
    auditWhen(
      {
        actorId,
        courseId,
        action: 'assignment.reveal_result',
        targetType: 'assignment',
        targetId: id,
        details: { user_id: userId, result },
        ...meta,
      },
      wrote(0),
    ),
  ]);
  if (resolved === 0) throw new AppError('hw.errRevealNoResponse');
  await notifyCourseChanged(env, courseId, { scope: 'feedback_first', audience: 'staff', id });
  return { user_id: userId, result, resolved_at: t };
}

// ── student ─────────────────────────────────────────────

/** The assignment with its switch, the caller's submission and what they did with the feedback: one row. Rides the sign-in check. */
export function myFeedbackRead(db: Database, id: string, userId: string) {
  const s = assignmentSubmissions;
  const r = assignmentRevealReplies;
  const row = db
    .select({
      ...headCols,
      file_id: s.fileId,
      file_ids_json: s.fileIdsJson,
      version: s.version,
      score: s.score,
      feedback: s.feedback,
      graded_at: s.gradedAt,
      opened_at: r.openedAt,
      responded_at: r.respondedAt,
      point: r.point,
      note: r.note,
      revision_file_id: r.revisionFileId,
      revision_file_name: files.originalName,
      result: r.result,
    })
    .from(assignments)
    .leftJoin(assignmentReveals, eq(assignmentReveals.assignmentId, assignments.id))
    .leftJoin(s, and(eq(s.assignmentId, assignments.id), eq(s.userId, userId)))
    .leftJoin(r, and(eq(r.assignmentId, assignments.id), eq(r.userId, userId)))
    .leftJoin(files, eq(files.id, r.revisionFileId))
    .where(and(eq(assignments.id, id), isNull(assignments.deletedAt)))
    .limit(1);
  return read([row], ([[found_]]) => found_);
}
type MyFeedback = ReturnType<ReturnType<typeof myFeedbackRead>['of']>;

/** The caller's graded submission of a switched-on assignment. */
function mine(own: MyFeedback) {
  const a = found(own);
  if (a.until === null || a.status === 'draft') throw new AppError('hw.errRevealOff');
  if (a.version === null || a.feedback === null) throw new AppError('hw.errNotSubmitted');
  if (a.graded_at === null) throw new AppError('hw.errRevealNotGraded');
  const reply: Reply | undefined =
    a.opened_at === null
      ? undefined
      : {
          opened_at: a.opened_at,
          responded_at: a.responded_at,
          point: a.point,
          note: a.note ?? '',
          revision_file_id: a.revision_file_id,
          revision_file_name: a.revision_file_name,
          result: a.result,
        };
  return {
    a,
    gate: { until: a.until, allow_revision: a.allow_revision ?? false },
    sub: {
      file_id: a.file_id,
      file_ids: submissionFileIds({ fileId: a.file_id, fileIdsJson: a.file_ids_json ?? '[]' }),
      score: a.score,
      feedback: a.feedback,
      graded_at: a.graded_at,
    },
    reply,
  };
}

function view({ a, gate, sub, reply }: ReturnType<typeof mine>) {
  const revealed = scoreVisible(a.released, gate, reply, now());
  return {
    until: gate.until,
    allow_revision: gate.allow_revision,
    feedback: sub.feedback,
    points: feedbackPoints(sub.feedback),
    graded_at: sub.graded_at,
    max_score: a.max_score,
    revealed,
    // Absent, not null, until it may be seen.
    ...(revealed ? { score: a.max_score === null ? null : sub.score } : {}),
    response:
      reply?.responded_at == null
        ? null
        : {
            responded_at: reply.responded_at,
            point: reply.point,
            note: reply.note,
            revision_file_id: reply.revision_file_id,
            revision_file_name: reply.revision_file_name,
            result: reply.result,
          },
  };
}

/** The student opens the feedback: the first time is recorded (open rate). */
export async function openFeedback(env: Env, id: string, userId: string, own: MyFeedback) {
  const m = mine(own);
  if (m.reply !== undefined) return view(m);
  const db = createDb(env.UNICOU_DB);
  const opened = await db.insert(assignmentRevealReplies).values({ assignmentId: id, userId, openedAt: now() }).onConflictDoNothing();
  // Opened (and maybe answered) by another request since the sign-in check.
  if (writtenRows(opened) === 0) return view(mine(await runRead(db, myFeedbackRead(db, id, userId))));
  // Only the first open changes what staff count; a burst of them (a class opening at once) is merged by the Durable Object.
  await notifyCourseChanged(env, m.a.course_id, { scope: 'feedback_first', audience: 'staff', id });
  return view(m);
}

/**
 * The one response: a chosen line of the feedback, plus a note of 20 to 200 characters or a revised file (when the
 * teacher allows one). The same request again answers the same; a different one is 409.
 */
export async function respondToFeedback(
  env: Env,
  id: string,
  userId: string,
  own: MyFeedback,
  input: { point: string; note: string; file_id?: string | undefined },
  meta: RequestMeta,
) {
  const m = mine(own);
  const { a, gate, sub, reply: prev } = m;
  const db = createDb(env.UNICOU_DB);
  const fileId = input.file_id ?? null;
  let fileName: string | null = null;
  if (prev?.responded_at != null) {
    if (prev.point === input.point && prev.note === input.note && prev.revision_file_id === fileId) return view(m);
    throw new AppError('hw.errRevealResponded');
  }
  const t = now();
  if (t >= gate.until) throw new AppError('hw.errRevealClosed');
  if (!feedbackPoints(sub.feedback).includes(input.point)) throw validationError({ point: 'hw.validation.revealPoint' });
  const length = noteLength(input.note);
  if (length > NOTE_MAX || (fileId === null && length < NOTE_MIN)) throw validationError({ note: 'hw.validation.revealNote' });
  if (fileId !== null) {
    if (!gate.allow_revision) throw new AppError('hw.errRevealNoRevision');
    const [file] = await db
      .select({ name: files.originalName })
      .from(files)
      .where(
        and(
          eq(files.id, fileId),
          eq(files.ownerId, userId),
          eq(files.courseId, a.course_id),
          eq(files.purpose, 'assignment_submission'),
          eq(files.status, 'committed'),
          notInOtherAssignment(id, userId, files.id),
        ),
      )
      .limit(1);
    if (!file || sub.file_ids.includes(fileId)) throw new AppError('hw.errFileInvalid');
    fileName = file.name;
  }
  const r = assignmentRevealReplies;
  const values = {
    respondedAt: t,
    point: input.point,
    note: input.note,
    originalFileId: sub.file_id,
    originalFileIdsJson: JSON.stringify(sub.file_ids),
    revisionFileId: fileId,
  };
  const [written] = await oneWrite(db, [
    db
      .insert(r)
      .values({ assignmentId: id, userId, openedAt: t, ...values })
      .onConflictDoUpdate({ target: [r.assignmentId, r.userId], set: values, setWhere: isNull(r.respondedAt) }),
    auditWhen(
      {
        actorId: userId,
        courseId: a.course_id,
        action: 'assignment.reveal_respond',
        targetType: 'assignment',
        targetId: id,
        details: { revised: fileId !== null },
        ...meta,
      },
      wrote(0),
    ),
  ]);
  // Another request of the same student got there first.
  if (written === 0) throw new AppError('hw.errRevealResponded');
  await notifyCourseChanged(env, a.course_id, { scope: 'feedback_first', audience: 'staff', id });
  const reply: Reply = {
    opened_at: prev?.opened_at ?? t,
    responded_at: t,
    point: input.point,
    note: input.note,
    revision_file_id: fileId,
    revision_file_name: fileName,
    result: null,
  };
  return view({ ...m, reply });
}
