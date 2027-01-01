/**
 * What the console draws from `GET /admin/me` (docs/04-admin.md §3): who may open which page, for which school, and how the
 * school travels in the address. Pure (no DOM). The server checks every request; this only avoids offering what it refuses.
 */
export type SchoolPermission =
  | 'unicou.school.view'
  | 'unicou.school.sources'
  | 'unicou.school.import'
  | 'unicou.school.teaching'
  | 'unicou.school.audit';

export interface SchoolRef {
  id: string;
  name: string;
  /** The school in UniAuth; null = only UniCou knows it. */
  uniauth_id: string | null;
}

/** `GET /admin/me`. `schools` is empty for platform admins, who reach every school. */
export interface Access {
  platform: boolean;
  super: boolean;
  schools: (SchoolRef & { permissions: SchoolPermission[] })[];
}

export const NO_ACCESS: Access = { platform: false, super: false, schools: [] };

export const isPlatform = (a: Access): boolean => a.platform;
export const isSuper = (a: Access): boolean => a.platform && a.super;

export const may = (a: Access, permission: SchoolPermission, schoolId: string | null): boolean =>
  a.platform || a.schools.some((s) => s.id === schoolId && s.permissions.includes(permission));

/** The person's schools that give [permission]. */
export const schoolsFor = (a: Access, permission: SchoolPermission): Access['schools'] =>
  a.schools.filter((s) => s.permissions.includes(permission));

/**
 * `need`: what opens the page. `school`: 'any' = about one school, or all of them for a platform admin; 'one' = needs
 * exactly one; 'own' = only a school's administrator has a school there; 'none' = no school.
 */
export interface PageRule {
  need: SchoolPermission | 'platform' | 'any';
  school: 'any' | 'one' | 'own' | 'none';
}

export const PAGES: Record<string, PageRule> = {
  '': { need: 'unicou.school.view', school: 'any' },
  teachers: { need: 'unicou.school.teaching', school: 'any' },
  users: { need: 'unicou.school.teaching', school: 'any' },
  courses: { need: 'unicou.school.view', school: 'any' },
  'courses/detail': { need: 'unicou.school.view', school: 'any' },
  stats: { need: 'unicou.school.view', school: 'any' },
  alerts: { need: 'unicou.school.view', school: 'any' },
  'settings/periods': { need: 'unicou.school.view', school: 'one' },
  'settings/school-integration': { need: 'unicou.school.import', school: 'one' },
  'settings/school-integration/detail': { need: 'unicou.school.import', school: 'one' },
  'review-pack': { need: 'unicou.school.view', school: 'own' },
  audit: { need: 'unicou.school.audit', school: 'any' },
  schools: { need: 'platform', school: 'none' },
  reports: { need: 'platform', school: 'none' },
  'reports/detail': { need: 'platform', school: 'none' },
  'site-notice': { need: 'platform', school: 'none' },
  account: { need: 'any', school: 'none' },
};

/** `/admin/courses/detail/` → `courses/detail`. */
export const pageOf = (pathname: string, base: string): string => pathname.slice(base.length).replace(/^\/+|\/+$/g, '');

export function pageOpen(a: Access, page: string, school: string | null): boolean {
  const need = PAGES[page]?.need ?? 'any';
  if (need === 'any') return true;
  if (need === 'platform') return a.platform;
  return may(a, need, school);
}

/**
 * The school a page load is about. A platform admin: the address's, else none (all schools); [known] drops one that does
 * not exist (null = the list could not be read). Anyone else always has one: the address's, else the last used, else the first.
 */
export function chooseSchool(a: Access, asked: string | null, last: string | null, known: readonly { id: string }[] | null = null): string | null {
  if (a.platform) return asked && (known === null || known.some((s) => s.id === asked)) ? asked : null;
  const mine = (id: string | null) => a.schools.find((s) => s.id === id)?.id;
  return mine(asked) ?? mine(last) ?? a.schools[0]?.id ?? null;
}

/** [href] carrying the choice (`?school_id=`), or none. */
export function withSchool(href: string, school: string | null): string {
  const url = new URL(href, 'http://console.invalid');
  if (school === null) url.searchParams.delete('school_id');
  else url.searchParams.set('school_id', school);
  return url.pathname + url.search + url.hash;
}

/** Where picking another school leads: the same page without what belonged to the old one; a record's page its list. */
export const switchHref = (pathname: string, school: string | null): string => withSchool(pathname.replace(/detail\/?$/, ''), school);

/** UniAuth's page of a school's sign-in and administrators; [center] is `account_center_url`, ending in `/`. */
export const staffHref = (center: string, uniauthId: string): string =>
  `${new URL('admin/school-staff', center).href}?school=${encodeURIComponent(uniauthId)}`;

/** UniAuth's page of a school's sign-in settings, as [staffHref]. */
export const signInHref = (center: string, uniauthId: string): string =>
  `${new URL('admin/school-sign-in', center).href}?school=${encodeURIComponent(uniauthId)}`;
