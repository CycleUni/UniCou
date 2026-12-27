/**
 * Course discussion board and private messages to the teacher (T-FBK-02, T-FBK-04, S-FBK-03; SDD §22.24).
 *
 * Topics: staff open a topic (title, body); every member replies while `replies_open` (staff always may). Replies are
 * listed oldest first with the author's name; staff also see the student number. Authors delete their own replies,
 * staff delete any. Deleting a topic hides it and its replies.
 *
 * Messages: one thread per student per course, between that student and the course's staff. Students write only while
 * the course's `messages_open` is on; staff may always reply. A thread "awaits a reply" while its last message is the
 * student's. No push (D-18).
 */
import { and, asc, desc, eq, exists, gte, inArray, isNotNull, isNull, lt, ne, or, sql } from 'drizzle-orm';
import {
  courseMembers,
  auditEvents,
  courseMessages,
  courses,
  createDb,
  type Database,
  discussionReplies,
  discussionTopics,
  userBlocks,
  users,
} from '../../db';
import { read } from '../../db/read';
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { assertCap, capCount, capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { isStaffOf } from '../courses/membership';
import { auditWhen, oneWrite, oneWriteRow, wrote } from '../courses/oneWrite';
import { discussionData, homeSpec, notifyContent, sized, toMembers } from '../live/liveClient';
import type { ContentTarget } from '../../durable-objects/live/protocol';
import { notify, recipientsStmt } from '../notify/inbox';

export interface Viewer {
  userId: string;
  staff: boolean;
}

const t = discussionTopics;
const r = discussionReplies;
const m = courseMessages;

const liveReplies = (topicId: typeof t.id) =>
  sql<number>`(SELECT COUNT(*) FROM ${r} WHERE ${r.topicId} = ${topicId} AND ${r.deletedAt} IS NULL)`;
const lastReplyAt = (topicId: typeof t.id) =>
  sql<number | null>`(SELECT MAX(${r.createdAt}) FROM ${r} WHERE ${r.topicId} = ${topicId} AND ${r.deletedAt} IS NULL)`;

const topicCols = {
  id: t.id,
  course_id: t.courseId,
  title: t.title,
  body: t.body,
  author_id: t.authorId,
  author_name: users.displayName,
  replies_open: t.repliesOpen,
  created_at: t.createdAt,
  updated_at: t.updatedAt,
  reply_count: liveReplies(t.id),
  last_reply_at: lastReplyAt(t.id),
};

interface TopicRow {
  id: string;
  course_id: string;
  title: string;
  body: string;
  author_id: string;
  author_name: string | null;
  replies_open: boolean;
  created_at: number;
  updated_at: number;
  reply_count: number;
  last_reply_at: number | null;
}

function topicJson(row: TopicRow) {
  return {
    id: row.id,
    course_id: row.course_id,
    title: row.title,
    body: row.body,
    author: { id: row.author_id, display_name: row.author_name ?? null },
    replies_open: row.replies_open,
    reply_count: row.reply_count,
    last_reply_at: row.last_reply_at,
    created_at: row.created_at,
    updated_at: row.updated_at,
    edited: row.updated_at > row.created_at,
  };
}
export type TopicJson = ReturnType<typeof topicJson>;

/** `topicCols` for RETURNING of an edit, whose row comes back through JSON (flags as 0 / 1). */
const returnedTopic = sql`id, course_id, title, body, author_id, replies_open, created_at, updated_at,
  (SELECT display_name FROM users WHERE id = discussion_topics.author_id) AS author_name,
  (SELECT COUNT(*) FROM discussion_replies r WHERE r.topic_id = discussion_topics.id AND r.deleted_at IS NULL) AS reply_count,
  (SELECT MAX(r.created_at) FROM discussion_replies r WHERE r.topic_id = discussion_topics.id AND r.deleted_at IS NULL) AS last_reply_at`;
type ReturnedTopic = Omit<TopicRow, 'replies_open'> & { replies_open: number };

// ── topics ──────────────────────────────────────────────
/** Newest first; cursor key = created_at. Rides the sign-in check: use the answer only after the course role was checked. */
export function topicsRead(db: Database, courseId: string, q: { cursor?: Cursor | undefined; limit: number }) {
  const page = db
    .select(topicCols)
    .from(t)
    .leftJoin(users, eq(users.id, t.authorId))
    .where(
      and(
        eq(t.courseId, courseId),
        isNull(t.deletedAt),
        q.cursor ? or(lt(t.createdAt, sql`${q.cursor.k}`), and(eq(t.createdAt, sql`${q.cursor.k}`), lt(t.id, q.cursor.id))) : undefined,
      ),
    )
    .orderBy(desc(t.createdAt), desc(t.id))
    .limit(q.limit + 1);
  return read([page], ([rows]): Page<TopicJson> => toPage(rows, q.limit, (x) => x.created_at, topicJson));
}

export async function createTopic(
  env: Env,
  courseId: string,
  actorId: string,
  input: { title: string; body: string },
  meta: RequestMeta,
): Promise<TopicJson> {
  const id = uuidv7();
  const at = now();
  const db = createDb(env.UNICOU_DB);
  const written = await oneWriteRow<{ author_name: string | null }>(
    db,
    [
      db.insert(t).values({
        id,
        courseId,
        title: input.title,
        body: input.body,
        authorId: actorId,
        createdAt: capped('topics', at, courseId),
        updatedAt: at,
      }),
      auditInsert(db, { actorId, courseId, action: 'discussion.create', targetType: 'discussion', targetId: id, ...meta }),
    ],
    sql`(SELECT display_name FROM users WHERE id = discussion_topics.author_id) AS author_name`,
  );
  const created = topicJson({
    id,
    course_id: courseId,
    title: input.title,
    body: input.body,
    author_id: actorId,
    author_name: written?.author_name ?? null,
    replies_open: true,
    created_at: at,
    updated_at: at,
    reply_count: 0,
    last_reply_at: null,
  });
  await notifyContent(
    env,
    courseId,
    'discussion.changed',
    toMembers(
      discussionData(
        courseId,
        'topic_create',
        { id, updated_at: at, title: input.title, by: created.author.display_name, author_id: actorId },
        { item: created },
      ),
    ),
  );
  return created;
}

export async function updateTopic(
  env: Env,
  id: string,
  courseId: string,
  actorId: string,
  input: { title?: string | undefined; body?: string | undefined; replies_open?: boolean | undefined },
  meta: RequestMeta,
): Promise<TopicJson> {
  const db = createDb(env.UNICOU_DB);
  const { title, body } = input;
  // Opening or closing replies is not an edit of the text: it leaves updated_at (and so `edited`) alone.
  const textChanged = or(title === undefined ? undefined : ne(t.title, title), body === undefined ? undefined : ne(t.body, body));
  const row = await oneWriteRow<ReturnedTopic>(
    db,
    [
      db
        .update(t)
        .set({
          title,
          body,
          repliesOpen: input.replies_open,
          ...(textChanged === undefined ? {} : { updatedAt: sql`CASE WHEN ${textChanged} THEN ${now()}::bigint ELSE ${t.updatedAt} END` }),
        })
        .where(and(eq(t.id, id), isNull(t.deletedAt))),
      auditWhen({ actorId, courseId, action: 'discussion.update', targetType: 'discussion', targetId: id, ...meta }, wrote(0)),
    ],
    returnedTopic,
  );
  if (row === undefined) throw new AppError('common.errNotFound');
  const updated = topicJson({ ...row, replies_open: row.replies_open !== 0 });
  await notifyContent(
    env,
    courseId,
    'discussion.changed',
    toMembers(discussionData(courseId, 'topic_update', { id, updated_at: updated.updated_at, title: updated.title }, { item: updated })),
  );
  return updated;
}

export async function deleteTopic(env: Env, id: string, courseId: string, actorId: string, meta: RequestMeta): Promise<void> {
  const at = now();
  const db = createDb(env.UNICOU_DB);
  const [gone] = await oneWrite(db, [
    db
      .update(t)
      .set({ deletedAt: at, updatedAt: at })
      .where(and(eq(t.id, id), isNull(t.deletedAt))),
    auditWhen({ actorId, courseId, action: 'discussion.delete', targetType: 'discussion', targetId: id, ...meta }, wrote(0)),
  ]);
  // Somebody else deleted it a moment ago, and told the course.
  if (gone === 0) return;
  await notifyContent(env, courseId, 'discussion.changed', toMembers(discussionData(courseId, 'topic_delete', { id, updated_at: at })));
}

/** A deletion can be put back for as long as an AI tool's change can (docs/11-mcp-server.md §8). */
const restorable = (deletedAt: typeof t.deletedAt | typeof r.deletedAt) =>
  and(isNotNull(deletedAt), gte(deletedAt, now() - POLICY.AI_CHANGE_RETENTION));

/** The course of a deleted topic that can still be put back, for the role check (which sees live topics only). */
export async function deletedTopicCourse(env: Env, id: string): Promise<string | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ course_id: t.courseId })
    .from(t)
    .where(and(eq(t.id, id), restorable(t.deletedAt)))
    .limit(1);
  return row?.course_id ?? null;
}

