/** Courses, join codes and folders (T-CRS-01～04, S-CRS-01～02). */
import { and, asc, desc, eq, gt, gte, inArray, isNotNull, isNull, ne, notExists, or, sql } from 'drizzle-orm';
import { courseMeetings, courseMembers, courses, createDb, folders, schools, users, type Database, runBatch, writtenRows } from '../../db';
import type { Env } from '../../env';
import { bumpVersion, bumpVersions, cached } from '../../lib/cache';
import { assertCap, capCount, capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { DAY, now } from '../../lib/time';
import { outcomeGuard } from '../../middleware/rateLimit';
import { appSemver, below } from '../exams/appVersion';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { notifyCourseChanged, notifyRosterChanged } from '../live/liveClient';
import { capacityGuard, isCapacityExceeded, lockCourse } from '../roster/capacity';
import {
  activeStudentCount,
  activeStudentCountStmt,
  bumpStatsRev,
  isUniqueViolation,
  membershipOf,
  studentNoHeld,
  upsertStudent,
} from '../roster/members';
import type { MeetingInput } from '../../schemas/courses';
import { type EffectivePeriods, type Period, defaultPeriodsSql, parsePeriods, resolvePeriods, schoolPeriodsRev } from '../periods/periods';
import { deriveMeeting, groupMeetings, meetingCols, meetingOrder, meetingsQuery, type MeetingJson, type MeetingRow } from './meetings';
import type { CourseRole } from './membership';
import { inList, jsonCol, jsonRows } from '../../lib/sql';
import {
  DEFAULT_REGION,
  REGION_IDS,
  dayStart,
  isRegion,
  isTermCode,
  selectableTerms,
  termOf,
  type DateMode,
  type RegionId,
  type Term,
} from './terms';
import { notifyCourseStaff } from '../notify/inbox';

export const courseNs = (cid: string) => `course:${cid}`;
export const userCoursesNs = (uid: string) => `user-courses:${uid}`;
const CACHE_TTL_S = 300;

/** 6 chars from the 32-symbol D-10 alphabet; 32 divides 256, so `byte & 31` is unbiased. */
export function generateJoinCode(): string {
  const bytes = new Uint8Array(POLICY.JOIN_CODE_LENGTH);
  crypto.getRandomValues(bytes);
  return [...bytes].map((b) => POLICY.JOIN_CODE_ALPHABET[b & 31]).join('');
}

interface CourseRow {
  id: string;
  owner_id: string;
  title: string;
  semester: string | null;
  description: string | null;
  join_code: string | null;
  join_code_enabled: number;
  visible_to_students: number;
  student_history_enabled: number;
  periods_json: string | null;
  archived_at: number | null;
  /** SDD §22.44. */
  is_sample: boolean;
  /** SDD §22.62: the term calendar and the term's bounds (null: the semester names no term). */
  term_region: string | null;
  term_starts_at: number | null;
  term_ends_at: number | null;
  /** SDD §22.71: whether those bounds are a term's, picked by hand, or an open course's (no end). */
  date_mode: DateMode;
  /** School-managed (roster sync); not part of the JSON. */
  school_id: string | null;
  rev: number;
  created_at: number;
  updated_at: number;
}

/** A course row plus its owner's display name (null: owner missing or deleted). */
interface CourseViewRow extends CourseRow {
  owner_name: string | null;
  /** School-level table of the owner's school (own → platform default); NULL = built-in. Not part of the JSON. */
  school_periods_json: string | null;
}

/** A course's timetable: effective period table (course → owner's school → platform default → built-in) and meetings with derived times. */
export interface Timetable {
  periods: EffectivePeriods;
  meetings: MeetingJson[];
}

export function timetableOf(coursePeriodsJson: string | null, schoolPeriodsJson: string | null, rows: readonly MeetingRow[]): Timetable {
  const periods = resolvePeriods(parsePeriods(coursePeriodsJson), 'course', parsePeriods(schoolPeriodsJson));
  return { periods, meetings: rows.map((m) => deriveMeeting(m, periods.periods)) };
}

/**
 * What the shared course-detail cache may hold: only the fields every member's JSON carries.
 * Staff-only fields (join_code, join_code_enabled, rev, updated_at) and fields no JSON carries
 * (owner_id, school_id, periods_json, school_periods_json) never enter the cache; staff reads fetch the
 * staff-only fields live (getCourseDetail). Allowlisted field by field, so a column added to
 * CourseRow later stays out of the cache until it is added here on purpose.
 */
type CachedCourseRow = Pick<
  CourseViewRow,
  | 'id'
  | 'title'
  | 'semester'
  | 'term_region'
  | 'term_starts_at'
  | 'term_ends_at'
  | 'date_mode'
  | 'description'
  | 'visible_to_students'
  | 'student_history_enabled'
  | 'archived_at'
  | 'owner_name'
  | 'is_sample'
  | 'created_at'
>;

function toCachedCourseView(view: { row: CourseViewRow } & Timetable): { row: CachedCourseRow } & Timetable {
  const r = view.row;
  return {
    row: {
      id: r.id,
      title: r.title,
      semester: r.semester,
      term_region: r.term_region,
      term_starts_at: r.term_starts_at,
      term_ends_at: r.term_ends_at,
      date_mode: r.date_mode,
      description: r.description,
      visible_to_students: r.visible_to_students,
      student_history_enabled: r.student_history_enabled,
      archived_at: r.archived_at,
      owner_name: r.owner_name,
      is_sample: r.is_sample,
      created_at: r.created_at,
    },
    periods: view.periods,
    meetings: view.meetings,
  };
}

function courseBaseJson(row: CachedCourseRow, role: CourseRole, { periods, meetings }: Timetable) {
  return {
    id: row.id,
    title: row.title,
    semester: row.semester,
    /** SDD §22.62: the term calendar, and when the term begins (on no timetable until then) and ends (archived then). */
    region: row.term_region,
    starts_at: row.term_starts_at,
    ends_at: row.term_ends_at,
    /** SDD §22.71. */
    date_mode: row.date_mode,
    description: row.description,
    role,
    visible_to_students: row.visible_to_students === 1,
    student_history_enabled: row.student_history_enabled === 1,
    archived_at: row.archived_at,
    owner_name: row.owner_name,
    is_sample: row.is_sample,
    created_at: row.created_at,
    periods,
    meetings,
  };
}

export function toCourseJson(row: CourseViewRow, role: CourseRole, timetable: Timetable) {
  const base = courseBaseJson(row, role, timetable);
  if (role === 'student') return base;
  return {
    ...base,
    rev: row.rev,
    join_code: row.join_code_enabled === 1 ? row.join_code : null,
    join_code_enabled: row.join_code_enabled === 1,
    updated_at: row.updated_at,
    /** SDD §22.75: made by the school's roster sync, so its dates follow the term (22.71). */
    school_managed: row.school_id !== null,
  };
}

/** Course columns in the CourseRow shape (snake_case; booleans normalized back to 0/1 by courseRowOf). */
const courseCols = {
  id: courses.id,
  owner_id: courses.ownerId,
  title: courses.title,
  semester: courses.semester,
  description: courses.description,
  join_code: courses.joinCode,
  join_code_enabled: courses.joinCodeEnabled,
  visible_to_students: courses.visibleToStudents,
  student_history_enabled: courses.studentHistoryEnabled,
  periods_json: courses.periodsJson,
  archived_at: courses.archivedAt,
  is_sample: courses.isSample,
  term_region: courses.termRegion,
  term_starts_at: courses.termStartsAt,
  term_ends_at: courses.termEndsAt,
  date_mode: courses.dateMode,
  school_id: courses.schoolId,
  rev: courses.rev,
  created_at: courses.createdAt,
  updated_at: courses.updatedAt,
};
type CourseSel = Omit<CourseRow, 'join_code_enabled' | 'visible_to_students' | 'student_history_enabled'> & {
  join_code_enabled: boolean;
  visible_to_students: boolean;
  student_history_enabled: boolean;
};
function courseRowOf<T extends CourseSel>(r: T): Omit<T, keyof CourseSel> & CourseRow {
  return {
    ...r,
    join_code_enabled: r.join_code_enabled ? 1 : 0,
    visible_to_students: r.visible_to_students ? 1 : 0,
    student_history_enabled: r.student_history_enabled ? 1 : 0,
  };
}

/** School-level table of the schools row LEFT JOINed (NULL row → default): its own table, else the default. */
const schoolPeriodsSql = sql<string | null>`COALESCE(${schools.periodsJson}, ${defaultPeriodsSql})`;

async function readCourse(env: Env, cid: string): Promise<CourseRow | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select(courseCols)
    .from(courses)
    .where(and(eq(courses.id, cid), isNull(courses.deletedAt)))
    .limit(1);
  return row ? courseRowOf(row) : null;
}

