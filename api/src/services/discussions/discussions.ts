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
import { and, asc, desc, eq, inArray, isNull, lt, notExists, or, sql } from 'drizzle-orm';
import {
  courseMembers,
  courseMessages,
  courses,
  createDb,
  discussionReplies,
  discussionTopics,
  userBlocks,
  users,
  runBatch,
} from '../../db';
import type { Env } from '../../env';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { discussionData, homeSpec, notifyContent, sized, toMembers } from '../live/liveClient';
import type { ContentTarget } from '../../durable-objects/live/protocol';
import { notify } from '../notify/inbox';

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

async function topicRow(env: Env, id: string): Promise<TopicRow> {
  const [row] = await createDb(env.UNICOU_DB)
    .select(topicCols)
    .from(t)
    .leftJoin(users, eq(users.id, t.authorId))
    .where(and(eq(t.id, id), isNull(t.deletedAt)))
    .limit(1);
  if (!row) throw new AppError('common.errNotFound');
  return row;
}

export async function topicCourseId(env: Env, id: string): Promise<string | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ course_id: t.courseId })
    .from(t)
    .where(and(eq(t.id, id), isNull(t.deletedAt)))
    .limit(1);
  return row?.course_id ?? null;
}

// ── topics ──────────────────────────────────────────────
/** Newest first; cursor key = created_at. */
export async function listTopics(env: Env, courseId: string, q: { cursor?: Cursor | undefined; limit: number }): Promise<Page<TopicJson>> {
  const rows = await createDb(env.UNICOU_DB)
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
  return toPage(rows, q.limit, (x) => x.created_at, topicJson);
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
  await runBatch(db, [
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
  ]);
  const created = topicJson(await topicRow(env, id));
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
  actorId: string,
  input: { title?: string | undefined; body?: string | undefined; replies_open?: boolean | undefined },
  meta: RequestMeta,
): Promise<TopicJson> {
  const row = await topicRow(env, id);
  const db = createDb(env.UNICOU_DB);
  // Opening or closing replies is not an edit of the text: it leaves updated_at (and so `edited`) alone.
  const textChanged = (input.title !== undefined && input.title !== row.title) || (input.body !== undefined && input.body !== row.body);
  await runBatch(db, [
    db
      .update(t)
      .set({ title: input.title, body: input.body, repliesOpen: input.replies_open, ...(textChanged ? { updatedAt: now() } : {}) })
      .where(and(eq(t.id, id), isNull(t.deletedAt))),
    auditInsert(db, { actorId, courseId: row.course_id, action: 'discussion.update', targetType: 'discussion', targetId: id, ...meta }),
  ]);
  const updated = topicJson(await topicRow(env, id));
  await notifyContent(
    env,
    row.course_id,
    'discussion.changed',
    toMembers(
      discussionData(row.course_id, 'topic_update', { id, updated_at: updated.updated_at, title: updated.title }, { item: updated }),
    ),
  );
  return updated;
}

export async function deleteTopic(env: Env, id: string, actorId: string, meta: RequestMeta): Promise<void> {
  const row = await topicRow(env, id);
  const at = now();
  const db = createDb(env.UNICOU_DB);
  await runBatch(db, [
    db
      .update(t)
      .set({ deletedAt: at, updatedAt: at })
      .where(and(eq(t.id, id), isNull(t.deletedAt))),
    auditInsert(db, { actorId, courseId: row.course_id, action: 'discussion.delete', targetType: 'discussion', targetId: id, ...meta }),
  ]);
  await notifyContent(
    env,
    row.course_id,
    'discussion.changed',
    toMembers(discussionData(row.course_id, 'topic_delete', { id, updated_at: at })),
  );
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
 * A member who blocked someone no longer sees that person's replies; staff see every reply, since they moderate
 * the course.
 */
async function replyRows(env: Env, topic: TopicRow, viewer: Viewer, only?: string): Promise<ReplyRow[]> {
  const db = createDb(env.UNICOU_DB);
  const notBlocked = viewer.staff
    ? undefined
    : notExists(
        db
          .select({ one: sql`1` })
          .from(userBlocks)
          .where(and(eq(userBlocks.blockerId, viewer.userId), eq(userBlocks.blockedId, r.authorId))),
      );
  const rows = await db
    .select({
      id: r.id,
      body: r.body,
      created_at: r.createdAt,
      author_id: r.authorId,
      author_name: users.displayName,
      author_role: courseMembers.courseRole,
      student_no: courseMembers.studentNo,
    })
    .from(r)
    .leftJoin(users, eq(users.id, r.authorId))
    .leftJoin(courseMembers, and(eq(courseMembers.courseId, topic.course_id), eq(courseMembers.userId, r.authorId)))
    .where(and(eq(r.topicId, topic.id), isNull(r.deletedAt), only === undefined ? undefined : eq(r.id, only), notBlocked))
    .orderBy(asc(r.createdAt), asc(r.id));
  return rows;
}

async function repliesOf(env: Env, topic: TopicRow, viewer: Viewer, only?: string): Promise<ReplyJson[]> {
  return (await replyRows(env, topic, viewer, only)).map((x) => replyJson(x, viewer));
}

/** The topic with every reply, oldest first. */
export async function getTopic(env: Env, id: string, viewer: Viewer): Promise<TopicJson & { replies: ReplyJson[] }> {
  const topic = await topicRow(env, id);
  return { ...topicJson(topic), replies: await repliesOf(env, topic, viewer) };
}

export async function addReply(env: Env, topicId: string, viewer: Viewer, body: string): Promise<ReplyJson> {
  const topic = await topicRow(env, topicId);
  if (!topic.replies_open && !viewer.staff) throw new AppError('discuss.errClosed');
  const id = uuidv7();
  await createDb(env.UNICOU_DB)
    .insert(r)
    .values({ id, topicId, authorId: viewer.userId, body, createdAt: capped('replies', now(), topicId) });
  const [row] = await replyRows(env, topic, viewer, id);
  if (!row) throw new AppError('common.errNotFound');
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
    });
  const reply = replyJson(row, viewer);
  return reply;
}