/** What a deleted topic was called; ask only after the role check through deletedTopicCourse. */
export async function deletedTopic(env: Env, id: string): Promise<{ title: string }> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ title: t.title })
    .from(t)
    .where(and(eq(t.id, id), restorable(t.deletedAt)))
    .limit(1);
  if (row === undefined) throw new AppError('common.errNotFound');
  return row;
}

export async function restoreTopic(env: Env, id: string, courseId: string, actorId: string, meta: RequestMeta): Promise<TopicJson> {
  const db = createDb(env.UNICOU_DB);
  const [have] = await db
    .select({ n: capCount('topics', courseId) })
    .from(courses)
    .where(eq(courses.id, courseId));
  assertCap('topics', have?.n ?? 0, 1);
  const row = await oneWriteRow<ReturnedTopic>(
    db,
    [
      db
        .update(t)
        .set({ deletedAt: null, updatedAt: now() })
        .where(and(eq(t.id, id), restorable(t.deletedAt))),
      auditWhen({ actorId, courseId, action: 'discussion.restore', targetType: 'discussion', targetId: id, ...meta }, wrote(0)),
    ],
    returnedTopic,
  );
  if (row === undefined) throw new AppError('common.errNotFound');
  const restored = topicJson({ ...row, replies_open: row.replies_open !== 0 });
  // To a page that dropped it, it is a new topic; nobody is notified again.
  await notifyContent(
    env,
    courseId,
    'discussion.changed',
    toMembers(
      discussionData(
        courseId,
        'topic_create',
        { id, updated_at: restored.updated_at, title: restored.title, by: restored.author.display_name, author_id: restored.author.id },
        { item: restored },
      ),
    ),
  );
  return restored;
}

