/**
 * Course announcements (T-FBK-01, S-FBK-01, C-FBK-01; SDD §8.3, §9.2, §13).
 * Staff post a title, body and up to ANNOUNCEMENT_ATTACH_MAX attachments (committed `announcement`
 * uploads of the same course, each attached to one announcement only). Posting enqueues a push to the
 * course's students (D-18). Every member sees `is_read`; reading is explicit (PUT …/read), and the
 * list carries the viewer's unread count. Attachments removed by an edit, or belonging to a deleted
 * announcement, become `orphaned` and the cleanup cron deletes them.
 */
import { and, desc, eq, exists, gte, inArray, isNotNull, isNull, lt, ne, notExists, or, sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { announcementReads, announcements, attachments, createDb, type Database, files, firstRow, raw, users, runBatch } from '../../db';
import { read, type Read } from '../../db/read';
import type { Env } from '../../env';
import { cachedRevision } from '../../lib/cache';
import { sha256Hex } from '../../lib/crypto';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { assertCap, capCount, capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { limiterStub, limitsDisabled } from '../../middleware/rateLimit';
import { inList, jsonIndex, jsonRows, jsonValue, notInList, outer } from '../../lib/sql';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { auditWhen, oneWriteRow, wrote } from '../courses/oneWrite';
import { announcementData, homeSpec, notifyContent, toMembers } from '../live/liveClient';
import { enqueuePush } from '../notify/push';
import { notifyCourseStudents } from '../notify/inbox';

interface AnnouncementRow {
  id: string;
  course_id: string;
  title: string;
  body: string;
  author_id: string;
  rev: number;
  published_at: number;
  updated_at: number;
}

export interface AttachmentJson {
  file_id: string;
  name: string | null;
  content_type: string;
  size_bytes: number;
}

/** Everything but what the class shares through the Cache API (`contentOf`): small, and current on every read. */
const headCols = {
  id: announcements.id,
  course_id: announcements.courseId,
  title: announcements.title,
  author_id: announcements.authorId,
  rev: announcements.rev,
  published_at: announcements.publishedAt,
  updated_at: announcements.updatedAt,
};
/** `EXISTS (…read by userId)` as 0/1 (not a boolean column, so it stays a number as in raw SQL). */
function isReadOf(db: Database, announcementId: SQL | typeof announcements.id, userId: string) {
  const r = announcementReads;
  return sql<number>`${exists(
    db
      .select({ one: sql`1` })
      .from(r)
      .where(and(eq(r.announcementId, announcementId), eq(r.userId, userId))),
  )}`;
}

function unreadOf(db: Database, userId: string) {
  const r = announcementReads;
  return notExists(
    db
      .select({ one: sql`1` })
      .from(r)
      .where(and(eq(r.announcementId, announcements.id), eq(r.userId, userId))),
  );
}

function attachmentsStmt(db: Database, ids: readonly string[]) {
  return db
    .select({
      owner_id: attachments.ownerId,
      file_id: files.id,
      name: files.originalName,
      content_type: files.contentType,
      size_bytes: files.sizeBytes,
    })
    .from(attachments)
    .innerJoin(files, eq(files.id, attachments.fileId))
    .where(and(eq(attachments.ownerType, 'announcement'), inList(attachments.ownerId, ids)))
    .orderBy(attachments.sort);
}

interface Content {
  body: string;
  attachments: AttachmentJson[];
}
const CONTENT_TTL_S = 3600;

/**
 * Bodies and attachments of `heads`, by id: the bulk of an announcement, the same for every member of the course, so a
 * class reads it from the database once per edit and data center (SDD §22.77). The key is the ids and revisions the
 * caller has just read (after its authorisation), so an edit or a delete shows at once and nothing has to be invalidated.
 * Nothing of a viewer's own or of a role's is in it: not is_read, not `rev`, no names.
 */
async function contentOf(env: Env, heads: readonly { id: string; course_id: string; rev: number }[]): Promise<Record<string, Content>> {
  const [first] = heads;
  if (first === undefined) return {};
  const key = await sha256Hex(heads.map((h) => `${h.id}.${h.rev}`).join());
  const read = async () => {
    const db = createDb(env.UNICOU_DB);
    const ids = heads.map((h) => h.id);
    const [rows, files] = await runBatch(db, [
      db
        .select({ id: announcements.id, rev: announcements.rev, body: announcements.body })
        .from(announcements)
        .where(inList(announcements.id, ids)),
      attachmentsStmt(db, ids),
    ]);
    const content: Record<string, Content> = Object.fromEntries(rows.map((r) => [r.id, { body: r.body, attachments: [] }]));
    for (const { owner_id, ...a } of files) content[owner_id]?.attachments.push(a);
    // Edited since the caller read the revisions: newer than the key says, so it is shown but not kept.
    const revs = new Map(rows.map((r) => [r.id, r.rev]));
    return { content, current: heads.every((h) => revs.get(h.id) === h.rev) };
  };
  let edited: Record<string, Content> | undefined;
  const kept = await cachedRevision(`announcements:${first.course_id}`, key, CONTENT_TTL_S, async () => {
    const { content, current } = await read();
    if (current) return content;
    edited = content;
    return null;
  });
  return kept ?? edited ?? {};
}

type Head = Omit<AnnouncementRow, 'body'> & { author_name: string | null; is_read: number };

const withContent = (a: Head, content: Record<string, Content>, staff: boolean): AnnouncementJson => {
  const own = content[a.id];
  return toJson({ ...a, body: own?.body ?? '' }, own?.attachments ?? [], staff);
};

function toJson(
  a: AnnouncementRow & { author_name?: string | null; is_read?: number | null },
  attachments: AttachmentJson[],
  staff: boolean,
) {
  return {
    id: a.id,
    course_id: a.course_id,
    title: a.title,
    body: a.body,
    author: { id: a.author_id, display_name: a.author_name ?? null },
    published_at: a.published_at,
    updated_at: a.updated_at,
    edited: a.updated_at > a.published_at,
    is_read: a.is_read === 1,
    attachments,
    ...(staff ? { rev: a.rev } : {}),
  };
}
export type AnnouncementJson = ReturnType<typeof toJson>;

/**
 * The announcement as a live event carries it: the REST DTO without what is the viewer's own (`is_read`). Attachments are
 * id / name / type / size only (no URL: that is asked for when one is opened). `rev` stays for everyone (ordering).
 */
function eventItem(a: AnnouncementJson): Record<string, unknown> {
  const { is_read: _read, ...rest } = a;
  return rest;
}

/** For RETURNING of a write to `announcements`: the author's name, and the attachments as they were before the statement. */
const authorName = sql`(SELECT display_name FROM users WHERE id = announcements.author_id) AS author_name`;
const attachedBefore = sql`(SELECT COALESCE(json_agg(json_build_object('file_id', f.id, 'name', f.original_name, 'content_type', f.content_type,
    'size_bytes', f.size_bytes) ORDER BY t.sort), '[]') FROM attachments t JOIN files f ON f.id = t.file_id
  WHERE t.owner_type = 'announcement' AND t.owner_id = announcements.id) AS attachments`;

/**
 * The files of a new attachment set, in its order. They must be committed `announcement` uploads of this course and not attached to
 * another announcement (`id` is the one being written). Undefined: the request does not touch the attachments.
 */
async function filesToAttach(
  db: Database,
  courseId: string,
  id: string,
  fileIds: string[] | undefined,
): Promise<AttachmentJson[] | undefined> {
  if (fileIds === undefined) return undefined;
  const unique = [...new Set(fileIds)];
  if (unique.length === 0) return [];
  const rows = await db
    .select({ file_id: files.id, name: files.originalName, content_type: files.contentType, size_bytes: files.sizeBytes })
    .from(files)
    .where(
      and(
        inList(files.id, unique),
        eq(files.courseId, courseId),
        eq(files.purpose, 'announcement'),
        eq(files.status, 'committed'),
        notExists(
          db
            .select({ one: sql`1` })
            .from(attachments)
            .where(
              and(
                eq(attachments.fileId, files.id),
                // NOT (owner_type = 'announcement' AND owner_id = id); both columns are NOT NULL.
                or(ne(attachments.ownerType, 'announcement'), ne(attachments.ownerId, id)),
              ),
            ),
        ),
      ),
    );
  const byId = new Map(rows.map((r) => [r.file_id, r]));
  const found = unique.flatMap((x) => byId.get(x) ?? []);
  if (found.length !== unique.length) throw new AppError('announce.errFileInvalid');
  return found;
}

/**
 * Writes making `list` the attachments of announcement `id`, for `oneWrite` after the announcement's own write: they apply only when that
 * one hit (`wrote(0)`), so a lost optimistic-lock race leaves the attachments untouched. Files dropped from the set become `orphaned`.
 * Rows that stay are updated, never deleted and inserted again: the parts of one statement run in no fixed order.
 */
function attachmentWrites(db: Database, id: string, list: AttachmentJson[] | undefined, isNew = false): SQLWrapper[] {
  if (list === undefined) return [];
  const keep = list.map((f) => f.file_id);
  const dropped = and(
    eq(attachments.ownerType, 'announcement'),
    eq(attachments.ownerId, id),
    notInList(attachments.fileId, keep),
    wrote(0),
  );
  return [
    ...(isNew
      ? []
      : [
          db
            .update(files)
            .set({ status: 'orphaned' })
            .where(
              and(
                eq(files.status, 'committed'),
                inArray(files.id, db.select({ file_id: attachments.fileId }).from(attachments).where(dropped)),
              ),
            ),
          db.delete(attachments).where(dropped),
        ]),
    ...(keep.length > 0
      ? [
          // insert().select(sql) lists every column in table order: owner_type, owner_id, file_id, sort.
          db
            .insert(attachments)
            .select(
              sql`SELECT 'announcement', ${id}, ${jsonValue()}, CAST(${jsonIndex()} AS BIGINT) FROM ${jsonRows(JSON.stringify(keep))} WHERE ${wrote(0)}`,
            )
            .onConflictDoUpdate({
              target: [attachments.ownerType, attachments.ownerId, attachments.fileId],
              set: { sort: sql`excluded.sort` },
            }),
        ]
      : []),
  ];
}

/**
 * Whether this announcement notifies the class by push. It is always stored and listed; only the fan-out is limited:
 * the same title and body posted again within ANNOUNCEMENT_PUSH_DEDUPE_MS does not push twice, and a course gets at
 * most ANNOUNCEMENT_PUSH_PER_HOUR push-notifying announcements per hour (a fan-out is one message per member).
 */
async function mayPush(env: Env, courseId: string, postedBefore: boolean): Promise<boolean> {
  if (postedBefore) return false;
  if (limitsDisabled(env)) return true;
  const budget = POLICY.ANNOUNCEMENT_PUSH_LIMIT;
  const state = await limiterStub(env, `announce-push:${courseId}`).hit(budget.limit, budget.windowMs, Date.now());
  return state.allowed;
}

// ── staff ───────────────────────────────────────────────
export async function createAnnouncement(
  env: Env,
  courseId: string,
  actorId: string,
  input: { title: string; body: string; attachment_ids?: string[] | undefined },
  meta: RequestMeta,
): Promise<AnnouncementJson> {
  const id = uuidv7();
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const attached = await filesToAttach(db, courseId, id, input.attachment_ids);
  const written = await oneWriteRow<{ author_name: string | null; posted_before: boolean }>(
    db,
    [
      db.insert(announcements).values({
        id,
        courseId,
        title: input.title,
        body: input.body,
        authorId: actorId,
        publishedAt: capped('announcements', t, courseId),
        updatedAt: t,
      }),
      ...attachmentWrites(db, id, attached, true),
      // The author has read their own announcement.
      db.insert(announcementReads).values({ announcementId: id, userId: actorId, readAt: t }),
      auditInsert(db, { actorId, courseId, action: 'announcement.create', targetType: 'announcement', targetId: id, ...meta }),
    ],
    // The statement reads the rows from before it, so the new one is not its own duplicate.
    sql`${authorName}, EXISTS (SELECT 1 FROM announcements d WHERE d.course_id = ${courseId} AND d.title = ${input.title}
          AND d.body = ${input.body} AND d.published_at > ${t - POLICY.ANNOUNCEMENT_PUSH_DEDUPE_MS}) AS posted_before`,
  );
  if (written === undefined) throw new AppError('common.errInternal');
  if (await mayPush(env, courseId, written.posted_before)) {
    await enqueuePush(env, { event: 'announcement', course_id: courseId, ref_id: id, actor_id: actorId });
  }
  // Notification center: every student gets the inbox row; the fan-out above stays the push path (no double push).
  await notifyCourseStudents(env, courseId, {
    kind: 'announcement',
    refId: id,
    text: { template: 'announcement', title: input.title, body: input.body || null },
    dedupeKey: `announcement:${id}`,
    push: false,
    actorId,
  });
  const created = toJson(
    {
      id,
      course_id: courseId,
      title: input.title,
      body: input.body,
      author_id: actorId,
      author_name: written.author_name,
      rev: 0,
      published_at: t,
      updated_at: t,
      is_read: 1,
    },
    attached ?? [],
    true,
  );
  await notifyContent(
    env,
    courseId,
    'announcement.changed',
    toMembers(
      announcementData(
        courseId,
        'create',
        { id, rev: created.rev ?? 0, updated_at: t, title: input.title, by: created.author.display_name, author_id: actorId },
        eventItem(created),
      ),
    ),
    // A new announcement is news for every member outside the course socket (an edit or a delete is not: they read it on open).
    [
      homeSpec({
        kind: 'announcement',
        to: 'members',
        op: 'create',
        id,
        title: input.title,
        by: created.author.display_name,
        authorId: actorId,
        publishedAt: t,
      }),
    ],
  );
  return created;
}

export async function updateAnnouncement(
  env: Env,
  id: string,
  courseId: string,
  actorId: string,
  input: { rev: number; title?: string | undefined; body?: string | undefined; attachment_ids?: string[] | undefined },
  meta: RequestMeta,
): Promise<AnnouncementJson> {
  const db = createDb(env.UNICOU_DB);
  const attached = await filesToAttach(db, courseId, id, input.attachment_ids);
  const row = await oneWriteRow<AnnouncementRow & { author_name: string | null; is_read: number; attachments: AttachmentJson[] }>(
    db,
    [
      // Undefined fields are left out of SET (= keep).
      db
        .update(announcements)
        .set({ title: input.title, body: input.body, rev: sql`${announcements.rev} + 1`, updatedAt: now() })
        .where(and(eq(announcements.id, id), eq(announcements.rev, input.rev), isNull(announcements.deletedAt))),
      ...attachmentWrites(db, id, attached),
      auditWhen({ actorId, courseId, action: 'announcement.update', targetType: 'announcement', targetId: id, ...meta }, wrote(0)),
    ],
    sql`id, course_id, title, body, author_id, rev, published_at, updated_at, ${authorName}, ${attachedBefore},
        (SELECT COUNT(*) FROM announcement_reads r WHERE r.announcement_id = announcements.id AND r.user_id = ${actorId}) AS is_read`,
  );
  if (row === undefined) {
    const current = await db
      .select({ rev: announcements.rev })
      .from(announcements)
      .where(and(eq(announcements.id, id), isNull(announcements.deletedAt)))
      .limit(1)
      .then(firstRow);
    if (current === undefined) throw new AppError('common.errNotFound');
    throw new AppError('common.errConflict', { extra: { current_rev: current.rev } });
  }
  const updated = toJson(row, attached ?? row.attachments, true);
  await notifyContent(
    env,
    courseId,
    'announcement.changed',
    toMembers(
      announcementData(
        courseId,
        'update',
        {
          id,
          rev: updated.rev ?? input.rev + 1,
          updated_at: updated.updated_at,
          title: updated.title,
          by: updated.author.display_name,
          author_id: updated.author.id,
        },
        eventItem(updated),
      ),
    ),
  );
  return updated;
}

export async function deleteAnnouncement(env: Env, id: string, courseId: string, actorId: string, meta: RequestMeta): Promise<void> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const mine = and(eq(attachments.ownerType, 'announcement'), eq(attachments.ownerId, id));
  const gone = await oneWriteRow<{ rev: number }>(
    db,
    [
      db
        .update(announcements)
        .set({ deletedAt: t, updatedAt: t })
        .where(and(eq(announcements.id, id), isNull(announcements.deletedAt))),
      db
        .update(files)
        .set({ status: 'orphaned' })
        .where(
          and(eq(files.status, 'committed'), inArray(files.id, db.select({ file_id: attachments.fileId }).from(attachments).where(mine))),
        ),
      db.delete(attachments).where(mine),
      db.delete(announcementReads).where(eq(announcementReads.announcementId, id)),
      auditWhen({ actorId, courseId, action: 'announcement.delete', targetType: 'announcement', targetId: id, ...meta }, wrote(0)),
    ],
    sql`rev`,
    // An edit under way may be adding a file: waiting for it first, the statement sees that file and orphans it too.
    { first: raw(sql`SELECT 1 FROM announcements WHERE id = ${id} FOR UPDATE`) },
  );
  // Somebody else deleted it a moment ago, and told the course.
  if (gone === undefined) return;
  await notifyContent(
    env,
    courseId,
    'announcement.changed',
    toMembers(announcementData(courseId, 'delete', { id, rev: gone.rev + 1, updated_at: t })),
  );
}

/** A deletion can be put back for as long as an AI tool's change can (docs/11-mcp-server.md §8). */
const restorable = () => and(isNotNull(announcements.deletedAt), gte(announcements.deletedAt, now() - POLICY.AI_CHANGE_RETENTION));

/** The course of a deleted announcement that can still be put back, for the role check (which sees live ones only). */
export async function deletedAnnouncementCourse(env: Env, id: string): Promise<string | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ course_id: announcements.courseId })
    .from(announcements)
    .where(and(eq(announcements.id, id), restorable()))
    .limit(1);
  return row?.course_id ?? null;
}

