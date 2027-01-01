/**
 * API client. Cookie session (client "web"): credentials are always included; the access cookie is HttpOnly so no
 * token ever touches JS. An expired access token is rotated once via POST /auth/refresh and the call retried, both when
 * it is presented (`auth.errTokenExpired`) and when the browser already dropped the cookie at its Max-Age
 * (`common.errUnauthorized` while the `uc_session` hint says this browser holds a session): a console left open past
 * the access token's 15 minutes carries on instead of going to sign-in.
 */
import { messageFor } from './errors';
import { t } from './i18n';

export const API_BASE = (import.meta.env.PUBLIC_API_BASE ?? '/api/v1').replace(/\/$/, '');
export const BASE = import.meta.env.BASE_URL.replace(/\/$/, '');

/** Validation failures carry per-field codes: show the first one (with the blocking course count) instead of the generic text. */
function describe(code: string, extra: Record<string, unknown>): string {
  const fields = extra.fields;
  if (code === 'common.errValidation' && fields !== null && typeof fields === 'object') {
    const first = Object.values(fields as Record<string, unknown>).find((v): v is string => typeof v === 'string');
    if (first !== undefined) {
      const n = typeof extra.course_count === 'number' ? t('（{n} 門課程）', { n: extra.course_count }) : '';
      return `${messageFor(first)}${n}`;
    }
  }
  return messageFor(code);
}

/** The school this page is about (shell.ts); null = none, or all of them. */
let school: string | null = null;
export function setSchool(id: string | null): void {
  school = id;
}
/** Routes that are about no school, or name it in their path. */
const SCHOOL_FREE = /^\/admin\/(me|schools|settings|reports|site-notice|sso)([/?]|$)/;
/** [path] with the page's `school_id`, where the route takes one (docs/04-admin.md §2). */
export function scoped(path: string): string {
  if (school === null || !path.startsWith('/admin/') || SCHOOL_FREE.test(path) || /[?&]school_id=/.test(path)) return path;
  return `${path}${path.includes('?') ? '&' : '?'}school_id=${encodeURIComponent(school)}`;
}

/** Asked when an answer may mean that the school of the address is no longer the person's; true = the page is leaving. */
let staleSchool: (() => Promise<boolean>) | null = null;
export function onStaleSchool(handler: () => Promise<boolean>): void {
  staleSchool = handler;
}

export class ApiError extends Error {
  constructor(
    readonly status: number,
    readonly code: string,
    readonly extra: Record<string, unknown> = {},
    readonly retryAfter = 0,
  ) {
    super(describe(code, extra));
  }

}

/** How long a request may take, answer included. Reading, a refresh and a sign-out; signOut.ts holds a lock meanwhile. */
export const READ_LIMIT_MS = 30_000;
/** Changes, uploads and file downloads: the API may really work this long. */
export const CHANGE_LIMIT_MS = 120_000;

/**
 * Every request of the console: `fetch`, and [read] of its answer, within [limitMs]. A server that does not finish in time
 * is an outage, like no network. Giving up aborts the request, so an answer that comes later cannot touch the cookies either.
 */
async function request<T>(limitMs: number, path: string, init: RequestInit, read: (res: Response) => Promise<T>): Promise<T> {
  const giveUp = new AbortController();
  const timer = setTimeout(() => giveUp.abort(), limitMs);
  try {
    const answer = await read(await fetch(`${API_BASE}${path}`, { ...init, signal: giveUp.signal }));
    // A [read] that makes do without a body (toError) must not turn half an answer into a whole one.
    if (!giveUp.signal.aborted) return answer;
  } catch (e) {
    // A whole answer that is not JSON is no outage.
    if (e instanceof SyntaxError) throw e;
  } finally {
    clearTimeout(timer);
  }
  throw new ApiError(0, 'common.errUnavailable');
}