/** The course's own table and the school-level table it would fall back to (owner's school → platform default). */
async function readCoursePeriodsRow(
  env: Env,
  cid: string,
): Promise<{ periods_json: string | null; school_periods_json: string | null } | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ periods_json: courses.periodsJson, school_periods_json: schoolPeriodsSql })
    .from(courses)
    .leftJoin(users, eq(users.id, courses.ownerId))
    .leftJoin(schools, eq(schools.id, users.schoolId))
    .where(and(eq(courses.id, cid), isNull(courses.deletedAt)))
    .limit(1);
  return row ?? null;
}

/** Course row plus its timetable, in one D1 round trip. */
export async function loadCourseView(env: Env, cid: string): Promise<({ row: CourseViewRow } & Timetable) | null> {
  const db = createDb(env.UNICOU_DB);
  const [course, meetings] = await runBatch(db, [
    db
      .select({ ...courseCols, owner_name: users.displayName, school_periods_json: schoolPeriodsSql })
      .from(courses)
      .leftJoin(users, and(eq(users.id, courses.ownerId), isNull(users.deletedAt)))
      .leftJoin(schools, eq(schools.id, users.schoolId))
      .where(and(eq(courses.id, cid), isNull(courses.deletedAt))),
    meetingsQuery(db, [cid]),
  ]);
  const first = course[0];
  if (first === undefined) return null;
  const row: CourseViewRow = courseRowOf(first);
  return { row, ...timetableOf(row.periods_json, row.school_periods_json, meetings) };
}

/** Cache keys embed the school table's version: a school change re-keys every course cache (SDD §12.1). */
const timetableKey = async (env: Env, base: string) => `${base}:${await schoolPeriodsRev(env)}`;

// ── my courses (S-CRS-02) ───────────────────────────────
export interface MyCourse {
  id: string;
  title: string;
  semester: string | null;
  /** SDD §22.62: the term calendar and the term's bounds: timetables show the course only inside them
   * (terms.onTimetable); the daily archive takes it once they end. Null bounds: the semester names no term. */
  region: string | null;
  starts_at: number | null;
  ends_at: number | null;
  /** SDD §22.71: `term`, `range` (dates picked by hand) or `open` (no end). */
  date_mode: DateMode;
  created_at: number;
  role: CourseRole;
  visible_to_students: boolean;
  /** SDD §22.11: null = active. */
  archived_at: number | null;
  /** Owner's display_name; null when the owner is missing or deleted. */
  owner_name: string | null;
  /** SDD §22.44: a sample course (one-tap delete while nobody else is in it). */
  is_sample: boolean;
  periods: EffectivePeriods;
  meetings: MeetingJson[];
}

/**
 * The caller's courses: active memberships of undeleted courses; students only see courses visible to
 * students (T-CRS-06). `archived` (SDD §22.11) picks the active (default) or the archived ones. The active
 * set is also the course set of GET /me/home and the week timetable, so these rules live here only.
 */
