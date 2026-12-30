/** Page bootstrap: session guard, the school of the page and a menu of what may be used. Every protected page awaits `bootstrap()`. */
import {
  type Access,
  chooseSchool,
  may,
  NO_ACCESS,
  pageOf,
  pageOpen,
  PAGES,
  type PageRule,
  type SchoolPermission,
  type SchoolRef,
  staffHref,
  switchHref,
  withSchool,
} from './access';
import { accountCenterUrl } from './accountCenter';
import { api, ApiError, BASE, cachedGet, forgetAll, loginUrl, onStaleSchool, remember, setSchool, type AdminSchool, type Me, type Overview } from './api';
import { lang, langOf, loadPref, pref, prefFromWire, savePref, t, type LanguagePref } from './i18n';
import { finishOwedSignOut, signOut, watchSignOutElsewhere } from './signOut';
import { clear, errText, h, showOffline, toast } from './ui';

/**
 * C-AUTH-05, as the web App's locale_sync.dart: a console that follows the browser language takes the account's language
 * (and keeps it, like a choice made here); a language chosen here is saved to the account (`PATCH /me` `locale`).
 * Resolves false when the page reloads into the account's language. Failures are silent.
 */
function syncLanguage(me: Me): boolean {
  if (!me.locale || me.locale === lang) return true;
  if (pref === 'system') {
    savePref(prefFromWire(me.locale));
    // Reload only when the choice was stored, or a blocked storage would reload forever.
    if (loadPref() !== 'system') {
      location.reload();
      return false;
    }
    return true;
  }
  void api('PATCH', '/me', { locale: lang }).catch(() => undefined);
  return true;
}

/** Language picker (跟隨系統 / 繁體中文 / English): stores the choice where the App reads it, saves it to the account when signed in, reloads. */
export function languagePicker(signedIn: boolean): HTMLLabelElement {
  const select = h(
    'select',
    { name: 'language' },
    h('option', { value: 'system' }, t('跟隨系統')),
    h('option', { value: 'zhTw' }, t('繁體中文')),
    h('option', { value: 'en' }, t('English')),
  ) as HTMLSelectElement;
  select.value = pref;
  select.addEventListener('change', async () => {
    const next = select.value as LanguagePref;
    select.disabled = true;
    savePref(next);
    if (signedIn) await api('PATCH', '/me', { locale: langOf(next) }).catch(() => undefined);
    location.reload();
  });
  return h('label', { class: 'f' }, t('語言'), select);
}

/** Whether this page's person reviews teachers in its school; without it their count is of no use to them. */
let reviews = true;

/** The menu's counts of waiting teacher applications and open reports, both from the overview; hidden at zero. */
export function showCounts(o: Overview): void {
  const show = (key: string, n: number, label: string) => {
    for (const el of document.querySelectorAll<HTMLElement>(`[data-count="${key}"]`)) {
      el.textContent = n > 99 ? '99+' : String(n);
      el.hidden = n <= 0;
      el.setAttribute('aria-label', label);
    }
  };
  const teachers = reviews ? (o.pending_teachers ?? 0) : 0;
  const reports = o.open_reports ?? 0;
  show('pending-teachers', teachers, t('{n} 筆待審', { n: teachers }));
  show('open-reports', reports, t('{n} 筆未處理', { n: reports }));
  show('total-pending', teachers + reports, t('{n} 筆待處理', { n: teachers + reports }));
}

/** Reads the counts again (after handling something, which also drops the GET cache). Failures keep what is shown. */
export async function refreshCounts(): Promise<void> {
  try {
    const o = await api<Overview>('GET', '/admin/overview');
    remember('/admin/overview', o);
    showCounts(o);
  } catch {
    // Not worth an error toast: the count is a hint.
  }
}