/** `GET /config`: how this deployment signs in. Public, so nothing of `api()`'s session handling. */
export const config = <T>(): Promise<T> => request(READ_LIMIT_MS, '/config', {}, (res) => res.json() as Promise<T>);

export const loginUrl = (extra = ''): string => `${BASE}/login/${extra}`;

/** `ok`: rotated. `gone`: the session really ended (sign in again). `down`: an outage or no network, not a sign-out. */
type Refreshed = 'ok' | 'gone' | 'down';
let refreshing: Promise<Refreshed> | null = null;
/** One refresh shared by every call of this page that finds its token expired at the same time. */
function refreshSession(): Promise<Refreshed> {
  refreshing ??= request(READ_LIMIT_MS, '/auth/refresh', { method: 'POST', credentials: 'include' }, async (r): Promise<Refreshed> =>
    r.ok ? 'ok' : r.status === 400 || r.status === 401 || r.status === 403 ? 'gone' : 'down',
  )
    .catch((): Refreshed => 'down')
    .finally(() => {
      refreshing = null;
    });
  return refreshing;
}

/** The non-secret hint the API sets beside the refresh cookie, for as long as that cookie lives. */
const mayHaveSession = (): boolean => document.cookie.split(';').some((c) => c.trim().startsWith('uc_session='));

async function toError(res: Response): Promise<ApiError> {
  let body: { error?: { code?: string } & Record<string, unknown> } = {};
  try {
    body = (await res.json()) as typeof body;
  } catch {
    // non-JSON error (proxy, 5xx)
  }
  const { code, ...extra } = body.error ?? {};
  const retry = Number(res.headers.get('Retry-After'));
  return new ApiError(res.status, code ?? 'common.errInternal', extra, Number.isFinite(retry) && retry > 0 ? Math.ceil(retry) : 0);
}

/**
 * Short-lived GET cache in sessionStorage (this tab only). Every console page is a full page load, so without it
 * each navigation asks again for things that rarely change: who is signed in (`GET /me`), what they may do
 * (`GET /admin/me`) and the school list.
 * Like UniBooks' AuthStore (profile fetched once, fetched again only when stale), an entry lives [CACHE_TTL_MS]
 * and is dropped by any successful change (POST/PUT/PATCH/DELETE — rare here, and the page shows its result) and by
 * a 401/403. Purely a UI shortcut: the server still checks admin rights on every `/admin/*` call. Storage that throws
 * (private mode, blocked) just means no cache. sessionStorage dies with the tab; sign-out clears it in any case.
 */
const CACHE_KEY = 'uc-admin-cache:';
export const CACHE_TTL_MS = 60_000;
/**
 * Only these paths are ever stored: the signed-in admin's own profile and rights, the dashboard counts (per school) and the school list. Anything
 * else (user lists and details, teacher applications, audit and alert rows, exports) holds other people's personal data and
 * is always fetched, never written to sessionStorage.
 */
const CACHEABLE = new Set(['/me', '/admin/me', '/admin/overview', '/admin/schools']);
export const isCacheable = (path: string): boolean => CACHEABLE.has(path.replace(/^(\/admin\/overview)\?school_id=[^&]*$/, '$1'));

function cacheGet<T>(path: string): T | undefined {
  if (!isCacheable(path)) return undefined;
  try {
    const raw = sessionStorage.getItem(CACHE_KEY + path);
    if (raw === null) return undefined;
    const { at, value } = JSON.parse(raw) as { at: number; value: T };
    if (Date.now() - at < CACHE_TTL_MS) return value;
    sessionStorage.removeItem(CACHE_KEY + path);
  } catch {
    // no storage: no cache
  }
  return undefined;
}

/** Store [value] for [path], e.g. the user a sign-in returned (so the first page needs no `GET /me`). */
export function remember(of: string, value: unknown): void {
  const path = scoped(of);
  if (!isCacheable(path)) return;
  try {
    sessionStorage.setItem(CACHE_KEY + path, JSON.stringify({ at: Date.now(), value }));
  } catch {
    // no storage: no cache
  }
}

