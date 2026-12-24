/** Tiny DOM helpers. Server data is only ever inserted via textContent — never innerHTML. */
import { API_BASE, ApiError } from './api';
import { numLocale, t } from './i18n';

type Child = Node | string | null | undefined | false;
type Attrs = Record<string, string | boolean | number | ((e: Event) => void) | undefined>;

export function h<K extends keyof HTMLElementTagNameMap>(tag: K, attrs: Attrs = {}, ...children: Child[]): HTMLElementTagNameMap[K] {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v === undefined || v === false) continue;
    // style-src has no 'unsafe-inline': a style attribute is dropped by the browser. Use a class in global.css.
    if (k === 'style') {
      if (import.meta.env.DEV) throw new Error('h(): style attributes are blocked by the CSP; add a class to global.css');
      continue;
    }
    if (typeof v === 'function') el.addEventListener(k.replace(/^on/, '').toLowerCase(), v);
    else if (v === true) el.setAttribute(k, '');
    else el.setAttribute(k, String(v));
  }
  for (const c of children) if (c !== null && c !== undefined && c !== false) el.append(c);
  return el;
}

export const $ = <T extends HTMLElement>(sel: string, root: ParentNode = document): T => {
  const el = root.querySelector<T>(sel);
  if (!el) throw new Error(`missing element ${sel}`);
  return el;
};

export function clear(el: Element): void {
  while (el.firstChild) el.firstChild.remove();
}

let dialogSeq = 0;
/** An id for a dialog's label, so `aria-labelledby` names the dialog for screen readers. */
const nextDialogId = (): string => `dlg-label-${++dialogSeq}`;

export function toast(message: string, kind: 'ok' | 'error' = 'ok'): void {
  let host = document.getElementById('toasts');
  if (!host) {
    host = h('div', { id: 'toasts', role: 'status', 'aria-live': 'polite' });
    document.body.append(host);
  }
  const el = h('div', { class: `toast ${kind}`, ...(kind === 'error' ? { role: 'alert' } : {}) }, message);
  host.append(el);
  setTimeout(() => el.remove(), kind === 'error' ? 6000 : 3000);
}

export function confirmDialog(message: string, okLabel = t('確定')): Promise<boolean> {
  return new Promise((resolve) => {
    const labelId = nextDialogId();
    const dlg = h('dialog', { class: 'dlg', 'aria-labelledby': labelId });
    const finish = (v: boolean) => {
      dlg.close();
      dlg.remove();
      resolve(v);
    };
    dlg.append(
      h('p', { id: labelId }, message),
      h(
        'div',
        { class: 'row end' },
        h('button', { class: 'btn', onclick: () => finish(false) }, t('取消')),
        h('button', { class: 'btn primary', onclick: () => finish(true) }, okLabel),
      ),
    );
    dlg.addEventListener('cancel', () => finish(false));
    document.body.append(dlg);
    dlg.showModal();
  });
}

/** Single-line text prompt in a dialog; resolves to the trimmed text, or null when cancelled. */
export function promptDialog(title: string, value = '', okLabel = t('儲存')): Promise<string | null> {
  return new Promise((resolve) => {
    const labelId = nextDialogId();
    const dlg = h('dialog', { class: 'dlg', 'aria-labelledby': labelId });
    const input = h('input', { type: 'text', maxlength: 60, value, required: true }) as HTMLInputElement;
    const finish = (v: string | null) => {
      dlg.close();
      dlg.remove();
      resolve(v);
    };
    const form = h(
      'form',
      { class: 'form', method: 'dialog' },
      h('label', { class: 'f', id: labelId }, title, input),
      h('div', { class: 'row end' }, h('button', { class: 'btn', type: 'button', onclick: () => finish(null) }, t('取消')), h('button', { class: 'btn primary', type: 'submit' }, okLabel)),
    );
    form.addEventListener('submit', (e) => {
      e.preventDefault();
      const v = input.value.trim();
      if (v) finish(v);
    });
    dlg.append(form);
    dlg.addEventListener('cancel', () => finish(null));
    document.body.append(dlg);
    dlg.showModal();
    input.select();
  });
}

export const fmtTime = (ms: number | null | undefined): string =>
  ms ? new Date(ms).toLocaleString(numLocale, { hour12: false, dateStyle: 'short', timeStyle: 'short' }) : '—';

const ROLE_LABEL = { student: '學生', ta: '助教', teacher: '教師', admin: '管理員', school_admin: '校方' } as const;

export function roleLabel(role: string, scope?: string): string {
  if (role === 'admin') return t(scope === 'school' ? '校方' : scope === 'super' ? '超級管理員' : '平台管理員');
  return role in ROLE_LABEL ? t(ROLE_LABEL[role as keyof typeof ROLE_LABEL]) : role;
}

