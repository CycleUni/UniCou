/**
 * /api/v1/admin/* (SDD §9.2, docs/04-admin.md). Platform admins and schools' administrators; no course permissions implied.
 * Every route declares what it needs (adminRoute, middleware/adminAccess.ts); a school's administrator is confined to one of
 * their schools, `schoolOf(c)`, which is all the services are told: reads are filtered to it and single users / courses of
 * another school are 404. User edits by them are further restricted in services/admin/users.ts.
 */
import { Hono } from 'hono';
import type { AppEnv } from '../env';
import { isInternalRecord } from '../mcp/internal';
import { accessOf, type AdminAccess, adminMay, adminRoute, resolveAdminAccess, schoolOf } from '../middleware/adminAccess';
import { getAuth, requireRecentSignIn } from '../middleware/auth';
import { platformRateLimit } from '../middleware/rateLimit';
import { noBody, validate } from '../middleware/validate';
import {
  activeUsersQuery,
  assignTeacherBody,
  auditQuery,
  listCoursesQuery,
  listTeacherApplicationsQuery,
  listUsersQuery,
  overviewQuery,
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
import { engagement, retention, timeseries } from '../services/admin/platformStats';
import { getAdminUser, listAudit, listUsers, updateUser } from '../services/admin/users';
import { reviewPackZip } from '../services/admin/trustPack';
import { audit } from '../services/admin/audit';
import { adminMe } from '../services/admin/me';
import { publishNotice, storedNotice, withdrawNotice } from '../services/system/notice';
import {
  approveTeacherApplication,
  getTeacherApplication,
  listTeacherApplications,
  rejectTeacherApplication,
} from '../services/accounts/teacherApplications';
import { createTeacherInvite, endTeacherInvite, listTeacherInvites } from '../services/accounts/teacherInvites';
import { getDefaultPeriods, getSchoolPeriods, setDefaultPeriods, setSchoolPeriods } from '../services/periods/periods';
import { localAccountsOnly, sharedAccountsOnly } from '../middleware/localAccounts';
import { linkSchool, syncSchoolRegistry } from '../services/schools/registry';
import { createSchool, deleteSchool, getAdminSchool, listAdminSchools, updateSchool } from '../services/schools/schools';
import { setTeacherRules } from '../services/schools/staffRules';
import { deleteSchoolSso, discoverSso, getSchoolSso, putSchoolSso, ssoJson } from '../services/schools/sso';
import { getRosterSource, putRosterSource, rosterSourceJson, runRosterSource } from '../services/schools/rosterSource';
import { listRosterSyncs } from '../services/schools/rosterSync';
import {
  applyRun,
  cancelRun,
  createRun,
  getRun,
  getRunCourse,
  getRunProblems,
  listRuns,
  putRows,
  startCheck,
} from '../services/schools/imports/runs';
import { listTerms, saveTerm } from '../services/schools/terms';
import {
  applyImportBody,
  createImportBody,
  importCursorQuery,
  importParams,
  problemsQuery,
  putImportRowsBody,
  termBody,
} from '../schemas/imports';
import { secondFactorGate } from '../middleware/secondFactor';
import { requestMeta } from './helpers';
import { getAdminReport, listAdminReports, stopReportedShare } from '../services/safety/adminReports';
import { resolveReport } from '../services/safety/safety';
import { listReportsQuery, reportParam } from '../schemas/safety';

const { signedIn, requireSecondFactor } = secondFactorGate();

const isSuper = (access: AdminAccess): boolean => access.platform && access.super;

export const adminRoutes = new Hono<AppEnv>()
  // SDD §22.16: two-step verification, once per sign-in session (a password alone is refused when ADMIN_PASSKEY_REQUIRED=1).
  .use('*', signedIn, resolveAdminAccess(), requireSecondFactor)
  // What the console draws from: who this is and what they may do where.
  .get('/me', adminRoute('any'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await adminMe(c.env, accessOf(c)));
  })
  .get('/overview', adminRoute('unicou.school.view'), validate('query', overviewQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const school = schoolOf(c) ?? c.req.valid('query').school_id ?? null;
    return c.json(await adminOverview(c.env, school, adminMay(c, 'unicou.school.import')));
  })
  // Statistics (docs/04-admin.md §4.4; modelled on UniBooks' admin stats). Aggregates only.
  .get('/stats/active-users', adminRoute('unicou.school.view'), validate('query', activeUsersQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await activeUserAnalytics(c.env, { schoolId: schoolOf(c) ?? q.school_id ?? null, days: q.days }));
  })
  .get(
    '/stats/timeseries',
    adminRoute('unicou.school.view'),
    platformRateLimit('admin-stats', '60/min'),
    validate('query', statsPeriodQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const q = c.req.valid('query');
      return c.json(await timeseries(c.env, { schoolId: schoolOf(c) ?? q.school_id ?? null }, q.days));
    },
  )
  .get(
    '/stats/engagement',
    adminRoute('unicou.school.view'),
    platformRateLimit('admin-stats', '60/min'),
    validate('query', statsPeriodQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const q = c.req.valid('query');
      return c.json(await engagement(c.env, { schoolId: schoolOf(c) ?? q.school_id ?? null }, q.days));
    },
  )
  .get(
    '/stats/retention',
    adminRoute('unicou.school.view'),
    platformRateLimit('admin-stats', '60/min'),
    validate('query', retentionQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const q = c.req.valid('query');
      return c.json(await retention(c.env, { schoolId: schoolOf(c) ?? q.school_id ?? null }, q.terms, q.role));
    },
  )
  // Learning alerts per department and course (SDD §22.20; the Higher Education Sprout Project's learning-alerts-and-tutoring program). A school admin sees their school only.
  .get(
    '/stats/alerts',
    adminRoute('unicou.school.view'),
    platformRateLimit('admin-stats', '60/min'),
    validate('query', adminAlertsQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const q = c.req.valid('query');
      return c.json(await alertStats(c.env, { days: q.days, schoolId: schoolOf(c) ?? q.school_id ?? null }));
    },
  )
  .get(
    '/stats/alerts/export',
    adminRoute('unicou.school.teaching'),
    platformRateLimit('admin-stats', '60/min'),
    validate('query', adminAlertsExportQuery),
    async (c) => {
      const q = c.req.valid('query');
      const stats = await alertStats(c.env, { days: q.days, schoolId: schoolOf(c) ?? q.school_id ?? null });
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
    },
  )
  .get('/users', adminRoute('unicou.school.teaching'), validate('query', listUsersQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    const auth = getAuth(c);
    const access = accessOf(c);
    const { show_email: showEmail, ...rest } = q;
    // E-mail addresses are returned to, and searchable by, only a super admin who asked to see them (as in UniBooks).
    const byEmail = access.platform && access.super && showEmail === 'true';
    const schoolId = schoolOf(c) ?? q.school_id;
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
  .get('/users/:uid', adminRoute('unicou.school.teaching'), validate('param', params.uid), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getAdminUser(c.env, c.req.valid('param').uid, schoolOf(c)));
  })
  .patch(
    '/users/:uid',
    adminRoute('unicou.school.teaching'),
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
            super: isSuper(accessOf(c)),
            schoolId: schoolOf(c),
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
  .get('/teacher-applications', adminRoute('unicou.school.teaching'), validate('query', listTeacherApplicationsQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    const school = schoolOf(c);
    if (q.no_school === true && school !== null) throw new AppError('admin.errForbiddenTarget');
    return c.json(await listTeacherApplications(c.env, q, school));
  })
  .get('/teacher-applications/:appId', adminRoute('unicou.school.teaching'), validate('param', params.appId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getTeacherApplication(c.env, c.req.valid('param').appId, schoolOf(c)));
  })
  .post(
    '/teacher-applications/:appId/approve',
    adminRoute('unicou.school.teaching'),
    validate('param', params.appId),
    requireRecentSignIn(),
    platformRateLimit('admin-users', '30/min'),
    noBody(),
    async (c) =>
      c.json(
        await approveTeacherApplication(
          c.env,
          { id: getAuth(c).userId, schoolId: schoolOf(c) },
          c.req.valid('param').appId,
          requestMeta(c),
        ),
      ),
  )
  .post(
    '/teacher-applications/:appId/reject',
    adminRoute('unicou.school.teaching'),
    validate('param', params.appId),
    requireRecentSignIn(),
    platformRateLimit('admin-users', '30/min'),
    validate('json', rejectTeacherApplicationBody),
    async (c) =>
      c.json(
        await rejectTeacherApplication(
          c.env,
          { id: getAuth(c).userId, schoolId: schoolOf(c) },
          c.req.valid('param').appId,
          c.req.valid('json').reason,
          requestMeta(c),
        ),
      ),
  )
  // Teacher invitation links (SDD §22.114): whoever decides on the school's teachers.
  .get('/schools/:schoolId/teacher-invites', adminRoute('unicou.school.teaching'), validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listTeacherInvites(c.env, c.req.valid('param').schoolId));
  })
  .post(
    '/schools/:schoolId/teacher-invites',
    adminRoute('unicou.school.teaching'),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-users', '30/min'),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await createTeacherInvite(c.env, getAuth(c).userId, c.req.valid('param').schoolId, requestMeta(c)), 201);
    },
  )
  .delete(
    '/schools/:schoolId/teacher-invites/:inviteId',
    adminRoute('unicou.school.teaching'),
    validate('param', params.schoolIdInvite),
    requireRecentSignIn(),
    platformRateLimit('admin-users', '30/min'),
    noBody(),
    async (c) => {
      const { schoolId, inviteId } = c.req.valid('param');
      await endTeacherInvite(c.env, getAuth(c).userId, schoolId, inviteId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  .get('/courses', adminRoute('unicou.school.view'), validate('query', listCoursesQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await listAdminCourses(c.env, q, schoolOf(c) ?? q.school_id ?? null, adminMay(c, 'unicou.school.teaching')));
  })
  .get('/courses/:cid', adminRoute('unicou.school.view'), validate('param', params.cid), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getAdminCourse(c.env, c.req.valid('param').cid, schoolOf(c), adminMay(c, 'unicou.school.teaching')));
  })
  .patch(
    '/courses/:cid',
    adminRoute('unicou.school.teaching'),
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
          { id: getAuth(c).userId, schoolId: schoolOf(c) },
          requestMeta(c),
        ),
      ),
  )
  // SDD §22.39: a new primary teacher for a course whose teacher deleted their account.
  .post(
    '/courses/:cid/teacher',
    adminRoute('unicou.school.teaching'),
    validate('param', params.cid),
    requireRecentSignIn(),
    platformRateLimit('admin-courses', '30/min'),
    validate('json', assignTeacherBody),
    async (c) =>
      c.json(
        await assignCourseTeacher(
          c.env,
          c.req.valid('param').cid,
          getAuth(c).userId,
          c.req.valid('json').email,
          requestMeta(c),
          schoolOf(c),
        ),
      ),
  )
  // School review pack (SDD §22.44): any admin; the audit log inside it (every school's) only for a platform admin.
  // The pack follows the admin's account locale (users.locale); Accept-Language is only a fallback.
  .get(
    '/trust-pack',
    adminRoute('unicou.school.view'),
    platformRateLimit('trust-pack', '10/min'),
    validate('query', trustPackQuery),
    async (c) => {
      const auth = getAuth(c);
      const includeAudit = c.req.valid('query').include_audit ?? false;
      if (includeAudit && !accessOf(c).platform) throw new AppError('common.errForbidden');
      const zip = await reviewPackZip(c.env, { includeAudit, locale: resolveUiLocale(auth.locale, c.req.header('Accept-Language')) });
      await audit(c.env, {
        actorId: auth.userId,
        action: 'admin.trust_pack_download',
        details: { include_audit: includeAudit },
        ...requestMeta(c),
        schoolId: schoolOf(c),
      });
      return c.body(zip as Uint8Array<ArrayBuffer>, 200, {
        'Content-Type': 'application/zip',
        'Content-Disposition': `attachment; filename="unicou-review-pack-${new Date().toISOString().slice(0, 10)}.zip"`,
        'Cache-Control': 'private, no-store',
      });
    },
  )
  // Reports of content and people (SDD §22.63): for platform admins.
  .get('/reports', adminRoute('platform'), validate('query', listReportsQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await listAdminReports(c.env, c.req.valid('query')));
  })
  // One report with who made it and everything reported (audited): a question set's text when it was reported and its questions now (SDD §22.82).
  .get('/reports/:rid', adminRoute('platform'), validate('param', reportParam), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getAdminReport(c.env, c.req.valid('param').rid, getAuth(c).userId, requestMeta(c), isInternalRecord(c.req.raw)));
  })
  .post(
    '/reports/:rid/resolve',
    adminRoute('platform'),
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
    adminRoute('platform'),
    validate('param', reportParam),
    requireRecentSignIn(),
    platformRateLimit('admin-users', '30/min'),
    noBody(),
    async (c) => {
      await stopReportedShare(c.env, c.req.valid('param').rid, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  // A school's own rows for its administrators; every row, or one school's, for a platform admin.
  .get('/audit', adminRoute('unicou.school.audit'), validate('query', auditQuery), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const q = c.req.valid('query');
    return c.json(await listAudit(c.env, q, schoolOf(c) ?? q.school_id ?? null));
  })
  // Site-wide announcement (SDD §22.50.2): platform admins only. Anyone reads the active one at GET /status.
  .get('/site-notice', adminRoute('platform'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json({ notice: await storedNotice(c.env) });
  })
  .put(
    '/site-notice',
    adminRoute('platform'),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', putSiteNoticeBody),
    async (c) => c.json({ notice: await publishNotice(c.env, getAuth(c).userId, c.req.valid('json'), requestMeta(c)) }),
  )
  .delete(
    '/site-notice',
    adminRoute('platform'),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => {
      await withdrawNotice(c.env, getAuth(c).userId, requestMeta(c));
      return c.body(null, 204);
    },
  )
  // Schools (docs/04-admin.md §4.3): the list is platform-managed; a school's administrator sees the one chosen.
  .get('/schools', adminRoute('unicou.school.view'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const own = schoolOf(c);
    return c.json({ results: own === null ? await listAdminSchools(c.env) : await listAdminSchools(c.env, own) });
  })
  .post(
    '/schools',
    adminRoute('platform'),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', createSchoolBody),
    async (c) => c.json(await createSchool(c.env, getAuth(c).userId, c.req.valid('json').name, requestMeta(c)), 201),
  )
  // SDD §22.42 (AUTH_BACKEND=uniauth): the shared school registry and who counts as staff. Platform admins only.
  .post(
    '/schools/registry-sync',
    adminRoute('platform'),
    sharedAccountsOnly(),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => c.json(await syncSchoolRegistry(c.env, { full: true })),
  )
  .put(
    '/schools/:schoolId/uniauth',
    adminRoute('platform'),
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
    adminRoute('unicou.school.teaching'),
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
    adminRoute('platform'),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', updateSchoolBody),
    async (c) => c.json(await updateSchool(c.env, getAuth(c).userId, c.req.valid('param').schoolId, c.req.valid('json'), requestMeta(c))),
  )
  .delete(
    '/schools/:schoolId',
    adminRoute('platform'),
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
  // School sign-in (SDD §22.20): platform admins set it up; a school's administrator may read their own school's.
  .get('/schools/:schoolId/sso', adminRoute('unicou.school.sources'), validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { schoolId } = c.req.valid('param');
    const cfg = await getSchoolSso(c.env, schoolId);
    if (cfg === null) throw new AppError('common.errNotFound');
    return c.json(ssoJson(cfg));
  })
  .put(
    '/schools/:schoolId/sso',
    adminRoute('platform'),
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
    adminRoute('platform'),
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
    adminRoute('platform'),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', discoverSsoBody),
    async (c) => c.json(await discoverSso(c.req.valid('json').url)),
  )
  .get('/schools/:schoolId/roster-syncs', adminRoute('unicou.school.import'), validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { schoolId } = c.req.valid('param');
    return c.json({ results: await listRosterSyncs(c.env, schoolId) });
  })
  .get('/schools/:schoolId/roster-source', adminRoute('unicou.school.sources'), validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { schoolId } = c.req.valid('param');
    const row = await getRosterSource(c.env, schoolId);
    if (row === null) throw new AppError('common.errNotFound');
    return c.json(rosterSourceJson(row));
  })
  .put(
    '/schools/:schoolId/roster-source',
    adminRoute('unicou.school.sources'),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', putRosterSourceBody),
    async (c) => {
      const { schoolId } = c.req.valid('param');
      return c.json(rosterSourceJson(await putRosterSource(c.env, getAuth(c).userId, schoolId, c.req.valid('json'), requestMeta(c))));
    },
  )
  // Run the school's API sync now (part of it when large; the hourly job finishes the rest).
  .post(
    '/schools/:schoolId/roster-source/run',
    adminRoute('unicou.school.import'),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-roster-sync', '60/min'),
    noBody(),
    async (c) => {
      const { schoolId } = c.req.valid('param');
      const row = await getRosterSource(c.env, schoolId);
      if (row === null) throw new AppError('common.errNotFound');
      return c.json(await runRosterSource(c.env, row));
    },
  )
  // School imports (SDD §22.116): rows are staged under a run, checked, and applied course by course by the ImportRunner.
  .post(
    '/schools/:schoolId/imports',
    adminRoute('unicou.school.import'),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-import', '60/min'),
    validate('json', createImportBody),
    async (c) => c.json(await createRun(c.env, c.req.valid('param').schoolId, getAuth(c).userId, c.req.valid('json'), requestMeta(c)), 201),
  )
  .put(
    '/schools/:schoolId/imports/:runId/rows',
    adminRoute('unicou.school.import'),
    validate('param', importParams.run),
    requireRecentSignIn(),
    platformRateLimit('admin-roster-sync', '120/min'),
    validate('json', putImportRowsBody, { limit: 'importRows' }),
    async (c) => {
      const { schoolId, runId } = c.req.valid('param');
      return c.json(await putRows(c.env, schoolId, runId, getAuth(c).userId, c.req.valid('json').rows));
    },
  )
  .post(
    '/schools/:schoolId/imports/:runId/check',
    adminRoute('unicou.school.import'),
    validate('param', importParams.run),
    requireRecentSignIn(),
    platformRateLimit('admin-import', '60/min'),
    noBody(),
    async (c) => {
      const { schoolId, runId } = c.req.valid('param');
      return c.json(await startCheck(c.env, schoolId, runId, getAuth(c).userId, accessOf(c).platform));
    },
  )
  .get('/schools/:schoolId/imports', adminRoute('unicou.school.import'), validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json({ results: await listRuns(c.env, c.req.valid('param').schoolId) });
  })
  .get(
    '/schools/:schoolId/imports/:runId',
    adminRoute('unicou.school.import'),
    validate('param', importParams.run),
    validate('query', importCursorQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const { schoolId, runId } = c.req.valid('param');
      return c.json(await getRun(c.env, schoolId, runId, c.req.valid('query').cursor ?? 0));
    },
  )
  .get(
    '/schools/:schoolId/imports/:runId/courses/:code',
    adminRoute('unicou.school.import'),
    validate('param', importParams.course),
    validate('query', importCursorQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const { schoolId, runId, code } = c.req.valid('param');
      return c.json(await getRunCourse(c.env, schoolId, runId, code, c.req.valid('query').cursor));
    },
  )
  .get(
    '/schools/:schoolId/imports/:runId/problems',
    adminRoute('unicou.school.import'),
    validate('param', importParams.run),
    validate('query', problemsQuery),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const { schoolId, runId } = c.req.valid('param');
      const q = c.req.valid('query');
      return c.json(await getRunProblems(c.env, schoolId, runId, q.part, q.cursor));
    },
  )
  .post(
    '/schools/:schoolId/imports/:runId/apply',
    adminRoute('unicou.school.import'),
    validate('param', importParams.run),
    requireRecentSignIn(),
    platformRateLimit('admin-import', '60/min'),
    validate('json', applyImportBody, { optional: true }),
    async (c) => {
      const { schoolId, runId } = c.req.valid('param');
      const actor = { id: getAuth(c).userId, platform: accessOf(c).platform };
      return c.json(await applyRun(c.env, schoolId, runId, actor, c.req.valid('json').accept_held, requestMeta(c)));
    },
  )
  .post(
    '/schools/:schoolId/imports/:runId/cancel',
    adminRoute('unicou.school.import'),
    validate('param', importParams.run),
    requireRecentSignIn(),
    platformRateLimit('admin-import', '60/min'),
    noBody(),
    async (c) => {
      const { schoolId, runId } = c.req.valid('param');
      return c.json(await cancelRun(c.env, schoolId, runId, getAuth(c).userId, requestMeta(c)));
    },
  )
  // A school's terms (SDD §22.117).
  .get('/schools/:schoolId/terms', adminRoute('unicou.school.import'), validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json({ results: await listTerms(c.env, c.req.valid('param').schoolId) });
  })
  .post(
    '/schools/:schoolId/terms',
    adminRoute('unicou.school.import'),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', termBody),
    async (c) => {
      const { schoolId } = c.req.valid('param');
      const terms = await saveTerm(c.env, schoolId, getAuth(c).userId, null, c.req.valid('json'), requestMeta(c));
      return c.json({ results: terms }, 201);
    },
  )
  .put(
    '/schools/:schoolId/terms/:code',
    adminRoute('unicou.school.import'),
    validate('param', importParams.term),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', termBody),
    async (c) => {
      const { schoolId, code } = c.req.valid('param');
      return c.json({ results: await saveTerm(c.env, schoolId, getAuth(c).userId, code, c.req.valid('json'), requestMeta(c)) });
    },
  )
  // One school's class-period table; DELETE falls back to the platform default.
  .get('/schools/:schoolId/periods', adminRoute('unicou.school.view'), validate('param', params.schoolId), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    const { schoolId } = c.req.valid('param');
    const res = await getSchoolPeriods(c.env, schoolId);
    if (res === null) throw new AppError('common.errNotFound');
    return c.json(res);
  })
  .put(
    '/schools/:schoolId/periods',
    adminRoute('unicou.school.teaching'),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    validate('json', putPeriodsBody),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const { schoolId } = c.req.valid('param');
      const res = await setSchoolPeriods(c.env, schoolId, getAuth(c).userId, c.req.valid('json').periods, requestMeta(c));
      if (res === null) throw new AppError('common.errNotFound');
      return c.json(res);
    },
  )
  .delete(
    '/schools/:schoolId/periods',
    adminRoute('unicou.school.teaching'),
    validate('param', params.schoolId),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      const { schoolId } = c.req.valid('param');
      const res = await setSchoolPeriods(c.env, schoolId, getAuth(c).userId, null, requestMeta(c));
      if (res === null) throw new AppError('common.errNotFound');
      return c.json(res);
    },
  )
  // Platform default class-period table (SDD §22.10), super admin only; DELETE falls back to the built-in table.
  .get('/settings/periods', adminRoute('super'), async (c) => {
    c.header('Cache-Control', 'private, no-store');
    return c.json(await getDefaultPeriods(c.env));
  })
  .put(
    '/settings/periods',
    adminRoute('super'),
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
    adminRoute('super'),
    requireRecentSignIn(),
    platformRateLimit('admin-settings', '30/min'),
    noBody(),
    async (c) => {
      c.header('Cache-Control', 'private, no-store');
      return c.json(await setDefaultPeriods(c.env, getAuth(c).userId, null, requestMeta(c)));
    },
  );
