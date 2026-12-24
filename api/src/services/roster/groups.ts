/**
 * Default course groups (T-ROS-08～10, S-ROS-01; SDD §8.3 groups / group_members). A student belongs to at
 * most one group per course (`ux_gm_course_user`); every write that adds members first removes them from
 * their previous group in the same db.batch, so moves are atomic. Live group activities copy these groups
 * into activity_group_snapshots when they open (D-14), so edits here never affect a running activity.
 */
import { and, eq, exists, isNull, sql, type SQL } from 'drizzle-orm';
import { alias } from 'drizzle-orm/pg-core';
import { courseMembers, createDb, type Database, groupMembers, groups, rosterImports, users, runBatch, type Statement } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { defaultGroupNameText, renderDisplayName, renderGroupName } from '../../lib/defaultNames';
import { uiLocale, type UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { inList, jsonCol, jsonRows, jsonValue } from '../../lib/sql';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { notifyGroupsChanged } from '../live/liveClient';
import { capacityGuard, isCapacityExceeded, lockCourse } from './capacity';
import { isUniqueViolation } from './members';
import type { ImportGroup } from './roster';

interface GroupRow {
  id: string;
  course_id: string;
  name: string;
  sort: number;
  created_at: number;
  /** Number of a system default group name (0012); null = a chosen name. */
  default_number: number | null;
}

interface MemberRow {
  group_id: string | null;
  user_id: string;
  display_name: string;
  display_name_kind: string | null;
  student_no: string | null;
  seat_no: number | null;
}

export interface GroupMemberJson {
  user_id: string;
  display_name: string;
  /** null in the student view (classmates' student numbers are not shown). */
  student_no: string | null;
  seat_no: number | null;
}

export interface GroupJson {
  id: string;
  name: string;
  sort: number;
  created_at: number;
  members: GroupMemberJson[];
}

const toMember = (m: MemberRow, staff: boolean, locale: UiLocale): GroupMemberJson => ({
  user_id: m.user_id,
  display_name: renderDisplayName(m.display_name, m.display_name_kind, locale),
  student_no: staff ? m.student_no : null,
  seat_no: m.seat_no,
});

/**
 * Default group names, numbered from 01 (GROUP_DEFAULT_NAME). Only the number is the marker (0012:
 * groups.default_number); the stored name is the Chinese canonical text and each viewer reads their own.
 */
export const defaultGroupName = defaultGroupNameText;

/** The viewer's stored locale, for rendering default group and placeholder names. */
async function actorLocale(env: Env, actorId: string): Promise<UiLocale> {
  const [row] = await createDb(env.UNICOU_DB).select({ locale: users.locale }).from(users).where(eq(users.id, actorId)).limit(1);
  return uiLocale(row?.locale);
}

export async function groupCourseId(env: Env, gid: string): Promise<string | null> {
  const [r] = await createDb(env.UNICOU_DB)
    .select({ course_id: groups.courseId })
    .from(groups)
    .where(and(eq(groups.id, gid), isNull(groups.deletedAt)))
    .limit(1);
  return r?.course_id ?? null;
}

export async function activeGroupCount(env: Env, cid: string): Promise<number> {
  const [r] = await createDb(env.UNICOU_DB)
    .select({ n: sql<number>`COUNT(*)` })
    .from(groups)
    .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt)));
  return r?.n ?? 0;
}

/** Seat order with unseated students last; user id breaks ties. */
const seatOrder = [sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, courseMembers.userId] as const;

type Batch = [Statement, ...Statement[]];

const groupCols = {
  id: groups.id,
  course_id: groups.courseId,
  name: groups.name,
  sort: groups.sort,
  created_at: groups.createdAt,
  default_number: groups.defaultNumber,
};

/** Active students in groups (group_id set), joined to their course seat and name; `where` narrows group_members. */
function groupedMembers(db: Database, where: SQL | undefined) {
  return db
    .select({
      group_id: groupMembers.groupId,
      user_id: courseMembers.userId,
      display_name: users.displayName,
      display_name_kind: users.displayNameKind,
      student_no: courseMembers.studentNo,
      seat_no: courseMembers.seatNo,
    })
    .from(groupMembers)
    .innerJoin(
      courseMembers,
      and(
        eq(courseMembers.courseId, groupMembers.courseId),
        eq(courseMembers.userId, groupMembers.userId),
        eq(courseMembers.status, 'active'),
        eq(courseMembers.courseRole, 'student'),
      ),
    )
    .innerJoin(users, eq(users.id, groupMembers.userId))
    .where(where)
    .orderBy(...seatOrder);
}

