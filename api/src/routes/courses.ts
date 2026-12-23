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
  courseDetailQuery,
  listCoursesQuery,
  putCoursePeriodsBody,
  putMeetingsBody,
  questionPicksBody,
  updateCourseBody,
  updateFolderBody,
} from '../schemas/courses';
import { courseNs, userCoursesNs } from '../services/courses/courses';
import { SCHOOL_PERIODS_NS } from '../services/periods/periods';
import { versionsRead } from '../lib/cache';
import { courseBadges, markDiscussionsSeen } from '../services/courses/badges';
import { courseTicket } from './live';
import { copyActivities } from '../services/courses/copy';
import { copyCourse } from '../services/courses/copyCourse';
import { requireIdempotencyKey } from '../middleware/idempotency';
import { APP_HEADER } from '../services/exams/appVersion';
import { pickQuestions, questionSources } from '../services/exams/questionPicks';
import { deleteCourse, setCourseArchived } from '../services/courses/lifecycle';
import { createSampleCourse, deleteSampleCourse } from '../services/courses/sample';
import {
  createCourse,
  createFolder,
  deleteFolder,
  disableJoinCode,
  getCourseDetail,
  joinByCode,
  listFolders,
  listMyCourses,
  replaceMeetings,
  resetJoinCode,
  setCoursePeriods,
  termChoices,
  updateCourse,
  updateFolder,
} from '../services/courses/courses';
import { folderCourseId } from '../services/courses/membership';
import { AppError } from '../lib/errors';
import { requestMeta } from './helpers';

const folderCourse = requireCourseRole(STAFF, (c) => folderCourseId(c.env, c.req.param('fid') ?? ''));

// The versions of what these routes read through the cache ride the sign-in check (SDD §22.77), so a hit is one statement.
const signedInList = signedInWith((db, userId) => versionsRead(db, [userCoursesNs(userId), SCHOOL_PERIODS_NS]));
const signedInCourse = signedInWith((db, _userId, c) => versionsRead(db, [courseNs(c.req.param('cid') ?? ''), SCHOOL_PERIODS_NS]));

export const courseRoutes = new Hono<AppEnv>()
  // `archived=true`: the archived list (SDD §22.11); default: active courses only.
  .get('/', signedInList.guard, validate('query', listCoursesQuery), async (c) => {
    signedInList.of(c);
    return c.json({ results: await listMyCourses(c.env, getAuth(c).userId, { archived: c.req.valid('query').archived }) });
  })

  // SDD §22.62: the caller's term calendar and each region's current and next term, for the course form's pickers.
  .get('/terms', requireAuth(), async (c) => c.json(await termChoices(c.env, getAuth(c).userId)))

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
    requireAuth(),
    requireGlobalRole('teacher', 'admin'),
    platformRateLimit('course-create', '30/min'),
    noBody(),
    async (c) => {
      const r = await createSampleCourse(c.env, getAuth(c).userId, requestMeta(c));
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

  // `open=true`, sent as the course page opens: the tab counts and a socket ticket come along, so entering a course
  // is one request instead of four (detail, badges, ticket, announcements' unread count).
  .get(
    '/:cid',
    signedInCourse.guard,
    validate('param', params.cid),
    requireCourseRole(MEMBER),
    validate('query', courseDetailQuery),
    async (c) => {
      signedInCourse.of(c);
      const course = getCourse(c);
      const student = course.role === 'student';
      // One after another: reads awaited together hang through Hyperdrive (see db/index.ts), which left this request pending until the App gave up.
      const detail = await getCourseDetail(c.env, course.courseId, course.role);
      const opened = c.req.valid('query').open
        ? ([await courseBadges(c.env, course.courseId, getAuth(c).userId, student), await courseTicket(c, course.courseId)] as const)
        : null;
      const body = student ? detail : { ...detail, is_primary: course.primary };
      if (opened === null) return c.json(body);
      c.header('Cache-Control', 'private, no-store');
      return c.json({ ...body, badges: opened[0], live_ticket: opened[1] });
    },
  )

  // Tab counts (SDD §22.24 addendum): announcements unread, assignments to hand in, discussions new since looked.
  .get('/:cid/badges', requireAuth(), validate('param', params.cid), requireCourseRole(MEMBER), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const course = getCourse(c);
    return c.json(await courseBadges(c.env, course.courseId, getAuth(c).userId, course.role === 'student'));
  })
  .put(
    '/:cid/discussions/seen',
    requireAuth(),
    validate('param', params.cid),
    requireCourseRole(MEMBER),
    platformRateLimit('discussions-seen', '60/min'),
    noBody(),
    async (c) => {
      await markDiscussionsSeen(c.env, getCourse(c).courseId, getAuth(c).userId);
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
  .get('/:cid/question-sources', requireAuth(), validate('param', params.cid), requireCourseRole(STAFF), async (c) =>
    c.json(await questionSources(c.env, getCourse(c).courseId, getAuth(c).userId)),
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

  .get('/:cid/folders', requireAuth(), validate('param', params.cid), requireCourseRole(MEMBER), async (c) =>
    c.json({ results: await listFolders(c.env, getCourse(c).courseId) }),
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
  );
