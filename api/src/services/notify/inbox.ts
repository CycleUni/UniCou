/**
 * Notification center (migration 0011): the in-app inbox behind GET /notifications, and the one place event
 * producers write to it. `notify` / `notifyMany` insert one row per recipient (the title/body rendered
 * from the producer's structured text in that recipient's locale, and the link, are snapshots), then
 * enqueue an FCM push through the existing UNICOU_PUSH_QUEUE `deliver` contract
 * (event `inbox`, services/notify/push.ts) for must-deliver kinds only.
 *
 * Rules:
 *  - Best-effort: a failed inbox write or enqueue never fails the write that triggered it (the same
 *    contract as enqueuePush). Failures are logged, not thrown.
 *  - Push is suppressed, the inbox row is not, when the recipient turned push off
 *    (user_notification_prefs.push_enabled, default on) or is sitting an exam right now
 *    (examSuppressedRead). The consumer re-checks push_enabled at send time.
 *  - Every inserted row also goes live to the recipient's UserLive socket when one may be open
 *    (users.home_live_until), inbox-only kinds included and regardless of push suppression: that is the
 *    App updating its own unread dot, not a push. Marking read goes live the same way, so the user's
 *    other devices clear the dot.
 *  - No per-student submission notifications to teachers, no social signals, no attendance-open:
 *    those events simply have no producer here (D-18 stands).
 *  - `dedupeKey` makes a producer idempotent per recipient (cron retries, queue redeliveries).
 */
import { and, desc, eq, gt, inArray, isNotNull, isNull, lt, ne, or, sql, type Column, type SQL } from 'drizzle-orm';
import { getContext } from 'hono/context-storage';
import { runInBackground, runInBackgroundWithDb } from '../../lib/background';
import {
  activities,
  courseMembers,
  courses,
  createDb,
  notifications,
  raw,
  refreshTokens,
  rowsOf,
  runBatch,
  submissions,
  userNotificationPrefs,
  users,
  writtenRows,
  type Database,
  type Statement,
} from '../../db';
import { userLiveName, type NotificationLiveItem } from '../../durable-objects/live/UserLive';
import { nothing, read, readTogether, runRead, type Read } from '../../db/read';
import type { AppEnv, Env } from '../../env';
import { encodeCursor, type Cursor } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { log } from '../../lib/log';
import { POLICY } from '../../lib/policy';
import { inList } from '../../lib/sql';
import { DAY, now } from '../../lib/time';
import { enqueueDeliveries, type DeliverItem } from './push';
import { renderNotifyText, type NotifyLocale, type NotifyText } from './templates';

export type { NotifyLocale, NotifyText };

export const NOTIFICATION_KINDS = [
  'announcement',
  'grade_published',
  'assignment_published',
  'assignment_due_changed',
  'assignment_due_soon',
  'exam_open',
  'exam_time_changed',
  'student_no_conflict',
  'join_pending',
  'discussion_reply',
  'peer_assigned',
  'export_done',
  'learning_alert',
  'question_set_expiring',
  'self_teacher_expiring',
  'self_teacher_expired',
  'site_notice',
  'exam_appeal',
  'exam_appeal_answered',
] as const;
export type NotificationKind = (typeof NOTIFICATION_KINDS)[number];

/**
 * Must-deliver tier: these also push. The rest are inbox-only (a new assignment is found on Home and reminded
 * about 24 h before it is due; a discussion reply waits in the inbox). A producer may override with
 * `push: false` when an older push path already covers the event (announcement fan-out, learning
 * alerts), so nobody is pushed twice for one event.
 */
export const MUST_PUSH_KINDS: ReadonlySet<NotificationKind> = new Set([
  'announcement',
  'grade_published',
  'assignment_due_soon',
  'exam_open',
  'exam_time_changed',
  'student_no_conflict',
  'join_pending',
  'peer_assigned',
  'export_done',
  'learning_alert',
  'question_set_expiring',
  'self_teacher_expiring',
  'self_teacher_expired',
  'site_notice',
  'exam_appeal_answered',
]);

/** Pure: whether this event pushes at all, before per-recipient suppression. */
export function shouldPush(kind: NotificationKind, override?: boolean): boolean {
  return override ?? MUST_PUSH_KINDS.has(kind);
}

