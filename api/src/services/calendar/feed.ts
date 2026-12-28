/**
 * Personal calendar subscription (C-FBK-03; SDD §22.29, migration 0006 calendar_feeds).
 *  - GET/POST/PATCH/DELETE /me/calendar-feed: the owner turns the feed on (POST also resets the link), changes
 *    whether assignment due dates are included, or turns it off.
 *  - GET /calendar/{token}.ics (no sign-in): the week of the owner's active courses (each course's own period
 *    table) and hand-added classes, repeating weekly over the course's own dates (courseDates) or else the current term
 *    (Taiwanese semesters: August–January, February–July, Asia/Taipei), plus — when chosen — due dates of the published assignments of those courses.
 * The token is 32 random bytes and carries nothing else; only its SHA-256 is stored, so the link is shown once (when the
 * feed is turned on or reset) and a database read does not hand out working subscriptions. Deleted, banned or switched-off
 * accounts get 404.
 */
import { and, asc, eq, gte, inArray, isNull, lt, ne } from 'drizzle-orm';
import { assignments, calendarFeeds, createDb, users, type Database } from '../../db';
import { read, type Read } from '../../db/read';
import type { Env } from '../../env';
import { randomToken, sha256Hex } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { DAY, MINUTE, now } from '../../lib/time';
import { termIndex, termStart } from '../admin/statsTime';
import type { MyCourse } from '../courses/courses';
import { DEFAULT_REGION, isRegion, onTimetable, regionZone, sameDayIn } from '../courses/terms';
import { weekOfUser } from '../timetable/personal';
import { buildCalendar, ICS_TZID, type CalendarEvent } from './ics';

/** base64url of 32 bytes. */
export const FEED_TOKEN = /^[A-Za-z0-9_-]{43}$/;
/** Assignment due dates in one feed at most (newest terms are small; this only bounds a pathological account). */
const MAX_ASSIGNMENTS = 500;
/** last_fetched_at is written at most this often. */
const FETCH_MARK_EVERY = 10 * MINUTE;

export interface FeedJson {
  enabled: boolean;
  /** https URL of the feed; set only in the answer to POST (turn on / reset), null when off or on a later read. */
  url: string | null;
  include_assignments: boolean;
  created_at: number | null;
  last_fetched_at: number | null;
}

export function feedUrl(origin: string, token: string): string {
  return `${origin}/api/v1/calendar/${token}.ics`;
}

type FeedRow = typeof calendarFeeds.$inferSelect;

/** `token` is only known right after create / reset; every later read of the feed has `url: null` (enabled stays true). */
function toJson(row: FeedRow | undefined, origin: string, token: string | null = null): FeedJson {
  if (row === undefined) return { enabled: false, url: null, include_assignments: false, created_at: null, last_fetched_at: null };
  return {
    enabled: true,
    url: token === null ? null : feedUrl(origin, token),
    include_assignments: row.includeAssignments,
    created_at: row.createdAt,
    last_fetched_at: row.lastFetchedAt,
  };
}

/** GET /me/calendar-feed: makes the answer from the origin the link is built on. */
export function feedRead(db: Database, userId: string): Read<(origin: string) => FeedJson> {
  const feed = db.select().from(calendarFeeds).where(eq(calendarFeeds.userId, userId)).limit(1);
  return read(
    [feed],
    ([[row]]) =>
      (origin) =>
        toJson(row, origin),
  );
}

/** POST: turns the feed on with a fresh token; when it is already on, the old link stops working (reset). */
export async function createOrResetFeed(
  env: Env,
  userId: string,
  origin: string,
  input: { include_assignments?: boolean | undefined },
): Promise<FeedJson> {
  const t = now();
  const token = randomToken(32);
  const tokenHash = await sha256Hex(token);
  const include = input.include_assignments;
  const [row] = await createDb(env.UNICOU_DB)
    .insert(calendarFeeds)
    .values({ userId, tokenHash, includeAssignments: include ?? false, createdAt: t, updatedAt: t, lastFetchedAt: null })
    .onConflictDoUpdate({
      target: calendarFeeds.userId,
      // Not said: a feed that is on keeps its choice.
      set: {
        tokenHash,
        ...(include === undefined ? {} : { includeAssignments: include }),
        createdAt: t,
        updatedAt: t,
        lastFetchedAt: null,
      },
    })
    .returning();
  return toJson(row, origin, token);
}

/** PATCH: options of a feed that is on; the link stays. */
export async function updateFeed(env: Env, userId: string, origin: string, input: { include_assignments: boolean }): Promise<FeedJson> {
  const [row] = await createDb(env.UNICOU_DB)
    .update(calendarFeeds)
    .set({ includeAssignments: input.include_assignments, updatedAt: now() })
    .where(eq(calendarFeeds.userId, userId))
    .returning();
  if (row === undefined) throw new AppError('calendar.errFeedNotFound');
  return toJson(row, origin);
}

/** DELETE: turns the feed off (idempotent); the link stops working. */
export async function deleteFeed(env: Env, userId: string): Promise<void> {
  await createDb(env.UNICOU_DB).delete(calendarFeeds).where(eq(calendarFeeds.userId, userId));
}

/** The current term [start, end) in Asia/Taipei: 1 August – 1 February, or 1 February – 1 August. */
export function currentTerm(at: number): { index: number; start: number; end: number } {
  const index = termIndex(at);
  return { index, start: termStart(index), end: termStart(index + 1) };
}

/**
 * When a course's classes repeat, and what names that period in the event's UID (SDD §22.71). Bounds are midnights in
 * the course's region; when falling back to the current Taiwanese term, its dates become midnights in that region.
 *  - A term: its own bounds, the UID numbered by the Taiwanese term index of the start date (kept stable across regions);
 *    a course that names no term repeats over the current Taiwanese one.
 *  - Dates picked by hand: those dates. No end: from its start (or the day it was made) to the end of the next Taiwanese
 *    term, a bound that moves twice a year, so the feed's ETag holds in between. Neither UID changes when the bounds do.
 */