/** PaperTag variants: normal (ink), brick (needs attention), success, danger, muted (archived / inactive). */
export function badge(text: string, tone: 'normal' | 'brick' | 'success' | 'danger' | 'muted' = 'normal'): HTMLElement {
  return h('span', { class: `tag ${tone}` }, text);
}

/** Runs an async action with the button disabled and errors surfaced as toasts. */
export async function guarded(btn: HTMLButtonElement | null, fn: () => Promise<void>): Promise<void> {
  if (btn) btn.disabled = true;
  try {
    await fn();
  } catch (e) {
    toast(errText(e), 'error');
  } finally {
    if (btn) btn.disabled = false;
  }
}

/** Generic "load more" cursor list controller. */
export function pager<T>(
  load: (cursor: string | undefined) => Promise<{ results: T[]; next_cursor: string | null }>,
  render: (rows: T[], reset: boolean) => void,
  moreBtn: HTMLButtonElement,
  empty: HTMLElement,
) {
  let next: string | null = null;
  let seen = 0;
  // Each run takes a ticket; only the latest one may touch the page. A slow earlier answer (a search typed over, a reload
  // during "load more") arriving after a newer one would otherwise put old rows back or flip the cursor.
  let ticket = 0;
  // The list's table says it is loading (aria-busy) so assistive tech does not read a half-filled list.
  const table = empty.parentElement?.querySelector('table') ?? null;
  const run = async (reset: boolean) => {
    const mine = ++ticket;
    moreBtn.disabled = true;
    table?.setAttribute('aria-busy', 'true');
    try {
      const page = await load(reset ? undefined : (next ?? undefined));
      if (mine !== ticket) return;
      if (reset) seen = 0;
      seen += page.results.length;
      next = page.next_cursor;
      render(page.results, reset);
      empty.hidden = seen > 0;
      moreBtn.hidden = next === null;
    } catch (e) {
      if (mine !== ticket) return;
      toast(errText(e), 'error');
      // The server refused this very query: the rows of the previous one would look like its answer.
      if (reset && e instanceof ApiError && e.status >= 400 && e.status < 500 && e.status !== 429) {
        render([], true);
        next = null;
        empty.hidden = moreBtn.hidden = true;
      }
    } finally {
      if (mine === ticket) {
        moreBtn.disabled = false;
        table?.setAttribute('aria-busy', 'false');
      }
    }
  };
  moreBtn.addEventListener('click', () => void run(false));
  return { reload: () => run(true) };
}

/** One-line error text for toasts: the translated message. */
export function errText(e: unknown): string {
  return e instanceof Error ? e.message : String(e);
}

/**
 * Replaces the page content with a "backend unreachable" card and a retry button. Used when the first request of a page
 * (the session check) fails without an answer, so the page never sits blank.
 */
export function showOffline(err?: unknown): void {
  document.body.dataset.state = 'offline';
  const api = err instanceof ApiError ? err : undefined;
  const down = api !== undefined && api.status >= 500;
  // An answer that is neither an outage nor a sign-out (a 403, a 404, a 429): its own message, not "cannot connect".
  const refused = api !== undefined && api.status > 0 && api.status < 500;
  const main = document.querySelector('main');
  if (!main) return;
  const title = main.querySelector('h1');
  clear(main);
  if (title) main.append(title);
  main.append(
    h(
      'div',
      { class: 'alert bad offline', role: 'alert' },
      h('strong', {}, refused ? t('無法載入這個頁面') : t(down ? '後端服務發生錯誤' : '無法連線到後端服務')),
      h('p', {}, refused ? api.message : t(down ? '伺服器暫時無法處理請求，請稍後再試。' : '請確認網路連線，以及 API 是否正在運行，然後重試。')),
      refused ? null : h('p', { class: 'muted' }, t('API 位置：{url}', { url: API_BASE })),
      h('button', { class: 'btn', type: 'button', onclick: () => location.reload() }, t('重試')),
    ),
  );
}

let bannerTimer: number | undefined;
/** Form-level error banner (mirrors the app's ErrorBanner): message and a live "retry in N s" countdown on 429. */
export function showErrorBanner(el: HTMLElement, message: string, err?: unknown): void {
  clearInterval(bannerTimer);
  const api = err instanceof ApiError ? err : undefined;
  const render = (left: number) => {
    clear(el);
    el.append(h('div', {}, message));
    if (left > 0) el.append(h('div', {}, t('請於 {n} 秒後再試', { n: left })));
  };
  let left = api?.status === 429 ? api.retryAfter : 0;
  render(left);
  el.hidden = false;
  if (left > 0) {
    bannerTimer = window.setInterval(() => {
      left -= 1;
      render(left);
      if (left <= 0) clearInterval(bannerTimer);
    }, 1000);
  }
}