export async function listMyCourses(env: Env, userId: string, opts: { archived?: boolean } = {}): Promise<MyCourse[]> {
  const archived = opts.archived === true;
  // Cache key 'list8:<a|n>:<school rev>': entries carry `periods`, derived meeting times (SDD §22.10), archived_at, owner_name
  // the term (SDD §22.62) and date_mode (SDD §22.71).
  return cached(env, userCoursesNs(userId), await timetableKey(env, `list8:${archived ? 'a' : 'n'}`), CACHE_TTL_S, async () => {
    const db = createDb(env.UNICOU_DB);
    const filter = and(
      eq(courseMembers.userId, userId),
      eq(courseMembers.status, 'active'),
      isNull(courses.deletedAt),
      archived ? isNotNull(courses.archivedAt) : isNull(courses.archivedAt),
      or(ne(courseMembers.courseRole, 'student'), eq(courses.visibleToStudents, true)),
    );
    const mine = db.select({ id: courses.id }).from(courseMembers).innerJoin(courses, eq(courses.id, courseMembers.courseId)).where(filter);
    const [rows, meetings] = await runBatch(db, [
      db
        .select({
          id: courses.id,
          title: courses.title,
          semester: courses.semester,
          region: courses.termRegion,
          starts_at: courses.termStartsAt,
          ends_at: courses.termEndsAt,
          date_mode: courses.dateMode,
          created_at: courses.createdAt,
          role: courseMembers.courseRole,
          visible_to_students: courses.visibleToStudents,
          archived_at: courses.archivedAt,
          is_sample: courses.isSample,
          periods_json: courses.periodsJson,
          owner_name: users.displayName,
          school_periods_json: schoolPeriodsSql,
        })
        .from(courseMembers)
        .innerJoin(courses, eq(courses.id, courseMembers.courseId))
        .leftJoin(users, and(eq(users.id, courses.ownerId), isNull(users.deletedAt)))
        .leftJoin(schools, eq(schools.id, users.schoolId))
        .where(filter)
        // Archived courses by term, newest first, those of no term last (one run, so the App shows one heading), then by
        // when they were archived (SDD §22.62). Postgres puts NULLs first in a descending order unless told otherwise.
        .orderBy(
          ...(archived ? [sql`${courses.semester} IS NULL`, sql`${courses.termStartsAt} DESC NULLS LAST`, desc(courses.archivedAt)] : []),
          desc(courses.createdAt),
          desc(courses.id),
        ),
      db
        .select(meetingCols)
        .from(courseMeetings)
        .where(inArray(courseMeetings.courseId, mine))
        .orderBy(...meetingOrder),
    ]);
    const byCourse = groupMeetings(meetings);
    // T-CRS-06: staff see hidden courses marked as such.
    return rows.map(({ periods_json, school_periods_json, ...r }) => ({
      ...r,
      ...timetableOf(periods_json, school_periods_json, byCourse.get(r.id) ?? []),
    }));
  });
}

// ── terms and the per-term course quota (SDD §22.62) ────
/**
 * A teacher puts a course in the current term or the next one of [region]: 400 fields.semester = semesterInvalid
 * (not how the region writes a term) or semesterNotSelectable (another term; `extra.current|next` name the two).
 */
export function checkSelectableTerm(region: RegionId, semester: string, at: number): Term {
  const { current, next } = selectableTerms(region, at);
  if (!isTermCode(region, semester))
    throw new AppError('common.errValidation', { extra: { fields: { semester: 'courses.validation.semesterInvalid' } } });
  if (semester !== current.code && semester !== next.code)
    throw new AppError('common.errValidation', {
      extra: { fields: { semester: 'courses.validation.semesterNotSelectable' }, current: current.code, next: next.code },
    });
  return semester === current.code ? current : next;
}

/**
 * 409 courses.errTermCourseLimit once [ownerId] has created COURSES_PER_TERM_MAX courses in the term (deleted ones
 * included; school-managed ones not). One indexed read; racing creates may pass it together, which only overshoots by
 * the few requests in flight.
 */
export async function checkTermQuota(env: Env, ownerId: string, region: RegionId, semester: string): Promise<void> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ n: sql<number>`COUNT(*)` })
    .from(courses)
    .where(and(eq(courses.ownerId, ownerId), eq(courses.termRegion, region), eq(courses.semester, semester), isNull(courses.schoolId)));
  if ((row?.n ?? 0) >= POLICY.COURSES_PER_TERM_MAX)
    throw new AppError('courses.errTermCourseLimit', { extra: { max: POLICY.COURSES_PER_TERM_MAX } });
}

/**
 * The same limit for courses in no term (SDD §22.71): those with dates picked by hand or no end that [ownerId] created in
 * the last year, deleted ones included. Asked when a course is created as one or becomes one.
 */
async function checkDatedQuota(env: Env, ownerId: string, at: number): Promise<void> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ n: sql<number>`COUNT(*)` })
    .from(courses)
    .where(
      and(
        eq(courses.ownerId, ownerId),
        gt(courses.createdAt, at - POLICY.COURSE_IDLE_DAYS * DAY),
        ne(courses.dateMode, 'term'),
        isNull(courses.schoolId),
      ),
    );
  if ((row?.n ?? 0) >= POLICY.COURSES_PER_TERM_MAX)
    throw new AppError('courses.errTermCourseLimit', { extra: { max: POLICY.COURSES_PER_TERM_MAX } });
}

/** The term calendar for [userId]'s next course: their last pick, else their school's, else the platform default. */
export async function regionOf(env: Env, userId: string): Promise<{ region: RegionId; own: string | null; school: string | null }> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ own: users.termRegion, school: schools.termRegion })
    .from(users)
    .leftJoin(schools, eq(schools.id, users.schoolId))
    .where(eq(users.id, userId))
    .limit(1);
  const own = row?.own ?? null;
  const school = row?.school ?? null;
  const pick = [own, school].find(isRegion);
  return { region: pick ?? DEFAULT_REGION, own, school };
}

/** GET /courses/terms: the caller's region and, for every region, the two terms a course may be put in now. */
export async function termChoices(env: Env, userId: string) {
  const { region } = await regionOf(env, userId);
  const t = now();
  return { region, regions: REGION_IDS.map((id) => ({ id, ...selectableTerms(id, t) })) };
}

/** What a request says about a course's dates (schemas/courses.ts has checked which fields go with which mode). */
export interface DatesInput {
  region?: RegionId | undefined;
  semester?: string | undefined;
  /** SDD §22.71; absent = `term` for a new course. */
  date_mode?: DateMode | undefined;
  start_date?: string | null | undefined;
  end_date?: string | null | undefined;
}

