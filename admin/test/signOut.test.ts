// A sign-out the server has not heard of, shared with the App (app/lib/core/auth/session.dart, SDD §6.2).
import { readdirSync, readFileSync } from 'node:fs';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { finishAccountCenterSignIn, goToAccountCenter } from '../src/lib/accountCenter';
import { ApiError, api, remember } from '../src/lib/api';
import { bootstrap } from '../src/lib/shell';
import { finishOwedSignOut, SIGN_OUT_OWED_KEY, signIn, signOut, signOutOwed, watchOwedSignOut } from '../src/lib/signOut';

const KEY = 'flutter.uc.v1.g.sign_out_owed';
const PKCE = 'uc-admin-pkce';
const error = (status: number, code: string) => Response.json({ error: { code } }, { status });

/** One browser and its server: the session the cookies name, and the ones the server still accepts. */
class Server {
  access: string | null = 'old';
  refresh: string | null = 'old';
  live = new Set(['old']);
  role = 'admin';
  asked: string[] = [];
  online = true;
  /** Answers in place of the server for a request of this key (`POST /auth/logout`). */
  failing: Record<string, () => Response> = {};
  /** Whether the sign-out was already written down when it arrived. */
  writtenFirst: boolean | null = null;
  /** Runs while a sign-in is being answered. */
  during: () => void = () => undefined;

  fetch = async (url: string, init?: RequestInit): Promise<Response> => {
    const key = `${init?.method ?? 'GET'} ${url.replace('/api/v1', '')}`;
    this.asked.push(key);
    if (key === 'POST /auth/logout') this.writtenFirst = owed();
    await Promise.resolve();
    if (!this.online) throw new TypeError('offline');
    return this.failing[key]?.() ?? this.answer(key);
  };

  private answer(key: string): Response {
    const open = this.access !== null && this.live.has(this.access);
    switch (key) {
      case 'POST /auth/logout':
        if (!open) return error(401, 'common.errUnauthorized');
        this.live.delete(this.access!);
        this.access = this.refresh = null;
        return new Response(null, { status: 204 });
      case 'POST /auth/refresh':
        if (this.refresh === null || !this.live.has(this.refresh)) return error(401, 'auth.errSessionRevoked');
        this.access = this.refresh;
        return Response.json({});
      case 'POST /auth/uniauth/exchange':
      case 'POST /auth/login':
        this.during();
        this.access = this.refresh = 'new';
        this.live.add('new');
        return Response.json({ user: { id: 'new', role: 'admin' } });
      case 'GET /me':
        return open ? Response.json({ id: this.access, role: this.role, admin_scope: 'super', display_name: 'A' }) : error(401, 'common.errUnauthorized');
      case 'GET /admin/me':
        if (!open) return error(401, 'common.errUnauthorized');
        return this.role === 'admin' ? Response.json({ platform: true, super: true, schools: [] }) : error(403, 'common.errForbidden');
      case 'GET /admin/schools':
        return Response.json({ results: [] });
      default:
        return Response.json({});
    }
  }
}

const owed = (): boolean => {
  try {
    return localStorage.getItem(KEY) === 'true';
  } catch {
    return false;
  }
};
const owe = (): void => localStorage.setItem(KEY, 'true');

let server: Server;
let assign: ReturnType<typeof vi.fn>;

beforeEach(() => {
  server = new Server();
  assign = vi.fn();
  localStorage.removeItem(KEY);
  sessionStorage.clear();
  document.cookie = 'uc_session=; Max-Age=0';
  document.body.innerHTML = '<main><h1>T</h1></main>';
  delete document.body.dataset.state;
  vi.stubGlobal('location', { assign, origin: 'https://unicou.app', pathname: '/admin/users/', search: '', href: 'https://unicou.app/admin/users/' });
  vi.stubGlobal('fetch', server.fetch);
});
afterEach(() => vi.unstubAllGlobals());

describe('signOut()', () => {
  it('is written down before it is sent, and owed no more once the server has it', async () => {
    await signOut();
    expect(server.writtenFirst).toBe(true);
    expect(server.live.size).toBe(0);
    expect(owed()).toBe(false);
  });

  it.each([
    ['offline', () => (server.online = false)],
    ['500', () => (server.failing['POST /auth/logout'] = () => error(500, 'common.errInternal'))],
    ['429', () => (server.failing['POST /auth/logout'] = () => error(429, 'common.errThrottled'))],
  ])('%s: stays owed, and does not fail', async (_, happen) => {
    happen();
    await signOut();
    expect(owed()).toBe(true);
    expect(signOutOwed()).toBe(true);
  });

  it('the access cookie ran out (and there is no uc_session hint): it is renewed to end the session', async () => {
    server.access = null;
    await signOut();
    expect(server.asked).toEqual(['POST /auth/logout', 'POST /auth/refresh', 'POST /auth/logout']);
    expect(server.live.size).toBe(0);
    expect(owed()).toBe(false);
  });

  it('401, and the renewal is refused too: the session is gone, nothing is owed', async () => {
    server.live.clear();
    await signOut();
    expect(server.asked).toEqual(['POST /auth/logout', 'POST /auth/refresh']);
    expect(owed()).toBe(false);
    expect(assign).not.toHaveBeenCalled();
  });

  it('401, and the renewal gets no answer: still owed', async () => {
    server.access = null;
    server.failing['POST /auth/refresh'] = () => error(503, 'common.errUnavailable');
    await signOut();
    expect(owed()).toBe(true);
  });
});