export function courseDates(
  c: Pick<MyCourse, 'date_mode' | 'region' | 'starts_at' | 'ends_at' | 'created_at'>,
  current: { index: number; start: number; end: number },
): { term: { start: number; end: number }; uid: string } {
  const region = isRegion(c.region) ? c.region : DEFAULT_REGION;
  const tz = regionZone(region);
  const day = (at: number) => sameDayIn(region, at, tz);
  // A bound of a Taiwanese term, on the same date in the course's region.
  const fromTaiwan = (at: number) => sameDayIn(DEFAULT_REGION, at, tz);
  if (c.date_mode === 'open') {
    return { term: { start: day(c.starts_at ?? c.created_at), end: fromTaiwan(termStart(current.index + 2)) }, uid: '' };
  }
  if (c.starts_at === null || c.ends_at === null) {
    return { term: { start: fromTaiwan(current.start), end: fromTaiwan(current.end) }, uid: `-t${current.index}` };
  }
  const uid = c.date_mode === 'range' ? '' : `-t${termIndex(sameDayIn(region, c.starts_at, ICS_TZID))}`;
  return { term: { start: day(c.starts_at), end: day(c.ends_at) }, uid };
}

const LABELS = {
  'zh-TW': { name: 'UniCou 課表', due: '作業截止：' },
  en: { name: 'UniCou timetable', due: 'Due: ' },
} as const;

function periodText(from: string, to: string): string {
  if (from === '' && to === '') return '';
  return from === to ? from : `${from}–${to}`;
}

/** The feed document of a token, or 404. Also marks when it was last read (throttled). */
export async function renderFeed(env: Env, token: string): Promise<{ body: string; stamp: number }> {
  if (!FEED_TOKEN.test(token)) throw new AppError('calendar.errFeedNotFound');
  const db = createDb(env.UNICOU_DB);
  const [row] = await db
    .select({
      userId: calendarFeeds.userId,
      includeAssignments: calendarFeeds.includeAssignments,
      lastFetchedAt: calendarFeeds.lastFetchedAt,
      locale: users.locale,
    })
    .from(calendarFeeds)
    .innerJoin(users, eq(users.id, calendarFeeds.userId))
    .where(
      and(
        eq(calendarFeeds.tokenHash, await sha256Hex(token)),
        isNull(users.deletedAt),
        eq(users.isActive, true),
        eq(users.isBanned, false),
      ),
    )
    .limit(1);
  if (row === undefined) throw new AppError('calendar.errFeedNotFound');
  const t = now();
  const labels = LABELS[row.locale === 'en' ? 'en' : 'zh-TW'];
  const term = currentTerm(t);
  const { courses, personal } = await weekOfUser(env, row.userId);
  const events: CalendarEvent[] = [];
  // A course of a term that has not begun joins the feed once it does (SDD §22.62).
  for (const c of courses.filter((x) => onTimetable(x, t))) {
    const tz = regionZone(isRegion(c.region) ? c.region : DEFAULT_REGION);
    const dates = courseDates(c, term);
    for (const m of c.meetings) {
      events.push({
        kind: 'weekly',
        uid: `meeting-${m.id}${dates.uid}@unicou`,
        tz,
        term: dates.term,
        summary: c.title,
        weekday: m.weekday,
        start_time: m.start_time,
        end_time: m.end_time,
        location: m.location,
        description: [periodText(m.from_label, m.to_label), c.owner_name ?? ''].filter((s) => s !== '').join(' · '),
      });
    }
  }
  for (const e of personal.entries) {
    events.push({
      kind: 'weekly',
      uid: `personal-${e.id}-t${term.index}@unicou`,
      summary: e.title,
      weekday: e.weekday,
      start_time: e.start_time,
      end_time: e.end_time,
      location: e.location,
      description: [periodText(e.from_label, e.to_label), e.teacher ?? ''].filter((s) => s !== '').join(' · '),
    });
  }
  if (row.includeAssignments && courses.length > 0) {
    const titles = new Map(courses.map((c) => [c.id, c.title]));
    const due = await db
      .select({ id: assignments.id, course_id: assignments.courseId, title: assignments.title, due_at: assignments.dueAt })
      .from(assignments)
      .where(
        and(
          inArray(assignments.courseId, [...titles.keys()]),
          ne(assignments.status, 'draft'),
          isNull(assignments.deletedAt),
          gte(assignments.dueAt, term.start),
          lt(assignments.dueAt, term.start + 366 * DAY),
        ),
      )
      .orderBy(asc(assignments.dueAt), asc(assignments.id))
      .limit(MAX_ASSIGNMENTS);
    for (const a of due) {
      if (a.due_at === null) continue;
      events.push({
        kind: 'instant',
        uid: `assignment-${a.id}@unicou`,
        summary: `${labels.due}${a.title}`,
        at: a.due_at,
        description: titles.get(a.course_id) ?? null,
      });
    }
  }
  if (row.lastFetchedAt === null || t - row.lastFetchedAt >= FETCH_MARK_EVERY) {
    try {
      await db.update(calendarFeeds).set({ lastFetchedAt: t }).where(eq(calendarFeeds.userId, row.userId));
    } catch {
      // Only a display hint.
    }
  }
  // DTSTAMP: the hour of generation (RFC 5545 §3.8.7.2 with METHOD). The route leaves it out of the ETag.
  const stamp = Math.floor(t / (60 * MINUTE)) * 60 * MINUTE;
  return { body: buildCalendar({ name: labels.name, stamp, term, events }), stamp };
}