/**
 * A teacher's new course (create, copy, sample): the columns of its dates, in its region (theirs unless another is
 * picked): a term (the current one unless another is picked), dates picked by hand, or no end; checked against the quota.
 * [remember]: the region differs from their saved one, so it is saved.
 */
export async function newCourseDates(env: Env, ownerId: string, input: DatesInput, at: number) {
  const mine = await regionOf(env, ownerId);
  const region = input.region ?? mine.region;
  const mode = input.date_mode ?? 'term';
  const remember = input.region !== undefined && input.region !== mine.own;
  if (mode === 'term') {
    const term = checkSelectableTerm(region, input.semester ?? selectableTerms(region, at).current.code, at);
    await checkTermQuota(env, ownerId, region, term.code);
    return { region, columns: termColumns(region, term), remember };
  }
  const columns = datedColumns(mode, region, input);
  checkDates(columns, at);
  await checkDatedQuota(env, ownerId, at);
  return { region, columns, remember };
}

/** The columns of dates picked by hand (`range`) or of a course with no end (`open`): local midnights in [region]. */
function datedColumns(mode: 'range' | 'open', region: RegionId, input: DatesInput) {
  const { start_date: start, end_date: end } = input;
  return {
    dateMode: mode,
    semester: null,
    termRegion: region,
    termStartsAt: start == null ? null : dayStart(region, start),
    termEndsAt: end == null ? null : dayStart(region, end, 1),
    autoArchive: true,
  };
}

/** Dates picked by hand: not over yet, within COURSE_RANGE_MAX_DAYS of today, and no longer than that. */
function checkDates(c: { termStartsAt: number | null; termEndsAt: number | null }, at: number): void {
  const max = POLICY.COURSE_RANGE_MAX_DAYS * DAY;
  const { termStartsAt: start, termEndsAt: end } = c;
  const refuse = (field: string, key: string) => {
    throw new AppError('common.errValidation', {
      extra: { fields: { [field]: key }, max_days: POLICY.COURSE_RANGE_MAX_DAYS },
    });
  };
  if (end !== null && end <= at) refuse('end_date', 'courses.validation.dateEnded');
  if (start !== null && Math.abs(start - at) > max) refuse('start_date', 'courses.validation.dateTooFar');
  if (end !== null && end - at > max) refuse('end_date', 'courses.validation.dateTooFar');
  // Whole days, so that a daylight saving change inside the range does not matter.
  if (start !== null && end !== null && Math.round((end - start) / DAY) > POLICY.COURSE_RANGE_MAX_DAYS)
    refuse('end_date', 'courses.validation.dateTooLong');
}

/** The columns a course's term sets (create, copy, edit); a new term turns the automatic archive back on. */
export const termColumns = (region: RegionId | null, term: Term | null) => ({
  dateMode: 'term' as const,
  semester: term?.code ?? null,
  termRegion: region,
  termStartsAt: term?.starts_at ?? null,
  termEndsAt: term?.ends_at ?? null,
  autoArchive: true,
});

/** Saving the teacher's region pick for next time (write on change only). */
export const rememberRegion = (db: Database, userId: string, region: RegionId) =>
  db.update(users).set({ termRegion: region }).where(eq(users.id, userId));

/** A school-managed course's term: the school's string as given, its bounds when the school's region reads it. */
const managedTermColumns = (region: RegionId, semester: string | undefined) => {
  const term = termOf(region, semester);
  return { ...termColumns(region, term), semester: semester ?? null };
};

async function schoolRegionOf(env: Env, schoolId: string): Promise<RegionId | null> {
  const [row] = await createDb(env.UNICOU_DB).select({ r: schools.termRegion }).from(schools).where(eq(schools.id, schoolId)).limit(1);
  return isRegion(row?.r) ? row.r : null;
}

// ── create (T-CRS-01) ───────────────────────────────────
export async function createCourse(
  env: Env,
  ownerId: string,
  input: { title: string; description?: string | undefined } & DatesInput,
  meta: RequestMeta,
  /** A school-managed course made by the roster sync (SDD §22.20): its key, and who ran the sync. */
  managed?: { schoolId: string; externalKey: string; actorId: string },
) {
  const db = createDb(env.UNICOU_DB);
  const id = uuidv7();
  const t = now();
  // School-managed courses keep the school's term string, read in the school's region, and are not counted against the
  // teacher; a string the region doesn't read names no term (never hidden, never archived).
  const picked = managed === undefined ? await newCourseDates(env, ownerId, input, t) : null;
  const schoolRegion = managed === undefined ? null : await schoolRegionOf(env, managed.schoolId);
  const dates = picked?.columns ?? managedTermColumns(schoolRegion ?? DEFAULT_REGION, input.semester);
  for (let attempt = 0; ; attempt++) {
    const code = generateJoinCode();
    try {
      await runBatch(db, [
        db.insert(courses).values({
          id,
          ownerId,
          title: input.title,
          ...dates,
          description: input.description ?? null,
          joinCode: code,
          schoolId: managed?.schoolId ?? null,
          externalKey: managed?.externalKey ?? null,
          createdAt: t,
          updatedAt: t,
        }),
        db.insert(courseMembers).values({ courseId: id, userId: ownerId, courseRole: 'owner', joinedVia: 'owner', createdAt: t }),
        ...(picked?.remember === true ? [rememberRegion(db, ownerId, picked.region)] : []),
        auditInsert(db, {
          actorId: managed?.actorId ?? ownerId,
          courseId: id,
          action: 'course.create',
          targetType: 'course',
          targetId: id,
          ...(managed !== undefined ? { details: { source: 'roster_sync' } } : {}),
          ...meta,
        }),
      ]);
      break;
    } catch (e) {
      if (attempt < 5 && isUniqueViolation(e, 'join_code')) continue;
      throw e;
    }
  }
  await bumpVersion(env, userCoursesNs(ownerId));
  const view = await loadCourseView(env, id);
  if (view === null) throw new AppError('common.errInternal');
  return toCourseJson(view.row, 'owner', view);
}