// ── replies ─────────────────────────────────────────────
interface ReplyRow {
  id: string;
  body: string;
  created_at: number;
  author_id: string;
  author_name: string | null;
  author_role: string | null;
  student_no: string | null;
}

/** A reply as a live event carries it: the REST DTO without `mine`. Staff get the student number, classmates do not. */
function replyEventJson(row: ReplyRow, staff: boolean) {
  const { mine: _mine, ...rest } = replyJson(row, { userId: '', staff });
  return rest;
}

function replyJson(row: ReplyRow, viewer: Viewer) {
  const staffAuthor = row.author_role === 'owner' || row.author_role === 'ta';
  return {
    id: row.id,
    body: row.body,
    created_at: row.created_at,
    author: {
      id: row.author_id,
      display_name: row.author_name ?? null,
      staff: staffAuthor,
      // Student numbers are for the teachers: classmates see names only.
      ...(viewer.staff ? { student_no: staffAuthor ? null : row.student_no } : {}),
    },
    mine: row.author_id === viewer.userId,
  };
}
export type ReplyJson = ReturnType<typeof replyJson>;

/**
 * The topic with every reply, oldest first, in one statement that rides the sign-in check; the answer is made for one role once
 * that was checked. A member who blocked someone no longer sees that person's replies; staff see every reply, since they moderate
 * the course.
 */