/** Copies each header's text onto its column's cells (data-label) so CSS can show them as card rows on phones. */
function labelCells(): void {
  const apply = (table: HTMLTableElement) => {
    // A hidden header has no cells under it. Compared each time: a column can be shown or hidden later.
    const heads = [...table.querySelectorAll('thead th:not([hidden])')].map((th) => th.textContent ?? '');
    for (const td of table.querySelectorAll<HTMLTableCellElement>('tbody td')) {
      const label = heads[td.cellIndex] ?? '';
      if (td.dataset.label !== label) td.dataset.label = label;
    }
  };
  for (const table of document.querySelectorAll('table')) {
    apply(table);
    new MutationObserver(() => apply(table)).observe(table, { childList: true, subtree: true });
  }
}

/** Someone signed this browser out while the page was open: what it shows is no longer anybody's to see. */
let over = false;
let leaving = false;
/** As a page load with a sign-out owed (bootstrap), after taking away what is already on the screen. */
async function leave(): Promise<void> {
  over = true;
  if (leaving) return;
  leaving = true;
  forgetAll();
  document.body.dataset.state = 'loading';
  const who = document.getElementById('who');
  if (who) {
    who.textContent = '';
    who.hidden = true;
  }
  const main = document.querySelector('main');
  const title = main?.querySelector('h1');
  if (main) clear(main);
  if (title) main?.append(title);
  for (const el of document.querySelectorAll('dialog, #toasts')) el.remove();
  try {
    // Whether it was still owed or the other tab was done already, the session is over.
    await finishOwedSignOut();
    location.assign(loginUrl());
  } catch (e) {
    showOffline(e);
  } finally {
    leaving = false;
  }
}

/** Wires up the mobile disclosure-style navigation button once per page load. */
function initNavMenu(): void {
  const nav = document.querySelector<HTMLElement>('nav.main-nav');
  const toggle = nav?.querySelector<HTMLButtonElement>('.nav-toggle');
  const panel = nav?.querySelector<HTMLElement>('.nav-panel');
  if (!nav || !toggle || !panel || toggle.dataset.bound === '1') return;
  toggle.dataset.bound = '1';
  const setOpen = (open: boolean) => toggle.setAttribute('aria-expanded', open ? 'true' : 'false');
  toggle.addEventListener('click', () => setOpen(toggle.getAttribute('aria-expanded') !== 'true'));
  panel.addEventListener('click', (e) => {
    if ((e.target as Element | null)?.closest('a')) setOpen(false);
  });
  nav.addEventListener('keydown', (e) => {
    if (e.key === 'Escape' && toggle.getAttribute('aria-expanded') === 'true') {
      setOpen(false);
      toggle.focus();
    }
  });
  document.addEventListener('click', (e) => {
    if (toggle.getAttribute('aria-expanded') === 'true' && !nav.contains(e.target as Node)) setOpen(false);
  });
}

let watching = false;

/** The school last used in this tab, for a person with several who opens a page without one. */
const LAST_SCHOOL = 'uc-admin-school';
function lastSchool(id?: string): string | null {
  try {
    if (id !== undefined) sessionStorage.setItem(LAST_SCHOOL, id);
    return sessionStorage.getItem(LAST_SCHOOL);
  } catch {
    return null; // no storage: the first school
  }
}

/** Not an administrator of anything here: the answers of `GET /admin/me` that say so. */
const refused = (e: unknown): boolean => e instanceof ApiError && (e.code === 'common.errForbidden' || e.code === 'admin.errNoSchool');

/** `GET /admin/me`; null = no access. The account page works before there is a second factor to ask it with. */
async function adminMe(fresh = false): Promise<Access | null> {
  try {
    if (!fresh) return await cachedGet<Access>('/admin/me');
    const access = await api<Access>('GET', '/admin/me');
    remember('/admin/me', access);
    return access;
  } catch (e) {
    if (refused(e)) return null;
    if (e instanceof ApiError && e.code === 'auth.errSecondFactorEnrolRequired' && pageOf(location.pathname, BASE) === 'account') return NO_ACCESS;
    throw e;
  }
}

/** The account center of this deployment ('' = its own accounts, or it could not be asked). */
export const accountCenter = (): Promise<string> => accountCenterUrl().catch(() => '');