/** What a deleted announcement was called; ask only after the role check through deletedAnnouncementCourse. */
export async function deletedAnnouncement(env: Env, id: string): Promise<{ title: string }> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ title: announcements.title })
    .from(announcements)
    .where(and(eq(announcements.id, id), restorable()))
    .limit(1);
  if (row === undefined) throw new AppError('common.errNotFound');
  return row;
}

/** Title and text come back. Attachments and read marks went with the deletion; nobody is notified again. */
export async function restoreAnnouncement(
  env: Env,
  id: string,
  courseId: string,
  actorId: string,
  meta: RequestMeta,
): Promise<AnnouncementJson> {
  const db = createDb(env.UNICOU_DB);
  const [have] = await db
    .select({ n: capCount('announcements', courseId) })
    .from(announcements)
    .where(eq(announcements.id, id));
  assertCap('announcements', have?.n ?? 0, 1);
  const row = await oneWriteRow<AnnouncementRow & { author_name: string | null }>(
    db,
    [
      db
        .update(announcements)
        // Past the revision the deletion was announced with.
        .set({ deletedAt: null, rev: sql`${announcements.rev} + 2`, updatedAt: now() })
        .where(and(eq(announcements.id, id), restorable())),
      auditWhen({ actorId, courseId, action: 'announcement.restore', targetType: 'announcement', targetId: id, ...meta }, wrote(0)),
    ],
    sql`id, course_id, title, body, author_id, rev, published_at, updated_at, ${authorName}`,
  );
  if (row === undefined) throw new AppError('common.errNotFound');
  const restored = toJson(row, [], true);
  await notifyContent(
    env,
    courseId,
    'announcement.changed',
    toMembers(
      announcementData(
        courseId,
        'create',
        {
          id,
          rev: row.rev,
          updated_at: row.updated_at,
          title: row.title,
          by: restored.author.display_name,
          author_id: row.author_id,
        },
        eventItem(restored),
      ),
    ),
  );
  return restored;
}