// ── detail / edit (T-CRS-02) ────────────────────────────
export async function getCourseDetail(env: Env, cid: string, role: CourseRole) {
  // Cache key 'detail8:<school rev>': the entry carries `periods`, derived meeting times (SDD §22.10) and `owner_name`,
  // and no staff-only field (toCachedCourseView). detail6 entries held the raw row (join_code included); the new key
  // orphans them unread, and they expire with their 300 s TTL.
  const hit = await cached(env, courseNs(cid), await timetableKey(env, 'detail8'), CACHE_TTL_S, async () => {
    const view = await loadCourseView(env, cid);
    return view === null ? null : toCachedCourseView(view);
  });
  if (hit === null) throw new AppError('common.errNotFound');
  const base = courseBaseJson(hit.row, role, hit);
  if (role === 'student') return base;
  // Staff only, read live (never cached): the join code fields, rev and updated_at, plus student_count —
  // an empty course shows the "share the join code" prompt until the first student joins.
  const db = createDb(env.UNICOU_DB);
  const [[staff], [students]] = await runBatch(db, [
    db
      .select({
        rev: courses.rev,
        join_code: courses.joinCode,
        join_code_enabled: courses.joinCodeEnabled,
        updated_at: courses.updatedAt,
        school_id: courses.schoolId,
      })
      .from(courses)
      .where(and(eq(courses.id, cid), isNull(courses.deletedAt)))
      .limit(1),
    activeStudentCountStmt(db, cid),
  ]);
  if (staff === undefined) throw new AppError('common.errNotFound');
  return {
    ...base,
    rev: staff.rev,
    join_code: staff.join_code_enabled ? staff.join_code : null,
    join_code_enabled: staff.join_code_enabled,
    updated_at: staff.updated_at,
    school_managed: staff.school_id !== null,
    student_count: students?.n ?? 0,
  };
}

/**
 * The date columns an edit changes ({} = none), checked like a new course's and within the quota of where it moves.
 * Saving the dates it already has is no move: a course of an earlier term, or whose own dates are over, can keep them.
 */
async function movedDates(env: Env, before: CourseRow, input: DatesInput, at: number): Promise<Partial<typeof courses.$inferInsert>> {
  const region = input.region ?? (isRegion(before.term_region) ? before.term_region : DEFAULT_REGION);
  const newRegion = input.region !== undefined && input.region !== before.term_region;
  // A term without a mode is an older App's edit: it moves the course to that term, whatever its dates were.
  const mode = input.date_mode ?? (input.semester !== undefined ? 'term' : before.date_mode);
  if (mode === 'term') {
    const switched = before.date_mode !== 'term';
    if (!switched && !newRegion && (input.semester === undefined || input.semester === before.semester)) return {};
    const semester = input.semester ?? (switched ? selectableTerms(region, at).current.code : before.semester);
    const term = checkSelectableTerm(region, semester ?? '', at);
    await checkTermQuota(env, before.owner_id, region, term.code);
    return termColumns(region, term);
  }
  if (input.date_mode === undefined) {
    if (!newRegion) return {};
    // Dates are days of a region: another region needs them again.
    throw new AppError('common.errValidation', { extra: { fields: { date_mode: 'courses.validation.dateModeInvalid' } } });
  }
  if (before.school_id !== null)
    throw new AppError('common.errValidation', { extra: { fields: { date_mode: 'courses.validation.dateModeManaged' } } });
  const next = datedColumns(mode, region, input);
  if (mode === before.date_mode && !newRegion && next.termStartsAt === before.term_starts_at && next.termEndsAt === before.term_ends_at)
    return {};
  checkDates(next, at);
  if (before.date_mode === 'term') await checkDatedQuota(env, before.owner_id, at);
  return next;
}

export async function updateCourse(
  env: Env,
  cid: string,
  role: CourseRole,
  input: {
    rev: number;
    title?: string | undefined;
    description?: string | null | undefined;
    visible_to_students?: boolean | undefined;
    student_history_enabled?: boolean | undefined;
  } & DatesInput,
  actorId?: string,
  meta: RequestMeta = {},
) {
  const set: Partial<typeof courses.$inferInsert> = {};
  if (input.title !== undefined) set.title = input.title;
  if (input.description !== undefined) set.description = input.description;
  if (input.visible_to_students !== undefined) set.visibleToStudents = input.visible_to_students;
  if (input.student_history_enabled !== undefined) set.studentHistoryEnabled = input.student_history_enabled;
  const db = createDb(env.UNICOU_DB);
  const before = await readCourse(env, cid);
  if (before !== null) Object.assign(set, await movedDates(env, before, input, now()));
  const [updated] = await db
    .update(courses)
    .set({ ...set, rev: sql`${courses.rev} + 1`, updatedAt: now() })
    .where(and(eq(courses.id, cid), eq(courses.rev, input.rev), isNull(courses.deletedAt)))
    .returning(courseCols);
  if (!updated) {
    const current = await readCourse(env, cid);
    if (current === null) throw new AppError('common.errNotFound');
    throw new AppError('common.errConflict', { extra: { current_rev: current.rev } });
  }
  const row = courseRowOf(updated);
  const visibilityChanged = before !== null && before.visible_to_students !== row.visible_to_students;
  const historyChanged = before !== null && before.student_history_enabled !== row.student_history_enabled;
  if ((visibilityChanged || historyChanged) && actorId !== undefined) {
    await auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'course.settings',
      targetType: 'course',
      targetId: cid,
      details: { visible_to_students: row.visible_to_students === 1, student_history_enabled: row.student_history_enabled === 1 },
      ...meta,
    });
  }
  await bumpVersion(env, courseNs(cid));
  // Students' "my courses" lists filter on visibility (T-CRS-06).
  if (visibilityChanged) await bumpMemberCourseLists(env, cid, 'student');
  await notifyCourseChanged(env, cid, { scope: 'settings', audience: 'both', rev: row.rev });
  const view = await loadCourseView(env, cid);
  if (view === null) throw new AppError('common.errNotFound');
  return toCourseJson(view.row, role, view);
}

