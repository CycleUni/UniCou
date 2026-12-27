/**
 * Default course groups (T-ROS-08～10, S-ROS-01; SDD §8.3 groups / group_members). A student belongs to at
 * most one group per course (`ux_gm_course_user`); every write that adds members takes them out
 * of their previous group in the same statement, so moves are atomic. Live group activities copy these groups
 * into activity_group_snapshots when they open (D-14), so edits here never affect a running activity.
 */
import { and, eq, exists, gte, isNull, or, sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { alias } from 'drizzle-orm/pg-core';
import { courseMembers, createDb, type Database, groupMembers, groups, rosterImports, users, runBatch } from '../../db';
import { read, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { defaultGroupNameText, renderDisplayName, renderGroupName } from '../../lib/defaultNames';
import { type UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { inList, jsonCol, jsonRows, jsonValue, notInList } from '../../lib/sql';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { notifyGroupsChanged } from '../live/liveClient';
import { isStaffOf } from '../courses/membership';
import { oneWrite, type OneWriteOptions } from '../courses/oneWrite';
import { capacityCheck, isCapacityExceeded, lockCourse } from './capacity';
import { isUniqueViolation } from './members';
import type { ImportGroup } from './roster';
import { localeOf } from '../accounts/users';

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

/** The names of the course's groups (at most GROUPS_MAX rows): also how many there are. */
export const groupNamesStmt = (db: Database, cid: string) =>
  db
    .select({ name: groups.name, default_number: groups.defaultNumber })
    .from(groups)
    .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt)));
type GroupName = Awaited<ReturnType<typeof groupNamesStmt>>[number];

/** Seat order with unseated students last; user id breaks ties. */
const seatOrder = [sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, courseMembers.userId] as const;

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
/**
 * The course's groups as `userId` may see them: staff all of them and who is in none, a student only their own. Sent before the
 * role is known (with the sign-in check), so the statement itself holds back what is for staff (`isStaffOf`); `listGroups` makes
 * the answer once the role was checked.
 */
export function groupsRead(db: Database, cid: string, userId: string): Read<{ g: GroupRow[]; m: MemberRow[]; u: MemberRow[] }> {
  const staff = isStaffOf(cid, userId);
  /** Group ids the viewer belongs to. */
  const mine = sql`(SELECT ${groupMembers.groupId} FROM ${groupMembers} WHERE ${groupMembers.courseId} = ${cid} AND ${groupMembers.userId} = ${userId})`;
  const gQuery = db
    .select(groupCols)
    .from(groups)
    .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt), sql`(${staff} OR ${groups.id} IN ${mine})`))
    .orderBy(groups.sort, groups.createdAt, groups.id);
  const mQuery = groupedMembers(db, and(eq(groupMembers.courseId, cid), sql`(${staff} OR ${groupMembers.groupId} IN ${mine})`));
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
        staff,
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
  return read([gQuery, mQuery, uQuery], ([g, m, u]) => ({ g, m, u }));
}

export function listGroups(
  { g, m, u }: { g: GroupRow[]; m: MemberRow[]; u: MemberRow[] },
  viewer: { staff: boolean; locale: UiLocale },
): { groups: GroupJson[]; ungrouped: GroupMemberJson[] | null } {
  const { staff, locale } = viewer;
  const groupsOut = g.map((row) => ({
    id: row.id,
    name: renderGroupName(row.name, row.default_number, locale),
    sort: row.sort,
    created_at: row.created_at,
    members: m.filter((x) => x.group_id === row.id).map((x) => toMember(x, staff, locale)),
  }));
  return { groups: groupsOut, ungrouped: staff ? u.map((x) => toMember(x, true, locale)) : null };
}

async function getGroup(env: Env, gid: string, locale: UiLocale = 'zh-TW'): Promise<GroupJson> {
  const db = createDb(env.UNICOU_DB);
  const [[row], results] = await runBatch(db, [
    db
      .select(groupCols)
      .from(groups)
      .where(and(eq(groups.id, gid), isNull(groups.deletedAt)))
      .limit(1),
    groupedMembers(db, eq(groupMembers.groupId, gid)),
  ]);
  if (!row) throw new AppError('common.errNotFound');
  return {
    id: row.id,
    name: renderGroupName(row.name, row.default_number, locale),
    sort: row.sort,
    created_at: row.created_at,
    members: results.map((x) => toMember(x, true, locale)),
  };
}

/** How many of the ids are active students of the course: every one must be (`assertStudents`). */
const studentsAmong = (db: Database, cid: string, userIds: readonly string[]) =>
  db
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

/** 400 fields.user_ids unless every id is an active student of the course. */
function assertStudents(found: { n: number } | undefined, userIds: readonly string[]): void {
  if ((found?.n ?? 0) !== userIds.length)
    throw new AppError('common.errValidation', { extra: { fields: { user_ids: 'group.validation.notStudent' } } });
}