export function topicRead(db: Database, id: string, userId: string) {
  const topic = db
    .select(topicCols)
    .from(t)
    .leftJoin(users, eq(users.id, t.authorId))
    .where(and(eq(t.id, id), isNull(t.deletedAt)))
    .limit(1);
  const blocked = db
    .select({ one: sql`1` })
    .from(userBlocks)
    .where(and(eq(userBlocks.blockerId, userId), eq(userBlocks.blockedId, r.authorId)));
  const replies = db
    .select({
      id: r.id,
      body: r.body,
      created_at: r.createdAt,
      author_id: r.authorId,
      author_name: users.displayName,
      author_role: courseMembers.courseRole,
      student_no: courseMembers.studentNo,
      blocked: sql<number>`${exists(blocked)}`,
    })
    .from(r)
    .innerJoin(t, eq(t.id, r.topicId))
    .leftJoin(users, eq(users.id, r.authorId))
    .leftJoin(courseMembers, and(eq(courseMembers.courseId, t.courseId), eq(courseMembers.userId, r.authorId)))
    .where(and(eq(r.topicId, id), isNull(t.deletedAt), isNull(r.deletedAt)))
    .orderBy(asc(r.createdAt), asc(r.id));
  return read([topic, replies], ([[row], rows]) => (staff: boolean): TopicJson & { replies: ReplyJson[] } => {
    if (row === undefined) throw new AppError('common.errNotFound');
    const shown = rows.filter((x) => staff || x.blocked === 0);
    return { ...topicJson(row), replies: shown.map((x) => replyJson(x, { userId, staff })) };
  });
}

/** What a reply needs of its topic, the writer as the reply shows them, and the topic's author for the inbox. Rides the sign-in check (POST …/replies). */
export function replyToRead(db: Database, topicId: string, userId: string) {
  const row = db
    .select({
      course_id: t.courseId,
      title: t.title,
      author_id: t.authorId,
      course_title: courses.title,
      replies_open: t.repliesOpen,
      my_name: users.displayName,
      my_role: courseMembers.courseRole,
      my_student_no: courseMembers.studentNo,
    })
    .from(t)
    .innerJoin(courses, eq(courses.id, t.courseId))
    .leftJoin(users, eq(users.id, userId))
    .leftJoin(courseMembers, and(eq(courseMembers.courseId, t.courseId), eq(courseMembers.userId, userId)))
    .where(and(eq(t.id, topicId), isNull(t.deletedAt)))
    .limit(1);
  const author = recipientsStmt(db, (id) => inArray(id, db.select({ id: t.authorId }).from(t).where(eq(t.id, topicId))));
  return read([row, author], ([[found], people]) => found && { ...found, author: people });
}

export async function addReply(
  env: Env,
  topicId: string,
  topic: ReturnType<ReturnType<typeof replyToRead>['of']>,
  viewer: Viewer,
  body: string,
): Promise<ReplyJson> {
  if (topic === undefined) throw new AppError('common.errNotFound');
  if (!topic.replies_open && !viewer.staff) throw new AppError('discuss.errClosed');
  const id = uuidv7();
  const at = now();
  await createDb(env.UNICOU_DB)
    .insert(r)
    .values({ id, topicId, authorId: viewer.userId, body, createdAt: capped('replies', at, topicId) });
  const row: ReplyRow = {
    id,
    body,
    created_at: at,
    author_id: viewer.userId,
    author_name: topic.my_name,
    author_role: topic.my_role,
    student_no: topic.my_student_no,
  };
  const base = { id: topicId, updated_at: row.created_at, reply_id: id, author_id: viewer.userId };
  const targets: ContentTarget[] = [
    { to: 'staff', data: discussionData(topic.course_id, 'reply_add', base, { replies: [replyEventJson(row, true)] }) },
    { to: 'students', data: discussionData(topic.course_id, 'reply_add', base, { replies: [replyEventJson(row, false)] }) },
  ];
  // Home hint: the topic's author and the people who replied before hear it outside the course (not every member).
  await notifyContent(env, topic.course_id, 'discussion.changed', targets, [
    homeSpec({
      kind: 'discussion',
      to: 'topic',
      op: 'create',
      id: topicId,
      title: topic.title,
      by: row.author_name,
      authorId: viewer.userId,
      userIds: [topic.author_id],
    }),
  ]);
  // Notification center (inbox only): the topic's author hears about a reply to their own post.
  if (topic.author_id !== viewer.userId)
    await notify(env, topic.author_id, {
      kind: 'discussion_reply',
      courseId: topic.course_id,
      refId: topicId,
      text: { template: 'discussion_reply', topic: topic.title, body },
      dedupeKey: `discussion_reply:${id}`,
      actorId: viewer.userId,
      courseTitle: topic.course_title,
      people: topic.author,
    });
  const reply = replyJson(row, viewer);
  return reply;
}

