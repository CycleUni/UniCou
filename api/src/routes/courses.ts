/** /api/v1/courses, /api/v1/folders (SDD §9.2, courses). */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { getAuth, requireAuth, requireGlobalRole, requireRecentSignIn, signedInWith } from '../middleware/auth';
import { getCourse, MEMBER, requireCourseRole, STAFF, requireActiveCourse } from '../middleware/courseRole';

const OWNER = ['owner'] as const;
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { idempotentCreate } from '../middleware/idempotentCreate';
import { params } from '../schemas/common';
import {
  copyActivitiesBody,
  copyCourseBody,
  createCourseBody,
  createFolderBody,
  joinBody,
  joinPreviewBody,
  courseDetailQuery,
  listCoursesQuery,
  putCoursePeriodsBody,
  putMeetingsBody,
  questionPicksBody,
  updateCourseBody,
  updateFolderBody,
} from '../schemas/courses';
import { userCoursesNs } from '../services/courses/courses';
import { SCHOOL_PERIODS_NS } from '../services/periods/periods';
import { versionsRead } from '../lib/cache';
import { courseBadges, coursePageRead, markDiscussionsSeen, newDiscussionsRead } from '../services/courses/badges';
import { courseTicket } from './live';
import { copyActivities } from '../services/courses/copy';
import { copyCourse } from '../services/courses/copyCourse';
import { requireIdempotencyKey } from '../middleware/idempotency';
import { APP_HEADER } from '../services/exams/appVersion';
import { pickQuestions, questionSourcesRead } from '../services/exams/questionPicks';
import { deleteCourse, setCourseArchived } from '../services/courses/lifecycle';
import { createSampleCourse, deleteSampleCourse, sampleRead } from '../services/courses/sample';
import {
  createCourse,
  createFolder,
  deletedFolder,
  deleteFolder,
  restoreFolder,
  disableJoinCode,
  getCourseDetail,
  joinByCode,
  foldersRead,
  listMyCourses,
  previewJoin,
  replaceMeetings,
  resetJoinCode,
  setCoursePeriods,
  regionOf,
  termChoices,
  updateCourse,
  updateFolder,
} from '../services/courses/courses';
import { courseOfDeleted } from '../services/courses/membership';
import { listDeleted } from '../services/courses/deleted';
import { pageQuery } from '../lib/cursor';
import { AppError } from '../lib/errors';
import { requestMeta } from './helpers';

/** A deleted folder, for the roles that may delete it (requireCourseRole finds live ones only). */
const byDeletedFolder = requireCourseRole(STAFF, (c) => courseOfDeleted(c.env, 'folders', c.req.param('fid') ?? ''));
const folderCourse = requireCourseRole(STAFF, { resource: 'folders', id: (c) => c.req.param('fid') });

// The versions of what these routes read through the cache ride the sign-in check (SDD §22.77), so a hit is one statement.
const signedInList = signedInWith((db, userId) => versionsRead(db, [userCoursesNs(userId), SCHOOL_PERIODS_NS]));
// So does everything a course page shows that is read live, whoever asks; the route checks the role before it answers with any of it.
// The query is not checked yet: one that is not valid reads nothing here and is refused below.
const signedInCourse = signedInWith((db, userId, c) =>
  coursePageRead(
    db,
    c.req.param('cid') ?? '',
    userId,
    c.req.query('open') === 'true',
    courseDetailQuery.safeParse({ exams_since: c.req.query('exams_since') }).data?.exams_since,
  ),
);
const signedInNewDiscussions = signedInWith((db, userId, c) => newDiscussionsRead(db, c.req.param('cid') ?? '', userId));
const signedInBadges = signedInWith((db, userId, c) => courseBadges(db, c.req.param('cid') ?? '', userId));
const signedInFolders = signedInWith((db, _userId, c) => foldersRead(db, c.req.param('cid') ?? ''));
const signedInTerms = signedInWith((db, userId) => regionOf(db, userId));

