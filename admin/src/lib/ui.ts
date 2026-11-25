/** Tiny DOM helpers. Server data is only ever inserted via textContent — never innerHTML. */
type Child = Node | string | null | undefined | false;
type Attrs = Record<string, string | boolean | number | ((e: Event) => void) | undefined>;

export function h<K extends keyof HTMLElementTagNameMap>(tag: K, attrs: Attrs = {}, ...children: Child[]): HTMLElementTagNameMap[K] {
  const el = document.createElement(tag);
  for (const [k, v] of Object.entries(attrs)) {
    if (v === undefined || v === false) continue;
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

export function toast(message: string, kind: 'ok' | 'error' = 'ok'): void {
  let host = document.getElementById('toasts');
  if (!host) {
    host = h('div', { id: 'toasts', role: 'status', 'aria-live': 'polite' });
    document.body.append(host);
  }
  const t = h('div', { class: `toast ${kind}` }, message);
  host.append(t);
  setTimeout(() => t.remove(), kind === 'error' ? 6000 : 3000);
}

export function confirmDialog(message: string, okLabel = '確定'): Promise<boolean> {
  return new Promise((resolve) => {
    const dlg = h('dialog', { class: 'dlg' });
    const finish = (v: boolean) => {
      dlg.close();
      dlg.remove();
      resolve(v);
    };
    dlg.append(
      h('p', {}, message),
      h(
        'div',
        { class: 'row end' },
        h('button', { class: 'btn', onclick: () => finish(false) }, '取消'),
        h('button', { class: 'btn primary', onclick: () => finish(true) }, okLabel),
      ),
    );
    dlg.addEventListener('cancel', () => finish(false));
    document.body.append(dlg);
    dlg.showModal();
  });
}

export const fmtTime = (ms: number | null | undefined): string =>
  ms ? new Date(ms).toLocaleString('zh-TW', { hour12: false, dateStyle: 'short', timeStyle: 'short' }) : '—';

export const ROLE_LABEL: Record<string, string> = { student: '學生', ta: '助教', teacher: '教師', admin: '管理員', school_admin: '校方' };

export function roleLabel(role: string, scope?: string): string {
  return role === 'admin' ? (scope === 'school' ? '校方' : '平台管理員') : (ROLE_LABEL[role] ?? role);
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
    toast(e instanceof Error ? e.message : String(e), 'error');
  } finally {
    if (btn) btn.disabled = false;
  }
}

/** Generic "load more" cursor list controller. */
export function pager<T>(load: (cursor: string | undefined) => Promise<{ results: T[]; next_cursor: string | null }>, render: (rows: T[], reset: boolean) => void, moreBtn: HTMLButtonElement, empty: HTMLElement) {
  let next: string | null = null;
  let seen = 0;
  const run = async (reset: boolean) => {
    moreBtn.disabled = true;
    try {
      const page = await load(reset ? undefined : (next ?? undefined));
      if (reset) seen = 0;
      seen += page.results.length;
      next = page.next_cursor;
      render(page.results, reset);
      empty.hidden = seen > 0;
      moreBtn.hidden = next === null;
    } catch (e) {
      toast(e instanceof Error ? e.message : String(e), 'error');
    } finally {
      moreBtn.disabled = false;
    }
  };
  moreBtn.addEventListener('click', () => void run(false));
  return { reload: () => run(true) };
}