export interface NotifyInput {
  kind: NotificationKind;
  courseId?: string | null;
  /** Optional caller-supplied course title, avoiding an extra DB read when known. */
  courseTitle?: string | null;
  /** The source row (announcement, assignment, activity, export job, …); null for account-level. */
  refId?: string | null;
  /** Structured text; its frame is rendered per recipient locale, content parameters as given (templates.ts). */
  text: NotifyText;
  /** App-internal deep link (go_router path). Defaults from kind/course/ref (linkFor). */
  link?: string;
  /** Where the push opens, when that is not `link`: installed Apps answer a push to a page they do not list with "please update". */
  pushLink?: string;
  /** Idempotency per recipient; the same key may fan out to many recipients. */
  dedupeKey?: string;
  /** Override the must-deliver default (false when another push path already covers the event). */
  push?: boolean;
  /** Never notify the actor about their own event. */
  actorId?: string;
  /** The recipients' rows when the caller already read them (`recipientsStmt`). */
  people?: readonly RecipientInfo[];
}

/** Default deep link per kind, following the routes push.ts already uses. */
export function linkFor(kind: NotificationKind, courseId: string | null, refId: string | null): string {
  if (courseId === null) return '/notifications';
  switch (kind) {
    case 'announcement':
      return refId === null ? `/courses/${courseId}/announcements` : `/courses/${courseId}/announcements/${refId}`;
    case 'assignment_published':
    case 'assignment_due_changed':
    case 'assignment_due_soon':
      return refId ? `/courses/${courseId}/assignments/${refId}` : `/courses/${courseId}/assignments`;
    case 'exam_open':
    case 'exam_time_changed':
    case 'grade_published':
    case 'exam_appeal_answered':
      return refId ? `/courses/${courseId}/exam/${refId}` : `/courses/${courseId}`;
    case 'exam_appeal':
      return refId ? `/courses/${courseId}/activities/${refId}/appeals` : `/courses/${courseId}`;
    case 'discussion_reply':
      return refId ? `/courses/${courseId}/discussions/${refId}` : `/courses/${courseId}/discussions`;
    case 'peer_assigned':
      return `/courses/${courseId}/live`;
    case 'learning_alert':
      return `/courses/${courseId}/stats/alerts`;
    case 'student_no_conflict':
    case 'join_pending':
      return `/courses/${courseId}/roster`;
    case 'export_done':
      return `/courses/${courseId}/stats/exports`;
    case 'question_set_expiring':
      return '/questions?tab=sets';
    case 'self_teacher_expiring':
    case 'self_teacher_expired':
      return '/me/profile';
    case 'site_notice':
      return '/notifications';
  }
}

const INSERT_CHUNK = 500;

/**
 * Recipients currently sitting an exam: their push is held, their inbox row is not. Two signals,
 * because a live paper lives in the CourseLive DO until it settles: an in-progress submission row
 * against an open exam, and a live SEB exam session (refresh family bound to an open exam activity).
 * A student answering in the ordinary app whose paper has not reached the database yet is not
 * covered by either; the push then still arrives, which is the pre-inbox behavior.
 */
function examSuppressedRead(db: Database, who: Who, at: number): Read<Set<string>> {
  return read(
    [
      db
        .selectDistinct({ user_id: submissions.userId })
        .from(submissions)
        .innerJoin(activities, eq(activities.id, submissions.activityId))
        .where(
          and(
            who(submissions.userId),
            eq(submissions.status, 'in_progress'),
            eq(activities.kind, 'exam'),
            inArray(activities.status, ['open', 'closing']),
            isNull(activities.deletedAt),
          ),
        ),
      db
        .selectDistinct({ user_id: refreshTokens.userId })
        .from(refreshTokens)
        .innerJoin(activities, eq(activities.id, refreshTokens.examActivityId))
        .where(
          and(
            who(refreshTokens.userId),
            isNotNull(refreshTokens.examActivityId),
            isNull(refreshTokens.revokedAt),
            sql`${refreshTokens.expiresAt} > ${at}`,
            eq(activities.kind, 'exam'),
            inArray(activities.status, ['open', 'closing']),
            isNull(activities.deletedAt),
          ),
        ),
    ],
    ([papers, seb]) => new Set([...papers, ...seb].map((r) => r.user_id)),
  );
}

