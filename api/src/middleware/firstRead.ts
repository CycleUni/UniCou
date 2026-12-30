/**
 * What the sign-in check can read in the same statement (SDD §22.77). Every authenticated request already pays one
 * statement to re-read the account; the course the path names, and what a route's guards need of it, ride along instead
 * of being three more. Only the path decides, so a route never has to ask; a guard whose resource is not the one read
 * here does its own query.
 */
import type { CourseResource } from '../services/courses/membership';

export interface FirstRead {
  resource: CourseResource;
  id: string;
  /** The activity's SEB settings too: the request is one that middleware/sebGate.ts guards. */
  seb: boolean;
}

const UUID = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';
const RESOURCE = new RegExp(
  `^/api/v1/(courses|activities|attendance|attendance-schedules|announcements|assignments|discussions|folders|groups)/(${UUID})(?:/|$)`,
  'i',
);

/** What a student reads or writes in an activity: its content, answers, draft (saving one starts the paper), hand-in and own response. */
const PROTECTED = new RegExp(`/activities/(${UUID})(/responses|/draft|/submission|/my-response)?$`, 'i');
const SEB_STATUS = new RegExp(`^/api/v1/activities/(${UUID})/seb/status$`, 'i');
const METHODS_OF: Record<string, readonly string[]> = {
  '': ['GET'],
  '/responses': ['POST'],
  '/draft': ['GET', 'PUT'],
  '/submission': ['POST'],
  '/my-response': ['GET'],
};

/** The activity a request reaches the content of (docs/05-seb-api.md §3), or null. */
export function protectedActivity(method: string, path: string): string | null {
  const m = PROTECTED.exec(path);
  // HEAD is answered by the GET handlers, so it is checked like GET.
  if (m?.[1] === undefined || METHODS_OF[m[2] ?? '']?.includes(method === 'HEAD' ? 'GET' : method) !== true) return null;
  return m[1];
}

export function firstReadOf(method: string, path: string): FirstRead | null {
  const m = RESOURCE.exec(path);
  if (m?.[1] === undefined || m[2] === undefined) return null;
  const isSebStatus = (method === 'GET' || method === 'HEAD') && SEB_STATUS.test(path);
  return { resource: m[1].toLowerCase() as CourseResource, id: m[2], seb: protectedActivity(method, path) === m[2] || isSebStatus };
}