// ── read (T-ROS-08, S-ROS-01) ───────────────────────────
export async function listGroups(
  env: Env,
  cid: string,
  viewer: { userId: string; staff: boolean },
): Promise<{ groups: GroupJson[]; ungrouped: GroupMemberJson[] | null }> {
  const db = createDb(env.UNICOU_DB);
  /** Group ids the (student) viewer belongs to. */
  const mine = sql`(SELECT ${groupMembers.groupId} FROM ${groupMembers} WHERE ${groupMembers.courseId} = ${cid} AND ${groupMembers.userId} = ${viewer.userId})`;
  const gQuery = db
    .select(groupCols)
    .from(groups)
    .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt), viewer.staff ? undefined : sql`${groups.id} IN ${mine}`))
    .orderBy(groups.sort, groups.createdAt, groups.id);
  const mQuery = groupedMembers(
    db,
    and(eq(groupMembers.courseId, cid), viewer.staff ? undefined : sql`${groupMembers.groupId} IN ${mine}`),
  );
  const gm = alias(groupMembers, 'gm');
  const uQuery = db
    .select({
      group_id: sql<string | null>`NULL`,
      user_id: courseMembers.userId,
      display_name: users.displayName,
      display_name_kind: users.displayNameKind,
      student_no: courseMembers.studentNo,
      seat_no: courseMembers.seatNo,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        eq(courseMembers.courseId, cid),
        eq(courseMembers.status, 'active'),
        eq(courseMembers.courseRole, 'student'),
        sql`NOT ${exists(
          db
            .select({ one: sql`1` })
            .from(gm)
            .where(and(eq(gm.courseId, courseMembers.courseId), eq(gm.userId, courseMembers.userId))),
        )}`,
      ),
    )
    .orderBy(...seatOrder);
  let g: GroupRow[];
  let m: MemberRow[];
  let u: MemberRow[] | null = null;
  if (viewer.staff) [g, m, u] = await runBatch(db, [gQuery, mQuery, uQuery]);
  else [g, m] = await runBatch(db, [gQuery, mQuery]);
  const locale = await actorLocale(env, viewer.userId);
  const groupsOut = g.map((row) => ({
    id: row.id,
    name: renderGroupName(row.name, row.default_number, locale),
    sort: row.sort,
    created_at: row.created_at,
    members: m.filter((x) => x.group_id === row.id).map((x) => toMember(x, viewer.staff, locale)),
  }));
  return { groups: groupsOut, ungrouped: u !== null ? u.map((x) => toMember(x, true, locale)) : null };
}

async function getGroup(env: Env, gid: string, locale: UiLocale = 'zh-TW'): Promise<GroupJson> {
  const db = createDb(env.UNICOU_DB);
  const [row] = await db
    .select(groupCols)
    .from(groups)
    .where(and(eq(groups.id, gid), isNull(groups.deletedAt)))
    .limit(1);
  if (!row) throw new AppError('common.errNotFound');
  const results = await groupedMembers(db, eq(groupMembers.groupId, gid));
  return {
    id: row.id,
    name: renderGroupName(row.name, row.default_number, locale),
    sort: row.sort,
    created_at: row.created_at,
    members: results.map((x) => toMember(x, true, locale)),
  };
}

/** Every id must be an active student of the course (400 fields.user_ids otherwise). */
async function assertStudents(env: Env, cid: string, userIds: readonly string[]): Promise<void> {
  if (userIds.length === 0) return;
  const [r] = await createDb(env.UNICOU_DB)
    .select({ n: sql<number>`COUNT(*)` })
    .from(courseMembers)
    .where(
      and(
        eq(courseMembers.courseId, cid),
        eq(courseMembers.courseRole, 'student'),
        eq(courseMembers.status, 'active'),
        inList(courseMembers.userId, userIds),
      ),
    );
  if ((r?.n ?? 0) !== userIds.length)
    throw new AppError('common.errValidation', { extra: { fields: { user_ids: 'group.validation.notStudent' } } });
}

