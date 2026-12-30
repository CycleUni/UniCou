/**
 * /api/v1/admin/* (SDD §9.2, docs/04-admin.md). Global admins only (platform + school scope); no course permissions implied.
 * Audit is platform-only. A school admin is confined to their own school on every route (docs/04-admin.md §2): reads are
 * filtered to it, single users / courses of another school are 404, and one without a school is refused outright
 * (admin.errNoSchool). User edits by school admins are further restricted in services/admin/users.ts.
 */
import { Hono, type MiddlewareHandler } from 'hono';
import type { AppEnv } from '../env';
import { isInternalRecord } from '../mcp/internal';
import {
  type AuthContext,
  getAuth,
  requireGlobalRole,
  requirePlatformAdmin,
  requireRecentSignIn,
  requireSuperAdmin,
} from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import {
  activeUsersQuery,
  assignTeacherBody,
  auditQuery,
  listCoursesQuery,
  listTeacherApplicationsQuery,
  listUsersQuery,
  patchCourseBody,
  putSiteNoticeBody,
  rejectTeacherApplicationBody,
  retentionQuery,
  statsPeriodQuery,
  trustPackQuery,
  updateUserBody,
} from '../schemas/admin';
import { params } from '../schemas/common';
import { AppError } from '../lib/errors';
import { putPeriodsBody } from '../schemas/periods';
import {
  createSchoolBody,
  discoverSsoBody,
  putRosterSourceBody,
  putSchoolSsoBody,
  rosterSyncBody,
  updateSchoolBody,
  linkSchoolBody,
  teacherRulesBody,
} from '../schemas/schools';
import { assignCourseTeacher, getAdminCourse, listAdminCourses, setAdminCourseArchived } from '../services/admin/courses';
import { adminAlertsExportQuery, adminAlertsQuery } from '../schemas/alerts';
import { alertStats, alertStatsExportRows } from '../services/alerts/alerts';
import { toCsv } from '../lib/csv';
import { resolveUiLocale } from '../lib/localeText';
import { XlsxWriter } from '../lib/xlsx';
import { activeUserAnalytics } from '../services/admin/activity';
import { adminOverview } from '../services/admin/overview';
import { engagement, retention, type StatsScope, timeseries } from '../services/admin/platformStats';
import { getAdminUser, listAudit, listUsers, updateUser } from '../services/admin/users';
import { reviewPackZip } from '../services/admin/trustPack';
import { audit } from '../services/admin/audit';
import { publishNotice, storedNotice, withdrawNotice } from '../services/system/notice';
import {
  approveTeacherApplication,
  getTeacherApplication,
  listTeacherApplications,
  rejectTeacherApplication,
} from '../services/accounts/teacherApplications';
import { getDefaultPeriods, getSchoolPeriods, setDefaultPeriods, setSchoolPeriods } from '../services/periods/periods';
import { localAccountsOnly, sharedAccountsOnly } from '../middleware/localAccounts';
import { linkSchool, syncSchoolRegistry } from '../services/schools/registry';
import { createSchool, deleteSchool, getAdminSchool, listAdminSchools, updateSchool } from '../services/schools/schools';
import { setTeacherRules } from '../services/schools/staffRules';
import { deleteSchoolSso, discoverSso, getSchoolSso, putSchoolSso, ssoJson } from '../services/schools/sso';
import { getRosterSource, putRosterSource, rosterSourceJson, runRosterSource } from '../services/schools/rosterSource';
import { listRosterSyncs, previewRosterSync, syncRoster } from '../services/schools/rosterSync';
import { secondFactorGate } from '../middleware/secondFactor';
import { requestMeta } from './helpers';
import { getAdminReport, listAdminReports, stopReportedShare } from '../services/safety/adminReports';
import { resolveReport } from '../services/safety/safety';
import { listReportsQuery, reportParam } from '../schemas/safety';

/** A school admin without a school has no data to see: refuse every /admin/* request (403 admin.errNoSchool). */
function requireAdminSchool(): MiddlewareHandler<AppEnv> {
  return async (c, next) => {
    const a = getAuth(c);
    if (a.adminScope === 'school' && a.schoolId === null) throw new AppError('admin.errNoSchool');
    await next();
  };
}

