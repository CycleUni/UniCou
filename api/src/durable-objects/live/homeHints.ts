/**
 * Home hints (SDD §9.4.1): what the course tells a member who is NOT in the course socket. A content event that concerns
 * people outside it (a new announcement, a published assignment, a direct message, a reply in a topic they follow) is
 * queued here by CourseLive; after LIVE_HOME_HINT_WINDOW_MS the queue is turned into at most ONE `home.hint` call per person
 * (UserLive.notify, the same call the attendance nudges use).
 *
 * Who hears it, in one statement for the whole window (members x users x courses):
 *  - active members whose Home socket may be open (users.home_live_until), of a course GET /me/home would list for them
 *    (not deleted, not archived, visible to students for a student) — and nobody else;
 *  - minus the people connected to this course's socket (they got the content event itself) and the author of the thing;
 *  - the audience of each hint: `members`, `staff`, `students`, `users` (named ids: a direct message goes to its one
 *    student, never to another), `topic` (the topic's author and its most recent repliers: one more grouped query);
 *  - a recipient who blocked the author of a reply is skipped (the hint names the author).
 * Over LIVE_HOME_FANOUT_MAX people the hint is dropped, not truncated (clients reconcile when they open the course).
 */
import { and, desc, eq, gt, inArray, isNull, ne, or, sql } from 'drizzle-orm';
import type { Database } from '../../db';
import { courseMembers, courses, discussionReplies, userBlocks, users } from '../../db';
import { POLICY } from '../../lib/policy';

export type HomeHintKind = 'announcement' | 'message' | 'assignment' | 'discussion';
export type HomeAudience = 'members' | 'staff' | 'students' | 'users' | 'topic';

/** What a Worker write tells CourseLive about the Home hint it may cause (rides on the content event: no extra call). */
export interface HomeHintSpec {
  kind: HomeHintKind;
  to: HomeAudience;
  /** `create` (new announcement / reply / message / published assignment) or `due` (assignment re-timed). */
  op: 'create' | 'due';
  /** The item (the topic for a reply). */
  id: string;
  title?: string;
  by?: string;
  /** The actor: never a recipient. */
  authorId?: string;
  /** `users`: the recipients. `topic`: the topic's author (the repliers are looked up). */
  userIds?: string[];
  /** Direct message: the thread's student. */
  studentId?: string;
  publishedAt?: number;
  dueAt?: number | null;
}

/** The wire form (`home.hint` frames and UserLive.notify). `n` events were folded into it. */
export interface HomeHint {
  course_id: string;
  course_title: string;
  kind: HomeHintKind;
  op: 'create' | 'due';
  n: number;
  id: string;
  title?: string;
  by?: string;
  author_id?: string;
  student_id?: string;
  published_at?: number;
  due_at?: number | null;
}

interface Pending {
  spec: HomeHintSpec;
  n: number;
  authors: Set<string>;
  userIds: Set<string>;
}

/** The hints of one window, folded: same kind, op and audience (and topic / thread) become one entry with a count. */
export class HomeHintQueue {
  private readonly entries = new Map<string, Pending>();

  get size(): number {
    return this.entries.size;
  }

  add(spec: HomeHintSpec): void {
    const scope = spec.to === 'topic' ? spec.id : spec.to === 'users' ? (spec.userIds ?? []).join(',') : '';
    const key = `${spec.kind}|${spec.op}|${spec.to}|${scope}`;
    const e = this.entries.get(key) ?? { spec, n: 0, authors: new Set<string>(), userIds: new Set<string>() };
    e.spec = spec;
    e.n++;
    if (spec.authorId !== undefined) e.authors.add(spec.authorId);
    for (const u of spec.userIds ?? []) e.userIds.add(u);
    this.entries.set(key, e);
  }

  take(): Pending[] {
    const all = [...this.entries.values()];
    this.entries.clear();
    return all;
  }
}

export type { Pending as PendingHint };

const broad = (a: HomeAudience) => a === 'members' || a === 'staff' || a === 'students';

/**
 * The hints per person for one window. `connected`: users with a socket in this course right now. Statements run one after
 * another (reads awaited together outside a transaction stay pending through Hyperdrive).
 */