/**
 * Puts the users in `gid`, out of whatever group of the course they are in: a student has one row per course
 * (ux_gm_course_user), so a move changes that row, and someone already there costs no write.
 */
function moveMembers(db: Database, cid: string, gid: string, userIds: readonly string[]): SQLWrapper[] {
  if (userIds.length === 0) return [];
  // insert().select(sql) lists every column in table order (group_id, user_id, course_id).
  return [seated(db, sql`SELECT ${gid}, ${jsonValue()}, ${cid} FROM ${jsonRows(JSON.stringify(userIds))}`)];
}

const seated = (db: Database, rows: SQL) =>
  db
    .insert(groupMembers)
    .select(rows)
    .onConflictDoUpdate({
      target: [groupMembers.courseId, groupMembers.userId],
      set: { groupId: sql`excluded.group_id` },
      setWhere: sql`${groupMembers.groupId} <> excluded.group_id`,
    });

/**
 * The next default group number: past the group count, skipping any number already used — by a marked
 * default group, or by a chosen name that reads as that default in either language (rows from before
 * 0012 included) — so a course never shows two groups with the same number.
 */
function nextDefaultNumber(results: readonly GroupName[]): number {
  const taken = new Set(results.map((r) => r.name));
  const used = new Set(results.map((r) => r.default_number).filter((n) => n !== null));
  let n = results.length + 1;
  while (used.has(n) || taken.has(defaultGroupName(n, 'zh-TW')) || taken.has(defaultGroupName(n, 'en'))) n++;
  return n;
}

async function writeGroups(db: Database, writes: readonly SQLWrapper[], options?: OneWriteOptions): Promise<void> {
  try {
    await oneWrite(db, writes, options);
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
  const db = createDb(env.UNICOU_DB);
  const userIds = input.user_ids ?? [];
  const [existing, [students]] = await runBatch(db, [groupNamesStmt(db, cid), studentsAmong(db, cid, userIds)]);
  if (existing.length >= POLICY.GROUPS_MAX) throw new AppError('group.errTooMany');
  assertStudents(students, userIds);
  const id = uuidv7();
  // No name typed: a marked default group (0012), stored canonically and rendered per viewer locale.
  const defaultNumber = input.name === undefined ? nextDefaultNumber(existing) : null;
  const name = input.name ?? defaultGroupName(defaultNumber ?? 1);
  const writes = [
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
  ];
  await writeGroups(db, writes, { first: lockCourse(cid), checks: [capacityCheck(cid, 'groups', 1)] });
  await notifyGroupsChanged(env, cid);
  return getGroup(env, id, await localeOf(env, actorId));
}

export async function updateGroup(
  env: Env,
  cid: string,
  gid: string,
  actorId: string,
  input: { name?: string | undefined; sort?: number | undefined },
  meta: RequestMeta,
): Promise<GroupJson> {
  const db = createDb(env.UNICOU_DB);
  await writeGroups(db, [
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
  return getGroup(env, gid, await localeOf(env, actorId));
}

/** PUT semantics: the group ends up with exactly `userIds` (others leave it; newcomers leave their old group). */
export async function setGroupMembers(
  env: Env,
  cid: string,
  gid: string,
  actorId: string,
  userIds: string[],
  meta: RequestMeta,
): Promise<GroupJson> {
  const db = createDb(env.UNICOU_DB);
  if (userIds.length > 0) assertStudents((await studentsAmong(db, cid, userIds))[0], userIds);
  await writeGroups(db, [
    db.delete(groupMembers).where(and(eq(groupMembers.groupId, gid), notInList(groupMembers.userId, userIds))),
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
  return getGroup(env, gid, await localeOf(env, actorId));
}

export async function deleteGroup(env: Env, cid: string, gid: string, actorId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  await oneWrite(db, [
    db.delete(groupMembers).where(eq(groupMembers.groupId, gid)),
    db
      .update(groups)
      .set({ deletedAt: now() })
      .where(and(eq(groups.id, gid), isNull(groups.deletedAt))),
    auditInsert(db, { actorId, courseId: cid, action: 'group.delete', targetType: 'group', targetId: gid, ...meta }),
  ]);
  await notifyGroupsChanged(env, cid);
}

const retireGroups = (db: Database, cid: string, t: number) =>
  db
    .update(groups)
    .set({ deletedAt: t })
    .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt)));

export async function disbandAll(env: Env, cid: string, actorId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  await oneWrite(db, [
    db.delete(groupMembers).where(eq(groupMembers.courseId, cid)),
    retireGroups(db, cid, now()),
    auditInsert(db, { actorId, courseId: cid, action: 'group.disband_all', targetType: 'course', targetId: cid, ...meta }),
  ]);
  await notifyGroupsChanged(env, cid);
}

// ── the whole arrangement (docs/11-mcp-server.md §8) ────
/** GET /courses/{cid}/groups/layout: every group with who is in it, under stored names, so that two people read the same. */
export async function groupLayout(env: Env, cid: string) {
  const db = createDb(env.UNICOU_DB);
  const [list, members] = await runBatch(db, [
    db
      .select({ id: groups.id, name: groups.name })
      .from(groups)
      .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt)))
      .orderBy(groups.sort, groups.createdAt, groups.id),
    groupedMembers(db, eq(groupMembers.courseId, cid)),
  ]);
  const inGroup = (id: string) =>
    members
      .filter((m) => m.group_id === id)
      .map((m) => ({ user_id: m.user_id, display_name: m.display_name }))
      // Not by seat: a new seating order is no change of the groups.
      .sort((a, b) => (a.user_id < b.user_id ? -1 : 1));
  return { groups: list.map((g) => ({ ...g, members: inGroup(g.id) })) };
}