/**
 * One recipient's row from the single pre-insert lookup in notifyMany: everything rendering, the live
 * gate, and push eligibility need, so none of them queries per person or re-queries the same users.
 * `pushEnabled` is null when the user has no prefs row (push on by default).
 */
interface RecipientInfo {
  id: string;
  locale: string | null;
  homeLiveUntil: number | null;
  deletedAt: number | null;
  isActive: boolean;
  isBanned: boolean;
  pushEnabled: boolean | null;
}

/** Which users: the condition on a user id column. */
type Who = (userId: Column) => SQL;

/** Everything about the recipients: rendering needs each locale; the live gate and push eligibility read the same rows. */
export const recipientsStmt = (db: Database, who: Who) =>
  db
    .select({
      id: users.id,
      locale: users.locale,
      homeLiveUntil: users.homeLiveUntil,
      deletedAt: users.deletedAt,
      isActive: users.isActive,
      isBanned: users.isBanned,
      pushEnabled: userNotificationPrefs.pushEnabled,
    })
    .from(users)
    .leftJoin(userNotificationPrefs, eq(userNotificationPrefs.userId, users.id))
    .where(who(users.id));

/** The active members of a course holding one of `roles`. */
interface CourseRecipients {
  courseId: string;
  roles: readonly ('student' | 'owner' | 'ta')[];
}

/** A recipient's rendered title/body snapshot, already sliced to the stored limits. */
type RenderedText = ReturnType<typeof renderNotifyText>;

type NewRow = typeof notifications.$inferInsert;
/** Writes the rows; answers the ones that went in. */
type InsertRows = (db: Database, rows: NewRow[]) => Promise<{ id: string; user_id: string }[]>;

const insertDeduped: InsertRows = async (db, rows) => {
  const inserted: { id: string; user_id: string }[] = [];
  for (let i = 0; i < rows.length; i += INSERT_CHUNK)
    inserted.push(
      ...(await db
        .insert(notifications)
        .values(rows.slice(i, i + INSERT_CHUNK))
        .onConflictDoNothing()
        .returning({ id: notifications.id, user_id: notifications.userId })),
    );
  return inserted;
};

/**
 * Write `input` into the inbox of every recipient (user ids, or the members of a course: they are then found by the same
 * statement that reads everything about them; batch insert, dedupe-safe), then push the must-deliver ones. Returns the rows actually inserted (a deduped recipient gets no second row
 * and no second push). Never throws.
 */
export async function notifyMany(
  env: Env,
  to: readonly string[] | CourseRecipients,
  input: NotifyInput,
): Promise<{ id: string; user_id: string }[]> {
  try {
    return await send(env, to, input, insertDeduped);
  } catch (e) {
    log('warn', { msg: 'notify.failed', kind: input.kind, err: e instanceof Error ? e.name : 'unknown' });
    return [];
  }
}

/**
 * One person's notification in one statement with the write it is about: `write` is an UPDATE … RETURNING (`at`: the notification's own time), and there is a row in the
 * inbox if and only if it changed something. Unlike `notifyMany` this throws when the statement fails, and then neither is there;
 * a `dedupeKey` used before fails it too. Whether both were written.
 *
 * `first`: statements before it in the same transaction, for locks: it then sees what the others it waited for have written.
 * `also`: further writes of the same statement, about the rows `changed` that `write` returned.
 */