/** The header's school: a picker for platform admins and people with several, else the one's name. */
function showSchool(access: Access, rule: PageRule, schools: SchoolRef[] | null, school: string | null): void {
  const box = document.getElementById('school-box');
  if (!box) return;
  clear(box);
  const has = rule.school === 'any' || rule.school === 'one' || (!access.platform && (rule.school === 'own' || access.schools.length === 1));
  box.hidden = !has || (!access.platform && access.schools.length === 0);
  if (box.hidden) return;
  if (!access.platform && access.schools.length === 1) {
    box.append(h('span', { class: 'school-name' }, access.schools[0]!.name));
    return;
  }
  const select = h('select', { id: 'school-pick' });
  if (access.platform) {
    const none = rule.school !== 'one' ? t('所有學校') : access.super && pageOf(location.pathname, BASE) === 'settings/periods' ? t('平台預設') : t('選擇學校');
    select.append(h('option', { value: '' }, none));
  }
  for (const s of schools ?? []) select.append(h('option', { value: s.id }, s.name));
  select.value = school ?? '';
  select.addEventListener('change', () => location.assign(switchHref(location.pathname, select.value || null)));
  box.append(h('label', {}, h('span', { class: 'sr-only' }, t('切換學校')), select));
}

/** UniAuth's page for the chosen school's sign-in and administrators, for those it lets in. */
async function showStaffLink(access: Access, schools: SchoolRef[] | null, school: string | null): Promise<void> {
  const link = document.querySelector<HTMLAnchorElement>('a[data-staff]');
  const uniauthId = schools?.find((s) => s.id === school)?.uniauth_id;
  if (!link || !uniauthId || !may(access, 'unicou.school.sources', school)) return;
  const at = await accountCenter();
  if (!at) return;
  link.href = staffHref(at, uniauthId);
  link.hidden = false;
  const group = link.closest<HTMLElement>('.nav-group');
  if (group) group.hidden = false;
}

/** Gives the console's links under [root] the page's school; `data-all` marks one that must reach every school. */
export function keepSchool(root: ParentNode, school: string | null): void {
  for (const a of root.querySelectorAll<HTMLAnchorElement>('a[href]:not([data-all])')) {
    const href = a.getAttribute('href') ?? '';
    if (href.startsWith(`${BASE}/`)) a.setAttribute('href', withSchool(href, school));
  }
}

export interface Session {
  me: Me;
  access: Access;
  /** The school the page is about; null = none, or all of them. */
  school: string | null;
  /** The person's schools, every school for a platform admin; null when that list could not be read. */
  schools: SchoolRef[] | null;
  /** Whether the person may do what [permission] covers, in this page's school. */
  may: (permission: SchoolPermission) => boolean;
}

const never = <T>(): Promise<T> => new Promise<T>(() => undefined);

/** A page that will not run: one line under its title. */
function sayOnly(line: string): Promise<never> {
  const main = document.querySelector('main');
  const title = main?.querySelector('h1');
  if (main) clear(main);
  if (title) main?.append(title);
  main?.append(h('p', { class: 'muted' }, line));
  return never();
}

