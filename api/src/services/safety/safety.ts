/**
 * Reporting and blocking (SDD §22.63; App Store Guideline 1.2 for user-generated content).
 *  - Anyone can report a discussion reply or a class Q&A question in a course they can see, or a person. Course
 *    content goes to that course's staff, who already moderate it (they delete replies and questions); every
 *    report also reaches platform admins, who handle reports of people.
 *  - A question set can be reported by whoever saw it behind its share link (SDD §22.82); that report goes to platform
 *    admins, with the text as it was, since the owner can edit or delete the set.
 *  - Blocking someone ends any friendship between you, stops their friend requests and their view of your profile,
 *    and hides their discussion replies from you. Course staff still see every reply in their course, and the
 *    blocked person is not told.
 */
import { and, desc, eq, isNotNull, isNull, ne, or } from 'drizzle-orm';
import { contentReports as cr, createDb, discussionReplies, discussionTopics, friendships, userBlocks, users, runBatch } from '../../db';
import { questionSets } from '../../db/questionSets';
import type { Env } from '../../env';
import { capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import type { SetItem } from '../../schemas/questionSets';
import { audit, type RequestMeta } from '../admin/audit';
import { loadVisibleCourseAccess } from '../courses/membership';

export type ReportKind = 'reply' | 'question' | 'user' | 'question_set';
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

/** What a report of a question set keeps with it. */
interface SetEvidence {
  ownerId: string;
  snapshot: string;
}

/** The set as plain text for whoever handles the report, cut at REPORT_SNAPSHOT_MAX_CHARS. */
function setText(title: string, items: readonly SetItem[]): string {
  const lines = [title];
  for (const [i, it] of items.entries()) {
    lines.push(`${i + 1}. ${it.prompt}`);
    if (it.chapter !== null || it.tags.length > 0) lines.push(`  [${[it.chapter, ...it.tags].filter((v) => v !== null).join(', ')}]`);
    for (const o of it.options) lines.push(`  - ${o.label}${o.misconception === null ? '' : ` (${o.misconception})`}`);
    if (it.correct_text !== null) lines.push(`  = ${it.correct_text.replaceAll('\n', ' / ')}`);
  }
  return lines.join('\n').slice(0, POLICY.REPORT_SNAPSHOT_MAX_CHARS);
}

/**
 * Somebody else's set that has been shared: its id is only ever shown behind the link. One whose link was turned off since can
 * still be reported, so turning it off is no way out.
 */
async function reportedSet(env: Env, reporterId: string, setId: string): Promise<SetEvidence> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ ownerId: questionSets.ownerId, title: questionSets.title, items: questionSets.itemsJson })
    .from(questionSets)
    .where(and(eq(questionSets.id, setId), isNotNull(questionSets.sharedAt), ne(questionSets.ownerId, reporterId)))
    .limit(1);
  if (row === undefined) throw new AppError('common.errNotFound');
  return { ownerId: row.ownerId, snapshot: setText(row.title, row.items) };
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
  const set = input.kind === 'question_set' ? await reportedSet(env, reporterId, input.target_id) : null;
  const courseId = set === null ? await reportCourse(env, reporterId, input) : null;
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
      ownerId: set?.ownerId ?? null,
      snapshot: set?.snapshot ?? null,
      createdAt: capped('reports', now(), reporterId, { sub: input.target_id }),
    })
    .onConflictDoNothing();
}

/**
 * GET /courses/{cid}/reports (staff): the course's open reports, newest first, a reply with its text and author. Who reported stays
 * hidden, and a class question has no target: its wall is anonymous. Platform admins read reports through adminReports.ts.
 */
export async function listCourseReports(env: Env, courseId: string) {
  const rows = await createDb(env.UNICOU_DB)
    .select({
      report: {
        id: cr.id,
        kind: cr.kind,
        target_id: cr.targetId,
        course_id: cr.courseId,
        reason: cr.reason,
        note: cr.note,
        status: cr.status,
        created_at: cr.createdAt,
        resolved_at: cr.resolvedAt,
      },
      reply_id: discussionReplies.id,
      topic_id: discussionReplies.topicId,
      body: discussionReplies.body,
      deleted: discussionReplies.deletedAt,
      author_id: discussionReplies.authorId,
      author_name: users.displayName,
    })
    .from(cr)
    .leftJoin(discussionReplies, and(eq(cr.kind, 'reply'), eq(discussionReplies.id, cr.targetId)))
    .leftJoin(users, eq(users.id, discussionReplies.authorId))
    .where(and(eq(cr.courseId, courseId), eq(cr.status, 'open')))
    .orderBy(desc(cr.createdAt))
    .limit(POLICY.REPORTS_LIST_MAX);
  return {
    results: rows.map((r) => ({
      ...r.report,
      target:
        r.reply_id === null
          ? null
          : {
              topic_id: r.topic_id,
              body: r.body,
              removed: r.deleted !== null,
              author: { id: r.author_id, display_name: r.author_name },
            },
    })),
  };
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