/** Drop every cached GET (sign-in / sign-out, a change, a 401/403). */
export function forgetAll(): void {
  try {
    for (let i = sessionStorage.length - 1; i >= 0; i--) {
      const k = sessionStorage.key(i);
      if (k?.startsWith(CACHE_KEY)) sessionStorage.removeItem(k);
    }
  } catch {
    // no storage: nothing cached
  }
}

/** `GET path` answered from the cache when it is fresh; otherwise fetched and cached. */
export async function cachedGet<T>(of: string): Promise<T> {
  const path = scoped(of);
  const hit = cacheGet<T>(path);
  if (hit !== undefined) return hit;
  const value = await api<T>('GET', path);
  remember(path, value); // a no-op for a path that is not cacheable
  return value;
}

export async function api<T = unknown>(method: string, of: string, body?: unknown, retried = false): Promise<T> {
  const path = scoped(of);
  // Signing out always drops the cached /me and lists, even when the request itself fails (offline, 5xx).
  if (path === '/auth/logout') forgetAll();
  const init: RequestInit = { method, credentials: 'include', headers: {} };
  if (body !== undefined) {
    init.body = JSON.stringify(body);
    (init.headers as Record<string, string>)['Content-Type'] = 'application/json';
  }
  let err: ApiError | null;
  let value: unknown;
  try {
    err = await request(method === 'GET' || path === '/auth/logout' ? READ_LIMIT_MS : CHANGE_LIMIT_MS, path, init, async (res) => {
      if (!res.ok) return toError(res);
      if (res.status !== 204) value = await res.json();
      return null;
    });
  } catch (e) {
    // The change may have been made all the same.
    if (method !== 'GET') forgetAll();
    throw e;
  }
  if (err === null) {
    if (method !== 'GET') forgetAll();
    return value as T;
  }
  if (err.status === 401 || err.status === 403) forgetAll();
  const expired =
    err.code === 'auth.errTokenExpired' ||
    (err.code === 'common.errUnauthorized' && mayHaveSession()) ||
    // Whatever the hint says: a sign-out counts as done only when the refresh cookie brings no session back either (signOut.ts).
    (err.status === 401 && path === '/auth/logout');
  if (expired && !retried) {
    const refreshed = await refreshSession();
    if (refreshed === 'ok') return api<T>(method, path, body, true);
    if (refreshed === 'down') throw new ApiError(503, 'common.errUnavailable');
  }
  if (err.status === 401 && err.code !== 'auth.errRecentSignInRequired' && !path.startsWith('/auth/')) {
    location.assign(loginUrl());
    return new Promise<T>(() => undefined); // navigating away
  }
  // SDD §22.39: with shared accounts the console wants a sign-in with more than a password: back to the sign-in page, which says so.
  if (err.code === 'auth.errSecondFactorRequired' && err.extra.via === 'account_center') {
    location.assign(loginUrl(`?passkey=1&next=${encodeURIComponent(location.pathname + location.search)}`));
    return new Promise<T>(() => undefined);
  }
  // SDD §22.16: the admin API wants two-step verification (once per sign-in) and this admin has a passkey: ask, then retry
  // once. From a sign-in endpoint it is CycleUni refusing the sign-in: there is no session yet to verify.
  if (err.code === 'auth.errSecondFactorRequired' && !retried && !path.startsWith('/auth/')) {
    const { passSecondFactor } = await import('./passkeys');
    if (await passSecondFactor()) return api<T>(method, path, body, true);
  }
  if (err.code === 'auth.errSecondFactorEnrolRequired' && !location.pathname.startsWith(`${BASE}/account`)) {
    location.assign(`${BASE}/account/?enrol=1`);
    return new Promise<T>(() => undefined);
  }
  if ((err.code === 'admin.errForbiddenTarget' || err.code === 'admin.errSchoolRequired') && path.startsWith('/admin/') && (await staleSchool?.()))
    return new Promise<T>(() => undefined);
  if (err.code === 'auth.errRecentSignInRequired') {
    location.assign(loginUrl(`?reauth=1&next=${encodeURIComponent(location.pathname + location.search)}`));
    return new Promise<T>(() => undefined);
  }
  throw err;
}