export async function notifyWith(
  env: Env,
  userId: string,
  input: NotifyInput,
  write: (at: number) => SQL,
  { first = [], also }: { first?: readonly Statement[]; also?: (at: number) => SQL[] } = {},
): Promise<boolean> {
  const inserted = await send(env, [userId], input, async (db, [row]) => {
    if (row === undefined) return [];
    const more = (also?.(row.createdAt) ?? []).map((q, i) => sql`, ${sql.raw(`also${i}`)} AS (${q})`);
    const statement = sql`WITH changed AS (${write(row.createdAt)})${sql.join(more)}
              INSERT INTO notifications (id, user_id, kind, course_id, ref_id, title, body, link, dedupe_key, created_at)
              SELECT ${row.id}, ${row.userId}, ${row.kind}, ${row.courseId ?? null}, ${row.refId ?? null}, ${row.title}, ${row.body ?? null},
                     ${row.link}, ${row.dedupeKey ?? null}, ${row.createdAt}::bigint
               WHERE EXISTS (SELECT 1 FROM changed)
              RETURNING id, user_id`;
    if (first.length === 0) return rowsOf<{ id: string; user_id: string }>(db, statement);
    return (await runBatch(db, [...first, raw(statement)])).at(-1) as { id: string; user_id: string }[];
  });
  return inserted.length > 0;
}

/** Renders, writes with `insert`, then pushes and goes live (both best-effort). Throws when a read or `insert` fails. */
async function send(
  env: Env,
  to: readonly string[] | CourseRecipients,
  input: NotifyInput,
  insert: InsertRows,
): Promise<{ id: string; user_id: string }[]> {
  const wanted = (ids: readonly string[]) => [...new Set(ids)].filter((id) => id !== '' && id !== input.actorId);
  const listed = 'courseId' in to ? null : wanted(to);
  if (listed?.length === 0) return [];
  const t = now();
  const courseId = input.courseId ?? null;
  const refId = input.refId ?? null;
  const link = input.link ?? linkFor(input.kind, courseId, refId);
  const db = createDb(env.UNICOU_DB);
  const pushes = shouldPush(input.kind, input.push);
  // One lookup for everything about the recipients, before the insert. A listed recipient with no user row
  // renders in the zh-TW default and is inserted all the same (but never goes live or pushes).
  const who: Who = (userId) => ('courseId' in to ? inArray(userId, courseRecipients(db, to)) : inList(userId, listed ?? []));
  const titleStmt = db
    .select({ title: courses.title })
    .from(courses)
    .where(eq(courses.id, courseId ?? ''))
    .limit(1);
  const {
    people,
    suppressed,
    title: courseTitle,
  } = await runRead(
    db,
    readTogether({
      people: input.people === undefined ? read([recipientsStmt(db, who)], ([rows]) => rows) : nothing(input.people),
      suppressed: pushes ? examSuppressedRead(db, who, t) : read([], () => new Set<string>()),
      title:
        input.courseTitle === undefined && courseId !== null
          ? read([titleStmt], ([[row]]) => row?.title ?? null)
          : read([], () => input.courseTitle ?? null),
    }),
  );
  const recipients = listed ?? wanted(people.map((p) => p.id));
  if (recipients.length === 0) return [];
  const person = new Map<string, RecipientInfo>(people.map((p) => [p.id, p]));
  const prepared = recipients.map((userId) => {
    const locale: NotifyLocale = person.get(userId)?.locale === 'en' ? 'en' : 'zh-TW';
    const text = renderNotifyText(input.text, locale);
    return {
      userId,
      title: text.title.slice(0, 200),
      body: text.body ? text.body.slice(0, 500) : null,
    };
  });
  const rendered = new Map<string, RenderedText>(prepared.map((p) => [p.userId, { title: p.title, body: p.body }]));
  const inserted = await insert(
    db,
    prepared.map((recipient) => ({
      id: uuidv7(t),
      userId: recipient.userId,
      kind: input.kind,
      courseId,
      refId,
      title: recipient.title,
      body: recipient.body,
      link,
      dedupeKey: input.dedupeKey ?? null,
      createdAt: t,
    })),
  );
  if (inserted.length > 0) {
    // Enqueue must-deliver FCM pushes BEFORE the live DO fan-out so free-plan subrequest budgets never starve pushes.
    if (pushes) await pushInserted(env, inserted, input, input.pushLink ?? link, person, rendered, suppressed, courseTitle);
    const liveWork = liveInserted(env, inserted, input, courseId, refId, link, t, person, rendered, courseTitle);
    try {
      getContext<AppEnv>().executionCtx.waitUntil(liveWork);
    } catch {
      // Outside a Worker request context (tests, cron jobs): await synchronously so assertions see live frames.
      await liveWork;
    }
  }
  return inserted;
}

