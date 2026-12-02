/**
 * Usernames (SDD §22.13), shared as https://<site>/@username:
 *  - 3–20 characters of a–z, 0–9, `_` and `.`; no leading or trailing `.`, no `..`;
 *  - input is trimmed, one leading `@` is dropped and letters are lowercased, so `@Ken.Chou` is stored `ken.chou`
 *    (unique case-insensitively in effect);
 *  - names of app routes, staff and the brand are reserved (RESERVED_USERNAMES, compared after normalising).
 */
import { POLICY } from './policy';

export const USERNAME_RE = new RegExp(`^(?!\\.)(?!.*\\.\\.)(?!.*\\.$)[a-z0-9_.]{${POLICY.USERNAME_MIN},${POLICY.USERNAME_MAX}}$`);

export const RESERVED_USERNAMES: ReadonlySet<string> = new Set([
  // app and site routes
  'about',
  'account',
  'accounts',
  'activate',
  'activities',
  'activity',
  'admin',
  'administrator',
  'api',
  'app',
  'apps',
  'assets',
  'assignments',
  'attendance',
  'auth',
  'blog',
  'callback',
  'config',
  'console',
  'contact',
  'courses',
  'course',
  'dashboard',
  'docs',
  'download',
  'error',
  'exams',
  'explore',
  'files',
  'folders',
  'friends',
  'groups',
  'health',
  'help',
  'home',
  'join',
  'legal',
  'live',
  'login',
  'logout',
  'me',
  'merge',
  'new',
  'null',
  'oauth',
  'password',
  'periods',
  'play',
  'privacy',
  'profile',
  'public',
  'register',
  'reset',
  'search',
  'security',
  'settings',
  'signin',
  'signout',
  'signup',
  'sso',
  'static',
  'stats',
  'status',
  'terms',
  'timetable',
  'undefined',
  'uploads',
  'user',
  'users',
  'www',
  // staff and brand
  'moderator',
  'mod',
  'official',
  'root',
  'staff',
  'superuser',
  'support',
  'system',
  'team',
  'unicou',
  'unibooks',
]);

/** Trimmed, without one leading `@`, lowercased. */
export function normaliseUsername(raw: string): string {
  return raw.trim().replace(/^@/, '').toLowerCase();
}

export function isValidUsername(name: string): boolean {
  return USERNAME_RE.test(name);
}

export function isReservedUsername(name: string): boolean {
  return RESERVED_USERNAMES.has(name);
}