// ── members ─────────────────────────────────────────────
/**
 * One page of a course's announcements without the bodies, and the viewer's unread count. Newest first; cursor key =
 * published_at. Rides the sign-in check (routes/announcements.ts): use the answer only after the course role was checked.
 */
export function announcementHeadsRead(
  db: Database,
  courseId: string,
  userId: string,
  q: { cursor?: Cursor | undefined; limit: number },
): Read<{ heads: Head[]; unread: number }> {
  const n = announcements;
  const heads = db
    .select({ ...headCols, author_name: users.displayName, is_read: isReadOf(db, n.id, userId) })
    .from(n)
    .leftJoin(users, eq(users.id, n.authorId))
    .where(
      and(
        eq(n.courseId, courseId),
        isNull(n.deletedAt),
        q.cursor ? or(lt(n.publishedAt, sql`${q.cursor.k}`), and(eq(n.publishedAt, sql`${q.cursor.k}`), lt(n.id, q.cursor.id))) : undefined,
      ),
    )
    .orderBy(desc(n.publishedAt), desc(n.id))
    .limit(q.limit + 1);
  const unread = db
    .select({ n: sql<number>`COUNT(*)` })
    .from(n)
    .where(and(eq(n.courseId, courseId), isNull(n.deletedAt), unreadOf(db, userId)));
  return read([heads, unread], ([rows, [count]]) => ({ heads: rows, unread: count?.n ?? 0 }));
}