/** Authors remove their own replies; staff remove any. */
export async function deleteReply(
  env: Env,
  courseId: string,
  topicId: string,
  replyId: string,
  viewer: Viewer,
  meta: RequestMeta,
): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const reply = and(eq(r.id, replyId), eq(r.topicId, topicId), isNull(r.deletedAt));
  const [gone] = await oneWrite(db, [
    db
      .update(r)
      .set({ deletedAt: now() })
      .where(and(reply, viewer.staff ? undefined : eq(r.authorId, viewer.userId))),
    auditWhen(
      {
        actorId: viewer.userId,
        courseId,
        action: 'discussion.reply_delete',
        targetType: 'discussion_reply',
        targetId: replyId,
        ...meta,
      },
      wrote(0),
    ),
  ]);
  if (gone === 0) {
    const [row] = await db.select({ id: r.id }).from(r).where(reply).limit(1);
    throw new AppError(row === undefined ? 'common.errNotFound' : 'common.errForbidden');
  }
  await notifyContent(
    env,
    courseId,
    'discussion.changed',
    toMembers(discussionData(courseId, 'reply_delete', { id: topicId, reply_id: replyId })),
  );
}

/**
 * A deleted reply this person may put back, or a refusal. Staff put back any reply. An author puts back only one they deleted
 * themselves (the audit log says who), so that removing a post as a teacher cannot be undone by whoever wrote it.
 */
async function replyToRestore(db: Database, courseId: string, topicId: string, replyId: string, viewer: Viewer) {
  const [found] = await db
    .select({
      id: r.id,
      body: r.body,
      created_at: r.createdAt,
      author_id: r.authorId,
      author_name: users.displayName,
      author_role: courseMembers.courseRole,
      student_no: courseMembers.studentNo,
      have: capCount('replies', topicId),
    })
    .from(r)
    .innerJoin(t, and(eq(t.id, r.topicId), isNull(t.deletedAt)))
    .leftJoin(users, eq(users.id, r.authorId))
    .leftJoin(courseMembers, and(eq(courseMembers.courseId, t.courseId), eq(courseMembers.userId, r.authorId)))
    .where(and(eq(r.id, replyId), eq(r.topicId, topicId), restorable(r.deletedAt)))
    .limit(1);
  if (found === undefined) throw new AppError('common.errNotFound');
  if (!viewer.staff) {
    const [last] = await db
      .select({ actor: auditEvents.actorId })
      .from(auditEvents)
      .where(and(eq(auditEvents.courseId, courseId), eq(auditEvents.targetId, replyId), eq(auditEvents.action, 'discussion.reply_delete')))
      .orderBy(desc(auditEvents.createdAt), desc(auditEvents.id))
      .limit(1);
    if (found.author_id !== viewer.userId || last?.actor !== viewer.userId) throw new AppError('common.errForbidden');
  }
  return found;
}

/** What a deleted reply says and whose it is, for whoever may put it back; to anyone else it does not exist. */
export async function deletedReply(
  env: Env,
  courseId: string,
  topicId: string,
  replyId: string,
  viewer: Viewer,
): Promise<{ body: string; author_name: string | null }> {
  try {
    const { body, author_name } = await replyToRestore(createDb(env.UNICOU_DB), courseId, topicId, replyId, viewer);
    return { body, author_name };
  } catch (e) {
    throw e instanceof AppError && e.code === 'common.errForbidden' ? new AppError('common.errNotFound') : e;
  }
}

