/** /api/v1/me (C-AUTH-03, S-AUTH-02, C-AUTH-05), the home summary and personal period table (SDD §22.10). Push tokens arrive with M5-B10. */
import { Hono, type Context } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getAuth, requireAuth, requireRecentSignIn, signedInWith } from '../middleware/auth';
import { localAccountsOnly } from '../middleware/localAccounts';
import { platformRateLimit, rateLimit } from '../middleware/rateLimit';
import { POLICY } from '../lib/policy';
import { noBody, validate } from '../middleware/validate';
import { acceptTermsBody, teacherApplicationBody, teacherInviteBody, updateMeBody } from '../schemas/auth';
import { putPeriodsBody } from '../schemas/periods';
import { guestClaimBody } from '../schemas/public';
import { params } from '../schemas/common';
import { personalEntry } from '../schemas/timetable';
import { exportMyData } from '../services/accounts/dataExport';
import { deleteAccount } from '../services/accounts/deletion';
import { mePageRead, updateProfile } from '../services/accounts/profile';
import { syncFromAccountCenter } from '../services/accounts/uniauth';
import { acceptTerms } from '../services/accounts/terms';
import { submitTeacherApplication, teacherApplicationRead, withdrawTeacherApplication } from '../services/accounts/teacherApplications';
import { openTeacherInvite } from '../services/accounts/teacherInvites';
import { uniauthEnabled } from '../services/accounts/uniauth';
import { accountRead, readMe, userRead } from '../services/accounts/users';
import { timetablePageRead } from '../services/friends/friends';
import { homeRead, homeSummary } from '../services/home/home';
import { setUserPeriods } from '../services/periods/periods';
import { claimGuests } from '../services/public/guestData';
import {
  addPersonalEntry,
  deletePersonalEntry,
  editPersonalEntry,
  listTimetableHistory,
  restoreTimetableVersion,
} from '../services/timetable/personal';
import { clearWebSession } from '../lib/session';
import { requestMeta } from './helpers';
import { homeTicket } from './live';
import { examSessionJson } from '../services/seb/examScope';

/** The account as GET /me answers it; an exam-only session (Safe Exam Browser sign-in) says which exam it is for. */
const withExam = <T extends object>(c: Context<AppEnv>, me: T) => {
  const exam = getAuth(c).exam;
  return exam === null ? me : { ...me, exam_session: examSessionJson(exam) };
};

// Reads that ride the sign-in check's statement (SDD §22.77).
const signedInMe = signedInWith((db, userId, c) => mePageRead(db, userId, uniauthEnabled(c.env)), { pendingTerms: true });
const signedInAccount = signedInWith((db, userId, c) => accountRead(db, userId, uniauthEnabled(c.env)), { pendingTerms: true });
const signedInUser = signedInWith(userRead);
const signedInApplication = signedInWith(teacherApplicationRead);
const signedInHome = signedInWith(homeRead);
const signedInTimetable = signedInWith(timetablePageRead);