export async function listAnnouncements(
  env: Env,
  { heads, unread }: { heads: Head[]; unread: number },
  staff: boolean,
  limit: number,
): Promise<Page<AnnouncementJson> & { unread_count: number }> {
  const content = await contentOf(env, heads.slice(0, limit));
  const page = toPage(
    heads,
    limit,
    (r) => r.published_at,
    (r) => withContent(r, content, staff),
  );
  return { ...page, unread_count: unread };
}

/** One announcement without its body; rides the sign-in check like the list. */
export function announcementHeadRead(db: Database, id: string, userId: string): Read<Head | null> {
  const head = db
    .select({ ...headCols, author_name: users.displayName, is_read: isReadOf(db, announcements.id, userId) })
    .from(announcements)
    .leftJoin(users, eq(users.id, announcements.authorId))
    .where(and(eq(announcements.id, id), isNull(announcements.deletedAt)))
    .limit(1);
  return read([head], ([[row]]) => row ?? null);
}

export async function getAnnouncement(env: Env, head: Head | null, staff: boolean): Promise<AnnouncementJson> {
  if (head === null) throw new AppError('common.errNotFound');
  return withContent(head, await contentOf(env, [head]), staff);
}

/** Latest announcements across courses, for db.batch: unread first, then newest (is_read is 0/1). */
export function latestAcross(db: Database, courseIds: readonly string[], userId: string, limit: number) {
  const n = announcements;
  return db
    .select({
      id: n.id,
      course_id: n.courseId,
      title: n.title,
      published_at: n.publishedAt,
      // outer(): select fields of a single-table query are unqualified (see src/lib/sql.ts).
      is_read: isReadOf(db, outer(n.id), userId).as('is_read'),
    })
    .from(n)
    .where(and(inList(n.courseId, courseIds), isNull(n.deletedAt)))
    .orderBy(sql`is_read`, desc(n.publishedAt), desc(n.id))
    .limit(limit);
}