export async function notify(env: Env, userId: string, input: NotifyInput): Promise<{ id: string; user_id: string }[]> {
  return notifyMany(env, [userId], input);
}

const LIVE_CHUNK = 50;

/**
 * Push each inserted row to its recipient's UserLive socket (`notification.created`), for recipients whose
 * socket may be open (home_live_until still ahead — the same gate CourseLive uses, so an offline member
 * costs no Durable Object call). Every kind goes live, inbox-only ones included, and neither push_enabled
 * nor sitting an exam holds it: this only updates the App the user already has open. Best-effort like the
 * rest of notifyMany: failures are logged, never thrown, and one dead socket does not stop the others.
 */
async function liveInserted(
  env: Env,
  inserted: readonly { id: string; user_id: string }[],
  input: NotifyInput,
  courseId: string | null,
  refId: string | null,
  link: string,
  t: number,
  person: ReadonlyMap<string, RecipientInfo>,
  rendered: ReadonlyMap<string, RenderedText>,
  courseTitle: string | null,
): Promise<void> {
  try {
    // Gate on active, unbanned, undeleted users with an open home presence; drop over LIVE_HOME_FANOUT_MAX
    // so large broadcasts (e.g. site_notice) don't exhaust DO fan-out budgets (clients reconcile on Home).
    const targets = inserted.filter((r) => {
      const p = person.get(r.user_id);
      return p !== undefined && p.deletedAt === null && p.isActive && !p.isBanned && (p.homeLiveUntil ?? 0) > t;
    });
    if (targets.length === 0 || targets.length > POLICY.LIVE_HOME_FANOUT_MAX) return;
    // Title/body are per recipient (their rendered snapshot), so they join per row below, not in base.
    const base: Omit<NotificationLiveItem, 'id' | 'title' | 'body'> = {
      kind: input.kind,
      course_id: courseId,
      course_name: courseTitle,
      course_color: null,
      ref_id: refId,
      created_at: t,
      read_at: null,
      link,
    };
    let failed = 0;
    for (let i = 0; i < targets.length; i += LIVE_CHUNK) {
      const results = await Promise.allSettled(
        targets.slice(i, i + LIVE_CHUNK).map((row) =>
          env.UNICOU_USER_LIVE.get(env.UNICOU_USER_LIVE.idFromName(userLiveName(row.user_id))).notifyNotification({
            ...base,
            id: row.id,
            title: rendered.get(row.user_id)?.title ?? '',
            body: rendered.get(row.user_id)?.body ?? null,
          }),
        ),
      );
      failed += results.filter((r) => r.status === 'rejected').length;
    }
    if (failed > 0) log('warn', { msg: 'notify.live_failed', kind: input.kind, failed });
  } catch (e) {
    log('warn', { msg: 'notify.live_failed', kind: input.kind, err: e instanceof Error ? e.name : 'unknown' });
  }
}

/**
 * Enqueue `inbox` deliveries for the inserted rows, minus push-off and in-exam recipients. Eligibility
 * and locale read the pre-insert recipient map; deleted, inactive, or banned recipients (and any with
 * no user row) never push, exactly as the former filtered query had it.
 */
async function pushInserted(
  env: Env,
  inserted: readonly { id: string; user_id: string }[],
  input: NotifyInput,
  link: string,
  person: ReadonlyMap<string, RecipientInfo>,
  rendered: ReadonlyMap<string, RenderedText>,
  suppressed: ReadonlySet<string>,
  courseTitle: string | null,
): Promise<void> {
  const items: (DeliverItem & { dedupe_key: string })[] = [];
  for (const row of inserted) {
    const p = person.get(row.user_id);
    if (p === undefined || p.deletedAt !== null || !p.isActive || p.isBanned || p.pushEnabled === false || suppressed.has(row.user_id))
      continue;
    const text = rendered.get(row.user_id);
    items.push({
      dedupe_key: `push:inbox:${row.id}`,
      event: 'inbox',
      user_id: row.user_id,
      ...(input.courseId ? { course_id: input.courseId } : {}),
      ref_id: input.refId ?? row.id,
      locale: p.locale === 'en' ? 'en' : 'zh-TW',
      course_title: courseTitle ?? '',
      ref_title: text?.title ?? '',
      ...(text?.body ? { body_text: text.body } : {}),
      notification_id: row.id,
      inbox_kind: input.kind,
      link,
    });
  }
  await enqueueDeliveries(env, items);
}