/** Removes the users from whatever group they are in, then adds them to `gid` (one batch with the caller's other writes). */
function moveMembers(db: Database, cid: string, gid: string, userIds: readonly string[]): Statement[] {
  if (userIds.length === 0) return [];
  const ids = JSON.stringify(userIds);
  return [
    db.delete(groupMembers).where(and(eq(groupMembers.courseId, cid), inList(groupMembers.userId, userIds))),
    // INSERT … SELECT FROM json_each: one bound list instead of one parameter per user (D1 100-parameter cap).
    // insert().select(sql) lists every column in table order (group_id, user_id, course_id).
    db.insert(groupMembers).select(sql`SELECT ${gid}, ${jsonValue()}, ${cid} FROM ${jsonRows(ids)}`),
  ];
}

/**
 * The next default group number: past the group count, skipping any number already used — by a marked
 * default group, or by a chosen name that reads as that default in either language (rows from before
 * 0012 included) — so a course never shows two groups with the same number.
 */
async function nextDefaultNumber(env: Env, cid: string): Promise<number> {
  const results = await createDb(env.UNICOU_DB)
    .select({ name: groups.name, default_number: groups.defaultNumber })
    .from(groups)
    .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt)));
  const taken = new Set(results.map((r) => r.name));
  const used = new Set(results.map((r) => r.default_number).filter((n) => n !== null));
  let n = results.length + 1;
  while (used.has(n) || taken.has(defaultGroupName(n, 'zh-TW')) || taken.has(defaultGroupName(n, 'en'))) n++;
  return n;
}

async function runGroupBatch(db: Database, queries: Batch): Promise<void> {
  try {
    await runBatch(db, queries);
  } catch (e) {
    if (isCapacityExceeded(e, 'groups')) throw new AppError('group.errTooMany');
    if (isUniqueViolation(e, 'groups.')) throw new AppError('group.errNameTaken');
    throw e;
  }
}

// ── manual grouping (T-ROS-08) ──────────────────────────
export async function createGroup(
  env: Env,
  cid: string,
  actorId: string,
  input: { name?: string | undefined; user_ids?: string[] | undefined },
  meta: RequestMeta,
): Promise<GroupJson> {
  if ((await activeGroupCount(env, cid)) >= POLICY.GROUPS_MAX) throw new AppError('group.errTooMany');
  const userIds = input.user_ids ?? [];
  await assertStudents(env, cid, userIds);
  const id = uuidv7();
  // No name typed: a marked default group (0012), stored canonically and rendered per viewer locale.
  const defaultNumber = input.name === undefined ? await nextDefaultNumber(env, cid) : null;
  const name = input.name ?? defaultGroupName(defaultNumber ?? 1);
  const db = createDb(env.UNICOU_DB);
  await runGroupBatch(db, [
    lockCourse(cid),
    capacityGuard(cid, 'groups', 1),
    db.insert(groups).values({
      id,
      courseId: cid,
      name,
      defaultNumber,
      sort: sql`(SELECT COALESCE(MAX(${groups.sort}), 0) + 1 FROM ${groups} WHERE ${groups.courseId} = ${cid} AND ${groups.deletedAt} IS NULL)`,
      createdAt: now(),
    }),
    ...moveMembers(db, cid, id, userIds),
    auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'group.create',
      targetType: 'group',
      targetId: id,
      details: { members: userIds.length },
      ...meta,
    }),
  ]);
  await notifyGroupsChanged(env, cid);
  return getGroup(env, id, await actorLocale(env, actorId));
}

export async function updateGroup(
  env: Env,
  gid: string,
  actorId: string,
  input: { name?: string | undefined; sort?: number | undefined },
  meta: RequestMeta,
): Promise<GroupJson> {
  const cid = await groupCourseId(env, gid);
  if (cid === null) throw new AppError('common.errNotFound');
  const db = createDb(env.UNICOU_DB);
  await runGroupBatch(db, [
    db
      .update(groups)
      .set({
        name: sql`COALESCE(${input.name ?? null}, ${groups.name})`,
        // A typed name is the teacher's own, even when it matches a default: the number goes (0012).
        ...(input.name !== undefined ? { defaultNumber: null } : {}),
        sort: sql`COALESCE(${input.sort ?? null}, ${groups.sort})`,
      })
      .where(and(eq(groups.id, gid), isNull(groups.deletedAt))),
    auditInsert(db, { actorId, courseId: cid, action: 'group.update', targetType: 'group', targetId: gid, ...meta }),
  ]);
  await notifyGroupsChanged(env, cid);
  return getGroup(env, gid, await actorLocale(env, actorId));
}

