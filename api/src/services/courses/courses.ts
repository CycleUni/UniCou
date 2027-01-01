/** Courses, join codes and folders (T-CRS-01～04, S-CRS-01～02). */
import { and, asc, desc, eq, exists, gt, inArray, isNotNull, isNull, ne, notExists, or, sql, type SQL, type SQLWrapper } from 'drizzle-orm';
import { courseMeetings, courseMembers, courses, createDb, folders, schools, users, type Database, raw, rowsOf, runBatch } from '../../db';
import { read, readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { cached } from '../../lib/cache';
import { assertCap, capCount, capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { BUILTIN_PERIODS, POLICY } from '../../lib/policy';
import { DAY, now } from '../../lib/time';
import { outcomeGuard } from '../../middleware/rateLimit';
import { appSemver, below } from '../exams/appVersion';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { notifyCourseChanged, notifyRosterChanged } from '../live/liveClient';
import { capacityCheck, isCapacityExceeded, lockCourse } from '../roster/capacity';
import { activeStudentCountStmt, bumpStatsRev, isUniqueViolation, upsertStudent } from '../roster/members';
import { studentNoKeySql } from '../roster/studentNo';
import type { MeetingInput } from '../../schemas/courses';
import {
  type EffectivePeriods,
  type Period,
  defaultPeriodsSql,
  lostMeeting,
  moveMeetings,
  parsePeriods,
  planMove,
  resolvePeriods,
  schoolLevel,
  schoolPeriodsRev,
  unchanged,
} from '../periods/periods';
import { keepCodes } from '../periods/remap';
import { deriveMeeting, groupMeetings, meetingCols, meetingOrder, meetingsQuery, type MeetingJson, type MeetingRow } from './meetings';
import { isStaffOf, restorable, type CourseRole } from './membership';
import { auditWhen, oneWrite, oneWriteRow, wrote } from './oneWrite';
import { inList, jsonCol, jsonRows, outer } from '../../lib/sql';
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
const coursePeriodsStmt = (db: Database, cid: string) =>
  db
    .select({ periods_json: courses.periodsJson, school_periods_json: schoolPeriodsSql })
    .from(courses)
    .leftJoin(users, eq(users.id, courses.ownerId))
    .leftJoin(schools, eq(schools.id, users.schoolId))
    .where(and(eq(courses.id, cid), isNull(courses.deletedAt)))
    .limit(1);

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
const inMyList = (userId: string, archived = false) =>
  and(
    eq(courseMembers.userId, userId),
    eq(courseMembers.status, 'active'),
    isNull(courses.deletedAt),
    archived ? isNotNull(courses.archivedAt) : isNull(courses.archivedAt),
    or(ne(courseMembers.courseRole, 'student'), eq(courses.visibleToStudents, true)),
  );

/** The ids of the caller's active courses (all, or those they are staff or a student of) as a select, for reads sent before the list is known. */
export const myCourseIds = (db: Database, userId: string, as?: 'staff' | 'student') =>
  db
    .select({ id: courses.id })
    .from(courseMembers)
    .innerJoin(courses, eq(courses.id, courseMembers.courseId))
    .where(
      and(
        inMyList(userId),
        as === undefined ? undefined : as === 'student' ? eq(courseMembers.courseRole, 'student') : ne(courseMembers.courseRole, 'student'),
      ),
    );

/** The caller's courses, to be sent with other reads. */
export function myCoursesRead(db: Database, userId: string, archived = false): Read<MyCourse[]> {
  const filter = inMyList(userId, archived);
  const mine = db.select({ id: courses.id }).from(courseMembers).innerJoin(courses, eq(courses.id, courseMembers.courseId)).where(filter);
  return read(
    [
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
    ],
    ([rows, meetings]) => {
      const byCourse = groupMeetings(meetings);
      // T-CRS-06: staff see hidden courses marked as such.
      return rows.map(({ periods_json, school_periods_json, ...r }) => ({
        ...r,
        ...timetableOf(periods_json, school_periods_json, byCourse.get(r.id) ?? []),
      }));
    },
  );
}

/** The caller's courses through the cache (`user-courses:<uid>`), for a request whose first statement could not bring them. */
export async function listMyCourses(env: Env, userId: string, opts: { archived?: boolean } = {}): Promise<MyCourse[]> {
  const archived = opts.archived === true;
  // Cache key 'list8:<a|n>:<school rev>': entries carry `periods`, derived meeting times (SDD §22.10), archived_at, owner_name
  // the term (SDD §22.62) and date_mode (SDD §22.71).
  return cached(env, userCoursesNs(userId), await timetableKey(env, `list8:${archived ? 'a' : 'n'}`), CACHE_TTL_S, () => {
    const db = createDb(env.UNICOU_DB);
    return runRead(db, myCoursesRead(db, userId, archived));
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

/** How many courses [ownerId] has created in each term (deleted ones included; school-managed ones not). */
const termCounts = (db: Database, ownerId: string) =>
  db
    .select({ region: courses.termRegion, semester: courses.semester, n: sql<number>`COUNT(*)` })
    .from(courses)
    .where(and(eq(courses.ownerId, ownerId), isNull(courses.schoolId), isNotNull(courses.semester)))
    .groupBy(courses.termRegion, courses.semester);

/**
 * 409 courses.errTermCourseLimit at COURSES_PER_TERM_MAX courses. Racing creates may pass it together, which only overshoots
 * by the few requests in flight.
 */
function checkQuota(have: number | undefined): void {
  if ((have ?? 0) >= POLICY.COURSES_PER_TERM_MAX)
    throw new AppError('courses.errTermCourseLimit', { extra: { max: POLICY.COURSES_PER_TERM_MAX } });
}
const inTerm = (counts: Awaited<ReturnType<typeof termCounts>>, region: RegionId, semester: string) =>
  counts.find((c) => c.region === region && c.semester === semester)?.n;

/**
 * The same limit for courses in no term (SDD §22.71): those with dates picked by hand or no end that [ownerId] created in
 * the last year, deleted ones included. Asked when a course is created as one or becomes one.
 */
const datedCount = (db: Database, ownerId: string, at: number) =>
  db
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

/** The term calendar for [userId]'s next course: their last pick, else their school's, else the platform default. */
export function regionOf(db: Database, userId: string): Read<{ region: RegionId; own: string | null }> {
  const mine = db
    .select({ own: users.termRegion, school: schools.termRegion })
    .from(users)
    .leftJoin(schools, eq(schools.id, users.schoolId))
    .where(eq(users.id, userId))
    .limit(1);
  return read([mine], ([[row]]) => {
    const own = row?.own ?? null;
    return { region: [own, row?.school ?? null].find(isRegion) ?? DEFAULT_REGION, own };
  });
}

/** GET /courses/terms: the caller's region and, for every region, the two terms a course may be put in now. */
export function termChoices({ region }: { region: RegionId }) {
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
  const db = createDb(env.UNICOU_DB);
  const { mine, terms, dated } = await runRead(
    db,
    readTogether({
      mine: regionOf(db, ownerId),
      terms: read([termCounts(db, ownerId)], ([counts]) => counts),
      dated: read([datedCount(db, ownerId, at)], ([[row]]) => row?.n),
    }),
  );
  const region = input.region ?? mine.region;
  const mode = input.date_mode ?? 'term';
  const remember = input.region !== undefined && input.region !== mine.own;
  if (mode === 'term') {
    const term = checkSelectableTerm(region, input.semester ?? selectableTerms(region, at).current.code, at);
    checkQuota(inTerm(terms, region, term.code));
    return { region, columns: termColumns(region, term), remember };
  }
  const columns = datedColumns(mode, region, input);
  checkDates(columns, at);
  checkQuota(dated);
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

/**
 * A school-managed course's term: the school's string as given. Its bounds are those of the school's own term of that code
 * (`school_terms`), else what the school's region reads in the string.
 */
async function managedTermColumns(env: Env, schoolId: string, semester: string | undefined) {
  const [row] = await rowsOf<{ region: string | null; first_day: string | null; last_day: string | null }>(
    createDb(env.UNICOU_DB),
    sql`SELECT s.term_region AS region, t.first_day, t.last_day FROM schools s
      LEFT JOIN school_terms t ON t.school_id = s.id AND t.code = ${semester ?? null} WHERE s.id = ${schoolId}`,
  );
  const region = isRegion(row?.region) ? row.region : DEFAULT_REGION;
  const own =
    semester === undefined || row?.first_day == null || row.last_day == null
      ? null
      : { code: semester, starts_at: dayStart(region, row.first_day), ends_at: dayStart(region, row.last_day, 1) };
  return { ...termColumns(region, own ?? termOf(region, semester)), semester: semester ?? null };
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
  const dates = picked?.columns ?? (await managedTermColumns(env, managed?.schoolId ?? '', input.semester));
  for (let attempt = 0; ; attempt++) {
    const code = generateJoinCode();
    try {
      const writes = [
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
      ];
      await oneWrite(db, writes, { bump: [userCoursesNs(ownerId)] });
      break;
    } catch (e) {
      if (attempt < 5 && isUniqueViolation(e, 'join_code')) continue;
      throw e;
    }
  }
  const view = await loadCourseView(env, id);
  if (view === null) throw new AppError('common.errInternal');
  return toCourseJson(view.row, 'owner', view);
}

// ── detail / edit (T-CRS-02) ────────────────────────────
/**
 * What only staff see of the course, read live (never cached): the join code fields, rev and updated_at, plus student_count —
 * an empty course shows the "share the join code" prompt until the first student joins. Nothing for anyone else.
 */
export function courseStaffRead(db: Database, cid: string, userId: string) {
  const row = db
    .select({
      rev: courses.rev,
      join_code: courses.joinCode,
      join_code_enabled: courses.joinCodeEnabled,
      updated_at: courses.updatedAt,
      school_id: courses.schoolId,
      student_count: sql<number>`${activeStudentCountStmt(db, cid)}`,
    })
    .from(courses)
    .where(and(eq(courses.id, cid), isNull(courses.deletedAt), isStaffOf(cid, userId)))
    .limit(1);
  return read([row], ([[staff]]) => staff);
}

/** A student's own number in the course and its state (SDD §22.69), read live (never cached); undefined for staff and non-members. */
export function ownStudentNoRead(db: Database, cid: string, userId: string) {
  const row = db
    .select({ my_student_no: courseMembers.studentNo, my_student_no_state: courseMembers.studentNoState })
    .from(courseMembers)
    .where(
      and(
        eq(courseMembers.courseId, cid),
        eq(courseMembers.userId, userId),
        eq(courseMembers.courseRole, 'student'),
        eq(courseMembers.status, 'active'),
      ),
    )
    .limit(1);
  return read([row], ([[own]]) => own);
}

export async function getCourseDetail(
  env: Env,
  cid: string,
  role: CourseRole,
  staff: ReturnType<ReturnType<typeof courseStaffRead>['of']>,
  own: ReturnType<ReturnType<typeof ownStudentNoRead>['of']>,
) {
  // Cache key 'detail8:<school rev>': the entry carries `periods`, derived meeting times (SDD §22.10) and `owner_name`,
  // and no staff-only field (toCachedCourseView). detail6 entries held the raw row (join_code included); the new key
  // orphans them unread, and they expire with their 300 s TTL.
  const hit = await cached(env, courseNs(cid), await timetableKey(env, 'detail8'), CACHE_TTL_S, async () => {
    const view = await loadCourseView(env, cid);
    return view === null ? null : toCachedCourseView(view);
  });
  if (hit === null) throw new AppError('common.errNotFound');
  const base = courseBaseJson(hit.row, role, hit);
  if (role === 'student')
    return { ...base, my_student_no: own?.my_student_no ?? null, my_student_no_state: own?.my_student_no_state ?? null };
  if (staff === undefined) throw new AppError('common.errNotFound');
  return {
    ...base,
    rev: staff.rev,
    join_code: staff.join_code_enabled ? staff.join_code : null,
    join_code_enabled: staff.join_code_enabled,
    updated_at: staff.updated_at,
    school_managed: staff.school_id !== null,
    student_count: staff.student_count,
  };
}

/**
 * The date columns an edit changes ({} = none), checked like a new course's and within the quota of where it moves.
 * Saving the dates it already has is no move: a course of an earlier term, or whose own dates are over, can keep them.
 */
async function movedDates(db: Database, before: CourseRow, input: DatesInput, at: number): Promise<Partial<typeof courses.$inferInsert>> {
  const region = input.region ?? (isRegion(before.term_region) ? before.term_region : DEFAULT_REGION);
  const newRegion = input.region !== undefined && input.region !== before.term_region;
  // A term without a mode is an older App's edit: it moves the course to that term, whatever its dates were.
  const mode = input.date_mode ?? (input.semester !== undefined ? 'term' : before.date_mode);
  if (mode === 'term') {
    const switched = before.date_mode !== 'term';
    if (!switched && !newRegion && (input.semester === undefined || input.semester === before.semester)) return {};
    const semester = input.semester ?? (switched ? selectableTerms(region, at).current.code : before.semester);
    const term = checkSelectableTerm(region, semester ?? '', at);
    checkQuota(inTerm(await termCounts(db, before.owner_id), region, term.code));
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
  if (before.date_mode === 'term') checkQuota((await datedCount(db, before.owner_id, at))[0]?.n);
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
  if (before !== null) Object.assign(set, await movedDates(db, before, input, now()));
  if (before === null) throw new AppError('common.errNotFound');
  // The row read is of the revision being replaced (the UPDATE asks for it again), so these hold for what is written.
  if (before.rev !== input.rev) throw new AppError('common.errConflict', { extra: { current_rev: before.rev } });
  const visible = input.visible_to_students ?? before.visible_to_students === 1;
  const history = input.student_history_enabled ?? before.student_history_enabled === 1;
  const visibilityChanged = visible !== (before.visible_to_students === 1);
  const historyChanged = history !== (before.student_history_enabled === 1);
  const writes: SQLWrapper[] = [
    db
      .update(courses)
      .set({ ...set, rev: sql`${courses.rev} + 1`, updatedAt: now() })
      .where(and(eq(courses.id, cid), eq(courses.rev, input.rev), isNull(courses.deletedAt))),
  ];
  if ((visibilityChanged || historyChanged) && actorId !== undefined)
    writes.push(
      auditWhen(
        {
          actorId,
          courseId: cid,
          action: 'course.settings',
          targetType: 'course',
          targetId: cid,
          details: { visible_to_students: visible, student_history_enabled: history },
          ...meta,
        },
        wrote(0),
      ),
    );
  const [updated] = await oneWrite(db, writes, {
    bump: [courseNs(cid)],
    // Students' "my courses" lists filter on visibility (T-CRS-06).
    ...(visibilityChanged ? { bumpSelect: memberListsOf([cid], 'student') } : {}),
    bumpWhen: wrote(0),
  });
  if (updated === 0) {
    const current = await readCourse(env, cid);
    if (current === null) throw new AppError('common.errNotFound');
    throw new AppError('common.errConflict', { extra: { current_rev: current.rev } });
  }
  await notifyCourseChanged(env, cid, { scope: 'settings', audience: 'both', rev: before.rev + 1 });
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

/** For writes after the guarded one of the course (write 0): nothing happens unless that applied. */
function replaceMeetingsQueries(db: Database, cid: string, rows: ReturnType<typeof meetingRows>, t: number) {
  return [
    db.delete(courseMeetings).where(and(eq(courseMeetings.courseId, cid), wrote(0))),
    // Guarded on the course still existing, so a concurrent delete cannot leave orphan rows.
    // INSERT … SELECT FROM json_each (one parameter for every row, guarded by EXISTS): the SELECT is a whole `sql`
    // (its columns follow the table's column order). db.execute(sql) cannot go in a D1 db.batch, insert().select() can.
    db.insert(courseMeetings).select(
      sql`SELECT ${jsonCol('j', 'id')}, ${cid}, ${jsonCol('j', 'weekday')}, ${jsonCol('j', 'period_from')},
                 ${jsonCol('j', 'period_to')}, ${jsonCol('j', 'location')}, ${jsonCol('j', 'sort')}, ${t}
            FROM ${jsonRows(JSON.stringify(rows), 'j', ['id', 'location', 'period_from', 'period_to', 'sort', 'weekday'])}
           WHERE EXISTS (SELECT 1 FROM ${courses} WHERE ${courses.id} = ${cid} AND ${courses.deletedAt} IS NULL) AND ${wrote(0)}`,
    ),
  ] as const;
}

/** Course caches + every member's "my courses" list (both carry the timetable). */
const timetableBump = (cid: string) => ({ bump: [courseNs(cid)], bumpSelect: memberListsOf([cid]), bumpWhen: wrote(0) });

/**
 * For a write that replaces or moves the meetings: the next one starts after this one is committed, and so deletes, or moves, the
 * rows this one inserts. Nothing else would stop two saves at once from leaving both lists (the table has no unique key per course).
 * The lock is the course row, a statement of its own, so the write also sees what was committed while it waited for the row
 * (the tables its guard reads included).
 */
const oneAfterAnother = (cid: string) => ({ first: raw(sql`SELECT 1 FROM ${courses} WHERE ${courses.id} = ${cid} FOR NO KEY UPDATE`) });

/** Meetings and periods are on the course page of every member (and the settings of the staff). */
const notifyTimetable = (env: Env, cid: string) => notifyCourseChanged(env, cid, { scope: 'settings', audience: 'both' });

const asMeetings = (cid: string, rows: ReturnType<typeof meetingRows>): MeetingRow[] =>
  rows.map((r) => ({ ...r, course_id: cid, location: r.location ?? null }));

/**
 * In an UPDATE of the course: the table in force for it, or, `inherited`, the school level behind it, is still the one `row`
 * was read with. Compared by content: a course given the table it already had by inheritance has not changed.
 */
function tableUnchanged(row: { periods_json: string | null; school_periods_json: string | null }, inherited = false) {
  const school = sql`(SELECT ${schools.periodsJson} FROM ${users} JOIN ${schools} ON ${schools.id} = ${users.schoolId}
                       WHERE ${users.id} = ${courses.ownerId})`;
  const last = JSON.stringify(BUILTIN_PERIODS);
  return unchanged(
    sql`COALESCE(${inherited ? sql`NULL` : courses.periodsJson}, ${school}, ${defaultPeriodsSql}, ${last})`,
    (inherited ? null : row.periods_json) ?? row.school_periods_json ?? last,
  );
}

/** PUT /courses/{cid}/meetings: replace the whole set (shape, overlaps and count checked by zod; indices here). */
export async function replaceMeetings(
  env: Env,
  cid: string,
  actorId: string,
  meetings: MeetingInput[],
  meta: RequestMeta,
): Promise<Timetable> {
  const db = createDb(env.UNICOU_DB);
  const [row] = await coursePeriodsStmt(db, cid);
  if (row === undefined) throw new AppError('common.errNotFound');
  checkMeetingsFit(
    meetings,
    resolvePeriods(parsePeriods(row.periods_json), 'course', parsePeriods(row.school_periods_json)).periods.length,
  );

  const t = now();
  const rows = meetingRows(meetings);
  const writes = [
    db
      .update(courses)
      .set({ updatedAt: t })
      .where(and(eq(courses.id, cid), isNull(courses.deletedAt), tableUnchanged(row))),
    ...replaceMeetingsQueries(db, cid, rows, t),
    auditWhen(
      {
        actorId,
        courseId: cid,
        action: 'course.meetings',
        targetType: 'course',
        targetId: cid,
        details: { count: rows.length },
        ...meta,
      },
      wrote(0),
    ),
  ];
  const [updated] = await oneWrite(db, writes, { ...timetableBump(cid), ...oneAfterAnother(cid) });
  if (updated === 0) {
    if ((await readCourse(env, cid)) === null) throw new AppError('common.errNotFound');
    // The indices were checked against a table that is no longer the course's.
    throw new AppError('common.errConflict');
  }
  await notifyTimetable(env, cid);
  return timetableOf(row.periods_json, row.school_periods_json, asMeetings(cid, rows));
}

/**
 * PUT (periods) / DELETE (null) /courses/{cid}/periods. Either the request also sends replacement `meetings` (validated
 * against the new table and stored as sent), or the stored ones move with their periods; one that would lose a period
 * refuses the change: 400 fields.periods = courses.validation.periodsMeetingOutOfRange. That check, and that the table
 * is still the one read, are part of the UPDATE (else 409).
 */
export async function setCoursePeriods(
  env: Env,
  cid: string,
  actorId: string,
  periods: Period[] | null,
  meetings: MeetingInput[] | undefined,
  meta: RequestMeta,
): Promise<Timetable> {
  const db = createDb(env.UNICOU_DB);
  const [[row], stored] = await runBatch(db, [coursePeriodsStmt(db, cid), meetingsQuery(db, [cid])]);
  if (row === undefined) throw new AppError('common.errNotFound');
  const own = parsePeriods(row.periods_json);
  const inherited = schoolLevel(parsePeriods(row.school_periods_json)).periods;
  const old = own ?? inherited;
  const next = periods === null ? null : keepCodes(periods, old);
  if (meetings !== undefined) checkMeetingsFit(meetings, (next ?? inherited).length);
  const move = planMove(old, next ?? inherited);
  const t = now();
  const json = next === null ? null : JSON.stringify(next);
  const rows = meetings === undefined ? undefined : meetingRows(meetings);
  const lost = and(eq(courseMeetings.courseId, cid), lostMeeting(move));
  const update = db
    .update(courses)
    .set({ periodsJson: json, updatedAt: t })
    .where(
      and(
        eq(courses.id, cid),
        isNull(courses.deletedAt),
        // What the classes were mapped from (those sent along need no mapping), and what the course goes back to.
        rows === undefined ? tableUnchanged(row) : undefined,
        next === null ? tableUnchanged(row, true) : undefined,
        rows === undefined
          ? notExists(
              db
                .select({ x: sql`1` })
                .from(courseMeetings)
                .where(lost),
            )
          : undefined,
      ),
    );
  const audited = auditWhen(
    {
      actorId,
      courseId: cid,
      action: 'course.periods',
      targetType: 'course',
      targetId: cid,
      details: { ...(next === null ? { cleared: true } : { count: next.length }), ...(rows ? { meetings: rows.length } : {}) },
      ...meta,
    },
    wrote(0),
  );
  const moved = rows === undefined && move.moves ? [moveMeetings(db, move, eq(courseMeetings.courseId, cid))] : [];
  const writes = [update, audited, ...(rows === undefined ? moved : replaceMeetingsQueries(db, cid, rows, t))];
  const [updated] = await oneWrite(db, writes, { ...timetableBump(cid), ...oneAfterAnother(cid) });
  if (updated === 0) {
    if ((await readCourse(env, cid)) === null) throw new AppError('common.errNotFound');
    if (rows === undefined && (await db.$count(courseMeetings, lost)) > 0)
      throw new AppError('common.errValidation', { extra: { fields: { periods: 'courses.validation.periodsMeetingOutOfRange' } } });
    throw new AppError('common.errConflict');
  }
  await notifyTimetable(env, cid);
  return timetableOf(
    json,
    row.school_periods_json,
    rows === undefined
      ? // As moveMeetings wrote them: every stored index had somewhere to go.
        stored.map((m) => ({ ...m, period_from: move.to[m.period_from] ?? m.period_from, period_to: move.to[m.period_to] ?? m.period_to }))
      : asMeetings(cid, rows),
  );
}

/** The "my courses" cache namespaces of the active members (all, or one course role) of some courses, for `oneWrite`. */
export const memberListsOf = (cids: readonly string[], role?: CourseRole): SQL =>
  sql`SELECT ${userCoursesNs('')}::text || m.user_id FROM course_members m
       WHERE ${inList(sql`m.course_id`, cids)} AND m.status = 'active' ${role === undefined ? sql`` : sql`AND m.course_role = ${role}`}`;

/** Invalidate the "my courses" cache of the active members (all, or one course role) of one or more courses. Best effort. */
export async function bumpMemberCourseLists(env: Env, cid: string | readonly string[], role?: CourseRole): Promise<void> {
  const cids = typeof cid === 'string' ? [cid] : cid;
  if (cids.length === 0) return;
  try {
    await oneWrite(createDb(env.UNICOU_DB), [], { bumpSelect: memberListsOf(cids, role) });
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'cache version bump failed', course_ids: cids, err: String(e) }));
  }
}

// ── join codes (T-CRS-03) ───────────────────────────────
// The code is read live for staff and is not in the cached detail (toCachedCourseView), so changing it drops no cache.
export async function resetJoinCode(env: Env, cid: string, actorId: string, meta: RequestMeta): Promise<{ join_code: string }> {
  const db = createDb(env.UNICOU_DB);
  for (let attempt = 0; ; attempt++) {
    const code = generateJoinCode();
    try {
      const writes = [
        db
          .update(courses)
          .set({ joinCode: code, joinCodeEnabled: true, updatedAt: now() })
          .where(and(eq(courses.id, cid), isNull(courses.deletedAt))),
        auditInsert(db, { actorId, courseId: cid, action: 'course.join_code_reset', targetType: 'course', targetId: cid, ...meta }),
      ];
      await oneWrite(db, writes);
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
  const writes = [
    db
      .update(courses)
      .set({ joinCode: null, joinCodeEnabled: false, updatedAt: now() })
      .where(and(eq(courses.id, cid), isNull(courses.deletedAt))),
    auditInsert(db, { actorId, courseId: cid, action: 'course.join_code_disable', targetType: 'course', targetId: cid, ...meta }),
  ];
  await oneWrite(db, writes);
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
const unclaimedInvitation = (db: Database, courseId: SQL, userId: string, studentNo: SQL) =>
  db
    .select({ email: users.email })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        sql`${courseMembers.courseId} = ${courseId}`,
        eq(courseMembers.status, 'active'),
        eq(courseMembers.courseRole, 'student'),
        ne(courseMembers.userId, userId),
        sql`${studentNoKeySql(courseMembers.studentNo)} = ${studentNoKeySql(studentNo)}`,
        isNull(users.activatedAt),
        isNull(users.deletedAt),
        or(isNull(users.inviteExpiresAt), gt(users.inviteExpiresAt, now())),
      ),
    )
    .limit(1);

/** Whoever may try a code, and the count of their failed tries: one for joining and for its preview. */
async function codeGuard(env: Env, user: { id: string; role: string }) {
  // Everyone but a global ta account may join as a student (C-AUTH-03): a teacher or an admin can take someone else's
  // course. In it they are a student like any other; the global role gives nothing there.
  if (user.role === 'ta') throw new AppError('courses.errNotStudentAccount');
  const guard = outcomeGuard(env, 'join-code-fail', POLICY.JOIN_CODE_FAIL_LIMIT, user.id);
  await guard.check();
  return guard;
}

const byJoinCode = (code: string) => and(eq(courses.joinCode, code), eq(courses.joinCodeEnabled, true), isNull(courses.deletedAt));
const activeStudents = sql<number>`(SELECT COUNT(*) FROM course_members m WHERE m.course_id = ${outer(courses.id)} AND m.course_role = 'student' AND m.status = 'active')`;

/** Refuses a code that does not let this person in, in this order; `member`: they are in the course already, which is no refusal. */
async function assertCodeOpens<C extends { archived_at: number | null; students: number }>(
  guard: Awaited<ReturnType<typeof codeGuard>>,
  course: C | undefined,
  member: boolean,
  joined: number,
): Promise<C> {
  if (!course) {
    await guard.fail();
    throw new AppError('courses.errJoinCodeInvalid');
  }
  if (member) return course;
  // SDD §22.11: an archived course keeps its join code but refuses new members (existing ones are unaffected).
  if (course.archived_at !== null) throw new AppError('courses.errArchived');
  if (course.students >= POLICY.ROSTER_MAX) throw new AppError('courses.errRosterFull');
  assertCap('joined_courses', joined, 1);
  return course;
}

/**
 * What a join code opens, before joining: the course's title and its teacher. Writes nothing but a failed try. A student number is
 * not looked at: here, unlike in joining, a wrong guess at who is on the roster would cost nothing.
 */
export async function previewJoin(
  env: Env,
  user: { id: string; role: string },
  code: string,
): Promise<{ title: string | null; owner_name: string | null }> {
  const guard = await codeGuard(env, user);
  const db = createDb(env.UNICOU_DB);
  const [found] = await db
    .select({
      title: courses.title,
      owner_name: users.displayName,
      visible: courses.visibleToStudents,
      archived_at: courses.archivedAt,
      students: activeStudents,
      member: exists(
        db
          .select({ one: sql`1` })
          .from(courseMembers)
          .where(
            and(
              sql`${courseMembers.courseId} = ${outer(courses.id)}`,
              eq(courseMembers.userId, user.id),
              eq(courseMembers.status, 'active'),
            ),
          ),
      ).mapWith(Boolean),
      joined: capCount('joined_courses', user.id),
    })
    .from(courses)
    .leftJoin(users, and(eq(users.id, courses.ownerId), isNull(users.deletedAt)))
    .where(byJoinCode(code))
    .limit(1);
  const course = await assertCodeOpens(guard, found, found?.member ?? false, found?.joined ?? 0);
  // Joining a course hidden from students does not show it to them either (T-CRS-06).
  return course.visible ? { title: course.title, owner_name: course.owner_name } : { title: null, owner_name: null };
}

export async function joinByCode(
  env: Env,
  user: { id: string; role: string },
  code: string,
  input: { studentNo?: string | undefined; appHeader?: string | undefined } = {},
): Promise<{ course_id: string; already_member: boolean }> {
  const guard = await codeGuard(env, user);

  const db = createDb(env.UNICOU_DB);
  // Everything the checks below need, in one read; they are decided in this order.
  const byCode = byJoinCode(code);
  const cid = sql`(${db.select({ id: courses.id }).from(courses).where(byCode).limit(1)})`;
  const no = sql`COALESCE(${input.studentNo ?? null}::text, (SELECT p.default_student_no FROM users p WHERE p.id = ${user.id}))`;
  const [[found], [existing], [profile], [invited], [holder]] = await runBatch(db, [
    db
      .select({
        id: courses.id,
        archived_at: courses.archivedAt,
        students: activeStudents,
      })
      .from(courses)
      .where(byCode)
      .limit(1),
    db
      .select({ status: courseMembers.status })
      .from(courseMembers)
      .where(and(sql`${courseMembers.courseId} = ${cid}`, eq(courseMembers.userId, user.id)))
      .limit(1),
    db
      .select({ default_student_no: users.defaultStudentNo, joined: capCount('joined_courses', user.id) })
      .from(users)
      .where(eq(users.id, user.id))
      .limit(1),
    unclaimedInvitation(db, cid, user.id, no),
    // A number someone holds (even one in conflict, which the unique index skips) is not taken a second time.
    db
      .select({ one: sql<number>`1` })
      .from(courseMembers)
      .where(
        and(
          sql`${courseMembers.courseId} = ${cid}`,
          sql`${studentNoKeySql(courseMembers.studentNo)} = ${studentNoKeySql(no)}`,
          eq(courseMembers.status, 'active'),
        ),
      )
      .limit(1),
  ]);
  const member = existing?.status === 'active';
  const course = await assertCodeOpens(guard, found, member, profile?.joined ?? 0);
  if (member) return { course_id: course.id, already_member: true };

  const studentNo = input.studentNo ?? profile?.default_student_no ?? null;
  // A teacher or an admin taking a course need not have a student number.
  if (studentNo === null && user.role === 'student' && joinNeedsStudentNo(env, input.appHeader))
    throw new AppError('common.errValidation', { extra: { fields: { student_no: 'courses.validation.studentNoRequired' } } });
  if (studentNo !== null && invited !== undefined) {
    // Counts towards the same limit as wrong codes: the answer tells whether a number is on the roster.
    await guard.fail();
    throw new AppError('courses.errClaimInvitation', { extra: { email_domain: invited.email.slice(invited.email.lastIndexOf('@') + 1) } });
  }
  // What was typed is remembered (never over a number the profile already has): for next time, and so the roster can match
  // two members when the number was taken.
  const remember = input.studentNo !== undefined && (profile?.default_student_no ?? null) === null;
  /** `got`: whether the number is free; when it is not, they join without one and the row keeps which it was, for staff (SDD §22.69). */
  const write = async (got: boolean) => {
    try {
      const writes = [
        upsertStudent(db, course.id, user.id, got ? studentNo : null, 'join_code', { taken: got ? null : studentNo }),
        bumpStatsRev(db, course.id),
        ...(remember ? [db.update(users).set({ defaultStudentNo: input.studentNo, updatedAt: now() }).where(eq(users.id, user.id))] : []),
      ];
      await oneWrite(db, writes, {
        first: lockCourse(course.id),
        checks: [capacityCheck(course.id, 'roster', 1)],
        // Not the course's: its cached detail holds nothing about who is in it.
        bump: [userCoursesNs(user.id)],
      });
    } catch (e) {
      if (isCapacityExceeded(e, 'roster')) throw new AppError('courses.errRosterFull');
      throw e;
    }
  };
  let joinedWithoutNo = studentNo !== null && holder !== undefined;
  try {
    await write(!joinedWithoutNo);
  } catch (e) {
    // Someone in the course already holds this student number: join without it; staff see on the roster which it was.
    if (!isUniqueViolation(e, 'student_no')) throw e;
    joinedWithoutNo = true;
    await write(false);
  }
  await notifyRosterChanged(env, course.id);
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

export function foldersRead(db: Database, cid: string) {
  return read(
    [
      db
        .select(folderCols)
        .from(folders)
        .where(and(eq(folders.courseId, cid), isNull(folders.deletedAt)))
        .orderBy(asc(folders.sort), asc(folders.createdAt), asc(folders.id)),
    ],
    ([results]) => results.map(toFolderJson),
  );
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

/**
 * A write to one folder, answered as `folderCols`. The cached statistics are per folder and carry its name and order (SDD §12.2), so
 * the course's stats_rev goes up in the same statement when the write hit.
 */
const writeFolder = (db: Database, write: SQLWrapper) =>
  oneWriteRow<FolderRow>(
    db,
    [
      write,
      db
        .update(courses)
        .set({ statsRev: sql`${courses.statsRev} + 1` })
        .where(eq(courses.id, sql`(SELECT course_id FROM w0)`)),
    ],
    sql`id, course_id, name, sort, auto_date, created_at`,
  );

export async function updateFolder(env: Env, fid: string, input: { name?: string | undefined; sort?: number | undefined }) {
  const db = createDb(env.UNICOU_DB);
  const row = await writeFolder(
    db,
    db
      .update(folders)
      .set({ name: sql`COALESCE(${input.name ?? null}, ${folders.name})`, sort: sql`COALESCE(${input.sort ?? null}, ${folders.sort})` })
      .where(and(eq(folders.id, fid), isNull(folders.deletedAt))),
  );
  if (!row) throw new AppError('common.errNotFound');
  await notifyCourseChanged(env, row.course_id, { scope: 'activities', audience: 'staff' });
  return toFolderJson(row);
}

/** What a deleted folder was called; ask only after the role check through courseOfDeleted. */
export async function deletedFolder(env: Env, fid: string): Promise<{ name: string }> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ name: folders.name })
    .from(folders)
    .where(and(eq(folders.id, fid), restorable(folders.deletedAt)))
    .limit(1);
  if (row === undefined) throw new AppError('common.errNotFound');
  return row;
}

/** Puts a deleted folder back, with the activities that were in it (they kept its id). */
export async function restoreFolder(env: Env, fid: string) {
  const f = folders;
  const db = createDb(env.UNICOU_DB);
  const [found] = await db
    .select({ course_id: f.courseId, created_at: f.createdAt, auto_date: f.autoDate })
    .from(f)
    .where(and(eq(f.id, fid), isNotNull(f.deletedAt)))
    .limit(1);
  if (found === undefined) throw new AppError('common.errNotFound');
  const restore = db
    .update(f)
    .set({
      deletedAt: null,
      // A day has one dated folder: when another was made since, this one goes on as an ordinary folder.
      autoDate: sql`CASE WHEN EXISTS (SELECT 1 FROM folders o WHERE o.course_id = ${found.course_id} AND o.auto_date = ${found.auto_date} AND o.deleted_at IS NULL)
        THEN NULL ELSE ${f.autoDate} END`,
      ...(found.auto_date === null ? { createdAt: capped('folders', found.created_at, found.course_id) } : {}),
    })
    .where(and(eq(f.id, fid), isNotNull(f.deletedAt)));
  const row = await writeFolder(db, restore);
  if (row === undefined) throw new AppError('common.errNotFound');
  await notifyCourseChanged(env, row.course_id, { scope: 'activities', audience: 'staff' });
  return toFolderJson(row);
}

/** Soft delete. Activities keep their folder_id and appear unfiled (M3). Idempotent. */
export async function deleteFolder(env: Env, fid: string): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const row = await writeFolder(
    db,
    db
      .update(folders)
      .set({ deletedAt: now() })
      .where(and(eq(folders.id, fid), isNull(folders.deletedAt))),
  );
  if (row) await notifyCourseChanged(env, row.course_id, { scope: 'activities', audience: 'staff' });
}