const signedInSample = signedInWith((db, userId) => sampleRead(db, userId));
const signedInSources = signedInWith((db, userId, c) => questionSourcesRead(db, c.req.param('cid') ?? '', userId));

export const courseRoutes = new Hono<AppEnv>()
  // `archived=true`: the archived list (SDD §22.11); default: active courses only.
  .get('/', signedInList.guard, validate('query', listCoursesQuery), async (c) => {
    signedInList.of(c);
    return c.json({ results: await listMyCourses(c.env, getAuth(c).userId, { archived: c.req.valid('query').archived }) });
  })

  // SDD §22.62: the caller's term calendar and each region's current and next term, for the course form's pickers.
  .get('/terms', signedInTerms.guard, (c) => c.json(termChoices(signedInTerms.of(c))))

  .post(
    '/',
    requireAuth(),
    requireGlobalRole('teacher', 'admin'),
    platformRateLimit('course-create', '30/min'),
    validate('json', createCourseBody),
    idempotentCreate(),
    async (c) => c.json(await createCourse(c.env, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201),
  )

  // SDD §22.44: the teacher's sample course, made on first ask (201), afterwards the same one (200).
  .post(
    '/sample',
    signedInSample.guard,
    requireGlobalRole('teacher', 'admin'),
    platformRateLimit('course-create', '30/min'),
    noBody(),
    async (c) => {
      const r = await createSampleCourse(c.env, getAuth(c).userId, signedInSample.of(c), getAuth(c).locale, requestMeta(c));
      return c.json(r.course, r.created ? 201 : 200);
    },
  )

  .post('/join', requireAuth(), platformRateLimit('join', '10/min'), validate('json', joinBody), async (c) => {
    const auth = getAuth(c);
    const body = c.req.valid('json');
    const result = await joinByCode(c.env, { id: auth.userId, role: auth.role }, body.code, {
      studentNo: body.student_no,
      appHeader: c.req.header(APP_HEADER),
    });
    return c.json(result, result.already_member ? 200 : 201);
  })

  // What the code opens, before joining. The same limits and the same count of failed tries as joining: no extra guesses.
  .post('/join:preview', requireAuth(), platformRateLimit('join', '10/min'), validate('json', joinPreviewBody), async (c) => {
    const auth = getAuth(c);
    c.header('Cache-Control', 'private, no-store');
    return c.json(await previewJoin(c.env, { id: auth.userId, role: auth.role }, c.req.valid('json').code));
  })

  // `open=true`, sent as the course page opens: the tab counts and a socket ticket come along, so entering a course
  // is one request instead of four (detail, badges, ticket, announcements' unread count). `exams_since=` adds a student's
  // `exams_today`: what GET /courses/{cid}/activities?kind=exam&opened_since= has under `results`.
  .get(
    '/:cid',
    signedInCourse.guard,
    validate('param', params.cid),
    requireCourseRole(MEMBER),
    validate('query', courseDetailQuery),
    async (c) => {
      const live = signedInCourse.of(c);
      const course = getCourse(c);
      const student = course.role === 'student';
      const detail = await getCourseDetail(c.env, course.courseId, course.role, live.staff, live.own);
      const body = student ? detail : { ...detail, is_primary: course.primary };
      if (live.badges === null) return c.json(body);
      c.header('Cache-Control', 'private, no-store');
      const auth = getAuth(c);
      // Only for whom GET /courses/{cid}/activities would answer: not staff's page, and not an exam-only session's to list.
      // (An AI tool, which sees released exams only, may not send `open`: mcp/scope.ts.)
      const exams = student && auth.exam === null ? await live.exams?.(c.env, course.studentHistory, auth.locale) : undefined;
      return c.json({
        ...body,
        badges: live.badges(student),
        live_ticket: await courseTicket(c, course.courseId),
        ...(exams ? { exams_today: exams } : {}),
      });
    },
  )

  // Tab counts (SDD §22.24 addendum): announcements unread, assignments to hand in, discussions new since looked.
  .get('/:cid/badges', signedInBadges.guard, validate('param', params.cid), requireCourseRole(MEMBER), (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInBadges.of(c)(getCourse(c).role === 'student'));
  })
  .put(
    '/:cid/discussions/seen',
    signedInNewDiscussions.guard,
    validate('param', params.cid),
    requireCourseRole(MEMBER),
    platformRateLimit('discussions-seen', '60/min'),
    noBody(),
    async (c) => {
      if (signedInNewDiscussions.of(c) > 0) await markDiscussionsSeen(c.env, getCourse(c).courseId, getAuth(c).userId);
      return c.body(null, 204);
    },
  )

  .patch(
    '/:cid',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('course-update', '60/min'),
    validate('json', updateCourseBody),
    async (c) => {
      const course = getCourse(c);
      return c.json(await updateCourse(c.env, course.courseId, course.role, c.req.valid('json'), getAuth(c).userId, requestMeta(c)));
    },
  )

  // Timetable (SDD §22.10): staff replace the weekly meetings (period ranges); same role as editing course info.
  .put(
    '/:cid/meetings',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('course-update', '60/min'),
    validate('json', putMeetingsBody),
    async (c) =>
      c.json(await replaceMeetings(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json').meetings, requestMeta(c))),
  )

  // The course's own period table (SDD §22.10). Optional `meetings` replace the meetings in the same write;
  // without them every existing meeting must fit the new table (DELETE: the inherited school / built-in table).
  .put(
    '/:cid/periods',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('course-update', '60/min'),
    validate('json', putCoursePeriodsBody),
    async (c) => {
      const body = c.req.valid('json');
      return c.json(await setCoursePeriods(c.env, getCourse(c).courseId, getAuth(c).userId, body.periods, body.meetings, requestMeta(c)));
    },
  )

  .delete(
    '/:cid/periods',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('course-update', '60/min'),
    noBody(),
    async (c) => c.json(await setCoursePeriods(c.env, getCourse(c).courseId, getAuth(c).userId, null, undefined, requestMeta(c))),
  )

  // T-CRS-05: owner + recent sign-in; live units are settled and sockets closed with 4010.
  .delete(
    '/:cid',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole([...OWNER]),
    requireRecentSignIn(),
    platformRateLimit('course-delete', '10/min'),
    noBody(),
    async (c) => {
      // SDD §22.14: co-teachers do everything else, but only the primary teacher deletes the course.
      if (!getCourse(c).primary) throw new AppError('courses.errPrimaryOnly');
      await deleteCourse(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )

  // SDD §22.44: one-tap removal of a sample course nobody else is in (no recent sign-in: nothing of value goes).
  .delete(
    '/:cid/sample',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole([...OWNER]),
    platformRateLimit('course-delete', '10/min'),
    noBody(),
    async (c) => {
      if (!getCourse(c).primary) throw new AppError('courses.errPrimaryOnly');
      await deleteSampleCourse(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )

  // SDD §22.11: owner only (like delete); idempotent; returns the course (GET /courses/{cid} shape).
  .post(
    '/:cid/archive',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole([...OWNER]),
    platformRateLimit('course-update', '60/min'),
    noBody(),
    async (c) => {
      const course = getCourse(c);
      return c.json(await setCourseArchived(c.env, course.courseId, course.role, true, getAuth(c).userId, requestMeta(c)));
    },
  )

  .post(
    '/:cid/unarchive',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole([...OWNER]),
    platformRateLimit('course-update', '60/min'),
    noBody(),
    async (c) => {
      const course = getCourse(c);
      return c.json(await setCourseArchived(c.env, course.courseId, course.role, false, getAuth(c).userId, requestMeta(c)));
    },
  )

  // SDD §22.34: copy the course's teaching content into a new course. Primary teacher only; an archived source is fine.
  // 202 while files are still being copied: send the same request with the same Idempotency-Key again.
  .post(
    '/:cid/copy',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole([...OWNER]),
    async (c, next) => {
      if (!getCourse(c).primary) throw new AppError('courses.errPrimaryOnly');
      await next();
    },
    requireGlobalRole('teacher', 'admin'),
    platformRateLimit('course-copy', '60/min'),
    requireIdempotencyKey(),
    validate('json', copyCourseBody),
    async (c) => {
      const r = await copyCourse(
        c.env,
        getCourse(c).courseId,
        getAuth(c).userId,
        c.get('idemKey') ?? '',
        c.req.valid('json'),
        requestMeta(c),
      );
      return c.json(r.body, r.status);
    },
  )

  // T-CRS-07: staff of the target course (here) and of the source course (checked in the service).
  .post(
    '/:cid/copy-activities',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('copy-activities', '10/min'),
    validate('json', copyActivitiesBody),
    async (c) => c.json(await copyActivities(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201),
  )

  // T-EXAM-08 (SDD §22.31): build an exam from other courses' questions — eligible sources, then a snapshot of
  // the picked items (pictures copied into this course). The target must be active; a source may be archived.
  .get('/:cid/question-sources', signedInSources.guard, validate('param', params.cid), requireCourseRole(STAFF), (c) =>
    c.json(signedInSources.of(c)),
  )
  .post(
    '/:cid/question-picks',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('copy-activities', '10/min'),
    validate('json', questionPicksBody),
    async (c) => c.json(await pickQuestions(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('json'), requestMeta(c))),
  )

  .post(
    '/:cid/join-code',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('join-code', '10/min'),
    noBody(),
    async (c) => c.json(await resetJoinCode(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c))),
  )

  .delete(
    '/:cid/join-code',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    platformRateLimit('join-code', '10/min'),
    noBody(),
    async (c) => {
      await disableJoinCode(c.env, getCourse(c).courseId, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )

  .get('/:cid/folders', signedInFolders.guard, validate('param', params.cid), requireCourseRole(MEMBER), (c) =>
    c.json({ results: signedInFolders.of(c) }),
  )

  // What was deleted in the last 30 days, for whoever may put it back.
  .get(
    '/:cid/deleted',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('courses-deleted', '60/min'),
    validate('query', pageQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await listDeleted(c.env, getCourse(c).courseId, getAuth(c).userId, c.req.valid('query')));
    },
  )

  .post(
    '/:cid/folders',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(STAFF),
    requireActiveCourse(),
    platformRateLimit('folders', '60/min'),
    validate('json', createFolderBody),
    async (c) => c.json(await createFolder(c.env, getCourse(c).courseId, c.req.valid('json')), 201),
  );

export const folderRoutes = new Hono<AppEnv>()
  .patch(
    '/:fid',
    requireAuth(),
    validate('param', params.fid),
    folderCourse,
    platformRateLimit('folders', '60/min'),
    validate('json', updateFolderBody),
    async (c) => c.json(await updateFolder(c.env, c.req.valid('param').fid, c.req.valid('json'))),
  )
  .delete(
    '/:fid',
    requireAuth(),
    validate('param', params.fid),
    folderCourse,
    platformRateLimit('folders', '60/min'),
    noBody(),
    async (c) => {
      await deleteFolder(c.env, c.req.valid('param').fid);
      return c.body(null, 204);
    },
  )
  .post(
    '/:fid/restore',
    requireAuth(),
    validate('param', params.fid),
    byDeletedFolder,
    platformRateLimit('folders', '60/min'),
    noBody(),
    async (c) => c.json(await restoreFolder(c.env, c.req.valid('param').fid)),
  )
  // What it was called, for whoever may put it back.
  .get(
    '/:fid/deleted',
    requireAuth(),
    validate('param', params.fid),
    byDeletedFolder,
    platformRateLimit('folders', '60/min'),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await deletedFolder(c.env, c.req.valid('param').fid));
    },
  );
