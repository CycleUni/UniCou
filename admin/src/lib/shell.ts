/** Page bootstrap: session guard + role-aware navigation. Every protected page awaits `bootstrap()`. */
import { api, ApiError, BASE, cachedGet, forgetAll, loginUrl, remember, type Me, type Overview } from './api';
import { lang, langOf, loadPref, pref, prefFromWire, savePref, t, type LanguagePref } from './i18n';
import { finishOwedSignOut, signOut, watchSignOutElsewhere } from './signOut';
import { clear, h, showOffline } from './ui';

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

/** Reaches every school: platform and super admins. */
export const isPlatform = (me: Me): boolean => me.role === 'admin' && me.admin_scope !== 'school';

/** The top tier: platform settings, and who may be a platform admin. */
export const isSuper = (me: Me): boolean => me.role === 'admin' && me.admin_scope === 'super';

/** The menu's counts of waiting teacher applications and open reports, both from the overview; hidden at zero. */
export function showCounts(o: Overview): void {
  const show = (key: string, n: number, label: string) => {
    for (const el of document.querySelectorAll<HTMLElement>(`[data-count="${key}"]`)) {
      el.textContent = n > 99 ? '99+' : String(n);
      el.hidden = n <= 0;
      el.setAttribute('aria-label', label);
    }
  };
  const teachers = o.pending_teachers ?? 0;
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

/** `counts: false`: the page reads the overview itself and calls `showCounts` with it. */
export async function bootstrap({ counts = true } = {}): Promise<Me> {
  let me: Me;
  try {
    // Nobody may come back in on the cookies of someone who signed out, here or in the App: before anything of that session is shown.
    if (await finishOwedSignOut()) {
      location.assign(loginUrl());
      return new Promise<Me>(() => undefined);
    }
    if (!watching) watchSignOutElsewhere(() => void leave());
    watching = true;
    // Cached for a minute (see cachedGet): moving between console pages does not ask again.
    me = await cachedGet<Me>('/me');
    if (over) {
      forgetAll(); // the answer has just been stored
      return new Promise<Me>(() => undefined);
    }
  } catch (e) {
    // Any failed first request (unreachable, 5xx, or a refusal such as 403 or 429): say so instead of leaving a blank page.
    if (e instanceof ApiError) showOffline(e);
    throw e;
  }
  if (me.role !== 'admin') {
    await signOut().catch(() => undefined);
    location.assign(loginUrl('?denied=1'));
    return new Promise<Me>(() => undefined);
  }
  if (!syncLanguage(me)) return new Promise<Me>(() => undefined);
  // Top right: just the account name, linking to the account page (which also holds sign-out).
  const who = document.getElementById('who');
  if (who) {
    who.textContent = me.display_name;
    who.hidden = false;
    if (location.pathname.replace(/\/$/, '') === new URL(who.getAttribute('href') ?? '', location.href).pathname.replace(/\/$/, '')) who.setAttribute('aria-current', 'page');
  }
  for (const el of document.querySelectorAll<HTMLElement>('[data-platform-only]')) el.hidden = !isPlatform(me);
  for (const group of document.querySelectorAll<HTMLElement>('.nav-group')) {
    group.hidden = ![...group.querySelectorAll<HTMLAnchorElement>('a')].some((a) => !a.hidden);
  }
  const here = location.pathname.replace(/\/$/, '');
  for (const a of document.querySelectorAll<HTMLAnchorElement>('nav a')) {
    if (a.pathname.replace(/\/$/, '') === here || (a.pathname !== `${BASE}/` && here.startsWith(a.pathname.replace(/\/$/, '')))) a.setAttribute('aria-current', 'page');
  }
  initNavMenu();
  labelCells();
  // What is waiting, from the (cached) overview: shown beside 教師審核 and 檢舉 on every page.
  // (A school admin without a school gets 403 on every /admin call: nothing to count.)
  if (counts && (isPlatform(me) || me.school))
    void cachedGet<Overview>('/admin/overview').then(showCounts, () => undefined);
  document.body.dataset.state = 'ready';
  return me;
}