/** Active students of a course (the actor is excluded by notifyMany). */
export async function notifyCourseStudents(env: Env, courseId: string, input: Omit<NotifyInput, 'courseId'>) {
  return notifyMany(env, { courseId, roles: ['student'] }, { ...input, courseId });
}

/** The course's staff (owner + TAs). */
export async function notifyCourseStaff(env: Env, courseId: string, input: Omit<NotifyInput, 'courseId'>) {
  return notifyMany(env, { courseId, roles: ['owner', 'ta'] }, { ...input, courseId });
}

/** The user ids of the two helpers above: nobody of a deleted or archived course, no student of one hidden from students. */
const courseRecipients = (db: Database, { courseId, roles }: CourseRecipients) =>
  db
    .select({ user_id: courseMembers.userId })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .innerJoin(courses, eq(courses.id, courseMembers.courseId))
    .where(
      and(
        eq(courseMembers.courseId, courseId),
        inArray(courseMembers.courseRole, [...roles]),
        eq(courseMembers.status, 'active'),
        isNull(courses.deletedAt),
        isNull(courses.archivedAt),
        isNull(users.deletedAt),
        eq(users.isActive, true),
        eq(users.isBanned, false),
        or(ne(courseMembers.courseRole, 'student'), eq(courses.visibleToStudents, true)),
      ),
    );

// ── reading (GET /notifications …) ──────────────────────

export type ReadFilter = 'all' | 'unread' | 'read';

export interface NotificationJson {
  id: string;
  kind: string;
  course_id: string | null;
  course_name: string | null;
  /** Courses carry no color in the schema today; the field is part of the contract and stays null. */
  course_color: string | null;
  ref_id: string | null;
  title: string;
  body: string | null;
  created_at: number;
  read_at: number | null;
  link: string;
}

/** Newest first; cursor key = created_at (id breaks ties), as the other lists. Own rows only. */
export function notificationsRead(
  db: Database,
  userId: string,
  q: { cursor?: Cursor | undefined; limit: number; courseId?: string | undefined; read: ReadFilter },
): Read<{ items: NotificationJson[]; next_cursor: string | null }> {
  const n = notifications;
  const page = db
    .select({
      id: n.id,
      kind: n.kind,
      course_id: n.courseId,
      course_name: courses.title,
      ref_id: n.refId,
      title: n.title,
      body: n.body,
      created_at: n.createdAt,
      read_at: n.readAt,
      link: n.link,
    })
    .from(n)
    .leftJoin(courses, eq(courses.id, n.courseId))
    .where(
      and(
        eq(n.userId, userId),
        q.courseId === undefined ? undefined : eq(n.courseId, q.courseId),
        q.read === 'unread' ? isNull(n.readAt) : q.read === 'read' ? isNotNull(n.readAt) : undefined,
        q.cursor ? or(lt(n.createdAt, sql`${q.cursor.k}`), and(eq(n.createdAt, sql`${q.cursor.k}`), lt(n.id, q.cursor.id))) : undefined,
      ),
    )
    .orderBy(desc(n.createdAt), desc(n.id))
    .limit(q.limit + 1);
  return read([page], ([rows]) => {
    const more = rows.length > q.limit;
    const slice = more ? rows.slice(0, q.limit) : rows;
    const last = slice.at(-1);
    return {
      items: slice.map((r) => ({ ...r, course_color: null })),
      next_cursor: more && last ? encodeCursor({ k: last.created_at, id: last.id }) : null,
    };
  });
}

/**
 * The unread dot as one statement for a caller's batch (GET /me/home carries it): EXISTS, never a count. Selecting from `users` keeps exactly one
 * row for an existing user, notifications or none.
 */
export function hasUnreadQuery(db: Database, userId: string) {
  return db
    .select({
      has_unread: sql<number>`EXISTS (SELECT 1 FROM ${notifications} WHERE ${notifications.userId} = ${userId} AND ${notifications.readAt} IS NULL)`,
    })
    .from(users)
    .where(eq(users.id, userId))
    .limit(1);
}

