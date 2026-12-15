/**
 * The exam-only session (docs/05-seb-api.md §4.2). A sign-in code from a launch (or a short code typed in the exam
 * browser) starts a session that is for one exam: the refresh family carries the activity, the access token carries
 * the activity, its course and the end, and every request outside the exam page's own calls is refused. It ends when
 * the student's time on the exam is up (plus a short grace for the hand-in), at the latest EXAM_SESSION_MAX after the
 * code, and a refresh keeps it exactly as narrow.
 */
import { AppError } from '../../lib/errors';

export interface ExamScope {
  activityId: string;
  courseId: string;
  /** Epoch ms after which the session no longer works. */
  until: number;
}

/** In the access token: activity, course, end (ms). */
export interface ExamClaim {
  a: string;
  c: string;
  u: number;
}

export const examClaim = (s: ExamScope): ExamClaim => ({ a: s.activityId, c: s.courseId, u: s.until });
export const examOfClaim = (c: ExamClaim): ExamScope => ({ activityId: c.a, courseId: c.c, until: c.u });

/** What `GET /me` and a sign-in answer say about it (the app opens the exam and nothing else). */
export const examSessionJson = (s: ExamScope) => ({ activity_id: s.activityId, course_id: s.courseId, ends_at: s.until });

export const examSessionEnded = () => new AppError('auth.errExamSessionEnded');

const UUID = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';

/**
 * The calls the exam page makes, and nothing else: the app's bootstrap (`/me`, accepting new terms), sign-out, the
 * course header and live channel of the exam's course, the exam's own paper, answers, hand-in, proctoring and SEB
 * status, and pictures (question images, image answers). `{a}` / `{c}` stand for the exam and its course, `{id}` for any
 * id.
 */
const ALLOWED: readonly (readonly [string, string])[] = [
  ['GET', '/me'],
  ['POST', '/me/terms'],
  ['POST', '/auth/logout'],
  ['GET', '/courses/{c}'],
  ['GET', '/courses/{c}/live'],
  ['POST', '/courses/{c}/live/ticket'],
  ['GET', '/activities/{a}'],
  ['GET', '/activities/{a}/my-response'],
  ['POST', '/activities/{a}/responses'],
  ['POST', '/activities/{a}/submission'],
  ['POST', '/activities/{a}/monitor-events'],
  ['GET', '/activities/{a}/seb/status'],
  // strict_nonce exams fetch a one-time nonce before each protected call (§2.7).
  ['POST', '/activities/{a}/seb/nonce'],
  ['POST', '/activities/{a}/seb/browser-events'],
  ['POST', '/uploads'],
  ['POST', '/uploads/{id}/download-url'],
];

const escapeRe = (s: string) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

/** Only for an open-book exam (`options.open_book`, §7.1): the course's announcements, its materials. */
const OPEN_BOOK: readonly (readonly [string, string])[] = [['GET', '/courses/{c}/announcements']];

/** Whether an exam-only session may make this call ([path] without the API prefix; HEAD counts as GET). */
export const examScopeAllows = (scope: Pick<ExamScope, 'activityId' | 'courseId'>, method: string, path: string): boolean =>
  matches(ALLOWED, scope, method, path);

/** Whether the call is allowed only if the exam is open book (the caller checks the exam's settings). */
export const examScopeOpenBook = (scope: Pick<ExamScope, 'activityId' | 'courseId'>, method: string, path: string): boolean =>
  matches(OPEN_BOOK, scope, method, path);

function matches(
  rules: readonly (readonly [string, string])[],
  scope: Pick<ExamScope, 'activityId' | 'courseId'>,
  method: string,
  path: string,
): boolean {
  const m = method === 'HEAD' ? 'GET' : method;
  const p = path.length > 1 ? path.replace(/\/+$/, '') : path;
  return rules.some(([am, ap]) => {
    if (am !== m) return false;
    const re = escapeRe(ap)
      .replace('\\{a\\}', escapeRe(scope.activityId))
      .replace('\\{c\\}', escapeRe(scope.courseId))
      .replace('\\{id\\}', UUID);
    return new RegExp(`^${re}$`, 'i').test(p);
  });
}