/** `counts: false`: the page reads the overview itself and calls `showCounts` with it. */
export async function bootstrap({ counts = true } = {}): Promise<Session> {
  const page = pageOf(location.pathname, BASE);
  const rule = PAGES[page] ?? { need: 'any', school: 'none' };
  const asked = new URLSearchParams(location.search).get('school_id');
  setSchool(null);
  let me: Me;
  let access: Access | null;
  let schools: SchoolRef[] | null = [];
  try {
    // Nobody may come back in on the cookies of someone who signed out, here or in the App: before anything of that session is shown.
    if (await finishOwedSignOut()) {
      location.assign(loginUrl());
      return never();
    }
    if (!watching) watchSignOutElsewhere(() => void leave());
    watching = true;
    // Cached for a minute (see cachedGet): moving between console pages does not ask again.
    [me, access] = await Promise.all([cachedGet<Me>('/me'), adminMe()]);
    // A school the cached answer does not have may have been given since.
    if (access && !access.platform && asked && !access.schools.some((s) => s.id === asked)) access = await adminMe(true);
    if (over) {
      forgetAll(); // the answers have just been stored
      return never();
    }
  } catch (e) {
    // Any failed first request (unreachable, 5xx, or a refusal such as 403 or 429): say so instead of leaving a blank page.
    if (e instanceof ApiError) showOffline(e);
    throw e;
  }
  if (access === null) {
    await signOut().catch(() => undefined);
    location.assign(loginUrl('?denied=1'));
    return never();
  }
  if (!syncLanguage(me)) return never();

  if (!access.platform) schools = access.schools;
  // The platform's list, only where a school can be chosen or is carried in the address.
  else if (rule.school === 'any' || rule.school === 'one' || asked !== null) {
    schools = await cachedGet<{ results: AdminSchool[] }>('/admin/schools').then(
      (r) => r.results.map((s) => ({ id: s.id, name: s.name, uniauth_id: s.registry?.id ?? null })),
      (e: unknown) => {
        toast(errText(e), 'error');
        return null;
      },
    );
  }
  const school = chooseSchool(access, asked, lastSchool(), schools);
  if (school !== null && !access.platform) lastSchool(school);
  if (school !== asked) history.replaceState(null, '', withSchool(location.pathname + location.search, school));
  // A platform page keeps the choice in its links; its counts are the whole platform's.
  setSchool(access.platform && rule.school === 'none' && page !== 'account' ? null : school);
  const mine = access;
  onStaleSchool(async () => {
    if (mine.platform) return false;
    try {
      const fresh = await api<Access>('GET', '/admin/me');
      if (fresh.schools.some((s) => s.id === school)) return false;
      location.replace(switchHref(location.pathname, chooseSchool(fresh, null, lastSchool())));
    } catch (e) {
      if (!refused(e)) return false;
      location.reload(); // nothing left: the gate says so
    }
    return true;
  });
  reviews = may(access, 'unicou.school.teaching', school);

  // Top right: just the account name, linking to the account page (which also holds sign-out).
  const who = document.getElementById('who');
  if (who) {
    who.textContent = me.display_name;
    who.hidden = false;
  }
  showSchool(access, rule, schools, school);
  for (const a of document.querySelectorAll<HTMLAnchorElement>('a[data-nav]')) {
    // A page that needs a school stays in a platform admin's menu: it asks for one.
    a.hidden = !pageOpen(access, pageOf(a.pathname, BASE), school);
  }
  for (const group of document.querySelectorAll<HTMLElement>('.nav-group')) {
    group.hidden = ![...group.querySelectorAll<HTMLAnchorElement>('a')].some((a) => !a.hidden);
  }
  const here = location.pathname.replace(/\/$/, '');
  for (const a of document.querySelectorAll<HTMLAnchorElement>('nav a[data-nav], a#who')) {
    const at = a.pathname.replace(/\/$/, '');
    if (at === here || (a.pathname !== `${BASE}/` && here.startsWith(`${at}/`))) a.setAttribute('aria-current', 'page');
  }
  keepSchool(document, school);
  initNavMenu();
  labelCells();
  void showStaffLink(access, schools, school);

  // What is waiting, from the (cached) overview: shown beside 教師審核 and 檢舉 on every page.
  if (counts && may(access, 'unicou.school.view', school)) void cachedGet<Overview>('/admin/overview').then(showCounts, () => undefined);

  if (!pageOpen(access, page, school)) {
    document.body.dataset.state = 'ready';
    return sayOnly(t('你沒有權限執行此操作。'));
  }
  document.body.dataset.state = 'ready';
  // The periods page shows a super admin the platform default where no school is chosen.
  if (rule.school === 'one' && school === null && !(access.super && page === 'settings/periods')) return sayOnly(t('請選擇學校'));
  return { me, access, school, schools, may: (permission) => may(mine, permission, school) };
}
