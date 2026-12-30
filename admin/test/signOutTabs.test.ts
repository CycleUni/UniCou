// Several tabs of one browser: each has its own copy of the modules; cookies, storage and locks are shared (SDD §6.2).
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const KEY = 'flutter.uc.v1.g.sign_out_owed';
const error = (status: number, code: string) => Response.json({ error: { code } }, { status });
const owed = () => localStorage.getItem(KEY) === 'true';
const settled = () => new Promise((r) => setTimeout(r));

/** The browser's cookie and the server's sessions. The server acts when asked; the cookie changes when the answer arrives. */
class Browser {
  cookie: string | null = 'old';
  live = new Set(['old']);
  asked: string[] = [];
  online = true;
  /** Answers held back: request → lets it through. */
  held = new Map<string, () => void>();
  hold = new Set<string>();

  fetch = async (url: string, init?: RequestInit): Promise<Response> => {
    const key = `${init?.method ?? 'GET'} ${url.replace('/api/v1', '')}`;
    this.asked.push(key);
    if (!this.online) throw new TypeError('offline');
    const [answer, cookie] = this.answer(key);
    if (this.hold.delete(key)) await new Promise<void>((r) => this.held.set(key, r));
    if (cookie !== undefined) this.cookie = cookie;
    return answer;
  };

  private answer(key: string): [Response, (string | null)?] {
    const open = this.cookie !== null && this.live.has(this.cookie);
    switch (key) {
      case 'POST /auth/logout':
        if (!open) return [error(401, 'common.errUnauthorized')];
        this.live.delete(this.cookie!);
        return [new Response(null, { status: 204 }), null];
      case 'POST /auth/refresh':
        return open ? [Response.json({})] : [error(401, 'auth.errSessionRevoked')];
      case 'POST /auth/login':
        this.live.add('new');
        return [Response.json({ user: { id: 'new' } }), 'new'];
      case 'GET /me':
        return open
          ? [Response.json({ id: this.cookie, role: 'admin', admin_scope: 'super', display_name: 'Anna' })]
          : [error(401, 'common.errUnauthorized')];
      case 'GET /admin/me':
        return open ? [Response.json({ platform: true, super: true, schools: [] })] : [error(401, 'common.errUnauthorized')];
      case 'GET /admin/schools':
        return [Response.json({ results: [] })];
      default:
        return [Response.json({})];
    }
  }
}

/** navigator.locks, exclusive only: one holder of a name at a time, in the order asked. */
class Locks {
  private last = new Map<string, Promise<unknown>>();
  request<T>(name: string, job: () => Promise<T>): Promise<T> {
    const run = (this.last.get(name) ?? Promise.resolve()).then(job);
    this.last.set(name, run.catch(() => undefined));
    return run;
  }
}

let browser: Browser;
let assign: ReturnType<typeof vi.fn>;
let listeners: [EventTarget, string, EventListenerOrEventListenerObject][];

async function openTab() {
  vi.resetModules();
  return { ...(await import('../src/lib/signOut')), ...(await import('../src/lib/shell')), ...(await import('../src/lib/api')) };
}
type Tab = Awaited<ReturnType<typeof openTab>>;
const login = (tab: Tab) => tab.signIn(() => tab.api('POST', '/auth/login', {}));
const withLocks = (locks: unknown) => Object.defineProperty(navigator, 'locks', { value: locks, configurable: true });

beforeEach(() => {
  browser = new Browser();
  assign = vi.fn();
  localStorage.removeItem(KEY);
  sessionStorage.clear();
  document.body.innerHTML = '<header><a id="who" href="/admin/account/" hidden></a></header><main><h1>T</h1></main>';
  delete document.body.dataset.state;
  vi.stubGlobal('location', { assign, origin: 'https://unicou.app', pathname: '/admin/users/', search: '', href: 'https://unicou.app/admin/users/' });
  vi.stubGlobal('fetch', browser.fetch);
  // A tab of an earlier test must not hear the events of this one.
  listeners = [];
  for (const target of [window, document]) {
    const add = target.addEventListener.bind(target);
    vi.spyOn(target, 'addEventListener').mockImplementation((type: string, f: EventListenerOrEventListenerObject) => {
      listeners.push([target, type, f]);
      add(type, f);
    });
  }
});
afterEach(() => {
  for (const [target, type, f] of listeners) target.removeEventListener(type, f);
  Reflect.deleteProperty(navigator, 'locks');
  vi.unstubAllGlobals();
});

