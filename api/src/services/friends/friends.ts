/**
 * Friends and usernames (SDD §22.13). People find each other only through what someone chose to share: a username
 * link (https://<site>/@username → public profile, request by username when the owner takes requests) or a
 * friend pass (QR, shown in person; works even when requests by username are closed). Every request stays pending
 * until the other side accepts it. Accepted friends see each other's week unless it is set to private;
 * a public timetable is visible to anyone with the link. Nobody can be searched by name or e-mail.
 */
import { notifyFriendsChanged } from '../live/liveClient';
import { and, eq, isNotNull, isNull, ne, or, sql } from 'drizzle-orm';
import { createDb, friendships as f, users, writtenRows, type Database } from '../../db';
import { read, readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { issueFriendPass, verifyFriendPass } from '../../lib/friendPass';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { blockRead } from '../safety/safety';
import { onTimetable } from '../courses/terms';
import { personalEntriesRead, weekOfUser } from '../timetable/personal';
import type { AvatarVisibility, TimetableVisibility } from '../accounts/users';

const pair = (a: string, b: string) => (a < b ? { lo: a, hi: b } : { lo: b, hi: a });
const mine = (uid: string) => or(eq(f.userLo, uid), eq(f.userHi, uid));
const pairWhere = (a: string, b: string) => {
  const p = pair(a, b);
  return and(eq(f.userLo, p.lo), eq(f.userHi, p.hi));
};
/** An account people can reach: not deleted, banned, switched off, or a never-claimed invitation. */
/** An account people can reach. */
export const reachable = and(isNull(users.deletedAt), eq(users.isActive, true), eq(users.isBanned, false), isNotNull(users.activatedAt));

export type Relationship = 'self' | 'friends' | 'outgoing' | 'incoming' | 'none';

interface FriendUser {
  user_id: string;
  username: string | null;
  display_name: string;
}

/** Someone on the lists; the picture when this viewer may see it. */
type ListedUser = FriendUser & { avatar_url: string | null; since: number };

/** GET /me/friends: accepted friends, requests both ways, and how many wait for an answer (badge). */
export function friendsRead(db: Database, userId: string) {
  const other = sql<string>`CASE WHEN ${f.userLo} = ${userId} THEN ${f.userHi} ELSE ${f.userLo} END`;
  const all = db
    .select({
      other,
      status: f.status,
      requested_by: f.requestedBy,
      created_at: f.createdAt,
      accepted_at: f.acceptedAt,
      username: users.username,
      name: users.displayName,
      avatar: users.avatarUrl,
      avatar_visibility: users.avatarVisibility,
      visibility: users.timetableVisibility,
    })
    .from(f)
    .innerJoin(users, and(eq(users.id, other), isNull(users.deletedAt)))
    .where(mine(userId))
    .orderBy(users.displayName);
  return read([all], ([rows]) => friendsOf(rows, userId));
}

type FriendRow = {
  other: string;
  status: string;
  requested_by: string;
  created_at: number;
  username: string | null;
  name: string;
  avatar: string | null;
  avatar_visibility: AvatarVisibility;
  visibility: string;
};

function friendsOf(rows: readonly FriendRow[], userId: string) {
  const pick = (r: FriendRow): ListedUser => ({
    user_id: r.other,
    username: r.username,
    display_name: r.name,
    avatar_url: avatarVisibleTo(r.avatar_visibility, r.status === 'accepted' ? 'friends' : 'none') ? r.avatar : null,
    since: r.created_at,
  });
  const incoming = rows.filter((r) => r.status === 'pending' && r.requested_by !== userId).map(pick);
  return {
    // `timetable_visible`: false when the friend set their timetable to private (the timetable endpoint refuses).
    friends: rows.filter((r) => r.status === 'accepted').map((r) => ({ ...pick(r), timetable_visible: r.visibility !== 'private' })),
    incoming,
    outgoing: rows.filter((r) => r.status === 'pending' && r.requested_by === userId).map(pick),
    incoming_count: incoming.length,
  };
}

/** The timetable page in one read: the caller's own classes and the friends row above them. */
export const timetablePageRead = (db: Database, userId: string) =>
  readTogether({ personal: personalEntriesRead(db, userId), friends: friendsRead(db, userId) });

/**
 * How many requests wait for this user's answer, counted like `incoming_count` above (the requester still exists).
 * One statement for GET /me/home's batch: the App's badge comes from Home, not from a GET /me/friends on every start.
 */
export function incomingRequestCount(db: Database, userId: string) {
  const other = sql<string>`CASE WHEN ${f.userLo} = ${userId} THEN ${f.userHi} ELSE ${f.userLo} END`;
  return db
    .select({ n: sql<number>`COUNT(*)` })
    .from(f)
    .innerJoin(users, and(eq(users.id, other), isNull(users.deletedAt)))
    .where(and(mine(userId), eq(f.status, 'pending'), ne(f.requestedBy, userId)));
}

/** What GET /me/friends/pass shows next to the pass. */
export function usernameRead(db: Database, userId: string) {
  return read([db.select({ username: users.username }).from(users).where(eq(users.id, userId)).limit(1)], ([[u]]) => u?.username ?? null);
}

/** GET /me/friends/pass: a fresh friend pass (QR) for the signed-in user. */
export async function myFriendPass(env: Env, userId: string, username: string | null) {
  return { ...(await issueFriendPass(env.SECRET_KEY, userId)), username };
}

/** Exactly one of the two (the schema enforces it); `username` already normalized. */
export interface FriendRequestInput {
  username?: string | undefined;
  pass?: string | undefined;
}

/**
 * POST /me/friends/requests {username} | {pass}. Always a pending request the other side must accept, except that
 * a request to someone who already asked you accepts theirs. Already asked: no change (status 'pending').
 * By username: only when the target takes requests (friend_requests_open), else friends.errRequestsClosed.
 * By pass: works either way; a pass from an earlier step is still good while the holder takes requests, otherwise
 * it must be the current step ± 1 (friends.errPassExpired).
 */
export async function requestFriend(
  env: Env,
  userId: string,
  input: FriendRequestInput,
): Promise<{ status: 'pending' | 'accepted'; user: FriendUser }> {
  const db = createDb(env.UNICOU_DB);
  const cols = { id: users.id, username: users.username, name: users.displayName, open: users.friendRequestsOpen };
  let target: { id: string; username: string | null; name: string; open: boolean } | undefined;
  if (input.username !== undefined) {
    [target] = await db
      .select(cols)
      .from(users)
      .where(and(eq(users.username, input.username), reachable))
      .limit(1);
    if (target === undefined) throw new AppError('friends.errUserNotFound');
  } else {
    const check = await verifyFriendPass(env.SECRET_KEY, input.pass ?? '');
    if (!check.valid && check.reason !== 'expired') throw new AppError('friends.errPassInvalid');
    [target] = await db
      .select(cols)
      .from(users)
      .where(and(eq(users.id, check.userId), reachable))
      .limit(1);
    if (target === undefined) throw new AppError('friends.errPassInvalid');
    if (!check.valid && !target.open) throw new AppError('friends.errPassExpired');
  }
  if (target.id === userId) throw new AppError('friends.errSelf');
  const { block, existing, n } = await runRead(
    db,
    readTogether({
      block: blockRead(db, userId, target.id),
      existing: read([db.select().from(f).where(pairWhere(userId, target.id)).limit(1)], ([[row]]) => row),
      n: read(
        [
          db
            .select({ n: sql<number>`COUNT(*)` })
            .from(f)
            .where(mine(userId)),
        ],
        ([[row]]) => row?.n ?? 0,
      ),
    }),
  );
  // A block either way reads as no such person, so the blocked side learns nothing.
  if (block.byViewer || block.byOther) {
    throw new AppError(input.username !== undefined ? 'friends.errUserNotFound' : 'friends.errPassInvalid');
  }
  const user = { user_id: target.id, username: target.username, display_name: target.name };
  const t = now();
  if (existing !== undefined) {
    if (existing.status === 'accepted') throw new AppError('friends.errAlreadyFriends');
    if (existing.requestedBy === userId) return { status: 'pending', user };
    await db.update(f).set({ status: 'accepted', acceptedAt: t }).where(pairWhere(userId, target.id));
    await notifyFriendsChanged(env, target.id);
    return { status: 'accepted', user };
  }
  if (input.username !== undefined && !target.open) throw new AppError('friends.errRequestsClosed');
  if (n >= POLICY.FRIENDS_MAX) throw new AppError('friends.errTooMany');
  const p = pair(userId, target.id);
  await db.insert(f).values({ userLo: p.lo, userHi: p.hi, requestedBy: userId, status: 'pending', createdAt: t }).onConflictDoNothing();
  await notifyFriendsChanged(env, target.id);
  return { status: 'pending', user };
}

/** POST /me/friends/{uid}/accept: accept a request [other] sent. */
export async function acceptFriend(env: Env, userId: string, other: string): Promise<void> {
  const res = await createDb(env.UNICOU_DB)
    .update(f)
    .set({ status: 'accepted', acceptedAt: now() })
    .where(and(pairWhere(userId, other), eq(f.status, 'pending'), eq(f.requestedBy, other)));
  if (writtenRows(res) === 0) throw new AppError('common.errNotFound');
  await notifyFriendsChanged(env, other);
}

/** DELETE /me/friends/{uid}: unfriend, decline their request or cancel yours. Idempotent. */
export async function removeFriend(env: Env, userId: string, other: string): Promise<void> {
  const res = await createDb(env.UNICOU_DB).delete(f).where(pairWhere(userId, other));
  if (writtenRows(res) > 0) await notifyFriendsChanged(env, other);
}

/** How [viewer] stands with [other]. */
function relationshipRead(db: Database, viewer: string, other: string): Read<Relationship> {
  if (viewer === other) return read([], () => 'self');
  const row = db.select({ status: f.status, by: f.requestedBy }).from(f).where(pairWhere(viewer, other)).limit(1);
  return read([row], ([[r]]) => {
    if (r === undefined) return 'none';
    if (r.status === 'accepted') return 'friends';
    return r.by === viewer ? 'outgoing' : 'incoming';
  });
}

/** private → only the owner; friends → the owner and accepted friends; public → anyone, signed in or not. */
export function timetableVisibleTo(visibility: TimetableVisibility, rel: Relationship | null): boolean {
  if (rel === 'self' || visibility === 'public') return true;
  return visibility === 'friends' && rel === 'friends';
}

/** self → only the owner; friends → the owner and accepted friends (a request is not one yet); everyone → anyone, signed in or not. */
function avatarVisibleTo(visibility: AvatarVisibility, rel: Relationship | null): boolean {
  if (rel === 'self' || visibility === 'everyone') return true;
  return visibility === 'friends' && rel === 'friends';
}

/**
 * A user's week as others see it: the meetings of the active courses they can see (title, instructor, room, times
 * from each course's own table, on the clock of its region) and their hand-added classes. Nothing else of theirs.
 */
async function weekOf(env: Env, user: { id: string; name: string }) {
  const { courses, personal } = await weekOfUser(env, user.id);
  return {
    user_id: user.id,
    display_name: user.name,
    periods: personal.periods,
    courses: courses
      .filter((c) => c.meetings.length > 0 && onTimetable(c, now()))
      .map((c) => ({ id: c.id, title: c.title, owner_name: c.owner_name, region: c.region, periods: c.periods, meetings: c.meetings })),
    entries: personal.entries,
  };
}

/** GET /me/friends/{uid}/timetable: accepted friends only, and not when the friend set it to private. */
export async function friendTimetable(env: Env, userId: string, other: string) {
  const db = createDb(env.UNICOU_DB);
  const friend = db
    .select({ name: users.displayName, visibility: users.timetableVisibility })
    .from(users)
    .where(eq(users.id, other))
    .limit(1);
  const { relationship, u } = await runRead(
    db,
    readTogether({ relationship: relationshipRead(db, userId, other), u: read([friend], ([[row]]) => row) }),
  );
  if (relationship !== 'friends') throw new AppError('friends.errNotFriends');
  if (u?.visibility === 'private') throw new AppError('friends.errTimetableHidden');
  return weekOf(env, { id: other, name: u?.name ?? '' });
}

/**
 * GET /users/@{username} (optional sign-in): the public profile behind a username link. `relationship` is null
 * for a signed-out visitor; `timetable` is the week (as in friendTimetable) when visible to this viewer, else null.
 * Deleted, banned, switched-off and unclaimed (invitation) accounts are 404.
 */
export async function publicProfile(env: Env, viewerId: string | null, username: string) {
  const db = createDb(env.UNICOU_DB);
  const [u] = await db
    .select({
      id: users.id,
      username: users.username,
      name: users.displayName,
      avatar: users.avatarUrl,
      avatarVisibility: users.avatarVisibility,
      open: users.friendRequestsOpen,
      visibility: users.timetableVisibility,
    })
    .from(users)
    .where(and(eq(users.username, username), reachable))
    .limit(1);
  if (u === undefined || u.username === null) throw new AppError('common.errNotFound');
  // Someone who blocked the viewer is not there for them; someone the viewer blocked shows without their week.
  const { block, relationship } = await runRead(
    db,
    readTogether({
      block: viewerId === null || viewerId === u.id ? read([], () => null) : blockRead(db, viewerId, u.id),
      relationship: viewerId === null ? read([], () => null) : relationshipRead(db, viewerId, u.id),
    }),
  );
  if (block?.byOther === true) throw new AppError('common.errNotFound');
  const blocked = block?.byViewer === true;
  return {
    user_id: u.id,
    username: u.username,
    display_name: u.name,
    avatar_url: !blocked && avatarVisibleTo(u.avatarVisibility, relationship) ? u.avatar : null,
    friend_requests_open: u.open,
    relationship,
    blocked,
    timetable: !blocked && timetableVisibleTo(u.visibility, relationship) ? await weekOf(env, { id: u.id, name: u.name }) : null,
  };
}
