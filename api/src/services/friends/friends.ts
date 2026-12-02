/**
 * Friends (SDD §22.13): a user hands out a personal friend code; entering someone's code sends them a
 * request (or accepts theirs, when they already asked); accepted friends see each other's week timetable.
 * Nobody can be found by name or e-mail — only a code someone chose to share leads to them.
 */
import { and, eq, isNull, or, sql } from 'drizzle-orm';
import { createDb, friendships as f, users } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { isUniqueViolation } from '../roster/members';
import { listMyCourses } from '../courses/courses';
import { listPersonalEntries } from '../timetable/personal';

const pair = (a: string, b: string) => (a < b ? { lo: a, hi: b } : { lo: b, hi: a });
const mine = (uid: string) => or(eq(f.userLo, uid), eq(f.userHi, uid));
const pairWhere = (a: string, b: string) => {
  const p = pair(a, b);
  return and(eq(f.userLo, p.lo), eq(f.userHi, p.hi));
};

function newCode(): string {
  const bytes = new Uint8Array(POLICY.FRIEND_CODE_LENGTH);
  crypto.getRandomValues(bytes);
  return [...bytes].map((b) => POLICY.JOIN_CODE_ALPHABET[b & 31]).join('');
}

/** The user's friend code, made on first use (retried on the rare collision). */
export async function friendCodeOf(env: Env, userId: string, reset = false): Promise<string> {
  const db = createDb(env.UNICOU_DB);
  if (!reset) {
    const [row] = await db.select({ code: users.friendCode }).from(users).where(eq(users.id, userId)).limit(1);
    if (row?.code) return row.code;
  }
  for (let i = 0; i < 5; i++) {
    const code = newCode();
    try {
      await db.update(users).set({ friendCode: code }).where(eq(users.id, userId));
      return code;
    } catch (e) {
      if (!isUniqueViolation(e)) throw e;
    }
  }
  throw new AppError('common.errInternal');
}

interface FriendUser {
  user_id: string;
  display_name: string;
}

/** GET /me/friends: the code, accepted friends, and requests both ways. */
export async function listFriends(env: Env, userId: string) {
  const other = sql<string>`CASE WHEN ${f.userLo} = ${userId} THEN ${f.userHi} ELSE ${f.userLo} END`;
  const rows = await createDb(env.UNICOU_DB)
    .select({ other, status: f.status, requested_by: f.requestedBy, created_at: f.createdAt, name: users.displayName })
    .from(f)
    .innerJoin(users, and(eq(users.id, other), isNull(users.deletedAt)))
    .where(mine(userId))
    .orderBy(users.displayName);
  const pick = (r: (typeof rows)[number]): FriendUser & { since: number } => ({
    user_id: r.other,
    display_name: r.name,
    since: r.created_at,
  });
  return {
    code: await friendCodeOf(env, userId),
    friends: rows.filter((r) => r.status === 'accepted').map(pick),
    incoming: rows.filter((r) => r.status === 'pending' && r.requested_by !== userId).map(pick),
    outgoing: rows.filter((r) => r.status === 'pending' && r.requested_by === userId).map(pick),
  };
}

/**
 * POST /me/friends/requests {code}. A request to someone who already asked you accepts it. Already friends
 * or already asked: no change (the result says which). Codes are not case-sensitive.
 */
export async function requestFriend(
  env: Env,
  userId: string,
  rawCode: string,
): Promise<{ status: 'pending' | 'accepted'; user: FriendUser }> {
  const code = rawCode.trim().toUpperCase();
  const db = createDb(env.UNICOU_DB);
  const [target] = await db
    .select({ id: users.id, name: users.displayName })
    .from(users)
    .where(and(eq(users.friendCode, code), isNull(users.deletedAt), eq(users.isActive, true), eq(users.isBanned, false)))
    .limit(1);
  if (target === undefined) throw new AppError('friends.errCodeInvalid');
  if (target.id === userId) throw new AppError('friends.errSelf');
  const user = { user_id: target.id, display_name: target.name };
  const [existing] = await db.select().from(f).where(pairWhere(userId, target.id)).limit(1);
  const t = now();
  if (existing !== undefined) {
    if (existing.status === 'accepted') throw new AppError('friends.errAlreadyFriends');
    if (existing.requestedBy === userId) return { status: 'pending', user };
    await db.update(f).set({ status: 'accepted', acceptedAt: t }).where(pairWhere(userId, target.id));
    return { status: 'accepted', user };
  }
  const [{ n } = { n: 0 }] = await db
    .select({ n: sql<number>`COUNT(*)` })
    .from(f)
    .where(mine(userId));
  if (n >= POLICY.FRIENDS_MAX) throw new AppError('friends.errTooMany');
  const p = pair(userId, target.id);
  await db.insert(f).values({ userLo: p.lo, userHi: p.hi, requestedBy: userId, status: 'pending', createdAt: t }).onConflictDoNothing();
  return { status: 'pending', user };
}

/** POST /me/friends/{uid}/accept: accept a request [other] sent. */
export async function acceptFriend(env: Env, userId: string, other: string): Promise<void> {
  const res = await createDb(env.UNICOU_DB)
    .update(f)
    .set({ status: 'accepted', acceptedAt: now() })
    .where(and(pairWhere(userId, other), eq(f.status, 'pending'), eq(f.requestedBy, other)));
  if ((res as { meta?: { changes?: number } }).meta?.changes === 0) throw new AppError('common.errNotFound');
}

/** DELETE /me/friends/{uid}: unfriend, decline their request or cancel yours. Idempotent. */
export async function removeFriend(env: Env, userId: string, other: string): Promise<void> {
  await createDb(env.UNICOU_DB).delete(f).where(pairWhere(userId, other));
}

async function areFriends(env: Env, a: string, b: string): Promise<boolean> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ s: f.status })
    .from(f)
    .where(and(pairWhere(a, b), eq(f.status, 'accepted')))
    .limit(1);
  return row !== undefined;
}

/**
 * GET /me/friends/{uid}/timetable: a friend's week — the meetings of the active courses they can see (title,
 * instructor, room, times from each course's own table) and their hand-added classes. Nothing else of theirs.
 */
export async function friendTimetable(env: Env, userId: string, other: string) {
  if (other === userId || !(await areFriends(env, userId, other))) throw new AppError('friends.errNotFriends');
  const [courses, personal, [u]] = await Promise.all([
    listMyCourses(env, other),
    listPersonalEntries(env, other),
    createDb(env.UNICOU_DB).select({ name: users.displayName }).from(users).where(eq(users.id, other)).limit(1),
  ]);
  return {
    user_id: other,
    display_name: u?.name ?? '',
    periods: personal.periods,
    courses: courses
      .filter((c) => c.meetings.length > 0)
      .map((c) => ({ id: c.id, title: c.title, owner_name: c.owner_name, periods: c.periods, meetings: c.meetings })),
    entries: personal.entries,
  };
}
