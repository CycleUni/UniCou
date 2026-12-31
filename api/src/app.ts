/**
 * Hono app and global middleware chain (SDD §5.3):
 *   defaultCacheControl → observe → secureHeaders → configGuard → cors → apiThrottle → sameOriginGuard → routes
 * Everything outside /api/v1 is 404 (the workers.dev host only serves /api/*).
 */
import { Hono } from 'hono';
import { contextStorage } from 'hono/context-storage';
import { reuseDb } from './db';
import type { AppEnv } from './env';
import { defaultCacheControl } from './middleware/cacheControl';
import { configGuard } from './middleware/config';
import { cors } from './middleware/cors';
import { errorHandler, notFound } from './middleware/error';
import { sameOriginGuard } from './middleware/origin';
import { apiThrottle } from './middleware/rateLimit';
import { observe } from './middleware/observe';
import { secureHeaders } from './middleware/secureHeaders';
import { activityRoutes, courseActivityRoutes } from './routes/activities';
import { drawRoutes } from './routes/draws';
import { feedbackRoutes } from './routes/feedback';
import { qaRoutes } from './routes/qa';
import { reasonRoutes } from './routes/reasons';
import { peerRoutes } from './routes/peer';
import { activityLearningRoutes, courseLearningRoutes, decisionRoutes } from './routes/learning';
import { courseReviewRoutes, meReviewRoutes } from './routes/review';
import { questionSetRoutes, sharedQuestionSetRoutes } from './routes/questionSets';
import { classReportRoutes } from './routes/classReport';
import { examActivityRoutes, responseRoutes } from './routes/exams';
import { sebActivityRoutes, sebConfigRoutes } from './routes/seb';
import { sebGate } from './middleware/sebGate';
import { adminRoutes } from './routes/admin';
import { announcementRoutes, courseAnnouncementRoutes } from './routes/announcements';
import { courseDiscussionRoutes, discussionRoutes } from './routes/discussions';
import { pushTokenRoutes } from './routes/pushTokens';
import { notificationRoutes } from './routes/notifications';
import { calendarFeedRoutes, meCalendarRoutes } from './routes/calendar';
import { assignmentRoutes, courseAssignmentRoutes } from './routes/assignments';
import { feedbackFirstRoutes } from './routes/feedbackFirst';
import { courseExportRoutes, exportRoutes } from './routes/exports';
import { statsRoutes } from './routes/stats';
import { gradeRoutes } from './routes/grades';
import { gradebookRoutes } from './routes/gradebook';
import { alertRoutes } from './routes/alerts';
import { earlyWarningRoutes } from './routes/earlyWarning';
import { fileRoutes, uploadRoutes } from './routes/uploads';
import { attendanceRoutes, attendanceScheduleRoutes, courseAttendanceRoutes } from './routes/attendance';
import { projectorRoutes } from './routes/projector';
import { courseSlideRoutes, slideFileRoutes } from './routes/slides';
import { liveRoutes, userLiveRoutes } from './routes/live';
import { friendRoutes } from './routes/friends';
import { blockRoutes, courseReportRoutes, reportRoutes } from './routes/safety';
import { userRoutes } from './routes/users';
import { identityRoutes } from './routes/identities';
import { passkeyRoutes } from './routes/passkeys';
import { authRoutes } from './routes/auth';
import { schoolSsoRoutes } from './routes/schoolSso';
import { courseRoutes, folderRoutes } from './routes/courses';
import { publicRoutes } from './routes/public';
import { historyRoutes } from './routes/history';
import { taRoutes } from './routes/tas';
import { mcpConnectionRoutes } from './routes/mcpConnections';
import { meRoutes } from './routes/me';
import { aiChangeRoutes } from './routes/aiChanges';
import { groupRoutes, memberRoutes, rosterImportRoutes } from './routes/members';
import { systemRoutes } from './routes/system';
import { HOURLY_WORK_ROUTES, hourlyWork, JOB_WAKE_ROUTES, jobsWake } from './middleware/jobsWake';

export const API_PREFIX = '/api/v1';