export const meRoutes = new Hono<AppEnv>()
  // Answers typed as a guest on this device become this account's (SDD: guests). The tokens are the only proof.
  .post('/guest-claims', requireAuth(), platformRateLimit('guest-claims', '10/min'), validate('json', guestClaimBody), async (c) =>
    c.json(await claimGuests(c.env, getAuth(c).userId, c.req.valid('json').guest_tokens)),
  )
  // Answers before the terms are accepted too: `terms.accepted_at` tells the app to ask. `site_notice` is GET /status's
  // `notice`, so a signed-in App need not ask for both when it starts.
  .get('/', signedInMe.guard, (c) => {
    const { me, notice } = signedInMe.of(c);
    if (me === null) throw new AppError('common.errUnauthorized');
    c.header('Cache-Control', 'private, no-store');
    return c.json(withExam(c, { ...me, site_notice: notice }));
  })

  // Opening the account page: pull the name, picture, address, language and username as the account center holds them now (they
  // are changed there only, and would otherwise arrive with the next sign-in or token rotation); answers like GET /me.
  .post('/sync', signedInAccount.guard, platformRateLimit('me-sync', '10/min'), noBody(), async (c) => {
    const { user, profile } = signedInAccount.of(c);
    if (user === null) throw new AppError('common.errUnauthorized');
    const me = (await syncFromAccountCenter(c.env, user)) ? await readMe(c.env, user.id) : profile(user);
    if (me === null) throw new AppError('common.errUnauthorized');
    c.header('Cache-Control', 'private, no-store');
    return c.json(withExam(c, me));
  })

  // Accept the current Terms of Service and Privacy Policy (migration 0001); answers the account like GET /me.
  .post(
    '/terms',
    requireAuth({ pendingTerms: true }),
    platformRateLimit('me-update', '30/min'),
    validate('json', acceptTermsBody),
    async (c) => {
      const userId = getAuth(c).userId;
      await acceptTerms(c.env, userId, c.req.valid('json').version, requestMeta(c));
      const me = await readMe(c.env, userId);
      if (me === null) throw new AppError('common.errUnauthorized');
      c.header('Cache-Control', 'private, no-store');
      return c.json(withExam(c, me));
    },
  )

  // Home page summary (SDD §22.10). Fans out to CourseLive for `done`, hence a per-user limit on top of R.
  .get('/home', signedInHome.guard, platformRateLimit('me-home', '120/min'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    // The home socket ticket and the study card (what is due, the nearest exam) ride along, and the
    // summary itself carries has_unread: one request, not five. Private, no-store (above): the
    // personalized fields never enter a shared cache.
    const userId = getAuth(c).userId;
    const own = signedInHome.of(c);
    const { locale } = getAuth(c);
    const [{ courses, ...summary }, live_ticket, exam] = await Promise.all([
      homeSummary(c.env, userId, locale, own),
      homeTicket(c),
      own.exam(locale),
    ]);
    const page = { ...summary, live_ticket, study: { review: own.review, exam } };
    // `?courses=1`: GET /courses' answer too, which the summary is made from; the App's course list then needs no request.
    return c.json(c.req.query('courses') === '1' ? { ...page, courses: { results: courses } } : page);
  })

  // Personal class-period table (SDD §22.10): returns the effective table {periods, source}.
  .put('/periods', requireAuth(), platformRateLimit('me-update', '30/min'), validate('json', putPeriodsBody), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await setUserPeriods(c.env, getAuth(c).userId, c.req.valid('json').periods));
  })

  .delete('/periods', requireAuth(), platformRateLimit('me-update', '30/min'), noBody(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await setUserPeriods(c.env, getAuth(c).userId, null));
  })

  // Personal timetable (SDD §22.10): classes added by hand, next to the joined courses' meetings.
  .get('/timetable', signedInTimetable.guard, (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { personal, friends } = signedInTimetable.of(c);
    // `?friends=1`: the timetable page also needs the friends row above it; one request, not two.
    return c.json(c.req.query('friends') === '1' ? { ...personal, friends } : personal);
  })

  .post('/timetable/entries', requireAuth(), platformRateLimit('me-update', '30/min'), validate('json', personalEntry), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await addPersonalEntry(c.env, getAuth(c).userId, c.req.valid('json')), 201);
  })
  .put(
    '/timetable/entries/:iid',
    requireAuth(),
    platformRateLimit('me-update', '30/min'),
    validate('param', params.iid),
    validate('json', personalEntry),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await editPersonalEntry(c.env, getAuth(c).userId, c.req.valid('param').iid, c.req.valid('json')));
    },
  )
  .delete(
    '/timetable/entries/:iid',
    requireAuth(),
    platformRateLimit('me-update', '30/min'),
    validate('param', params.iid),
    noBody(),
    async (c) => {
      await deletePersonalEntry(c.env, getAuth(c).userId, c.req.valid('param').iid);
      return c.body(null, 204);
    },
  )
  .get('/timetable/history', requireAuth(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listTimetableHistory(c.env, getAuth(c).userId));
  })
  .post(
    '/timetable/history/:iid/restore',
    requireAuth(),
    platformRateLimit('me-update', '30/min'),
    validate('param', params.iid),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await restoreTimetableVersion(c.env, getAuth(c).userId, c.req.valid('param').iid));
    },
  )

  // Teacher application (A-07, SDD §22.33): a student asks to become a teacher; the school's (or platform) admins review.
  .get('/teacher-application', signedInApplication.guard, (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(signedInApplication.of(c)(getAuth(c).role));
  })
  .post(
    '/teacher-application',
    requireAuth(),
    platformRateLimit('me-update', '30/min'),
    rateLimit('teacher-apply', POLICY.TEACHER_APPLY_LIMIT),
    validate('json', teacherApplicationBody),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await submitTeacherApplication(c.env, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201);
    },
  )
  // An invitation link (SDD §22.114): which school it is for. It grants nothing; sending the application is the step above.
  .post(
    '/teacher-invite/open',
    requireAuth(),
    platformRateLimit('teacher-invite', '30/min'),
    validate('json', teacherInviteBody),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await openTeacherInvite(c.env, getAuth(c), c.req.valid('json').token));
    },
  )
  .delete('/teacher-application', requireAuth(), platformRateLimit('me-update', '30/min'), noBody(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await withdrawTeacherApplication(c.env, getAuth(c), requestMeta(c)));
  })

  // Download my data (SDD §22.50.1). POST: it writes an audit row, and a link must not trigger it.
  .post('/data-export', requireAuth(), requireRecentSignIn(), rateLimit('data-export', POLICY.DATA_EXPORT_LIMIT), noBody(), async (c) => {
    const data = await exportMyData(c.env, getAuth(c).userId, requestMeta(c));
    c.header('Cache-Control', 'private, no-store');
    c.header('Content-Disposition', `attachment; filename="unicou-my-data-${new Date(data.generated_at).toISOString().slice(0, 10)}.json"`);
    return c.json(data);
  })

  // Account self-deletion (SDD §22.15): recent sign-in, then the personal data goes and every session ends.
  .delete(
    '/',
    requireAuth({ pendingTerms: true }),
    localAccountsOnly(),
    requireRecentSignIn(),
    platformRateLimit('me-update', '30/min'),
    noBody(),
    async (c) => {
      await deleteAccount(c.env, getAuth(c).userId, requestMeta(c));
      clearWebSession(c);
      return c.body(null, 204);
    },
  )

  .patch('/', signedInUser.guard, platformRateLimit('me-update', '30/min'), validate('json', updateMeBody), async (c) => {
    const user = signedInUser.of(c);
    if (user === null) throw new AppError('common.errUnauthorized');
    c.header('Cache-Control', 'private, no-store');
    return c.json(await updateProfile(c.env, user, c.req.valid('json')));
  });