describe('a server that never answers', () => {
  const silent = (key: string) => (url: string, init?: RequestInit) =>
    `${init?.method ?? 'GET'} ${url.replace('/api/v1', '')}` === key
      ? new Promise<Response>((_, reject) => init?.signal?.addEventListener('abort', () => reject(init.signal?.reason as Error)))
      : server.fetch(url, init);
  beforeEach(() => vi.useFakeTimers());
  afterEach(() => vi.useRealTimers());

  it.each(['POST /auth/logout', 'POST /auth/refresh'])('%s: the sign-out ends after 30 s and stays owed', async (key) => {
    server.access = null;
    vi.stubGlobal('fetch', silent(key));
    let done = false;
    void signOut().then(() => (done = true));
    await vi.advanceTimersByTimeAsync(29_999);
    expect(done).toBe(false);
    await vi.advanceTimersByTimeAsync(1);
    expect(done).toBe(true);
    expect(owed()).toBe(true);
    expect(assign).not.toHaveBeenCalled();
  });
});

describe('storage that cannot be used', () => {
  beforeEach(() => {
    vi.stubGlobal('localStorage', {
      getItem: () => { throw new Error('blocked'); },
      setItem: () => { throw new Error('blocked'); },
      removeItem: () => { throw new Error('blocked'); },
    });
  });

  it('signing out, a page and a sign-in work as ever', async () => {
    expect((await bootstrap({ counts: false })).me.id).toBe('old');
    await signOut();
    expect(server.live.size).toBe(0);
    await signIn(() => api('POST', '/auth/login', {}));
    expect([...server.live]).toEqual(['new']);
  });

  it('a sign-out neither sent nor written down says that it failed', async () => {
    server.online = false;
    await expect(signOut()).rejects.toMatchObject({ code: 'common.errUnavailable' });
  });
});

describe('bootstrap() while a sign-out is owed', () => {
  it('ends the old session and goes to the sign-in page, without asking whose it was', async () => {
    owe();
    remember('/me', { id: 'old', role: 'admin', admin_scope: 'super', display_name: 'Anna' });
    void bootstrap({ counts: false });
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/'));
    expect(server.asked).toEqual(['POST /auth/logout']);
    expect(server.live.size).toBe(0);
    expect(owed()).toBe(false);
    expect(document.body.dataset.state).toBeUndefined();
  });

  it.each([
    ['offline', () => (server.online = false)],
    ['503', () => (server.failing['POST /auth/logout'] = () => error(503, 'common.errUnavailable'))],
  ])('%s: the offline display, nothing of the session, no redirect', async (_, happen) => {
    owe();
    remember('/me', { id: 'old', role: 'admin', admin_scope: 'super', display_name: 'Anna' });
    happen();
    await expect(bootstrap()).rejects.toBeInstanceOf(ApiError);
    expect(document.body.dataset.state).toBe('offline');
    expect(document.querySelector('.offline')).not.toBeNull();
    expect(server.asked).toEqual(['POST /auth/logout']);
    expect(assign).not.toHaveBeenCalled();
    expect(owed()).toBe(true);
  });

  it('an account without console access whose sign-out fails is owed one', async () => {
    server.role = 'teacher';
    server.failing['POST /auth/logout'] = () => error(500, 'common.errInternal');
    void bootstrap();
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/?denied=1'));
    expect(owed()).toBe(true);
  });

  it('nothing owed: only who is here and what they may do', async () => {
    expect((await bootstrap({ counts: false })).me.id).toBe('old');
    expect(server.asked).toEqual(['GET /me', 'GET /admin/me']);
  });
});