export async function restoreReply(
  env: Env,
  courseId: string,
  topicId: string,
  replyId: string,
  viewer: Viewer,
  meta: RequestMeta,
): Promise<ReplyJson> {
  const db = createDb(env.UNICOU_DB);
  const { have, ...row } = await replyToRestore(db, courseId, topicId, replyId, viewer);
  assertCap('replies', have, 1);
  const [back] = await oneWrite(db, [
    db
      .update(r)
      .set({ deletedAt: null })
      .where(and(eq(r.id, replyId), restorable(r.deletedAt))),
    auditWhen(
      {
        actorId: viewer.userId,
        courseId,
        action: 'discussion.reply_restore',
        targetType: 'discussion_reply',
        targetId: replyId,
        ...meta,
      },
      wrote(0),
    ),
  ]);
  if (back !== 0) {
    const base = { id: topicId, updated_at: now(), reply_id: replyId, author_id: row.author_id };
    // As a new reply to the pages that dropped it (student numbers for staff only); nobody is notified again.
    await notifyContent(env, courseId, 'discussion.changed', [
      { to: 'staff', data: discussionData(courseId, 'reply_add', base, { replies: [replyEventJson(row, true)] }) },
      { to: 'students', data: discussionData(courseId, 'reply_add', base, { replies: [replyEventJson(row, false)] }) },
    ]);
  }
  return replyJson(row, viewer);
}

// ── messages to the teacher ─────────────────────────────
const openStmt = (db: Database, courseId: string) =>
  db.select({ open: courses.messagesOpen }).from(courses).where(eq(courses.id, courseId)).limit(1);

export async function setMessagesOpen(
  env: Env,
  courseId: string,
  actorId: string,
  open: boolean,
  meta: RequestMeta,
): Promise<{ open: boolean }> {
  const db = createDb(env.UNICOU_DB);
  const [changed] = await oneWrite(db, [
    db
      .update(courses)
      .set({ messagesOpen: open })
      .where(and(eq(courses.id, courseId), ne(courses.messagesOpen, open))),
    auditWhen(
      {
        actorId,
        courseId,
        action: open ? 'messages.open' : 'messages.close',
        targetType: 'course',
        targetId: courseId,
        ...meta,
      },
      wrote(0),
    ),
  ]);
  if (changed !== 0) await notifyContent(env, courseId, 'message.open', toMembers({ course_id: courseId, open, updated_at: now() }));
  return { open };
}

/** A student of the course (active or since removed: their thread stays readable to staff). */
const studentStmt = (db: Database, courseId: string, studentId: string) =>
  db
    .select({ id: users.id, display_name: users.displayName, student_no: courseMembers.studentNo, seat_no: courseMembers.seatNo })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.userId, studentId), eq(courseMembers.courseRole, 'student')))
    .limit(1);

/** Staff: every thread of the course, the latest first, with its last message. Rides the sign-in check; read for staff only. */
export function threadsRead(db: Database, courseId: string, userId: string) {
  const latest = db
    .select({ id: sql<string>`MAX(${m.id})` })
    .from(m)
    .where(eq(m.courseId, courseId))
    .groupBy(m.studentId);
  const threads = db
    .select({
      student_id: m.studentId,
      display_name: users.displayName,
      student_no: courseMembers.studentNo,
      seat_no: courseMembers.seatNo,
      body: m.body,
      sender_id: m.senderId,
      created_at: m.createdAt,
      count: sql<number>`(SELECT COUNT(*) FROM ${m} AS c WHERE c.course_id = ${m.courseId} AND c.student_id = ${m.studentId})`,
    })
    .from(m)
    .leftJoin(users, eq(users.id, m.studentId))
    .leftJoin(courseMembers, and(eq(courseMembers.courseId, courseId), eq(courseMembers.userId, m.studentId)))
    .where(and(inArray(m.id, latest), isStaffOf(courseId, userId)))
    .orderBy(desc(m.createdAt), desc(m.id));
  return read([threads, openStmt(db, courseId)], ([rows, [course]]) => ({
    open: course?.open ?? false,
    threads: rows.map((x) => ({
      student: { id: x.student_id, display_name: x.display_name ?? null, student_no: x.student_no, seat_no: x.seat_no },
      last: { body: x.body, from_student: x.sender_id === x.student_id, created_at: x.created_at },
      count: x.count,
      awaiting_reply: x.sender_id === x.student_id,
    })),
  }));
}