/**
 * `GET path` as a file download (CSV / xlsx exports). The page's own `api()` calls already passed sign-in and the
 * two-step verification; a failure here is thrown as an ApiError like any other call.
 */
export async function apiDownload(path: string, fallbackName: string): Promise<void> {
  const file = await request(CHANGE_LIMIT_MS, scoped(path), { credentials: 'include' }, async (res) =>
    res.ok ? { blob: await res.blob(), name: /filename="([^"]+)"/.exec(res.headers.get('Content-Disposition') ?? '')?.[1] } : toError(res),
  );
  if (file instanceof ApiError) throw file;
  const url = URL.createObjectURL(file.blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = file.name ?? fallbackName;
  document.body.append(a);
  a.click();
  a.remove();
  setTimeout(() => URL.revokeObjectURL(url), 10_000);
}

export const qs = (params: Record<string, string | number | boolean | undefined>): string => {
  const u = new URLSearchParams();
  for (const [k, v] of Object.entries(params)) if (v !== undefined && v !== '') u.set(k, String(v));
  const s = u.toString();
  return s ? `?${s}` : '';
};

export interface Page<T> {
  results: T[];
  next_cursor: string | null;
}

export type Role = 'student' | 'ta' | 'teacher' | 'admin';
export type AdminScope = 'super' | 'platform' | 'school';

export interface School {
  id: string;
  name: string;
}

export interface AdminSchool extends School {
  member_count: number;
  /** true = has its own period table, false = inherits the platform default. */
  has_periods: boolean;
  /** SDD §22.62: the school's term calendar (tw, hk, cn, jp, kr, us, au, uk); null = the platform default (tw). */
  term_region: string | null;
  created_at: number;
  updated_at: number;
  /** Shared CycleUni accounts only (SDD §22.42): the school in the shared registry; null = only UniCou knows it. */
  registry?: { id: string; email_domains: string[]; student_email_domain: string; active: boolean } | null;
  teacher_rules?: { auto_approve_staff_domain: boolean; staff_affiliations: string[] | null; can_auto_approve_by_domain: boolean };
}

export interface Me {
  id: string;
  email: string;
  display_name: string;
  role: Role;
  admin_scope: AdminScope;
  school: School | null;
  /** Account language (mails, App UI); kept in step with the console's language by shell.ts. */
  locale?: 'zh-TW' | 'en';
  /** Sign-in methods (Google sign-in). */
  has_password?: boolean;
  google_linked?: boolean;
}

export interface AdminUser {
  id: string;
  /** Null unless a super admin asked for addresses (`show_email=true`). */
  email: string | null;
  display_name: string;
  role: Role;
  admin_scope: AdminScope;
  school: School | null;
  is_active: boolean;
  is_banned: boolean;
  activated: boolean;
  /** Linked to a Google account (Google sign-in). */
  google_linked?: boolean;
  created_at: number;
  updated_at: number;
}

export interface AdminCourse {
  id: string;
  title: string;
  semester: string | null;
  /** `deleted`: the teacher deleted their account; a new one is assigned. `email` is null without the teaching job. */
  owner: { id: string; display_name: string; email: string | null; deleted: boolean };
  archived: boolean;
  archived_at: number | null;
  student_count: number;
  ta_count: number;
  created_at: number;
}