/** PUT semantics: the group ends up with exactly `userIds` (others leave it; newcomers leave their old group). */
export async function setGroupMembers(env: Env, gid: string, actorId: string, userIds: string[], meta: RequestMeta): Promise<GroupJson> {
  const cid = await groupCourseId(env, gid);
  if (cid === null) throw new AppError('common.errNotFound');
  await assertStudents(env, cid, userIds);
  const db = createDb(env.UNICOU_DB);
  await runGroupBatch(db, [
    db.delete(groupMembers).where(eq(groupMembers.groupId, gid)),
    ...moveMembers(db, cid, gid, userIds),
    auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'group.members',
      targetType: 'group',
      targetId: gid,
      details: { members: userIds.length },
      ...meta,
    }),
  ]);
  await notifyGroupsChanged(env, cid);
  return getGroup(env, gid, await actorLocale(env, actorId));
}

export async function deleteGroup(env: Env, gid: string, actorId: string, meta: RequestMeta): Promise<void> {
  const cid = await groupCourseId(env, gid);
  if (cid === null) return;
  const db = createDb(env.UNICOU_DB);
  await runBatch(db, [
    db.delete(groupMembers).where(eq(groupMembers.groupId, gid)),
    db
      .update(groups)
      .set({ deletedAt: now() })
      .where(and(eq(groups.id, gid), isNull(groups.deletedAt))),
    auditInsert(db, { actorId, courseId: cid, action: 'group.delete', targetType: 'group', targetId: gid, ...meta }),
  ]);
  await notifyGroupsChanged(env, cid);
}

function disband(db: Database, cid: string, t: number) {
  return [
    db.delete(groupMembers).where(eq(groupMembers.courseId, cid)),
    db
      .update(groups)
      .set({ deletedAt: t })
      .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt))),
  ] as const;
}

export async function disbandAll(env: Env, cid: string, actorId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  await runBatch(db, [
    ...disband(db, cid, now()),
    auditInsert(db, { actorId, courseId: cid, action: 'group.disband_all', targetType: 'course', targetId: cid, ...meta }),
  ]);
  await notifyGroupsChanged(env, cid);
}

// ── automatic grouping (T-ROS-09) ───────────────────────
/** Unbiased integer in [0, n) from crypto.getRandomValues (rejection sampling). */
function randomBelow(n: number): number {
  const limit = Math.floor(0x1_0000_0000 / n) * n;
  const buf = new Uint32Array(1);
  for (;;) {
    crypto.getRandomValues(buf);
    const v = buf[0] ?? 0;
    if (v < limit) return v % n;
  }
}

export function shuffle<T>(xs: readonly T[]): T[] {
  const a = [...xs];
  for (let i = a.length - 1; i > 0; i--) {
    const j = randomBelow(i + 1);
    [a[i], a[j]] = [a[j] as T, a[i] as T];
  }
  return a;
}

/** Replaces all groups with `groupCount` new ones (default numbered names) and deals the shuffled class round-robin. */
export async function autoGroups(
  env: Env,
  cid: string,
  actorId: string,
  input: { group_count: number },
  meta: RequestMeta,
): Promise<{ groups: GroupJson[]; ungrouped: GroupMemberJson[] | null }> {
  const db = createDb(env.UNICOU_DB);
  const results = await db
    .select({ user_id: courseMembers.userId })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active')));
  if (input.group_count > results.length)
    throw new AppError('common.errValidation', {
      extra: { fields: { group_count: 'group.validation.countTooLarge' }, students: results.length },
    });
  // Marked default groups (0012): the number is stored, the name canonically, rendered per viewer.
  const newGroups = Array.from({ length: input.group_count }, (_, i) => ({
    id: uuidv7(),
    name: defaultGroupName(i + 1),
    sort: i + 1,
    number: i + 1,
  }));
  const members = shuffle(results.map((r) => r.user_id)).map((uid, i) => ({ g: newGroups[i % newGroups.length]?.id ?? '', u: uid }));
  const t = now();
  // INSERT … SELECT FROM json_each: the class can exceed D1's 100-parameter cap as a multi-row VALUES list.
  await runGroupBatch(db, [
    ...disband(db, cid, t),
    // insert().select(sql) lists every column in table order; deleted_at is NULL, default_number last (0012).
    db.insert(groups).select(
      sql`SELECT ${jsonCol('j', 'id')}, ${cid}, ${jsonCol('j', 'name')}, ${jsonCol('j', 'sort')}, ${t}, NULL, ${jsonCol('j', 'number')}
              FROM ${jsonRows(JSON.stringify(newGroups), 'j', ['email', 'g', 'group', 'id', 'name', 'number', 'sort', 'u'])}`,
    ),
    db
      .insert(groupMembers)
      .select(
        sql`SELECT ${jsonCol('j', 'g')}, ${jsonCol('j', 'u')}, ${cid} FROM ${jsonRows(JSON.stringify(members), 'j', ['email', 'g', 'group', 'id', 'name', 'sort', 'u'])}`,
      ),
    auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'group.auto',
      targetType: 'course',
      targetId: cid,
      details: { groups: input.group_count, students: members.length },
      ...meta,
    }),
  ]);
  await notifyGroupsChanged(env, cid);
  return listGroups(env, cid, { userId: actorId, staff: true });
}