// ── timetable: meetings and the course's period table (SDD §22.10) ──
/** Every meeting must fit the table: 400 fields.meetings.<i>.period_from|period_to = meetingPeriodRange. */
function checkMeetingsFit(meetings: readonly MeetingInput[], length: number, prefix = 'meetings'): void {
  const fields: Record<string, string> = {};
  meetings.forEach((m, i) => {
    if (m.period_from >= length) fields[`${prefix}.${i}.period_from`] = 'courses.validation.meetingPeriodRange';
    else if (m.period_to >= length) fields[`${prefix}.${i}.period_to`] = 'courses.validation.meetingPeriodRange';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });
}

function meetingRows(meetings: readonly MeetingInput[]) {
  return [...meetings]
    .sort((a, b) => a.weekday - b.weekday || a.period_from - b.period_from)
    .map((m, i) => ({ id: uuidv7(), ...m, sort: i }));
}

function replaceMeetingsQueries(db: Database, cid: string, rows: ReturnType<typeof meetingRows>, t: number) {
  return [
    db.delete(courseMeetings).where(eq(courseMeetings.courseId, cid)),
    // Guarded on the course still existing, so a concurrent delete cannot leave orphan rows.
    // INSERT … SELECT FROM json_each (one parameter for every row, guarded by EXISTS): the SELECT is a whole `sql`
    // (its columns follow the table's column order). db.execute(sql) cannot go in a D1 db.batch, insert().select() can.
    db.insert(courseMeetings).select(
      sql`SELECT ${jsonCol('j', 'id')}, ${cid}, ${jsonCol('j', 'weekday')}, ${jsonCol('j', 'period_from')},
                 ${jsonCol('j', 'period_to')}, ${jsonCol('j', 'location')}, ${jsonCol('j', 'sort')}, ${t}
            FROM ${jsonRows(JSON.stringify(rows), 'j', ['id', 'location', 'period_from', 'period_to', 'sort', 'weekday'])}
           WHERE EXISTS (SELECT 1 FROM ${courses} WHERE ${courses.id} = ${cid} AND ${courses.deletedAt} IS NULL)`,
    ),
  ] as const;
}

/** Course caches + every member's "my courses" list (both carry the timetable). */
async function bumpTimetable(env: Env, cid: string): Promise<void> {
  await bumpVersion(env, courseNs(cid));
  await bumpMemberCourseLists(env, cid);
  // Meetings and periods are on the course page of every member (and the settings of the staff).
  await notifyCourseChanged(env, cid, { scope: 'settings', audience: 'both' });
}

async function readTimetable(env: Env, cid: string): Promise<Timetable> {
  const view = await loadCourseView(env, cid);
  if (view === null) throw new AppError('common.errNotFound');
  return { periods: view.periods, meetings: view.meetings };
}

/** PUT /courses/{cid}/meetings: replace the whole set (shape, overlaps and count checked by zod; indices here). */
export async function replaceMeetings(
  env: Env,
  cid: string,
  actorId: string,
  meetings: MeetingInput[],
  meta: RequestMeta,
): Promise<Timetable> {
  const row = await readCoursePeriodsRow(env, cid);
  if (row === null) throw new AppError('common.errNotFound');
  checkMeetingsFit(
    meetings,
    resolvePeriods(parsePeriods(row.periods_json), 'course', parsePeriods(row.school_periods_json)).periods.length,
  );

  const t = now();
  const rows = meetingRows(meetings);
  const db = createDb(env.UNICOU_DB);
  const [del, ins, upd, aud] = [
    ...replaceMeetingsQueries(db, cid, rows, t),
    db
      .update(courses)
      .set({ updatedAt: t })
      .where(and(eq(courses.id, cid), isNull(courses.deletedAt))),
    auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'course.meetings',
      targetType: 'course',
      targetId: cid,
      details: { count: rows.length },
      ...meta,
    }),
  ] as const;
  const res = await runBatch(db, [del, ins, upd, aud]);
  if (writtenRows(res[2]) === 0) throw new AppError('common.errNotFound');
  await bumpTimetable(env, cid);
  return readTimetable(env, cid);
}

/**
 * PUT (periods) / DELETE (null) /courses/{cid}/periods. Existing meetings must fit the new effective table:
 * either the request also sends replacement `meetings` (validated against the new table and written in the
 * same batch), or every stored meeting must already fit — otherwise 400 fields.periods =
 * courses.validation.periodsMeetingOutOfRange. The fit check is part of the UPDATE, so it is race-free.
 */
export async function setCoursePeriods(
  env: Env,
  cid: string,
  actorId: string,
  periods: Period[] | null,
  meetings: MeetingInput[] | undefined,
  meta: RequestMeta,
): Promise<Timetable> {
  const row = await readCoursePeriodsRow(env, cid);
  if (row === null) throw new AppError('common.errNotFound');
  const length = periods?.length ?? resolvePeriods(null, 'course', parsePeriods(row.school_periods_json)).periods.length;
  if (meetings !== undefined) checkMeetingsFit(meetings, length);
  const t = now();
  const json = periods === null ? null : JSON.stringify(periods);
  const rows = meetings === undefined ? undefined : meetingRows(meetings);
  const db = createDb(env.UNICOU_DB);
  const update = db
    .update(courses)
    .set({ periodsJson: json, updatedAt: t })
    .where(
      and(
        eq(courses.id, cid),
        isNull(courses.deletedAt),
        rows === undefined
          ? notExists(
              db
                .select({ x: sql`1` })
                .from(courseMeetings)
                .where(and(eq(courseMeetings.courseId, cid), gte(courseMeetings.periodTo, length))),
            )
          : undefined,
      ),
    );
  const [res] =
    rows === undefined ? await runBatch(db, [update]) : await runBatch(db, [update, ...replaceMeetingsQueries(db, cid, rows, t)]);
  if (writtenRows(res) === 0) {
    if ((await readCourse(env, cid)) === null) throw new AppError('common.errNotFound');
    throw new AppError('common.errValidation', { extra: { fields: { periods: 'courses.validation.periodsMeetingOutOfRange' } } });
  }
  await auditInsert(db, {
    actorId,
    courseId: cid,
    action: 'course.periods',
    targetType: 'course',
    targetId: cid,
    details: { ...(periods === null ? { cleared: true } : { count: periods.length }), ...(rows ? { meetings: rows.length } : {}) },
    ...meta,
  });
  await bumpTimetable(env, cid);
  return readTimetable(env, cid);
}