/** The school an admin's reads and writes are confined to: null (every school) for platform admins. */
function adminSchool(auth: AuthContext): string | null {
  if (auth.adminScope !== 'school') return null;
  if (auth.schoolId === null) throw new AppError('admin.errNoSchool');
  return auth.schoolId;
}

/** Platform admins reach every school; a school admin only the one they belong to (403 admin.errNoSchool without one). */
function assertSchoolAccess(auth: AuthContext, schoolId: string): void {
  if (auth.adminScope !== 'school') return;
  if (auth.schoolId === null) throw new AppError('admin.errNoSchool');
  if (auth.schoolId !== schoolId) throw new AppError('admin.errForbiddenTarget');
}

/** Statistics scope: a school admin always sees their own school; a platform admin the platform or `school_id`. */
function statsScope(auth: AuthContext, schoolId: string | undefined): StatsScope {
  if (auth.adminScope !== 'school') return { schoolId: schoolId ?? null };
  if (auth.schoolId === null) throw new AppError('admin.errNoSchool');
  if (schoolId !== undefined && schoolId !== auth.schoolId) throw new AppError('admin.errForbiddenTarget');
  return { schoolId: auth.schoolId };
}

const { signedIn, requireSecondFactor } = secondFactorGate();

export const adminRoutes = new Hono<AppEnv>()
  // SDD §22.16: two-step verification, once per sign-in session (a password alone is refused when ADMIN_PASSKEY_REQUIRED=1).
  .use('*', signedIn, requireGlobalRole('admin'), requireSecondFactor, requireAdminSchool())
  .get('/overview', async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await adminOverview(c.env, adminSchool(getAuth(c))));
  })
  // Statistics (docs/04-admin.md §4.4; modelled on UniBooks' admin stats). Aggregates only.
  .get('/stats/active-users', validate('query', activeUsersQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await activeUserAnalytics(c.env, { schoolId: statsScope(getAuth(c), q.school_id).schoolId, days: q.days }));
  })
  .get('/stats/timeseries', platformRateLimit('admin-stats', '60/min'), validate('query', statsPeriodQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await timeseries(c.env, statsScope(getAuth(c), q.school_id), q.days));
  })
  .get('/stats/engagement', platformRateLimit('admin-stats', '60/min'), validate('query', statsPeriodQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await engagement(c.env, statsScope(getAuth(c), q.school_id), q.days));
  })
  .get('/stats/retention', platformRateLimit('admin-stats', '60/min'), validate('query', retentionQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await retention(c.env, statsScope(getAuth(c), q.school_id), q.terms, q.role));
  })
  // Learning alerts per department and course (SDD §22.20; the Higher Education Sprout Project's learning-alerts-and-tutoring program). A school admin sees their school only.
  .get('/stats/alerts', platformRateLimit('admin-stats', '60/min'), validate('query', adminAlertsQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await alertStats(c.env, { days: q.days, schoolId: statsScope(getAuth(c), q.school_id).schoolId }));
  })
  .get('/stats/alerts/export', platformRateLimit('admin-stats', '60/min'), validate('query', adminAlertsExportQuery), async (c) => {
    const q = c.req.valid('query');
    const stats = await alertStats(c.env, { days: q.days, schoolId: statsScope(getAuth(c), q.school_id).schoolId });
    const rows = await alertStatsExportRows(c.env, getAuth(c).userId, stats);
    const name = `learning-alerts-${new Date().toISOString().slice(0, 10)}.${q.format}`;
    const headers = { 'Content-Disposition': `attachment; filename="${name}"`, 'Cache-Control': 'private, no-store' };
    if (q.format === 'csv') return c.body(toCsv(rows), 200, { ...headers, 'Content-Type': 'text/csv; charset=utf-8' });
    const x = new XlsxWriter();
    x.addRows(rows);
    x.finish();
    const parts = x.drain();
    const bytes = new Uint8Array(parts.reduce((n, p) => n + p.length, 0));
    let o = 0;
    for (const p of parts) {
      bytes.set(p, o);
      o += p.length;
    }
    return c.body(bytes, 200, { ...headers, 'Content-Type': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet' });
  })
  .get('/users', validate('query', listUsersQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    const auth = getAuth(c);
    // A school admin's list is always their own school; asking for another one is refused like the statistics.
    if (q.school_id !== undefined) assertSchoolAccess(auth, q.school_id);
    const { show_email: showEmail, ...rest } = q;
    // E-mail addresses are returned to, and searchable by, only a super admin who asked to see them (as in UniBooks).
    const byEmail = auth.adminScope === 'super' && showEmail === 'true';
    const schoolId = adminSchool(auth) ?? q.school_id;
    const page = await listUsers(c.env, { ...rest, school_id: schoolId, byEmail });
    // Who looked people up (SDD §22.76): once per search, not per page, except that every page of addresses counts.
    // The words searched for are a person's name or address, so only the fact of a search is kept.
    if (q.cursor === undefined || byEmail)
      await audit(c.env, {
        actorId: auth.userId,
        action: 'admin.user_list',
        ...(schoolId === undefined ? {} : { targetType: 'school', targetId: schoolId }),
        details: { searched: q.q !== undefined && q.q !== '', emails_shown: byEmail, results: page.results.length },
        ...requestMeta(c),
      });
    return c.json(page);
  })
  // One account by id, without its address.
  .get('/users/:uid', validate('param', params.uid), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getAdminUser(c.env, c.req.valid('param').uid, adminSchool(getAuth(c))));
  })
  .patch(
    '/users/:uid',
    validate('param', params.uid),
    requireRecentSignIn(),
    platformRateLimit('admin-users', '30/min'),
    validate('json', updateUserBody),
    async (c) =>
      c.json(
        await updateUser(
          c.env,
          {
            id: getAuth(c).userId,
            scope: getAuth(c).adminScope,
            schoolId: adminSchool(getAuth(c)),
            // An AI tool never acts on an administrator's account (docs/11-mcp-server.md §3).
            noAdmins: getAuth(c).mcp !== null,
          },
          c.req.valid('param').uid,
          c.req.valid('json'),
          requestMeta(c),
        ),
      ),
  )
  // Teacher applications (A-07, SDD §22.33): a school admin reviews the ones naming their school; platform admins all.
  .get('/teacher-applications', validate('query', listTeacherApplicationsQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    const auth = getAuth(c);
    if (q.school_id !== undefined) assertSchoolAccess(auth, q.school_id);
    if (q.no_school === true && auth.adminScope === 'school') throw new AppError('admin.errForbiddenTarget');
    return c.json(await listTeacherApplications(c.env, q, adminSchool(auth)));
  })
  .get('/teacher-applications/:appId', validate('param', params.appId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getTeacherApplication(c.env, c.req.valid('param').appId, adminSchool(getAuth(c))));
  })
  .post(
    '/teacher-applications/:appId/approve',
    validate('param', params.appId),
    requireRecentSignIn(),
    platformRateLimit('admin-users', '30/min'),
    noBody(),
    async (c) =>
      c.json(
        await approveTeacherApplication(
          c.env,
          { id: getAuth(c).userId, schoolId: adminSchool(getAuth(c)) },
          c.req.valid('param').appId,
          requestMeta(c),
        ),
      ),
  )
  .post(
    '/teacher-applications/:appId/reject',
    validate('param', params.appId),
    requireRecentSignIn(),
    platformRateLimit('admin-users', '30/min'),
    validate('json', rejectTeacherApplicationBody),
    async (c) =>
      c.json(
        await rejectTeacherApplication(
          c.env,
          { id: getAuth(c).userId, schoolId: adminSchool(getAuth(c)) },
          c.req.valid('param').appId,
          c.req.valid('json').reason,
          requestMeta(c),
        ),
      ),
  )
  .get('/courses', validate('query', listCoursesQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listAdminCourses(c.env, c.req.valid('query'), adminSchool(getAuth(c))));
  })
  .get('/courses/:cid', validate('param', params.cid), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getAdminCourse(c.env, c.req.valid('param').cid, adminSchool(getAuth(c))));
  })
  .patch(
    '/courses/:cid',
    validate('param', params.cid),
    requireRecentSignIn(),
    platformRateLimit('admin-courses', '30/min'),
    validate('json', patchCourseBody),
    async (c) =>
      c.json(
        await setAdminCourseArchived(
          c.env,
          c.req.valid('param').cid,
          c.req.valid('json').archived,
          { id: getAuth(c).userId, schoolId: adminSchool(getAuth(c)) },
          requestMeta(c),
        ),
      ),
  )
  // SDD §22.39: a new primary teacher for a course whose teacher deleted their account.
  .post(
    '/courses/:cid/teacher',
    requirePlatformAdmin(),
    validate('param', params.cid),
    requireRecentSignIn(),
    platformRateLimit('admin-courses', '30/min'),
    validate('json', assignTeacherBody),
    async (c) =>
      c.json(await assignCourseTeacher(c.env, c.req.valid('param').cid, getAuth(c).userId, c.req.valid('json').email, requestMeta(c))),
  )
  // School review pack (SDD §22.44): any admin; the audit log inside it only for a platform admin, like /audit.
  // The pack follows the admin's account locale (users.locale); Accept-Language is only a fallback.
  .get('/trust-pack', platformRateLimit('trust-pack', '10/min'), validate('query', trustPackQuery), async (c) => {
    const auth = getAuth(c);
    const includeAudit = c.req.valid('query').include_audit ?? false;
    if (includeAudit && auth.adminScope === 'school') throw new AppError('common.errForbidden');
    const zip = await reviewPackZip(c.env, { includeAudit, locale: resolveUiLocale(auth.locale, c.req.header('Accept-Language')) });
    await audit(c.env, {
      actorId: auth.userId,
      action: 'admin.trust_pack_download',
      details: { include_audit: includeAudit },
      ...requestMeta(c),
    });
    return c.body(zip as Uint8Array<ArrayBuffer>, 200, {
      'Content-Type': 'application/zip',
      'Content-Disposition': `attachment; filename="unicou-review-pack-${new Date().toISOString().slice(0, 10)}.zip"`,
      'Cache-Control': 'private, no-store',
    });
  })
  // Reports of content and people (SDD §22.63): for platform admins.
  .get('/reports', requirePlatformAdmin(), validate('query', listReportsQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listAdminReports(c.env, c.req.valid('query')));
  })
  // One report with who made it and everything reported (audited): a question set's text when it was reported and its questions now (SDD §22.82).
  .get('/reports/:rid', requirePlatformAdmin(), validate('param', reportParam), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getAdminReport(c.env, c.req.valid('param').rid, getAuth(c).userId, requestMeta(c), isInternalRecord(c.req.raw)));
  })
  .post(
    '/reports/:rid/resolve',
    requirePlatformAdmin(),
    validate('param', reportParam),
    platformRateLimit('admin-users', '30/min'),
    noBody(),
    async (c) => {
      await resolveReport(c.env, c.req.valid('param').rid, getAuth(c).userId, null, requestMeta(c));
      return c.body(null, 204);
    },
  )
  // Turns off the share link of a reported question set (SDD §22.82).
  .delete(
    '/reports/:rid/share',
    requirePlatformAdmin(),
    validate('param', reportParam),
    requireRecentSignIn(),
    platformRateLimit('admin-users', '30/min'),
    noBody(),
    async (c) => {
      await stopReportedShare(c.env, c.req.valid('param').rid, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .get('/audit', requirePlatformAdmin(), validate('query', auditQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listAudit(c.env, c.req.valid('query')));
  })
  // Site-wide announcement (SDD §22.50.2): platform admins only. Anyone reads the active one at GET /status.
  .get('/site-notice', requirePlatformAdmin(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json({ notice: await storedNotice(c.env) });
  })
  .put(
    '/site-notice',
    requirePlatformAdmin(),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', putSiteNoticeBody),
    async (c) => c.json({ notice: await publishNotice(c.env, getAuth(c).userId, c.req.valid('json'), requestMeta(c)) }),
  )
  .delete(
    '/site-notice',
    requirePlatformAdmin(),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => {
      await withdrawNotice(c.env, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  // Schools (docs/04-admin.md §4.3): the list is platform-managed; a school admin sees only their own.
  .get('/schools', async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const a = getAuth(c);
    const own = adminSchool(a);
    return c.json({ results: own === null ? await listAdminSchools(c.env) : await listAdminSchools(c.env, own) });
  })
  .post(
    '/schools',
    requirePlatformAdmin(),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', createSchoolBody),
    async (c) => c.json(await createSchool(c.env, getAuth(c).userId, c.req.valid('json').name, requestMeta(c)), 201),
  )
  // SDD §22.42 (AUTH_BACKEND=uniauth): the shared school registry and who counts as staff. Platform admins only.
  .post(
    '/schools/registry-sync',
    requirePlatformAdmin(),
    sharedAccountsOnly(),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => c.json(await syncSchoolRegistry(c.env, { full: true })),
  )
  .put(
    '/schools/:schoolId/uniauth',
    requirePlatformAdmin(),
    sharedAccountsOnly(),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', linkSchoolBody),
    async (c) => {
      const { schoolId } = c.req.valid('param');
      await linkSchool(c.env, getAuth(c).userId, schoolId, c.req.valid('json').uniauth_id, requestMeta(c));
      return c.json(await getAdminSchool(c.env, schoolId));
    },
  )
  .put(
    '/schools/:schoolId/teacher-rules',
    requirePlatformAdmin(),
    sharedAccountsOnly(),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', teacherRulesBody),
    async (c) => {
      const { schoolId } = c.req.valid('param');
      await setTeacherRules(c.env, getAuth(c).userId, schoolId, c.req.valid('json'), requestMeta(c));
      return c.json(await getAdminSchool(c.env, schoolId));
    },
  )
  .patch(
    '/schools/:schoolId',
    requirePlatformAdmin(),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', updateSchoolBody),
    async (c) => c.json(await updateSchool(c.env, getAuth(c).userId, c.req.valid('param').schoolId, c.req.valid('json'), requestMeta(c))),
  )
  .delete(
    '/schools/:schoolId',
    requirePlatformAdmin(),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => {
      const { schoolId } = c.req.valid('param');
      // Deleting a school also deletes its sign-in and roster settings, which hold secrets: not for an AI tool.
      if (getAuth(c).mcp !== null && ((await getSchoolSso(c.env, schoolId)) ?? (await getRosterSource(c.env, schoolId))) !== null)
        throw new AppError('admin.errSchoolInUse');
      await deleteSchool(c.env, getAuth(c).userId, schoolId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  // School sign-in (SDD §22.20): platform admins set it up; a school admin may read their own school's.
  .get('/schools/:schoolId/sso', validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { schoolId } = c.req.valid('param');
    assertSchoolAccess(getAuth(c), schoolId);
    const cfg = await getSchoolSso(c.env, schoolId);
    if (cfg === null) throw new AppError('common.errNotFound');
    return c.json(ssoJson(cfg));
  })
  .put(
    '/schools/:schoolId/sso',
    requirePlatformAdmin(),
    // With shared accounts the school's provider is configured in UniAuth (SDD §22.42).
    localAccountsOnly(),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', putSchoolSsoBody),
    async (c) =>
      c.json(ssoJson(await putSchoolSso(c.env, getAuth(c).userId, c.req.valid('param').schoolId, c.req.valid('json'), requestMeta(c)))),
  )
  .delete(
    '/schools/:schoolId/sso',
    requirePlatformAdmin(),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => {
      await deleteSchoolSso(c.env, getAuth(c).userId, c.req.valid('param').schoolId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .post(
    '/sso/discover',
    requirePlatformAdmin(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', discoverSsoBody),
    async (c) => c.json(await discoverSso(c.req.valid('json').url)),
  )
  // Course-roster sync (SDD §22.20): a school's own admins (and platform admins) run it for that school.
  .post(
    '/schools/:schoolId/roster-sync',
    validate('param', params.schoolId),
    requireRecentSignIn(),
    // Every batch comes twice: the preview (dry_run), then the sync.
    platformRateLimit('admin-roster-sync', '120/min'),
    validate('json', rosterSyncBody, { limit: 'rosterImport' }),
    async (c) => {
      const { schoolId } = c.req.valid('param');
      assertSchoolAccess(getAuth(c), schoolId);
      const body = c.req.valid('json');
      const anyTeacher = getAuth(c).adminScope !== 'school';
      if (body.dry_run) return c.json(await previewRosterSync(c.env, { schoolId, term: body.term, rows: body.rows, anyTeacher }));
      return c.json(
        await syncRoster(
          c.env,
          { schoolId, term: body.term, rows: body.rows, source: 'upload', actorId: getAuth(c).userId, anyTeacher },
          requestMeta(c),
        ),
      );
    },
  )
  .get('/schools/:schoolId/roster-syncs', validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { schoolId } = c.req.valid('param');
    assertSchoolAccess(getAuth(c), schoolId);
    return c.json({ results: await listRosterSyncs(c.env, schoolId) });
  })
  .get('/schools/:schoolId/roster-source', validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { schoolId } = c.req.valid('param');
    assertSchoolAccess(getAuth(c), schoolId);
    const row = await getRosterSource(c.env, schoolId);
    if (row === null) throw new AppError('common.errNotFound');
    return c.json(rosterSourceJson(row));
  })
  .put(
    '/schools/:schoolId/roster-source',
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', putRosterSourceBody),
    async (c) => {
      const { schoolId } = c.req.valid('param');
      assertSchoolAccess(getAuth(c), schoolId);
      return c.json(rosterSourceJson(await putRosterSource(c.env, getAuth(c).userId, schoolId, c.req.valid('json'), requestMeta(c))));
    },
  )
  // Run the school's API sync now (part of it when large; the hourly job finishes the rest).
  .post(
    '/schools/:schoolId/roster-source/run',
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-roster-sync', '60/min'),
    noBody(),
    async (c) => {
      const { schoolId } = c.req.valid('param');
      assertSchoolAccess(getAuth(c), schoolId);
      const row = await getRosterSource(c.env, schoolId);
      if (row === null) throw new AppError('common.errNotFound');
      return c.json(await runRosterSource(c.env, row));
    },
  )
  // One school's class-period table; DELETE falls back to the platform default.
  .get('/schools/:schoolId/periods', validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { schoolId } = c.req.valid('param');
    assertSchoolAccess(getAuth(c), schoolId);
    const res = await getSchoolPeriods(c.env, schoolId);
    if (res === null) throw new AppError('common.errNotFound');
    return c.json(res);
  })
  .put(
    '/schools/:schoolId/periods',
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', putPeriodsBody),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const { schoolId } = c.req.valid('param');
      assertSchoolAccess(getAuth(c), schoolId);
      const res = await setSchoolPeriods(c.env, schoolId, getAuth(c).userId, c.req.valid('json').periods, requestMeta(c));
      if (res === null) throw new AppError('common.errNotFound');
      return c.json(res);
    },
  )
  .delete(
    '/schools/:schoolId/periods',
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const { schoolId } = c.req.valid('param');
      assertSchoolAccess(getAuth(c), schoolId);
      const res = await setSchoolPeriods(c.env, schoolId, getAuth(c).userId, null, requestMeta(c));
      if (res === null) throw new AppError('common.errNotFound');
      return c.json(res);
    },
  )
  // Platform default class-period table (SDD §22.10), super admin only; DELETE falls back to the built-in table.
  .get('/settings/periods', requireSuperAdmin(), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getDefaultPeriods(c.env));
  })
  .put(
    '/settings/periods',
    requireSuperAdmin(),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', putPeriodsBody),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await setDefaultPeriods(c.env, getAuth(c).userId, c.req.valid('json').periods, requestMeta(c)));
    },
  )
  .delete(
    '/settings/periods',
    requireSuperAdmin(),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await setDefaultPeriods(c.env, getAuth(c).userId, null, requestMeta(c)));
    },
  );
