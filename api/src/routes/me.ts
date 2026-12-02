/** /api/v1/me (C-AUTH-03, S-AUTH-02, C-AUTH-05), the home summary and personal period table (SDD §22.10). Push tokens arrive with M5-B10. */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { AppError } from '../lib/errors';
import { getAuth, requireAuth, requireRecentSignIn } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import { updateMeBody } from '../schemas/auth';
import { putPeriodsBody } from '../schemas/periods';
import { putPersonalTimetableBody } from '../schemas/timetable';
import { deleteAccount } from '../services/accounts/deletion';
import { becomeTeacher, updateProfile } from '../services/accounts/profile';
import { findUserById, loadMe } from '../services/accounts/users';
import { homeSummary } from '../services/home/home';
import { setUserPeriods } from '../services/periods/periods';
import { listPersonalEntries, putPersonalEntries } from '../services/timetable/personal';
import { clearWebSession } from '../lib/session';
import { requestMeta } from './helpers';

export const meRoutes = new Hono<AppEnv>()
  .get('/', requireAuth(), async (c) => {
    const user = await findUserById(c.env, getAuth(c).userId);
    if (user === null) throw new AppError('common.errUnauthorized');
    c.header('Cache-Control', 'private, no-store');
    return c.json(await loadMe(c.env, user));
  })

  // Home page summary (SDD §22.10). Fans out to CourseLive for `done`, hence a per-user limit on top of R.
  .get('/home', requireAuth(), platformRateLimit('me-home', '120/min'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await homeSummary(c.env, getAuth(c).userId));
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
  .get('/timetable', requireAuth(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listPersonalEntries(c.env, getAuth(c).userId));
  })

  .put('/timetable', requireAuth(), platformRateLimit('me-update', '30/min'), validate('json', putPersonalTimetableBody), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await putPersonalEntries(c.env, getAuth(c).userId, c.req.valid('json').entries));
  })

  // Settings: a student account switches itself to a teacher account (no approval).
  .post('/become-teacher', requireAuth(), platformRateLimit('me-update', '30/min'), noBody(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await becomeTeacher(c.env, getAuth(c).userId, requestMeta(c)));
  })

  // Account self-deletion (SDD §22.15): recent sign-in, then the personal data goes and every session ends.
  .delete('/', requireAuth(), requireRecentSignIn(), platformRateLimit('me-update', '30/min'), noBody(), async (c) => {
    await deleteAccount(c.env, getAuth(c).userId, requestMeta(c));
    clearWebSession(c);
    return c.body(null, 204);
  })

  .patch('/', requireAuth(), platformRateLimit('me-update', '30/min'), validate('json', updateMeBody), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await updateProfile(c.env, getAuth(c).userId, c.req.valid('json')));
  });