/** Invalidate the "my courses" cache of the active members (all, or one course role) of one or more courses. Best effort. */
export async function bumpMemberCourseLists(env: Env, cid: string | readonly string[], role?: CourseRole): Promise<void> {
  const cids = typeof cid === 'string' ? [cid] : cid;
  if (cids.length === 0) return;
  try {
    const results = await createDb(env.UNICOU_DB)
      .selectDistinct({ user_id: courseMembers.userId })
      .from(courseMembers)
      .where(
        and(
          inList(courseMembers.courseId, cids),
          eq(courseMembers.status, 'active'),
          role ? eq(courseMembers.courseRole, role) : undefined,
        ),
      );
    await bumpVersions(
      env,
      results.map((r) => userCoursesNs(r.user_id)),
    );
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'cache version bump failed', course_ids: cids, err: String(e) }));
  }
}

// ── join codes (T-CRS-03) ───────────────────────────────
export async function resetJoinCode(env: Env, cid: string, actorId: string, meta: RequestMeta): Promise<{ join_code: string }> {
  const db = createDb(env.UNICOU_DB);
  for (let attempt = 0; ; attempt++) {
    const code = generateJoinCode();
    try {
      await runBatch(db, [
        db
          .update(courses)
          .set({ joinCode: code, joinCodeEnabled: true, updatedAt: now() })
          .where(and(eq(courses.id, cid), isNull(courses.deletedAt))),
        auditInsert(db, { actorId, courseId: cid, action: 'course.join_code_reset', targetType: 'course', targetId: cid, ...meta }),
      ]);
      await bumpVersion(env, courseNs(cid));
      await notifyCourseChanged(env, cid, { scope: 'settings', audience: 'staff' });
      return { join_code: code };
    } catch (e) {
      if (attempt < 5 && isUniqueViolation(e, 'join_code')) continue;
      throw e;
    }
  }
}

export async function disableJoinCode(env: Env, cid: string, actorId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  await runBatch(db, [
    db
      .update(courses)
      .set({ joinCode: null, joinCodeEnabled: false, updatedAt: now() })
      .where(and(eq(courses.id, cid), isNull(courses.deletedAt))),
    auditInsert(db, { actorId, courseId: cid, action: 'course.join_code_disable', targetType: 'course', targetId: cid, ...meta }),
  ]);
  await bumpVersion(env, courseNs(cid));
  await notifyCourseChanged(env, cid, { scope: 'settings', audience: 'staff' });
}

// ── join by code (S-CRS-01) ─────────────────────────────
/**
 * Whether this App must send a student number: JOIN_STUDENT_NO_MIN_APP_VERSION names the first App that asks for one;
 * older ones (which have no such field) keep joining without. Empty = never required.
 */
function joinNeedsStudentNo(env: Env, appHeader: string | undefined): boolean {
  const min = /^(\d+)\.(\d+)\.(\d+)$/.exec(env.JOIN_STUDENT_NO_MIN_APP_VERSION?.trim() ?? '');
  const app = appSemver(appHeader);
  return min !== null && app !== null && !below(app, min.slice(1).map(Number));
}

/**
 * A roster invitation for this student number that nobody has claimed (SDD §22.37). Joining beside it would make the
 * same person twice, so the student is sent to claim it by signing in with the invited address. Only that address's
 * domain is returned: the join code and a guessed number must not reveal anyone's e-mail.
 */
async function unclaimedInvitation(env: Env, courseId: string, userId: string, studentNo: string): Promise<{ emailDomain: string } | null> {
  const [row] = await createDb(env.UNICOU_DB).execute<{ email: string }>(
    sql`SELECT u.email FROM course_members m JOIN users u ON u.id = m.user_id
      WHERE m.course_id = ${courseId} AND m.status = 'active' AND m.course_role = 'student' AND m.user_id != ${userId}
        AND UPPER(m.student_no) = UPPER(${studentNo}) AND u.activated_at IS NULL AND u.deleted_at IS NULL
        AND (u.invite_expires_at IS NULL OR u.invite_expires_at > ${now()})
      LIMIT 1`,
  );
  return row === undefined ? null : { emailDomain: row.email.slice(row.email.lastIndexOf('@') + 1) };
}