/** Authors remove their own replies; staff remove any. */
export async function deleteReply(env: Env, courseId: string, topicId: string, replyId: string, viewer: Viewer): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [row] = await db
    .select({ author_id: r.authorId })
    .from(r)
    .where(and(eq(r.id, replyId), eq(r.topicId, topicId), isNull(r.deletedAt)))
    .limit(1);
  if (!row) throw new AppError('common.errNotFound');
  if (row.author_id !== viewer.userId && !viewer.staff) throw new AppError('common.errForbidden');
  await db.update(r).set({ deletedAt: now() }).where(eq(r.id, replyId));
  await notifyContent(
    env,
    courseId,
    'discussion.changed',
    toMembers(discussionData(courseId, 'reply_delete', { id: topicId, reply_id: replyId })),
  );
}

// ── messages to the teacher ─────────────────────────────
async function messagesOpen(env: Env, courseId: string): Promise<boolean> {
  const [row] = await createDb(env.UNICOU_DB).select({ open: courses.messagesOpen }).from(courses).where(eq(courses.id, courseId)).limit(1);
  return row?.open ?? false;
}

export async function setMessagesOpen(
  env: Env,
  courseId: string,
  actorId: string,
  open: boolean,
  meta: RequestMeta,
): Promise<{ open: boolean }> {
  const db = createDb(env.UNICOU_DB);
  await runBatch(db, [
    db.update(courses).set({ messagesOpen: open }).where(eq(courses.id, courseId)),
    auditInsert(db, {
      actorId,
      courseId,
      action: open ? 'messages.open' : 'messages.close',
      targetType: 'course',
      targetId: courseId,
      ...meta,
    }),
  ]);
  await notifyContent(env, courseId, 'message.open', toMembers({ course_id: courseId, open, updated_at: now() }));
  return { open };
}

/** A student of the course (active or since removed: their thread stays readable to staff), or 404. */
async function studentOf(env: Env, courseId: string, studentId: string) {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ id: users.id, display_name: users.displayName, student_no: courseMembers.studentNo, seat_no: courseMembers.seatNo })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.userId, studentId), eq(courseMembers.courseRole, 'student')))
    .limit(1);
  if (!row) throw new AppError('common.errNotFound');
  return row;
}

/** Staff: every thread of the course, the latest first, with its last message. */
export async function listThreads(env: Env, courseId: string) {
  const db = createDb(env.UNICOU_DB);
  const latest = db
    .select({ id: sql<string>`MAX(${m.id})` })
    .from(m)
    .where(eq(m.courseId, courseId))
    .groupBy(m.studentId);
  const rows = await db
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
    .where(inArray(m.id, latest))
    .orderBy(desc(m.createdAt), desc(m.id));
  return {
    open: await messagesOpen(env, courseId),
    threads: rows.map((x) => ({
      student: { id: x.student_id, display_name: x.display_name ?? null, student_no: x.student_no, seat_no: x.seat_no },
      last: { body: x.body, from_student: x.sender_id === x.student_id, created_at: x.created_at },
      count: x.count,
      awaiting_reply: x.sender_id === x.student_id,
    })),
  };
}

/** One student's thread, oldest first. Students only read their own. */
export async function getThread(env: Env, courseId: string, studentId: string, viewer: Viewer) {
  if (!viewer.staff && studentId !== viewer.userId) throw new AppError('common.errNotFound');
  const student = await studentOf(env, courseId, studentId);
  const rows = await createDb(env.UNICOU_DB)
    .select({ id: m.id, body: m.body, created_at: m.createdAt, sender_id: m.senderId, sender_name: users.displayName })
    .from(m)
    .leftJoin(users, eq(users.id, m.senderId))
    .where(and(eq(m.courseId, courseId), eq(m.studentId, studentId)))
    .orderBy(asc(m.createdAt), asc(m.id));
  return {
    open: await messagesOpen(env, courseId),
    student: viewer.staff ? student : { id: student.id, display_name: student.display_name },
    messages: rows.map((x) => messageJson(x, studentId, viewer)),
  };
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

export async function sendMessage(env: Env, courseId: string, studentId: string, viewer: Viewer, body: string) {
  if (!viewer.staff) {
    if (studentId !== viewer.userId) throw new AppError('common.errNotFound');
    if (!(await messagesOpen(env, courseId))) throw new AppError('discuss.errMessagesClosed');
  }
  const student0 = await studentOf(env, courseId, studentId);
  const id = uuidv7();
  const at = now();
  const db = createDb(env.UNICOU_DB);
  await db
    .insert(m)
    .values({ id, courseId, studentId, senderId: viewer.userId, body, createdAt: capped('messages', at, courseId, { sub: studentId }) });
  const [me] = await db.select({ name: users.displayName }).from(users).where(eq(users.id, viewer.userId)).limit(1);
  // Only course staff and this student hear it: another student's socket is never named. No `mine`: each side computes it.
  const item = {
    id,
    body,
    created_at: at,
    from_student: viewer.userId === studentId,
    sender: { id: viewer.userId, display_name: me?.name ?? null },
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
        by: me?.name,
        authorId: viewer.userId,
        studentId,
        userIds: [studentId],
      }),
    ],
  );
  return messageJson({ id, body, created_at: at, sender_id: viewer.userId, sender_name: me?.name ?? null }, studentId, viewer);
}