/** A teacher application as the reviewers see it (`GET /admin/teacher-applications`, SDD §22.33). */
export interface AdminTeacherApplication {
  id: string;
  /** The school named on the application (decides who reviews it); null = not in the list (platform admins). */
  school: School | null;
  status: 'pending' | 'approved' | 'rejected' | 'withdrawn';
  reject_reason: string | null;
  closed_via: 'self' | 'admin' | 'sso' | 'roster' | 'merge' | 'ban' | 'delete' | null;
  created_at: number;
  reviewed_at: number | null;
  updated_at: number;
  /** The applicant as the account is now. */
  user: { id: string; email: string; display_name: string; role: Role; school: School | null };
  reviewed_by: { id: string; display_name: string } | null;
  /** The invitation link it was sent through, and who made that link (SDD §22.114). */
  invite: { id: string; created_at: number; created_by: { id: string; display_name: string } | null } | null;
  /** Shared CycleUni accounts only (SDD §22.42): the address is the named school's; waited over 48 hours. */
  school_email?: boolean;
  overdue?: boolean;
  /** Approved without a reviewer: the school's staff mail domain. */
  auto_rule?: 'staff_email' | null;
}

/** One of a school's teacher invitation links (`GET /admin/schools/{id}/teacher-invites`, SDD §22.114). */
export interface TeacherInvite {
  id: string;
  created_at: number;
  expires_at: number;
  ended_at: number | null;
  active: boolean;
  used: number;
  created_by: { id: string; display_name: string } | null;
}

/** `GET /admin/overview` (docs/04-admin.md §3). */
export interface Overview {
  /** The school's last import while it is held or failed; absent without `unicou.school.import` or a school. */
  import_run?: { id: string; status: 'held' | 'failed' } | null;
  users: { total: number; student: number; ta: number; teacher: number; school_admin: number; admin: number; banned: number };
  courses: { active: number; archived: number };
  last_7d: { activities: number; attendance_sessions: number; new_users: number };
  /** Teacher applications waiting (a school admin: only those naming their school). */
  pending_teachers: number;
  /** Reports waiting (SDD §22.63); null for a school admin, who does not see reports. */
  open_reports: number | null;
  generated_at: number;
}

export type ReportKind = 'reply' | 'question' | 'user' | 'question_set';
export type ReportReason = 'spam' | 'harassment' | 'inappropriate' | 'other';
type Person = { id: string | null; display_name: string | null };

interface ReportBase {
  id: string;
  target_id: string;
  course: { id: string; title: string | null } | null;
  reason: ReportReason;
  note: string | null;
  status: 'open' | 'resolved';
  created_at: number;
  resolved_at: number | null;
  resolved_by: Person | null;
}

/** What was reported, as it is now (`GET /admin/reports`). A null target: the content is gone, or a class question (its wall is anonymous). */
export type ReportTarget =
  | { kind: 'reply'; target: { topic_id: string; body: string; removed: boolean; author: Person } | null }
  | { kind: 'question'; target: null }
  | { kind: 'user'; target: { display_name: string; username: string | null } | null }
  | { kind: 'question_set'; target: { title: string | null; item_count: number; shared: boolean; removed: boolean; owner: Person } };

/** A row of `GET /admin/reports`: a reply is cut short and who reported is left out. */
export type AdminReport = ReportBase & ReportTarget;

export interface ReportedItem {
  id: string;
  type: 'single' | 'multi' | 'text';
  prompt: string;
  options: { label: string; is_correct: boolean; misconception: string | null }[];
  correct_text: string | null;
  tags: string[];
  chapter: string | null;
}

/** `GET /admin/reports/{rid}`: everything, with who reported. The API writes each read to the audit log. */
export type AdminReportDetail = AdminReport & {
  reporter: Person;
  /** The account behind the content; null for a class question and once the account is gone. */
  person: { id: string; display_name: string; username: string | null; suspended: boolean } | null;
  topic_title: string | null;
  /** A question set's text when it was reported. */
  snapshot: string | null;
  /** A question set's questions now; null once it is deleted. */
  items: ReportedItem[] | null;
};