export function createApp(): Hono<AppEnv> {
  const app = new Hono<AppEnv>();

  // Outermost: after next() it adds `private, no-store` to any response that set no Cache-Control of
  // its own (middleware/cacheControl.ts). First so short-circuits and errors from every layer inside
  // are covered, and last to run so explicit public/private headers are already in place to keep.
  app.use('*', defaultCacheControl());
  // Lets request-scoped helpers read the current request without threading it through.
  app.use('*', contextStorage());
  // One set of database clients per request (src/db/index.ts), closed after the response.
  app.use('*', (c, next) => {
    let ctx: { waitUntil(p: Promise<unknown>): void } | undefined;
    try {
      ctx = c.executionCtx;
    } catch {
      ctx = undefined;
    }
    return reuseDb(ctx, next);
  });
  app.use('*', observe());
  app.use('*', secureHeaders());
  app.use('*', configGuard());
  app.use('*', cors());
  app.use(`${API_PREFIX}/*`, apiThrottle());
  app.use(`${API_PREFIX}/*`, sameOriginGuard());

  const api = new Hono<AppEnv>();
  // Safe Exam Browser: students need SEB for an exam that asks for it (a guard in front of the activity routes).
  api.use('/activities/*', sebGate());
  // The time-driven jobs sleep until something is due: these writes tell them (middleware/jobsWake.ts).
  for (const [method, path] of JOB_WAKE_ROUTES) api.on(method, path, jobsWake());
  for (const [method, path] of HOURLY_WORK_ROUTES) api.on(method, path, hourlyWork());
  api.route('/', systemRoutes);
  api.route('/auth', authRoutes);
  api.route('/auth/sso', schoolSsoRoutes);
  api.route('/me', meRoutes);
  api.route('/me/push-tokens', pushTokenRoutes);
  api.route('/notifications', notificationRoutes);
  api.route('/me/calendar-feed', meCalendarRoutes);
  api.route('/calendar', calendarFeedRoutes);
  api.route('/me/live', userLiveRoutes);
  api.route('/ai-changes', aiChangeRoutes);
  api.route('/me/friends', friendRoutes);
  api.route('/me/blocks', blockRoutes);
  api.route('/reports', reportRoutes);
  api.route('/courses', courseReportRoutes);
  api.route('/users', userRoutes);
  api.route('/me', identityRoutes);
  api.route('/me', passkeyRoutes);
  api.route('/me/mcp-connections', mcpConnectionRoutes);
  api.route('/courses', courseRoutes);
  api.route('/public', publicRoutes);
  api.route('/courses', memberRoutes);
  api.route('/roster-imports', rosterImportRoutes);
  api.route('/groups', groupRoutes);
  api.route('/admin', adminRoutes);
  api.route('/courses', courseAttendanceRoutes);
  api.route('/attendance', attendanceRoutes);
  api.route('/attendance-schedules', attendanceScheduleRoutes);
  api.route('/courses', liveRoutes);
  api.route('/courses', projectorRoutes);
  api.route('/courses', courseSlideRoutes);
  api.route('/slides', slideFileRoutes);
  api.route('/courses', courseActivityRoutes);
  api.route('/activities', activityRoutes);
  api.route('/courses', statsRoutes);
  api.route('/courses', gradeRoutes);
  api.route('/courses', gradebookRoutes);
  api.route('/courses', alertRoutes);
  api.route('/courses', earlyWarningRoutes);
  api.route('/courses', courseExportRoutes);
  api.route('/exports', exportRoutes);
  api.route('/uploads', uploadRoutes);
  api.route('/files', fileRoutes);
  api.route('/courses', courseAssignmentRoutes);
  api.route('/assignments', assignmentRoutes);
  api.route('/assignments', feedbackFirstRoutes);
  api.route('/courses', courseAnnouncementRoutes);
  api.route('/announcements', announcementRoutes);
  api.route('/courses', courseDiscussionRoutes);
  api.route('/discussions', discussionRoutes);
  api.route('/folders', folderRoutes);
  api.route('/courses', taRoutes);
  api.route('/courses', historyRoutes);
  api.route('/courses', drawRoutes);
  api.route('/courses', feedbackRoutes);
  api.route('/courses', qaRoutes);
  api.route('/activities', peerRoutes);
  api.route('/activities', activityLearningRoutes);
  api.route('/activities', decisionRoutes);
  api.route('/activities', reasonRoutes);
  api.route('/courses', courseLearningRoutes);
  api.route('/me', meReviewRoutes);
  api.route('/me/question-sets', questionSetRoutes);
  api.route('/shared-question-sets', sharedQuestionSetRoutes);
  api.route('/courses', courseReviewRoutes);
  api.route('/courses', classReportRoutes);
  // M5-B06: scored exams (grading, exam statistics).
  api.route('/activities', examActivityRoutes);
  api.route('/activities', sebActivityRoutes);
  api.route('/seb', sebConfigRoutes);
  api.route('/responses', responseRoutes);
  app.route(API_PREFIX, api);

  app.notFound(notFound);
  app.onError(errorHandler);
  return app;
}

export const app = createApp();
/**
 * Hono files the routes into its router at the first match. Done here, when the isolate starts: start-up is not part of any request's
 * CPU time, and is often over before the first request arrives.
 */
app.router.match('GET', '/');