/** Mark one of the caller's own notifications read; someone else's (or a missing one) is a 404. One read already is not written again. */
export async function markNotificationRead(env: Env, userId: string, id: string): Promise<{ ok: true }> {
  const [row] = await createDb(env.UNICOU_DB).execute(sql`
    WITH marked AS (
      UPDATE notifications SET read_at = ${now()} WHERE id = ${id} AND user_id = ${userId} AND read_at IS NULL
    )
    SELECT 1 AS x FROM notifications WHERE id = ${id} AND user_id = ${userId}`);
  if (row === undefined) throw new AppError('common.errNotFound');
  await liveNotificationRead(env, userId, id);
  return { ok: true };
}

export async function markAllNotificationsRead(env: Env, userId: string): Promise<{ ok: true }> {
  await createDb(env.UNICOU_DB)
    .update(notifications)
    .set({ readAt: now() })
    .where(and(eq(notifications.userId, userId), isNull(notifications.readAt)));
  await liveNotificationRead(env, userId, null);
  return { ok: true };
}

/**
 * Tell the user's own UserLive socket a row (or all rows, `id` null) was read, so their other devices clear
 * the unread dot. Same home_live_until gate and best-effort contract as liveInserted: the mark already
 * landed, so a failed tell is logged, never thrown back at the caller.
 */
function liveNotificationRead(env: Env, userId: string, id: string | null): Promise<void> {
  const t = now();
  let live: boolean | null = null;
  try {
    const auth = getContext<AppEnv>().var.auth;
    if (auth?.userId === userId) live = (auth.homeLiveUntil ?? 0) > t;
  } catch {
    // Outside a Hono request context
  }
  if (live === false) return Promise.resolve();
  const notify = async () => {
    await env.UNICOU_USER_LIVE.get(env.UNICOU_USER_LIVE.idFromName(userLiveName(userId))).notifyNotificationRead(id);
  };
  if (live === true) return runInBackground(notify, 'notify.live_read');
  return runInBackgroundWithDb(async () => {
    const [row] = await createDb(env.UNICOU_DB)
      .select({ id: users.id })
      .from(users)
      .where(and(eq(users.id, userId), gt(users.homeLiveUntil, t)))
      .limit(1);
    if (row !== undefined) await notify();
  }, 'notify.live_read');
}

export function notificationPrefsRead(db: Database, userId: string): Read<{ push_enabled: boolean }> {
  const prefs = db
    .select({ push_enabled: userNotificationPrefs.pushEnabled })
    .from(userNotificationPrefs)
    .where(eq(userNotificationPrefs.userId, userId))
    .limit(1);
  return read([prefs], ([[row]]) => ({ push_enabled: row?.push_enabled ?? true }));
}

export async function putNotificationPrefs(env: Env, userId: string, pushEnabled: boolean): Promise<{ push_enabled: boolean }> {
  const t = now();
  await createDb(env.UNICOU_DB)
    .insert(userNotificationPrefs)
    .values({ userId, pushEnabled, updatedAt: t })
    .onConflictDoUpdate({
      target: userNotificationPrefs.userId,
      set: { pushEnabled, updatedAt: t },
      setWhere: ne(userNotificationPrefs.pushEnabled, pushEnabled),
    });
  return { push_enabled: pushEnabled };
}

/** Daily cron: inbox rows older than 180 days go (a semester plus the grade-appeal window). Returns how many. */
export async function purgeOldNotifications(env: Env, at: number = now()): Promise<number> {
  const db = createDb(env.UNICOU_DB);
  const cutoff = at - 180 * DAY;
  const CHUNK = 5000;
  let total = 0;
  for (let i = 0; i < 20; i++) {
    const res = await db.execute(
      sql`WITH doomed AS (SELECT id FROM ${notifications} WHERE ${notifications.createdAt} < ${cutoff} LIMIT ${CHUNK}) DELETE FROM ${notifications} WHERE ${notifications.id} IN (SELECT id FROM doomed)`,
    );
    const n = writtenRows(res);
    total += n;
    if (n < CHUNK) break;
  }
  return total;
}