// ── import (T-ROS-10) ───────────────────────────────────
/** Groups named by the valid rows of an import preview, with whether each already exists. */
export async function importGroups(
  env: Env,
  cid: string,
  rows: readonly { status: string; group: string | null }[],
): Promise<ImportGroup[]> {
  const counts = new Map<string, number>();
  for (const r of rows) if (r.status !== 'error' && r.group !== null) counts.set(r.group, (counts.get(r.group) ?? 0) + 1);
  if (counts.size === 0) return [];
  const results = await createDb(env.UNICOU_DB)
    .select({ name: groups.name })
    .from(groups)
    .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt), inList(groups.name, [...counts.keys()])));
  const existing = new Set(results.map((r) => r.name));
  return [...counts.entries()].map(([name, n]) => ({ name, rows: n, exists: existing.has(name) }));
}

/**
 * Commit-time group writes (same batch as the membership inserts; each is a no-op unless the import row
 * flipped to `committed`): create missing groups, then move each listed student into their file group.
 * The last query's `changes` is the number of students grouped. The two INSERTs read their rows from
 * json_each (insert().select(sql) — every column in table order); the DELETE is a builder with json_each fragments.
 */
export function importGroupQueries(
  db: Database,
  cid: string,
  importId: string,
  names: readonly (string | null)[],
  assignJson: string,
  t: number,
) {
  const guard = sql`(SELECT ${rosterImports.status} FROM ${rosterImports} WHERE ${rosterImports.id} = ${importId}) = 'committed'`;
  return [
    db.insert(groups).select(
      sql`SELECT ${jsonCol('j', 'id')}, ${cid}, ${jsonCol('j', 'name')},
                 (SELECT COALESCE(MAX(sort), 0) FROM ${groups} WHERE course_id = ${cid} AND deleted_at IS NULL) + j.ord, ${t}, NULL, NULL
            FROM ${jsonRows(JSON.stringify(names.map((name) => ({ id: uuidv7(), name }))), 'j', ['email', 'g', 'group', 'id', 'name', 'sort', 'u'])}
           WHERE ${guard}
             AND NOT EXISTS (SELECT 1 FROM ${groups} g WHERE g.course_id = ${cid} AND g.deleted_at IS NULL AND g.name = ${jsonCol('j', 'name')})`,
    ),
    db
      .delete(groupMembers)
      .where(
        and(
          eq(groupMembers.courseId, cid),
          sql`${groupMembers.userId} IN (SELECT u.id FROM ${jsonRows(assignJson, 'j', ['email', 'g', 'group', 'id', 'name', 'sort', 'u'])} JOIN ${users} u ON u.email = ${jsonCol('j', 'email')} AND u.deleted_at IS NULL)`,
          guard,
        ),
      ),
    db
      .insert(groupMembers)
      .select(
        sql`SELECT g.id, u.id, ${cid}
            FROM ${jsonRows(assignJson, 'j', ['email', 'g', 'group', 'id', 'name', 'sort', 'u'])}
            JOIN ${users} u ON u.email = ${jsonCol('j', 'email')} AND u.deleted_at IS NULL
            JOIN ${courseMembers} cm ON cm.course_id = ${cid} AND cm.user_id = u.id AND cm.status = 'active' AND cm.course_role = 'student'
            JOIN ${groups} g ON g.course_id = ${cid} AND g.deleted_at IS NULL AND g.name = ${jsonCol('j', 'group')}
           WHERE ${guard}`,
      )
      .onConflictDoNothing(),
  ] as const;
}