export async function joinByCode(
  env: Env,
  user: { id: string; role: string },
  code: string,
  input: { studentNo?: string | undefined; appHeader?: string | undefined } = {},
): Promise<{ course_id: string; already_member: boolean }> {
  // Students and teachers may join as students (a teacher can also take someone else's course);
  // global ta accounts may not use the student side (C-AUTH-03), and admins are not students either.
  if (user.role !== 'student' && user.role !== 'teacher') throw new AppError('courses.errNotStudentAccount');
  const guard = outcomeGuard(env, 'join-code-fail', POLICY.JOIN_CODE_FAIL_LIMIT, user.id);
  await guard.check();

  const db = createDb(env.UNICOU_DB);
  const [course] = await db
    .select({ id: courses.id, archived_at: courses.archivedAt })
    .from(courses)
    .where(and(eq(courses.joinCode, code), eq(courses.joinCodeEnabled, true), isNull(courses.deletedAt)))
    .limit(1);
  if (!course) {
    await guard.fail();
    throw new AppError('courses.errJoinCodeInvalid');
  }
  // SDD §22.11: an archived course keeps its join code but refuses new members (existing ones are unaffected).
  if (course.archived_at !== null) {
    if ((await membershipOf(env, course.id, user.id))?.status === 'active') return { course_id: course.id, already_member: true };
    throw new AppError('courses.errArchived');
  }
  const existing = await membershipOf(env, course.id, user.id);
  if (existing?.status === 'active') return { course_id: course.id, already_member: true };
  if ((await activeStudentCount(env, course.id)) >= POLICY.ROSTER_MAX) throw new AppError('courses.errRosterFull');

  const [profile] = await db
    .select({ default_student_no: users.defaultStudentNo, joined: capCount('joined_courses', user.id) })
    .from(users)
    .where(eq(users.id, user.id))
    .limit(1);
  assertCap('joined_courses', profile?.joined ?? 0, 1);
  const studentNo = input.studentNo ?? profile?.default_student_no ?? null;
  // A teacher taking a course need not have a student number.
  if (studentNo === null && user.role === 'student' && joinNeedsStudentNo(env, input.appHeader))
    throw new AppError('common.errValidation', { extra: { fields: { student_no: 'courses.validation.studentNoRequired' } } });
  if (studentNo !== null) {
    const invited = await unclaimedInvitation(env, course.id, user.id, studentNo);
    if (invited !== null) {
      // Counts towards the same limit as wrong codes: the answer tells whether a number is on the roster.
      await guard.fail();
      throw new AppError('courses.errClaimInvitation', { extra: { email_domain: invited.emailDomain } });
    }
  }
  const write = async (no: string | null) => {
    try {
      await runBatch(db, [
        lockCourse(course.id),
        capacityGuard(course.id, 'roster', 1),
        upsertStudent(db, course.id, user.id, no, 'join_code'),
        bumpStatsRev(db, course.id),
      ]);
    } catch (e) {
      if (isCapacityExceeded(e, 'roster')) throw new AppError('courses.errRosterFull');
      throw e;
    }
  };
  let joinedWithoutNo: boolean;
  try {
    // A number someone holds (even one in conflict, which the unique index skips) is not taken a second time.
    joinedWithoutNo = studentNo !== null && (await studentNoHeld(env, course.id, studentNo));
    await write(joinedWithoutNo ? null : studentNo);
  } catch (e) {
    // Someone in the course already holds this student number: join without it; staff see a suspected duplicate.
    if (!isUniqueViolation(e, 'student_no')) throw e;
    joinedWithoutNo = true;
    await write(null);
  }
  // Remember what was typed (never over a number the profile already has): for next time, and so the roster can match
  // two members when the number was taken.
  if (input.studentNo !== undefined && (profile?.default_student_no ?? null) === null)
    await db.update(users).set({ defaultStudentNo: input.studentNo, updatedAt: now() }).where(eq(users.id, user.id));
  await Promise.all([bumpVersions(env, [userCoursesNs(user.id), courseNs(course.id)]), notifyRosterChanged(env, course.id)]);
  // Notification center: there is no join-approval queue (joining takes effect at once); staff are told about the
  // two states that wait on them — a number somebody else holds, and a claimed number to confirm.
  if (joinedWithoutNo)
    await notifyCourseStaff(env, course.id, {
      kind: 'student_no_conflict',
      refId: user.id,
      text: { template: 'student_no_conflict_join' },
      dedupeKey: `student_no_conflict:join:${course.id}:${user.id}`,
      actorId: user.id,
    });
  else if (studentNo !== null)
    await notifyCourseStaff(env, course.id, {
      kind: 'join_pending',
      refId: user.id,
      text: { template: 'join_pending' },
      dedupeKey: `join_pending:${course.id}:${user.id}`,
      actorId: user.id,
    });
  return { course_id: course.id, already_member: false };
}

// ── folders (T-CRS-04) ──────────────────────────────────
interface FolderRow {
  id: string;
  course_id: string;
  name: string;
  sort: number;
  auto_date: string | null;
  created_at: number;
}
const toFolderJson = (f: FolderRow) => ({
  id: f.id,
  course_id: f.course_id,
  name: f.name,
  sort: f.sort,
  auto_date: f.auto_date,
  created_at: f.created_at,
});

const folderCols = {
  id: folders.id,
  course_id: folders.courseId,
  name: folders.name,
  sort: folders.sort,
  auto_date: folders.autoDate,
  created_at: folders.createdAt,
};

export async function listFolders(env: Env, cid: string) {
  const results = await createDb(env.UNICOU_DB)
    .select(folderCols)
    .from(folders)
    .where(and(eq(folders.courseId, cid), isNull(folders.deletedAt)))
    .orderBy(asc(folders.sort), asc(folders.createdAt), asc(folders.id));
  return results.map(toFolderJson);
}

export async function createFolder(env: Env, cid: string, input: { name: string; sort?: number | undefined }) {
  const [row] = await createDb(env.UNICOU_DB)
    .insert(folders)
    .values({
      id: uuidv7(),
      courseId: cid,
      name: input.name,
      sort:
        input.sort ??
        sql`(SELECT COALESCE(MAX(${folders.sort}), -1) + 1 FROM ${folders} WHERE ${folders.courseId} = ${cid} AND ${folders.deletedAt} IS NULL)`,
      createdAt: capped('folders', now(), cid),
    })
    .returning(folderCols);
  if (!row) throw new AppError('common.errInternal');
  await notifyCourseChanged(env, cid, { scope: 'activities', audience: 'staff' });
  return toFolderJson(row);
}

export async function updateFolder(env: Env, fid: string, input: { name?: string | undefined; sort?: number | undefined }) {
  const [row] = await createDb(env.UNICOU_DB)
    .update(folders)
    .set({ name: sql`COALESCE(${input.name ?? null}, ${folders.name})`, sort: sql`COALESCE(${input.sort ?? null}, ${folders.sort})` })
    .where(and(eq(folders.id, fid), isNull(folders.deletedAt)))
    .returning(folderCols);
  if (!row) throw new AppError('common.errNotFound');
  await notifyCourseChanged(env, row.course_id, { scope: 'activities', audience: 'staff' });
  return toFolderJson(row);
}

/** Soft delete. Activities keep their folder_id and appear unfiled (M3). Idempotent. */
export async function deleteFolder(env: Env, fid: string): Promise<void> {
  const [row] = await createDb(env.UNICOU_DB)
    .update(folders)
    .set({ deletedAt: now() })
    .where(and(eq(folders.id, fid), isNull(folders.deletedAt)))
    .returning({ course_id: folders.courseId });
  if (row) await notifyCourseChanged(env, row.course_id, { scope: 'activities', audience: 'staff' });
}