describe('a sign-out in one tab and a sign-in in another', () => {
  beforeEach(() => withLocks(new Locks()));

  it('the sign-in waits for the answer to the sign-out, which would remove its cookies', async () => {
    const [a, b] = [await openTab(), await openTab()];
    browser.hold.add('POST /auth/logout');
    const out = a.signOut();
    await vi.waitFor(() => expect(browser.held.size).toBe(1));
    const back = login(b);
    await settled();
    expect(browser.asked).toEqual(['POST /auth/logout']);
    browser.held.get('POST /auth/logout')!();
    await Promise.all([out, back]);
    expect(browser.cookie).toBe('new');
    expect([...browser.live]).toEqual(['new']);
    expect(owed()).toBe(false);
  });

  it('a sign-out asked for while another tab signs in is written down at once, and does not end the new session', async () => {
    const [a, b] = [await openTab(), await openTab()];
    browser.hold.add('POST /auth/login');
    const back = login(b);
    await vi.waitFor(() => expect(browser.held.size).toBe(1));
    const out = a.signOut();
    expect(owed()).toBe(true);
    await settled();
    expect(browser.asked).toEqual(['POST /auth/login']);
    browser.held.get('POST /auth/login')!();
    await Promise.all([out, back]);
    expect(browser.asked).toEqual(['POST /auth/login']);
    expect(browser.cookie).toBe('new');
    expect(browser.live).toContain('new');
  });

  it('a sign-out owed is sent once, by the sign-in that holds the lock itself', async () => {
    const [a, b] = [await openTab(), await openTab()];
    localStorage.setItem(KEY, 'true');
    await Promise.all([login(a), b.finishOwedSignOut()]);
    expect(browser.asked).toEqual(['POST /auth/logout', 'POST /auth/login']);
    expect(browser.cookie).toBe('new');
  });

  it('a job that fails gives the lock back', async () => {
    const [a, b] = [await openTab(), await openTab()];
    await expect(a.signIn(() => Promise.reject(new a.ApiError(401, 'auth.errInvalidCredentials')))).rejects.toMatchObject({ status: 401 });
    await login(b);
    expect(browser.cookie).toBe('new');
  });

  it('a page with nothing owed does not wait for a sign-in elsewhere', async () => {
    const [a, b] = [await openTab(), await openTab()];
    browser.hold.add('POST /auth/login');
    void login(a);
    await vi.waitFor(() => expect(browser.held.size).toBe(1));
    expect((await b.bootstrap({ counts: false })).me.id).toBe('old');
  });
});

describe('without a lock to be had', () => {
  it.each([
    ['no Web Locks API', undefined],
    ['refused (storage blocked)', { request: () => Promise.reject(new DOMException('denied', 'SecurityError')) }],
  ])('%s: signing out and in work as before', async (_, locks) => {
    if (locks) withLocks(locks);
    const a = await openTab();
    await Promise.all([a.signOut(), login(a)]);
    expect(browser.asked).toEqual(['POST /auth/logout', 'POST /auth/login']);
    expect(browser.cookie).toBe('new');
  });

  it('a job that failed under the lock is not run again', async () => {
    withLocks(new Locks());
    const a = await openTab();
    const job = vi.fn(() => Promise.reject(new Error('no')));
    await expect(a.signIn(job)).rejects.toThrow('no');
    expect(job).toHaveBeenCalledTimes(1);
  });
});

