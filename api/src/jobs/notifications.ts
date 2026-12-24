/**
 * Notification-center cron work (migration 0011), registered in jobs/index.ts:
 *  - hourly: assignments due within 24 h remind the active students who have not handed in
 *    (`assignment_due_soon`, must-deliver). The dedupe key carries the due time, so the hourly
 *    runs inside the window insert once, and a changed deadline reminds again. Who has it already is left out of the
 *    read, so a run with nobody new to remind is that one statement.
 *  - daily: inbox rows older than 180 days are deleted (purgeOldNotifications).
 */
import { and, eq, gt, isNull, lte, notExists, sql } from 'drizzle-orm';
import { assignments, assignmentSubmissions, courseMembers, courses, createDb, notifications, users } from '../db';
import type { Env } from '../env';
import { DAY, now } from '../lib/time';
import { notifyMany, purgeOldNotifications } from '../services/notify/inbox';

export interface DueReminderReport {
  assignments: number;
  notified: number;
}

export async function assignmentDueReminders(env: Env, at: number = now()): Promise<DueReminderReport> {
  const db = createDb(env.UNICOU_DB);
  const a = assignments;
  const s = assignmentSubmissions;
  const n = notifications;
  const rows = await db
    .select({
      assignment_id: a.id,
      course_id: a.courseId,
      course_title: courses.title,
      title: a.title,
      due_at: a.dueAt,
      user_id: courseMembers.userId,
    })
    .from(a)
    .innerJoin(courses, eq(courses.id, a.courseId))
    .innerJoin(
      courseMembers,
      and(eq(courseMembers.courseId, a.courseId), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active')),
    )
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        eq(a.status, 'published'),
        isNull(a.deletedAt),
        isNull(courses.deletedAt),
        isNull(courses.archivedAt),
        eq(courses.visibleToStudents, true),
        isNull(users.deletedAt),
        eq(users.isActive, true),
        eq(users.isBanned, false),
        gt(a.dueAt, at),
        lte(a.dueAt, at + DAY),
        notExists(
          db
            .select({ one: sql`1` })
            .from(s)
            .where(and(eq(s.assignmentId, a.id), eq(s.userId, courseMembers.userId))),
        ),
        notExists(
          db
            .select({ one: sql`1` })
            .from(n)
            .where(and(eq(n.userId, courseMembers.userId), eq(n.dedupeKey, sql`'assignment_due_soon:' || ${a.id} || ':' || ${a.dueAt}`))),
        ),
      ),
    );
  const byAssignment = new Map<string, { course_id: string; course_title: string; title: string; due_at: number; userIds: string[] }>();
  for (const r of rows) {
    if (r.due_at === null) continue;
    const entry = byAssignment.get(r.assignment_id) ?? {
      course_id: r.course_id,
      course_title: r.course_title,
      title: r.title,
      due_at: r.due_at,
      userIds: [],
    };
    entry.userIds.push(r.user_id);
    byAssignment.set(r.assignment_id, entry);
  }
  let notified = 0;
  for (const [assignmentId, entry] of byAssignment) {
    const inserted = await notifyMany(env, entry.userIds, {
      kind: 'assignment_due_soon',
      courseId: entry.course_id,
      courseTitle: entry.course_title,
      refId: assignmentId,
      text: { template: 'assignment_due_soon', name: entry.title },
      dedupeKey: `assignment_due_soon:${assignmentId}:${entry.due_at}`,
    });
    notified += inserted.length;
  }
  return { assignments: byAssignment.size, notified };
}

export async function notificationCleanup(env: Env): Promise<{ purged: number }> {
  return { purged: await purgeOldNotifications(env) };
}