export async function homeHintsFor(
  db: Database,
  courseId: string,
  pending: readonly Pending[],
  connected: ReadonlySet<string>,
  at: number,
): Promise<Map<string, HomeHint[]>> {
  const out = new Map<string, HomeHint[]>();
  if (pending.length === 0) return out;
  const cap = POLICY.LIVE_HOME_FANOUT_MAX;

  // Topic people: the author plus the most recent repliers, per topic (one grouped query for all topics of the window).
  const topicPeople = new Map<string, Set<string>>();
  const topicIds = pending.filter((p) => p.spec.to === 'topic').map((p) => p.spec.id);
  for (const p of pending) if (p.spec.to === 'topic') topicPeople.set(p.spec.id, new Set(p.userIds));
  if (topicIds.length > 0) {
    const lastAt = sql<number>`MAX(${discussionReplies.createdAt})`;
    const rows = await db
      .select({ topic: discussionReplies.topicId, uid: discussionReplies.authorId })
      .from(discussionReplies)
      .where(and(inArray(discussionReplies.topicId, topicIds), isNull(discussionReplies.deletedAt)))
      .groupBy(discussionReplies.topicId, discussionReplies.authorId)
      .orderBy(desc(lastAt))
      .limit(POLICY.LIVE_HOME_TOPIC_PEOPLE_MAX * topicIds.length);
    const per = new Map<string, number>();
    for (const r of rows) {
      const n = per.get(r.topic) ?? 0;
      if (n >= POLICY.LIVE_HOME_TOPIC_PEOPLE_MAX) continue;
      per.set(r.topic, n + 1);
      topicPeople.get(r.topic)?.add(r.uid);
    }
  }

  // The recipients, one statement. Only named people (`users`, `topic`): restrict to them; any broad hint: everyone with Home open.
  const restrictive = pending.every((p) => !broad(p.spec.to));
  const named = new Set<string>();
  for (const p of pending) {
    if (p.spec.to === 'users') for (const u of p.userIds) named.add(u);
    if (p.spec.to === 'topic') for (const u of topicPeople.get(p.spec.id) ?? []) named.add(u);
  }
  if (restrictive && named.size === 0) return out;
  const limit = restrictive ? Math.max(1, named.size) : cap + connected.size + 1;
  const rows = await db
    .select({ uid: courseMembers.userId, role: courseMembers.courseRole, title: courses.title })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .innerJoin(courses, eq(courses.id, courseMembers.courseId))
    .where(
      and(
        eq(courseMembers.courseId, courseId),
        eq(courseMembers.status, 'active'),
        gt(users.homeLiveUntil, at),
        isNull(users.deletedAt),
        eq(users.isActive, true),
        eq(users.isBanned, false),
        isNull(courses.deletedAt),
        isNull(courses.archivedAt),
        or(ne(courseMembers.courseRole, 'student'), eq(courses.visibleToStudents, true)),
        restrictive ? inArray(courseMembers.userId, [...named]) : undefined,
      ),
    )
    .limit(limit);
  const truncated = !restrictive && rows.length === limit;
  const reachable = rows.filter((r) => !connected.has(r.uid));

  // Per entry: who it concerns (audience, not the author), then the block check for replies.
  const chosen = pending.map((p) => {
    const who = reachable.filter((r) => {
      if (p.authors.has(r.uid)) return false;
      switch (p.spec.to) {
        case 'members':
          return true;
        case 'staff':
          return r.role !== 'student';
        case 'students':
          return r.role === 'student';
        case 'users':
          return p.userIds.has(r.uid);
        case 'topic':
          return topicPeople.get(p.spec.id)?.has(r.uid) === true;
      }
    });
    return { p, who };
  });
  const blockers = new Set<string>();
  const replyEntries = chosen.filter((c) => c.p.spec.to === 'topic' && c.who.length > 0);
  if (replyEntries.length > 0) {
    const authors = [...new Set(replyEntries.flatMap((c) => [...c.p.authors]))];
    const candidates = [...new Set(replyEntries.flatMap((c) => c.who.map((r) => r.uid)))];
    if (authors.length > 0) {
      const bl = await db
        .select({ blocker: userBlocks.blockerId })
        .from(userBlocks)
        .where(and(inArray(userBlocks.blockerId, candidates), inArray(userBlocks.blockedId, authors)));
      for (const b of bl) blockers.add(b.blocker);
    }
  }

  for (const { p, who } of chosen) {
    if (broad(p.spec.to) && (truncated || who.length > cap)) continue; // over the cap: dropped, clients catch up on open
    for (const r of who) {
      if (p.spec.to === 'topic' && blockers.has(r.uid)) continue;
      const s = p.spec;
      const hint: HomeHint = {
        course_id: courseId,
        course_title: r.title,
        kind: s.kind,
        op: s.op,
        n: p.n,
        id: s.id,
        ...(s.title === undefined ? {} : { title: s.title }),
        ...(s.by === undefined ? {} : { by: s.by }),
        ...(s.authorId === undefined ? {} : { author_id: s.authorId }),
        ...(s.studentId === undefined ? {} : { student_id: s.studentId }),
        ...(s.publishedAt === undefined ? {} : { published_at: s.publishedAt }),
        ...(s.dueAt === undefined ? {} : { due_at: s.dueAt }),
      };
      const list = out.get(r.uid);
      if (list === undefined) out.set(r.uid, [hint]);
      else list.push(hint);
    }
  }
  return out;
}