describe('a page that is already open', () => {
  const event = (key: string | null, newValue: string | null) => window.dispatchEvent(new StorageEvent('storage', { key, newValue }));
  /** Another tab, or the App, writes down that a sign-out is owed. */
  const oweElsewhere = () => {
    localStorage.setItem(KEY, 'true');
    event(KEY, 'true');
  };
  const shownAgain = () => document.dispatchEvent(new Event('visibilitychange'));
  const fromCache = () => window.dispatchEvent(Object.assign(new Event('pageshow'), { persisted: true }));

  async function openPage(): Promise<Tab> {
    const tab = await openTab();
    await tab.bootstrap({ counts: false });
    document.querySelector('main')!.append('anna@example.edu');
    document.body.append(document.createElement('dialog'), Object.assign(document.createElement('div'), { id: 'toasts', textContent: 'Anna' }));
    browser.asked = [];
    return tab;
  }
  const personal = () => /anna/i.test(document.body.textContent ?? '') || document.querySelector('dialog') !== null || sessionStorage.length > 0;

  beforeEach(() => withLocks(new Locks()));

  it.each([
    ['the storage event', oweElsewhere],
    ['shown again', () => { localStorage.setItem(KEY, 'true'); shownAgain(); }],
    ['back from the back/forward cache', () => { localStorage.setItem(KEY, 'true'); fromCache(); }],
  ])('%s: shows nothing personal at once, ends the session, goes to sign-in', async (_, happen) => {
    await openPage();
    expect(personal()).toBe(true);
    browser.hold.add('POST /auth/logout');
    happen();
    expect(personal()).toBe(false);
    await vi.waitFor(() => expect(browser.held.size).toBe(1));
    expect(assign).not.toHaveBeenCalled();
    shownAgain();
    browser.held.get('POST /auth/logout')!();
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/'));
    await settled();
    expect(assign).toHaveBeenCalledTimes(1);
    expect(browser.asked).toEqual(['POST /auth/logout']);
    expect(owed()).toBe(false);
  });

  it('the other tab was done before the event came: leaves all the same, with nothing to send', async () => {
    await openPage();
    event(KEY, 'true');
    event(KEY, null);
    expect(personal()).toBe(false);
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/'));
    expect(browser.asked).toEqual([]);
  });

  it('offline: the offline display, no redirect; shown again with a connection, it leaves', async () => {
    await openPage();
    browser.online = false;
    oweElsewhere();
    await vi.waitFor(() => expect(document.querySelector('.offline')).not.toBeNull());
    expect(personal()).toBe(false);
    expect(assign).not.toHaveBeenCalled();
    expect(owed()).toBe(true);
    browser.online = true;
    shownAgain();
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/'));
    expect(owed()).toBe(false);
  });

  it('still asking whose the session is: does not go on to show it', async () => {
    const tab = await openTab();
    browser.hold.add('GET /me');
    const ready = vi.fn();
    void tab.bootstrap({ counts: false }).then(ready);
    await vi.waitFor(() => expect(browser.held.size).toBe(1));
    oweElsewhere();
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/'));
    browser.held.get('GET /me')!();
    await settled();
    expect(ready).not.toHaveBeenCalled();
    expect(personal()).toBe(false);
    expect(document.body.dataset.state).not.toBe('ready');
  });

  it('left, and brought back by the Back button: leaves again', async () => {
    await openPage();
    oweElsewhere();
    await vi.waitFor(() => expect(assign).toHaveBeenCalledTimes(1));
    fromCache();
    await vi.waitFor(() => expect(assign).toHaveBeenCalledTimes(2));
  });

  it('the tab that signs out itself is left alone, until the Back button brings it back', async () => {
    const tab = await openPage();
    browser.hold.add('POST /auth/logout');
    const out = tab.signOut();
    await vi.waitFor(() => expect(browser.held.size).toBe(1));
    shownAgain();
    event(KEY, 'true');
    expect(personal()).toBe(true);
    browser.held.get('POST /auth/logout')!();
    await out;
    await settled();
    expect(assign).not.toHaveBeenCalled();
    expect(browser.asked).toEqual(['POST /auth/logout']);
    fromCache();
    expect(personal()).toBe(false);
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/'));
  });

  it('other notes, a settled sign-out and an ordinary return change nothing', async () => {
    await openPage();
    event('flutter.uc_language', '"en"');
    event(KEY, null);
    event(null, null);
    shownAgain();
    fromCache();
    await settled();
    expect(personal()).toBe(true);
    expect(browser.asked).toEqual([]);
    expect(assign).not.toHaveBeenCalled();
  });

  it('the sign-in page never sends itself anywhere', async () => {
    const tab = await openTab();
    tab.watchOwedSignOut(() => undefined);
    oweElsewhere();
    shownAgain();
    fromCache();
    await vi.waitFor(() => expect(owed()).toBe(false));
    expect(assign).not.toHaveBeenCalled();
  });
});
