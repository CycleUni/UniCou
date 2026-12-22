/**
 * Reporting and blocking (SDD §22.63; App Store Guideline 1.2 for user-generated content).
 *  - Anyone can report a discussion reply or a class Q&A question in a course they can see, or a person. Course
 *    content goes to that course's staff, who already moderate it (they delete replies and questions); every
 *    report also reaches platform admins, who handle reports of people.
 *  - Blocking someone ends any friendship between you, stops their friend requests and their view of your profile,
 *    and hides their discussion replies from you. Course staff still see every reply in their course, and the
 *    blocked person is not told.
 */
import { and, desc, eq, inArray, isNotNull, isNull, or } from 'drizzle-orm';
import { contentReports as cr, createDb, discussionReplies, discussionTopics, friendships, userBlocks, users, runBatch } from '../../db';
import type { Env } from '../../env';
import { capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { audit, type RequestMeta } from '../admin/audit';
import { loadVisibleCourseAccess } from '../courses/membership';

export type ReportKind = 'reply' | 'question' | 'user';
export type ReportReason = 'spam' | 'harassment' | 'inappropriate' | 'other';

/** An account people can reach (the same rule as friends): not deleted, banned, switched off or unclaimed. */
async function reachableUser(env: Env, uid: string): Promise<{ id: string; name: string; username: string | null } | null> {
  const [u] = await createDb(env.UNICOU_DB)
    .select({ id: users.id, name: users.displayName, username: users.username })
    .from(users)
    .where(
      and(eq(users.id, uid), isNull(users.deletedAt), eq(users.isActive, true), eq(users.isBanned, false), isNotNull(users.activatedAt)),
    )
    .limit(1);
  return u ?? null;
}

// ── blocks ──────────────────────────────────────────────

export async function blockUser(env: Env, userId: string, other: string): Promise<void> {
  if (other === userId) throw new AppError('friends.errSelf');
  if ((await reachableUser(env, other)) === null) throw new AppError('common.errNotFound');
  const db = createDb(env.UNICOU_DB);
  const [lo, hi] = userId < other ? [userId, other] : [other, userId];
  await runBatch(db, [
    db
      .insert(userBlocks)
      .values({ blockerId: userId, blockedId: other, createdAt: capped('blocks', now(), userId, { sub: other }) })
      .onConflictDoNothing(),
    db.delete(friendships).where(and(eq(friendships.userLo, lo), eq(friendships.userHi, hi))),
  ]);
}

/** Idempotent. */
export async function unblockUser(env: Env, userId: string, other: string): Promise<void> {
  await createDb(env.UNICOU_DB)
    .delete(userBlocks)
    .where(and(eq(userBlocks.blockerId, userId), eq(userBlocks.blockedId, other)));
}

/** GET /me/blocks: the people I blocked, newest first. */
export async function listBlocks(env: Env, userId: string) {
  const rows = await createDb(env.UNICOU_DB)
    .select({ user_id: userBlocks.blockedId, display_name: users.displayName, username: users.username, blocked_at: userBlocks.createdAt })
    .from(userBlocks)
    .innerJoin(users, eq(users.id, userBlocks.blockedId))
    .where(eq(userBlocks.blockerId, userId))
    .orderBy(desc(userBlocks.createdAt));
  return { results: rows };
}

/** Who blocked whom between [viewer] and [other], in one read. */
export async function blockState(env: Env, viewer: string, other: string): Promise<{ byViewer: boolean; byOther: boolean }> {
  const rows = await createDb(env.UNICOU_DB)
    .select({ blocker: userBlocks.blockerId })
    .from(userBlocks)
    .where(
      or(
        and(eq(userBlocks.blockerId, viewer), eq(userBlocks.blockedId, other)),
        and(eq(userBlocks.blockerId, other), eq(userBlocks.blockedId, viewer)),
      ),
    );
  return { byViewer: rows.some((r) => r.blocker === viewer), byOther: rows.some((r) => r.blocker === other) };
}

/** Whether either of the two blocked the other. */
export async function blockedEitherWay(env: Env, a: string, b: string): Promise<boolean> {
  const s = await blockState(env, a, b);
  return s.byViewer || s.byOther;
}

// ── reports ─────────────────────────────────────────────

export interface ReportInput {
  kind: ReportKind;
  target_id: string;
  /** Required for a question (Q&A lives in the course's live channel), ignored otherwise. */
  course_id?: string | undefined;
  reason: ReportReason;
  note?: string | undefined;
}

/** The course a report belongs to, after checking the reporter can see what they report. */
async function reportCourse(env: Env, reporterId: string, input: ReportInput): Promise<string | null> {
  if (input.kind === 'user') {
    if (input.target_id === reporterId) throw new AppError('friends.errSelf');
    if ((await reachableUser(env, input.target_id)) === null) throw new AppError('common.errNotFound');
    return null;
  }
  let courseId: string | null;
  if (input.kind === 'reply') {
    const [row] = await createDb(env.UNICOU_DB)
      .select({ course_id: discussionTopics.courseId })
      .from(discussionReplies)
      .innerJoin(discussionTopics, eq(discussionTopics.id, discussionReplies.topicId))
      .where(and(eq(discussionReplies.id, input.target_id), isNull(discussionReplies.deletedAt), isNull(discussionTopics.deletedAt)))
      .limit(1);
    courseId = row?.course_id ?? null;
  } else {
    courseId = input.course_id ?? null;
  }
  if (courseId === null || (await loadVisibleCourseAccess(env, courseId, reporterId)) === null) throw new AppError('common.errNotFound');
  return courseId;
}

/** POST /reports. Reporting the same thing twice keeps the first report. */
export async function createReport(env: Env, reporterId: string, input: ReportInput): Promise<void> {
  const courseId = await reportCourse(env, reporterId, input);
  await createDb(env.UNICOU_DB)
    .insert(cr)
    .values({
      id: uuidv7(),
      reporterId,
      kind: input.kind,
      targetId: input.target_id,
      courseId,
      reason: input.reason,
      note: input.note?.trim() || null,
      createdAt: capped('reports', now(), reporterId, { sub: input.target_id }),
    })
    .onConflictDoNothing();
}

const reportCols = {
  id: cr.id,
  kind: cr.kind,
  target_id: cr.targetId,
  course_id: cr.courseId,
  reason: cr.reason,
  note: cr.note,
  status: cr.status,
  created_at: cr.createdAt,
  resolved_at: cr.resolvedAt,
};

/** What a reply report points at, for the people who handle it: the reply's text and author. */
async function withTargets<T extends { kind: ReportKind; target_id: string }>(env: Env, rows: T[]) {
  const replyIds = rows.filter((r) => r.kind === 'reply').map((r) => r.target_id);
  const userIds = rows.filter((r) => r.kind === 'user').map((r) => r.target_id);
  const db = createDb(env.UNICOU_DB);
  const [replies, people] = await Promise.all([
    replyIds.length === 0
      ? []
      : db
          .select({
            id: discussionReplies.id,
            topic_id: discussionReplies.topicId,
            body: discussionReplies.body,
            deleted: discussionReplies.deletedAt,
            author_id: discussionReplies.authorId,
            author_name: users.displayName,
          })
          .from(discussionReplies)
          .leftJoin(users, eq(users.id, discussionReplies.authorId))
          .where(inArray(discussionReplies.id, replyIds)),
    userIds.length === 0
      ? []
      : db.select({ id: users.id, name: users.displayName, username: users.username }).from(users).where(inArray(users.id, userIds)),
  ]);
  const replyById = new Map(replies.map((r) => [r.id, r]));
  const userById = new Map(people.map((u) => [u.id, u]));
  return rows.map((r) => {
    const reply = r.kind === 'reply' ? replyById.get(r.target_id) : undefined;
    const person = r.kind === 'user' ? userById.get(r.target_id) : undefined;
    return {
      ...r,
      target:
        reply !== undefined
          ? {
              topic_id: reply.topic_id,
              body: reply.body,
              removed: reply.deleted !== null,
              author: { id: reply.author_id, display_name: reply.author_name ?? null },
            }
          : person !== undefined
            ? { display_name: person.name, username: person.username }
            : null,
    };
  });
}

/** GET /courses/{cid}/reports (staff): the course's open reports, newest first. Who reported stays hidden. */
export async function listCourseReports(env: Env, courseId: string) {
  const rows = await createDb(env.UNICOU_DB)
    .select(reportCols)
    .from(cr)
    .where(and(eq(cr.courseId, courseId), eq(cr.status, 'open')))
    .orderBy(desc(cr.createdAt))
    .limit(POLICY.REPORTS_LIST_MAX);
  return { results: await withTargets(env, rows) };
}

/** GET /admin/reports (platform admins): every open report, newest first. */
export async function listAllReports(env: Env) {
  const rows = await createDb(env.UNICOU_DB)
    .select(reportCols)
    .from(cr)
    .where(eq(cr.status, 'open'))
    .orderBy(desc(cr.createdAt))
    .limit(POLICY.REPORTS_LIST_MAX);
  return { results: await withTargets(env, rows) };
}

/**
 * Mark a report handled, and every other open report of the same thing with it. [courseId] limits it to that
 * course's reports (staff); null = any report (platform admins). Removing the content itself stays with the
 * screens that already do it (deleting a reply or a question).
 */
export async function resolveReport(
  env: Env,
  reportId: string,
  actorId: string,
  courseId: string | null,
  meta: RequestMeta,
): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [row] = await db
    .select({ kind: cr.kind, target_id: cr.targetId, course_id: cr.courseId })
    .from(cr)
    .where(and(eq(cr.id, reportId), courseId === null ? undefined : eq(cr.courseId, courseId)))
    .limit(1);
  if (row === undefined) throw new AppError('common.errNotFound');
  const t = now();
  await db
    .update(cr)
    .set({ status: 'resolved', resolvedBy: actorId, resolvedAt: t })
    .where(and(eq(cr.kind, row.kind), eq(cr.targetId, row.target_id), eq(cr.status, 'open')));
  await audit(env, {
    actorId,
    courseId: row.course_id,
    action: 'report.resolve',
    targetType: row.kind,
    targetId: row.target_id,
    ...meta,
  });
}
