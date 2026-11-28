/** Page bootstrap: session guard + role-aware navigation. Every protected page awaits `bootstrap()`. */
import { api, ApiError, BASE, loginUrl, type Me } from './api';
import { showOffline } from './ui';

export const isPlatform = (me: Me): boolean => me.role === 'admin' && me.admin_scope === 'platform';

/** Copies each header's text onto its column's cells (data-label) so CSS can show them as card rows on phones. */
function labelCells(): void {
  const apply = (table: HTMLTableElement) => {
    const heads = [...table.querySelectorAll('thead th')].map((th) => th.textContent ?? '');
    for (const td of table.querySelectorAll<HTMLTableCellElement>('tbody td')) if (!td.dataset.label) td.dataset.label = heads[td.cellIndex] ?? '';
  };
  for (const table of document.querySelectorAll('table')) {
    apply(table);
    new MutationObserver(() => apply(table)).observe(table, { childList: true, subtree: true });
  }
}

export async function bootstrap(): Promise<Me> {
  let me: Me;
  try {
    me = await api<Me>('GET', '/me');
  } catch (e) {
    // Backend unreachable (network error) or down (5xx): say so instead of leaving a blank page.
    if (e instanceof ApiError && (e.status === 0 || e.status >= 500)) showOffline(e);
    throw e;
  }
  if (me.role !== 'admin') {
    await api('POST', '/auth/logout').catch(() => undefined);
    location.assign(loginUrl('?denied=1'));
    return new Promise<Me>(() => undefined);
  }
  // Top right: just the account name, linking to the account page (which also holds sign-out).
  const who = document.getElementById('who');
  if (who) {
    who.textContent = me.display_name;
    who.hidden = false;
    if (location.pathname.replace(/\/$/, '') === new URL(who.getAttribute('href') ?? '', location.href).pathname.replace(/\/$/, '')) who.setAttribute('aria-current', 'page');
  }
  for (const el of document.querySelectorAll<HTMLElement>('[data-platform-only]')) el.hidden = !isPlatform(me);
  const here = location.pathname.replace(/\/$/, '');
  for (const a of document.querySelectorAll<HTMLAnchorElement>('nav a')) {
    if (a.pathname.replace(/\/$/, '') === here || (a.pathname !== `${BASE}/` && here.startsWith(a.pathname.replace(/\/$/, '')))) a.setAttribute('aria-current', 'page');
  }
  labelCells();
  document.body.dataset.state = 'ready';
  return me;
}