/** Unread announcement count across courses, for db.batch. */
export function unreadAcross(db: Database, courseIds: readonly string[], userId: string) {
  const n = announcements;
  return db
    .select({ n: sql<number>`COUNT(*)` })
    .from(n)
    .where(and(inList(n.courseId, courseIds), isNull(n.deletedAt), unreadOf(db, userId)));
}

/** Unread announcements per course (courses with none are absent), for db.batch: the Home hint badges' reconcile point. */
export function unreadByCourse(db: Database, courseIds: readonly string[], userId: string) {
  const n = announcements;
  return db
    .select({ course_id: n.courseId, n: sql<number>`COUNT(*)` })
    .from(n)
    .where(and(inList(n.courseId, courseIds), isNull(n.deletedAt), unreadOf(db, userId)))
    .groupBy(n.courseId);
}

/** Whether the user still has this announcement to read; rides the sign-in check, so marking it read twice writes once. */
export function isUnreadRead(db: Database, id: string, userId: string): Read<boolean> {
  const n = announcements;
  const unread = db
    .select({ id: n.id })
    .from(n)
    .where(and(eq(n.id, id), isNull(n.deletedAt), unreadOf(db, userId)))
    .limit(1);
  return read([unread], ([rows]) => rows.length > 0);
}

/** Whether the course has anything the user has not read; rides the sign-in check like `isUnreadRead`. */
export function anyUnreadRead(db: Database, courseId: string, userId: string): Read<boolean> {
  const n = announcements;
  const unread = db
    .select({ id: n.id })
    .from(n)
    .where(and(eq(n.courseId, courseId), isNull(n.deletedAt), unreadOf(db, userId)))
    .limit(1);
  return read([unread], ([rows]) => rows.length > 0);
}

/** S-FBK-01 unread marks. Idempotent. */
export async function markRead(env: Env, id: string, userId: string): Promise<void> {
  await createDb(env.UNICOU_DB).insert(announcementReads).values({ announcementId: id, userId, readAt: now() }).onConflictDoNothing();
}

/** Marks every current announcement of the course read for the user. */
export async function markAllRead(env: Env, courseId: string, userId: string): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  await db
    .insert(announcementReads)
    .select(
      db
        .select({
          announcementId: announcements.id,
          userId: sql<string>`${userId}`.as('user_id'),
          readAt: sql<number>`${now()}`.as('read_at'),
        })
        .from(announcements)
        .where(and(eq(announcements.courseId, courseId), isNull(announcements.deletedAt), unreadOf(db, userId))),
    )
    .onConflictDoNothing();
}
