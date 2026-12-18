import { beforeEach, describe, expect, it, vi } from 'vitest';
import { ApiError } from '../src/lib/api';
import { confirmDialog, h, pager, promptDialog, showOffline, toast } from '../src/lib/ui';

beforeEach(() => {
  document.body.innerHTML = '';
  delete document.body.dataset.state;
  // jsdom has no <dialog> methods
  HTMLDialogElement.prototype.showModal = function (this: HTMLDialogElement) {
    this.setAttribute('open', '');
  };
  HTMLDialogElement.prototype.close = function (this: HTMLDialogElement) {
    this.removeAttribute('open');
  };
});

describe('h()', () => {
  it('builds elements with attributes, listeners and children; inserts server text as text, not HTML', () => {
    const onclick = vi.fn();
    const el = h('button', { class: 'btn', 'data-n': 3, hidden: true, onclick }, '<img src=x onerror=alert(1)>', null, false);
    expect(el.className).toBe('btn');
    expect(el.hasAttribute('hidden')).toBe(true);
    expect(el.dataset.n).toBe('3');
    expect(el.querySelector('img')).toBeNull();
    el.click();
    expect(onclick).toHaveBeenCalled();
  });

  it('refuses a style attribute (the CSP would drop it) instead of failing silently', () => {
    expect(() => h('p', { style: 'margin:0' })).toThrow(/style/);
  });
});

describe('toast', () => {
  it('an error toast is announced as an alert; an ok toast is not', () => {
    toast('bad', 'error');
    toast('fine');
    const [bad, fine] = [...document.querySelectorAll('#toasts .toast')];
    expect(bad?.getAttribute('role')).toBe('alert');
    expect(fine?.getAttribute('role')).toBeNull();
  });
});

describe('dialogs', () => {
  it('confirmDialog names itself with aria-labelledby and resolves with the choice', async () => {
    const p = confirmDialog('Delete it?');
    const dlg = document.querySelector('dialog');
    const id = dlg?.getAttribute('aria-labelledby') ?? '';
    expect(id).not.toBe('');
    expect(document.getElementById(id)?.textContent).toBe('Delete it?');
    dlg?.querySelectorAll('button')[1]?.click();
    expect(await p).toBe(true);
    expect(document.querySelector('dialog')).toBeNull();
  });

  it('promptDialog is labelled by its title and resolves with the trimmed text, or null on cancel', async () => {
    const p = promptDialog('Name');
    const dlg = document.querySelector('dialog');
    expect(document.getElementById(dlg?.getAttribute('aria-labelledby') ?? '')?.textContent).toContain('Name');
    const input = dlg?.querySelector('input') as HTMLInputElement;
    input.value = '  hello ';
    dlg?.querySelector('form')?.dispatchEvent(new Event('submit', { cancelable: true }));
    expect(await p).toBe('hello');

    const q = promptDialog('Name');
    document.querySelector('dialog')?.dispatchEvent(new Event('cancel'));
    expect(await q).toBeNull();
  });

  it('two dialogs get different label ids', () => {
    void confirmDialog('a');
    void confirmDialog('b');
    const ids = [...document.querySelectorAll('dialog')].map((d) => d.getAttribute('aria-labelledby'));
    expect(new Set(ids).size).toBe(2);
  });
});

describe('pager', () => {
  function setup(load: Parameters<typeof pager<string>>[0]) {
    const wrap = h('div', {}, h('table'), h('p'));
    const empty = wrap.querySelector('p') as HTMLElement;
    const more = h('button') as HTMLButtonElement;
    document.body.append(wrap, more);
    const rendered: string[][] = [];
    const p = pager<string>(load, (rows, reset) => rendered.push(reset ? rows : [...(rendered.at(-1) ?? []), ...rows]), more, empty);
    return { p, more, empty, rendered, table: wrap.querySelector('table') as HTMLTableElement };
  }

  it('loads, appends the next page by cursor, and hides "more" at the end', async () => {
    const load = vi
      .fn()
      .mockResolvedValueOnce({ results: ['a'], next_cursor: 'c1' })
      .mockResolvedValueOnce({ results: ['b'], next_cursor: null });
    const { p, more, empty, rendered } = setup(load);
    await p.reload();
    expect(more.hidden).toBe(false);
    more.click();
    await vi.waitFor(() => expect(rendered).toHaveLength(2));
    expect(load).toHaveBeenLastCalledWith('c1');
    expect(more.hidden).toBe(true);
    expect(empty.hidden).toBe(true);
  });

  it('an older, slower answer arriving after a newer one is ignored', async () => {
    const resolvers: ((v: { results: string[]; next_cursor: string | null }) => void)[] = [];
    const load = vi.fn(() => new Promise<{ results: string[]; next_cursor: string | null }>((r) => resolvers.push(r)));
    const { p, rendered, table } = setup(load);
    const first = p.reload();
    const second = p.reload();
    resolvers[1]?.({ results: ['new'], next_cursor: null });
    await second;
    resolvers[0]?.({ results: ['old'], next_cursor: 'stale' });
    await first;
    expect(rendered).toEqual([['new']]);
    expect(table.getAttribute('aria-busy')).toBe('false');
  });

  it('a stale failure does not toast over a newer success', async () => {
    const rejecters: ((e: unknown) => void)[] = [];
    const resolvers: ((v: { results: string[]; next_cursor: string | null }) => void)[] = [];
    let n = 0;
    const load = vi.fn(
      () =>
        new Promise<{ results: string[]; next_cursor: string | null }>((res, rej) => {
          resolvers[n] = res;
          rejecters[n++] = rej;
        }),
    );
    const { p } = setup(load);
    const first = p.reload();
    const second = p.reload();
    resolvers[1]?.({ results: ['ok'], next_cursor: null });
    await second;
    rejecters[0]?.(new Error('late failure'));
    await first;
    expect(document.querySelector('.toast.error')).toBeNull();
  });

  it('shows empty when the first page has no rows', async () => {
    const { p, empty } = setup(() => Promise.resolve({ results: [], next_cursor: null }));
    await p.reload();
    expect(empty.hidden).toBe(false);
  });
});

describe('showOffline', () => {
  const main = () => {
    document.body.innerHTML = '<main><h1>Title</h1><p>content</p></main>';
  };
  it('says "cannot connect" for a network failure, a server error for 5xx, and the error itself for a refusal', () => {
    main();
    showOffline(new ApiError(0, 'common.errUnavailable'));
    expect(document.body.dataset.state).toBe('offline');
    expect(document.querySelector('.offline strong')?.textContent).toContain('無法連線');

    main();
    showOffline(new ApiError(503, 'common.errUnavailable'));
    expect(document.querySelector('.offline strong')?.textContent).toContain('發生錯誤');

    main();
    showOffline(new ApiError(403, 'common.errForbidden'));
    expect(document.querySelector('.offline strong')?.textContent).toContain('無法載入');
    expect(document.querySelector('.offline p')?.textContent).toBe(new ApiError(403, 'common.errForbidden').message);
    expect(document.querySelector('h1')?.textContent).toBe('Title');
    expect(document.querySelector('.offline')?.getAttribute('role')).toBe('alert');
  });
});
