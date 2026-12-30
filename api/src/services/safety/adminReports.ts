/**
 * Reports as platform admins read them in the console (SDD §22.63), apart from the course staff's list in safety.ts so that nothing
 * selected here (who reported, whose account is suspended) can reach a course.
 *  - The list says what was reported and why, with the start of a reply only; it never names who reported.
 *  - One report has the whole text and who reported it, so each read is audited.
 *  - The author of a class question is never known here: the wall is anonymous and lives in its Durable Object (D-05).
 */
import { and, desc, eq, isNotNull, lt, or, sql } from 'drizzle-orm';
import { alias } from 'drizzle-orm/pg-core';
import { contentReports as cr, courses, createDb, discussionReplies, discussionTopics, users } from '../../db';
import { questionSets } from '../../db/questionSets';
import type { Env } from '../../env';
import { type Cursor, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { writeTogether } from '../../lib/writeTogether';
import { audit, auditInsert, type RequestMeta } from '../admin/audit';
import { normalizeSetItems } from '../questionSets/media';
import type { ReportKind } from './safety';

/** Whose content it is: the reported person, a reply's author or a question set's owner. */
const person = alias(users, 'person');
const resolver = alias(users, 'resolver');
const reporter = alias(users, 'reporter');
const personId = sql<
  string | null
>`CASE ${cr.kind} WHEN 'user' THEN ${cr.targetId} WHEN 'reply' THEN ${discussionReplies.authorId} ELSE ${cr.ownerId} END`;

const cols = {
  id: cr.id,
  kind: cr.kind,
  target_id: cr.targetId,
  reason: cr.reason,
  note: cr.note,
  status: cr.status,
  created_at: cr.createdAt,
  resolved_at: cr.resolvedAt,
  resolved_by: cr.resolvedBy,
  resolver_name: resolver.displayName,
  course_id: cr.courseId,
  course_title: courses.title,
  person_id: personId,
  person_name: person.displayName,
  person_username: person.username,
  topic_id: discussionReplies.topicId,
  reply_id: discussionReplies.id,
  reply_deleted: discussionReplies.deletedAt,
  set_id: questionSets.id,
  set_title: questionSets.title,
  set_count: questionSets.itemCount,
  set_shared: sql<number>`${questionSets.shareToken} IS NOT NULL`,
};

interface Row {
  id: string;
  kind: ReportKind;
  target_id: string;
  reason: string;
  note: string | null;
  status: 'open' | 'resolved';
  created_at: number;
  resolved_at: number | null;
  resolved_by: string | null;
  resolver_name: string | null;
  course_id: string | null;
  course_title: string | null;
  person_id: string | null;
  person_name: string | null;
  person_username: string | null;
  topic_id: string | null;
  reply_id: string | null;
  reply_deleted: number | null;
  set_id: string | null;
  set_title: string | null;
  set_count: number | null;
  set_shared: number;
  body: string | null;
}

/** What was reported, as it is now. Null: nothing to show (a class question, or content that is gone for good). */
function targetOf(r: Row) {
  const who = { id: r.person_id, display_name: r.person_name };
  switch (r.kind) {
    case 'reply':
      return r.reply_id === null ? null : { topic_id: r.topic_id, body: r.body, removed: r.reply_deleted !== null, author: who };
    case 'user':
      return r.person_name === null ? null : { display_name: r.person_name, username: r.person_username };
    case 'question_set':
      return {
        title: r.set_title,
        item_count: r.set_count ?? 0,
        /** Whether the link works now. */
        shared: Boolean(r.set_shared),
        removed: r.set_id === null,
        owner: who,
      };
    case 'question':
      return null;
  }
}

const toReport = (r: Row) => ({
  id: r.id,
  kind: r.kind,
  target_id: r.target_id,
  course_id: r.course_id,
  course: r.course_id === null ? null : { id: r.course_id, title: r.course_title },
  reason: r.reason,
  note: r.note,
  status: r.status,
  created_at: r.created_at,
  resolved_at: r.resolved_at,
  resolved_by: r.resolved_by === null ? null : { id: r.resolved_by, display_name: r.resolver_name },
  target: targetOf(r),
});

/** GET /admin/reports: one state at a time, newest first. */
export async function listAdminReports(
  env: Env,
  q: { status: 'open' | 'resolved'; kind?: ReportKind | undefined; cursor?: Cursor | undefined; limit: number },
) {
  const after = q.cursor;
  const rows: Row[] = await createDb(env.UNICOU_DB)
    .select({ ...cols, body: sql<string | null>`left(${discussionReplies.body}, ${POLICY.REPORT_EXCERPT_CHARS})` })
    .from(cr)
    .leftJoin(discussionReplies, and(eq(cr.kind, 'reply'), eq(discussionReplies.id, cr.targetId)))
    .leftJoin(questionSets, and(eq(cr.kind, 'question_set'), eq(questionSets.id, cr.targetId)))
    .leftJoin(person, eq(person.id, personId))
    .leftJoin(courses, eq(courses.id, cr.courseId))
    .leftJoin(resolver, eq(resolver.id, cr.resolvedBy))
    .where(
      and(
        eq(cr.status, q.status),
        q.kind === undefined ? undefined : eq(cr.kind, q.kind),
        after === undefined
          ? undefined
          : or(lt(cr.createdAt, sql`${after.k}`), and(eq(cr.createdAt, sql`${after.k}`), lt(cr.id, after.id))),
      ),
    )
    .orderBy(desc(cr.createdAt), desc(cr.id))
    .limit(q.limit + 1);
  return toPage(rows, q.limit, (r) => r.created_at, toReport);
}

/**
 * GET /admin/reports/{rid}: one report with who made it and everything reported. For a question set also `snapshot`, its text when
 * it was reported, and `items`, its questions now (null once deleted).
 */
export async function getAdminReport(env: Env, reportId: string, actorId: string, meta: RequestMeta, skipAudit = false) {
  const [row] = await createDb(env.UNICOU_DB)
    .select({
      ...cols,
      body: discussionReplies.body,
      topic_title: discussionTopics.title,
      person_banned: person.isBanned,
      person_active: person.isActive,
      person_deleted: person.deletedAt,
      reporter_id: cr.reporterId,
      reporter_name: reporter.displayName,
      snapshot: cr.snapshot,
      items: questionSets.itemsJson,
    })
    .from(cr)
    .leftJoin(discussionReplies, and(eq(cr.kind, 'reply'), eq(discussionReplies.id, cr.targetId)))
    .leftJoin(discussionTopics, eq(discussionTopics.id, discussionReplies.topicId))
    .leftJoin(questionSets, and(eq(cr.kind, 'question_set'), eq(questionSets.id, cr.targetId)))
    .leftJoin(person, eq(person.id, personId))
    .leftJoin(courses, eq(courses.id, cr.courseId))
    .leftJoin(resolver, eq(resolver.id, cr.resolvedBy))
    .leftJoin(reporter, eq(reporter.id, cr.reporterId))
    .where(eq(cr.id, reportId))
    .limit(1);
  if (row === undefined) throw new AppError('common.errNotFound');
  if (!skipAudit) {
    await audit(env, {
      actorId,
      courseId: row.course_id,
      action: 'admin.report_view',
      targetType: 'report',
      targetId: reportId,
      details: { kind: row.kind },
      ...meta,
    });
  }
  return {
    ...toReport(row),
    reporter: { id: row.reporter_id, display_name: row.reporter_name },
    /** The account behind the content; null for a class question, whose author nobody is told, and once the account is gone. */
    person:
      row.person_id === null || row.person_name === null || row.person_deleted !== null
        ? null
        : {
            id: row.person_id,
            display_name: row.person_name,
            username: row.person_username,
            suspended: Boolean(row.person_banned) || !row.person_active,
          },
    topic_title: row.topic_title,
    snapshot: row.snapshot,
    items: row.items && normalizeSetItems(row.items),
  };
}

/**
 * DELETE /admin/reports/{rid}/share: turns off the link of a reported question set. Only a reported set can be reached, so an admin
 * cannot go through people's sets. Idempotent. Copies people saved stay, and the owner may share again (with a new link).
 */
export async function stopReportedShare(env: Env, reportId: string, actorId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [row] = await db
    .select({ set_id: questionSets.id, shared: sql<number>`${questionSets.shareToken} IS NOT NULL` })
    .from(cr)
    .innerJoin(questionSets, eq(questionSets.id, cr.targetId))
    .where(and(eq(cr.id, reportId), eq(cr.kind, 'question_set')))
    .limit(1);
  if (row === undefined) throw new AppError('common.errNotFound');
  if (!row.shared) return;
  await writeTogether(db, [
    db
      .update(questionSets)
      .set({ shareToken: null })
      .where(and(eq(questionSets.id, row.set_id), isNotNull(questionSets.shareToken))),
    auditInsert(db, {
      actorId,
      action: 'admin.question_set_unshare',
      targetType: 'question_set',
      targetId: row.set_id,
      details: { report_id: reportId },
      ...meta,
    }),
  ]);
}