/**
 * PUT /courses/{cid}/groups/layout: the course has exactly these groups with these members. A group deleted in the last 30 days
 * comes back, one that is not named is deleted. Students who have left the course meanwhile are passed over.
 */
export async function setGroupLayout(
  env: Env,
  cid: string,
  actorId: string,
  layout: readonly { id: string; user_ids: string[] }[],
  meta: RequestMeta,
) {
  const db = createDb(env.UNICOU_DB);
  const ids = layout.map((g) => g.id);
  const t = now();
  const there = await db
    .select({ id: groups.id })
    .from(groups)
    .where(
      and(
        eq(groups.courseId, cid),
        inList(groups.id, ids),
        or(isNull(groups.deletedAt), gte(groups.deletedAt, t - POLICY.AI_CHANGE_RETENTION)),
      ),
    );
  if (there.length !== ids.length) throw new AppError('common.errNotFound');
  const seats = layout.flatMap((g) => g.user_ids.map((u) => ({ g: g.id, u })));
  const others = db
    .update(groups)
    .set({ deletedAt: t })
    .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt), notInList(groups.id, ids)));
  const writes = [
    db.delete(groupMembers).where(
      and(
        eq(groupMembers.courseId, cid),
        notInList(
          groupMembers.userId,
          seats.map((s) => s.u),
        ),
      ),
    ),
    db
      .update(groups)
      .set({ deletedAt: null })
      .where(and(eq(groups.courseId, cid), inList(groups.id, ids))),
    seated(
      db,
      sql`SELECT ${jsonCol('j', 'g')}, ${jsonCol('j', 'u')}, ${cid} FROM ${jsonRows(JSON.stringify(seats), 'j', ['g', 'u'])}
          JOIN course_members cm ON cm.course_id = ${cid} AND cm.user_id = ${jsonCol('j', 'u')} AND cm.status = 'active' AND cm.course_role = 'student'`,
    ),
    auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'group.layout',
      targetType: 'course',
      targetId: cid,
      details: { groups: ids.length, students: seats.length },
      ...meta,
    }),
  ];
  // The groups that go are deleted first: one that comes back may have had the name of one of them.
  await writeGroups(db, writes, { first: [lockCourse(cid), others] });
  await notifyGroupsChanged(env, cid);
  return groupLayout(env, cid);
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
  const writes = [
    // Members no longer in the class; everyone else moves to a new group below.
    db.delete(groupMembers).where(
      and(
        eq(groupMembers.courseId, cid),
        notInList(
          groupMembers.userId,
          members.map((m) => m.u),
        ),
      ),
    ),
    // insert().select(sql) lists every column in table order; deleted_at is NULL, default_number last (0012).
    db.insert(groups).select(
      sql`SELECT ${jsonCol('j', 'id')}, ${cid}, ${jsonCol('j', 'name')}, ${jsonCol('j', 'sort')}, ${t}, NULL, ${jsonCol('j', 'number')}
              FROM ${jsonRows(JSON.stringify(newGroups), 'j', ['email', 'g', 'group', 'id', 'name', 'number', 'sort', 'u'])}`,
    ),
    seated(
      db,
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
  ];
  // The old groups go first: a new one may take the name of an old one (unique among the groups not deleted). The lock is a statement
  // of its own so that a second tap retires the groups the first one made, instead of colliding with their names.
  await writeGroups(db, writes, { first: [lockCourse(cid), retireGroups(db, cid, t)] });
  await notifyGroupsChanged(env, cid);
  return listGroups(await runRead(db, groupsRead(db, cid, actorId)), { staff: true, locale: await localeOf(env, actorId) });
}

// ── import (T-ROS-10) ───────────────────────────────────
/** Groups named by the valid rows of an import preview, with whether each already exists. */
export function importGroups(current: readonly GroupName[], rows: readonly { status: string; group: string | null }[]): ImportGroup[] {
  const counts = new Map<string, number>();
  for (const r of rows) if (r.status !== 'error' && r.group !== null) counts.set(r.group, (counts.get(r.group) ?? 0) + 1);
  const existing = new Set(current.map((r) => r.name));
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