/** One student's thread, oldest first. Students only read their own. Rides the sign-in check; the answer is made for the checked role. */
export function threadRead(db: Database, courseId: string, studentId: string, userId: string) {
  const thread = db
    .select({ id: m.id, body: m.body, created_at: m.createdAt, sender_id: m.senderId, sender_name: users.displayName })
    .from(m)
    .leftJoin(users, eq(users.id, m.senderId))
    .where(and(eq(m.courseId, courseId), eq(m.studentId, studentId), studentId === userId ? undefined : isStaffOf(courseId, userId)))
    .orderBy(asc(m.createdAt), asc(m.id));
  return read([studentStmt(db, courseId, studentId), thread, openStmt(db, courseId)], ([[student], rows, [course]]) => (staff: boolean) => {
    if (student === undefined || (!staff && studentId !== userId)) throw new AppError('common.errNotFound');
    return {
      open: course?.open ?? false,
      student: staff ? student : { id: student.id, display_name: student.display_name },
      messages: rows.map((x) => messageJson(x, studentId, { userId, staff })),
    };
  });
}

function messageJson(
  x: { id: string; body: string; created_at: number; sender_id: string; sender_name: string | null },
  studentId: string,
  viewer: Viewer,
) {
  return {
    id: x.id,
    body: x.body,
    created_at: x.created_at,
    from_student: x.sender_id === studentId,
    sender: { id: x.sender_id, display_name: x.sender_name ?? null },
    mine: x.sender_id === viewer.userId,
  };
}

/** What a new message needs: whether messages are open, the thread's student and the writer's name. Rides the sign-in check. */
export function messageToRead(db: Database, courseId: string, studentId: string, userId: string) {
  const me = db.select({ name: users.displayName }).from(users).where(eq(users.id, userId)).limit(1);
  return read([openStmt(db, courseId), studentStmt(db, courseId, studentId), me], ([[course], [student], [writer]]) => ({
    open: course?.open ?? false,
    student,
    name: writer?.name ?? null,
  }));
}

export async function sendMessage(
  env: Env,
  courseId: string,
  studentId: string,
  own: ReturnType<ReturnType<typeof messageToRead>['of']>,
  viewer: Viewer,
  body: string,
) {
  if (!viewer.staff) {
    if (studentId !== viewer.userId) throw new AppError('common.errNotFound');
    if (!own.open) throw new AppError('discuss.errMessagesClosed');
  }
  const { student: student0, name } = own;
  if (student0 === undefined) throw new AppError('common.errNotFound');
  const id = uuidv7();
  const at = now();
  await createDb(env.UNICOU_DB)
    .insert(m)
    .values({ id, courseId, studentId, senderId: viewer.userId, body, createdAt: capped('messages', at, courseId, { sub: studentId }) });
  // Only course staff and this student hear it: another student's socket is never named. No `mine`: each side computes it.
  const item = {
    id,
    body,
    created_at: at,
    from_student: viewer.userId === studentId,
    sender: { id: viewer.userId, display_name: name },
  };
  const base = { course_id: courseId, id, student_id: studentId, op: 'send', updated_at: at };
  const student = { id: studentId, display_name: student0.display_name, student_no: student0.student_no, seat_no: student0.seat_no };
  await notifyContent(
    env,
    courseId,
    'message.changed',
    [
      { to: 'staff', data: sized(base, { item, student }) },
      { to: `user:${studentId}`, data: sized(base, { item }) },
    ],
    // Home hint: the student's own thread hears the teacher, the course's staff hear the student; nobody else.
    [
      homeSpec({
        kind: 'message',
        to: viewer.userId === studentId ? 'staff' : 'users',
        op: 'create',
        id,
        by: name,
        authorId: viewer.userId,
        studentId,
        userIds: [studentId],
      }),
    ],
  );
  return messageJson({ id, body, created_at: at, sender_id: viewer.userId, sender_name: name }, studentId, viewer);
}