describe('signing in while a sign-out is owed', () => {
  const back = () => new URLSearchParams({ code: 'one-time', state: 'admin.s' });
  const left = () => sessionStorage.setItem(PKCE, JSON.stringify({ verifier: 'v', state: 'admin.s', next: null }));

  it('the old session ends first, the new one stays', async () => {
    owe();
    left();
    expect(await finishAccountCenterSignIn(back())).toMatchObject({ user: { id: 'new' } });
    expect(server.asked).toEqual(['POST /auth/logout', 'POST /auth/uniauth/exchange']);
    expect([...server.live]).toEqual(['new']);
    expect((await bootstrap({ counts: false })).me.id).toBe('new');
  });

  it('the server cannot be reached: refused, and the code is kept for a reload', async () => {
    owe();
    left();
    server.failing['POST /auth/logout'] = () => error(500, 'common.errInternal');
    const replaced = vi.spyOn(history, 'replaceState');
    await expect(finishAccountCenterSignIn(back())).rejects.toMatchObject({ code: 'common.errUnavailable' });
    expect(server.asked).toEqual(['POST /auth/logout']);
    expect(sessionStorage.getItem(PKCE)).not.toBeNull();
    expect(replaced).not.toHaveBeenCalled();

    server.failing = {};
    expect(await finishAccountCenterSignIn(back())).toMatchObject({ user: { id: 'new' } });
    expect(replaced).toHaveBeenCalled();
    expect(sessionStorage.getItem(PKCE)).toBeNull();
    expect([...server.live]).toEqual(['new']);
  });

  it('does not leave for CycleUni only to be refused on the way back', async () => {
    owe();
    server.online = false;
    await expect(goToAccountCenter('https://cycleuni.com/account/', null)).rejects.toMatchObject({ code: 'common.errUnavailable' });
    expect(assign).not.toHaveBeenCalled();
    server.online = true;
    await goToAccountCenter('https://cycleuni.com/account/', null);
    expect(assign).toHaveBeenCalledTimes(1);
    expect(owed()).toBe(false);
  });

  it('a password sign-in: the same, and refused when the sign-out fails', async () => {
    owe();
    server.online = false;
    const login = vi.fn(() => api('POST', '/auth/login', {}));
    await expect(signIn(login)).rejects.toMatchObject({ code: 'common.errUnavailable' });
    expect(login).not.toHaveBeenCalled();
    server.online = true;
    await signIn(login);
    expect([...server.live]).toEqual(['new']);
  });

  it('the last account was suspended, so its sign-out is refused: that does not lock everyone else out', async () => {
    owe();
    server.failing['POST /auth/logout'] = () => error(403, 'auth.errAccountDisabled');
    await expect(finishOwedSignOut()).rejects.toMatchObject({ code: 'auth.errAccountDisabled' });
    expect(owed()).toBe(true);
    await signIn(() => api('POST', '/auth/login', {}));
    expect(server.access).toBe('new');
    expect(owed()).toBe(false);
  });

  it('one that becomes owed while the sign-in is answered (another tab) does not end the new session', async () => {
    server.during = owe;
    await signIn(() => api('POST', '/auth/login', {}));
    expect(owed()).toBe(false);
  });

  it('a sign-in that fails keeps what became owed meanwhile', async () => {
    await expect(signIn(() => { owe(); return Promise.reject(new ApiError(401, 'auth.errInvalidCredentials')); })).rejects.toBeInstanceOf(ApiError);
    expect(owed()).toBe(true);
  });

  it('a retry started beside it waits its turn, and then has nothing to send', async () => {
    owe();
    await Promise.all([finishOwedSignOut(), signIn(() => api('POST', '/auth/login', {})), finishOwedSignOut()]);
    expect(server.asked).toEqual(['POST /auth/logout', 'POST /auth/login']);
    expect([...server.live]).toEqual(['new']);
  });
});

describe('the sign-in page', () => {
  it('says that a sign-out is not finished, sends it when the connection is back, and then says so no more', async () => {
    server.online = false;
    await signOut();
    server.asked = [];
    const said: boolean[] = [];
    watchOwedSignOut((o) => said.push(o));
    expect(said).toEqual([true]);
    await vi.waitFor(() => expect(said).toEqual([true, true]));
    server.online = true;
    window.dispatchEvent(new Event('online'));
    await vi.waitFor(() => expect(said.at(-1)).toBe(false));
    expect(server.live.size).toBe(0);
    expect(assign).not.toHaveBeenCalled();
  });

  it('asks nothing when nothing is owed', async () => {
    const said: boolean[] = [];
    watchOwedSignOut((o) => said.push(o));
    window.dispatchEvent(new Event('online'));
    await new Promise((r) => setTimeout(r));
    expect(new Set(said)).toEqual(new Set([false]));
    expect(server.asked).toEqual([]);
  });
});

describe("the App's flag", () => {
  const read = (path: string) => readFileSync(`../app/lib/${path}`, 'utf8');

  it("is the console's: same key, same value", () => {
    const session = read('core/auth/session.dart');
    const store = read('core/storage/local_store.dart');
    const name = /const _signOutOwedKey = StoreKey\.global\('(\w+)'\);/.exec(session)?.[1];
    const version = /const StoreKey\.global\(this\.name, \{this\.version = (\d+)/.exec(store)?.[1];
    const template = /LocalScope\.global => '([^']+)'/.exec(store)?.[1];
    const physical = template?.replace('$version', version ?? '?').replace('$name', name ?? '?');
    // shared_preferences puts `flutter.` in front (unless told otherwise) and stores JSON.
    expect(`flutter.${physical}`).toBe(KEY);
    expect(SIGN_OUT_OWED_KEY).toBe(KEY);
    expect(session).toContain('_local.setBool(_signOutOwedKey, true)');
    expect(session).toContain('_local.getBool(_signOutOwedKey, fresh: true)');
  });

  it('keeps the prefix shared_preferences gives it', () => {
    const files = readdirSync('../app/lib', { recursive: true, encoding: 'utf8' }).filter((f) => f.endsWith('.dart'));
    expect(files.length).toBeGreaterThan(100);
    expect(files.filter((f) => /SharedPreferences\.setPrefix/.test(read(f)))).toEqual([]);
  });
});
