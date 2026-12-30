import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';

const passSecondFactor = vi.fn();
vi.mock('../src/lib/passkeys', () => ({ passSecondFactor }));

const { api, apiDownload, ApiError, cachedGet, CACHE_TTL_MS, CHANGE_LIMIT_MS, config, forgetAll, onStaleSchool, READ_LIMIT_MS, remember, scoped, setSchool } = await import('../src/lib/api');

const json = (status: number, body: unknown, headers: Record<string, string> = {}) =>
  new Response(body === undefined ? null : JSON.stringify(body), { status, headers });
const fail = (status: number, code: string, extra: Record<string, unknown> = {}) => json(status, { error: { code, ...extra } });

let assign: ReturnType<typeof vi.fn>;
let fetchMock: ReturnType<typeof vi.fn>;

beforeEach(() => {
  assign = vi.fn();
  vi.stubGlobal('location', { assign, pathname: '/admin/reports/detail/', search: '?id=r1' });
  fetchMock = vi.fn();
  vi.stubGlobal('fetch', fetchMock);
  sessionStorage.clear();
  document.cookie = 'uc_session=; Max-Age=0';
  passSecondFactor.mockReset();
  setSchool(null);
});
afterEach(() => {
  vi.unstubAllGlobals();
  vi.useRealTimers();
});

const calls = () => fetchMock.mock.calls.map(([url, init]) => `${(init as RequestInit | undefined)?.method ?? 'GET'} ${String(url)}`);

describe('api(): answers and errors', () => {
  it('returns the JSON body, and undefined for 204', async () => {
    fetchMock.mockResolvedValueOnce(json(200, { a: 1 })).mockResolvedValueOnce(json(204, undefined));
    expect(await api('GET', '/x')).toEqual({ a: 1 });
    expect(await api('DELETE', '/x')).toBeUndefined();
  });

  it('sends the cookie session and a JSON body', async () => {
    fetchMock.mockResolvedValueOnce(json(200, {}));
    await api('POST', '/x', { n: 1 });
    const init = fetchMock.mock.calls[0]?.[1] as RequestInit;
    expect(init.credentials).toBe('include');
    expect(init.body).toBe('{"n":1}');
    expect(init.headers).toMatchObject({ 'Content-Type': 'application/json' });
  });

  it('turns a network failure into ApiError(0, common.errUnavailable)', async () => {
    fetchMock.mockRejectedValueOnce(new TypeError('offline'));
    await expect(api('GET', '/x')).rejects.toMatchObject({ status: 0, code: 'common.errUnavailable' });
  });

  it('turns an error body into ApiError with its code, extras and Retry-After', async () => {
    fetchMock.mockResolvedValueOnce(
      json(429, { error: { code: 'common.errThrottled', limit: 3 } }, { 'Retry-After': '7' }),
    );
    const e = await api('GET', '/x').catch((x: unknown) => x);
    expect(e).toBeInstanceOf(ApiError);
    expect(e).toMatchObject({ status: 429, code: 'common.errThrottled', retryAfter: 7, extra: { limit: 3 } });
  });

  it('a non-JSON error (a proxy page) is common.errInternal', async () => {
    fetchMock.mockResolvedValueOnce(new Response('<html>bad gateway</html>', { status: 502 }));
    await expect(api('GET', '/x')).rejects.toMatchObject({ status: 502, code: 'common.errInternal' });
  });
});

describe('api(): token expiry', () => {
  it('rotates once on auth.errTokenExpired and retries the call', async () => {
    fetchMock
      .mockResolvedValueOnce(fail(401, 'auth.errTokenExpired'))
      .mockResolvedValueOnce(json(204, undefined)) // POST /auth/refresh
      .mockResolvedValueOnce(json(200, { ok: true }));
    expect(await api('GET', '/me')).toEqual({ ok: true });
    expect(calls()).toEqual(['GET /api/v1/me', 'POST /api/v1/auth/refresh', 'GET /api/v1/me']);
  });

  it('also rotates on a plain 401 when the uc_session hint says this browser has a session', async () => {
    document.cookie = 'uc_session=1';
    fetchMock
      .mockResolvedValueOnce(fail(401, 'common.errUnauthorized'))
      .mockResolvedValueOnce(json(204, undefined))
      .mockResolvedValueOnce(json(200, { ok: true }));
    expect(await api('GET', '/me')).toEqual({ ok: true });
  });

  it('without the hint a plain 401 goes straight to sign-in', async () => {
    fetchMock.mockResolvedValueOnce(fail(401, 'common.errUnauthorized'));
    void api('GET', '/me');
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/'));
    expect(calls()).toEqual(['GET /api/v1/me']);
  });

  it('shares one refresh between calls that find their token expired together', async () => {
    let release: (r: Response) => void = () => undefined;
    fetchMock.mockImplementation((url: string, init?: RequestInit) => {
      if (url.endsWith('/auth/refresh')) return new Promise<Response>((r) => (release = r));
      // The first try of each call is expired; the retry succeeds.
      const retried = calls().filter((c) => c === `GET ${url}`).length > 1;
      return Promise.resolve(retried ? json(200, { path: url }) : fail(401, 'auth.errTokenExpired'));
    });
    const a = api('GET', '/a');
    const b = api('GET', '/b');
    await vi.waitFor(() => expect(calls().filter((c) => c.endsWith('/auth/refresh'))).toHaveLength(1));
    release(json(204, undefined));
    expect(await a).toEqual({ path: '/api/v1/a' });
    expect(await b).toEqual({ path: '/api/v1/b' });
    expect(calls().filter((c) => c.endsWith('/auth/refresh'))).toHaveLength(1);
  });

  it('retries only once: a second expiry goes to sign-in', async () => {
    fetchMock
      .mockResolvedValueOnce(fail(401, 'auth.errTokenExpired'))
      .mockResolvedValueOnce(json(204, undefined))
      .mockResolvedValueOnce(fail(401, 'auth.errTokenExpired'));
    void api('GET', '/me');
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/'));
    expect(calls().filter((c) => c.endsWith('/auth/refresh'))).toHaveLength(1);
  });

  it('a refresh refused (session gone) signs in again; one that fails by outage is a 503, not a sign-out', async () => {
    fetchMock.mockResolvedValueOnce(fail(401, 'auth.errTokenExpired')).mockResolvedValueOnce(fail(401, 'auth.errSessionRevoked'));
    void api('GET', '/me');
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/'));

    assign.mockClear();
    fetchMock.mockReset();
    fetchMock.mockResolvedValueOnce(fail(401, 'auth.errTokenExpired')).mockResolvedValueOnce(json(500, {}));
    await expect(api('GET', '/me')).rejects.toMatchObject({ status: 503, code: 'common.errUnavailable' });
    expect(assign).not.toHaveBeenCalled();
  });
});

describe('api(): second factor and redirects', () => {
  it('asks for the passkey once and retries when the admin API wants it', async () => {
    passSecondFactor.mockResolvedValue(true);
    fetchMock.mockResolvedValueOnce(fail(403, 'auth.errSecondFactorRequired')).mockResolvedValueOnce(json(200, { ok: 1 }));
    expect(await api('GET', '/admin/overview')).toEqual({ ok: 1 });
    expect(passSecondFactor).toHaveBeenCalledTimes(1);
  });

  it('a passkey step-up that is cancelled surfaces the original error', async () => {
    passSecondFactor.mockResolvedValue(false);
    fetchMock.mockResolvedValueOnce(fail(403, 'auth.errSecondFactorRequired'));
    await expect(api('GET', '/admin/overview')).rejects.toMatchObject({ code: 'auth.errSecondFactorRequired' });
  });

  it('does not ask twice: a second demand after the retry is an error', async () => {
    passSecondFactor.mockResolvedValue(true);
    fetchMock.mockImplementation(() => Promise.resolve(fail(403, 'auth.errSecondFactorRequired')));
    await expect(api('GET', '/admin/overview')).rejects.toMatchObject({ code: 'auth.errSecondFactorRequired' });
    expect(passSecondFactor).toHaveBeenCalledTimes(1);
  });

  it('with a shared account two-step verification happens on the account centre: redirect to sign-in with ?passkey=1', async () => {
    fetchMock.mockResolvedValueOnce(fail(403, 'auth.errSecondFactorRequired', { via: 'account_center' }));
    void api('GET', '/admin/overview');
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/?passkey=1&next=%2Fadmin%2Freports%2Fdetail%2F%3Fid%3Dr1'));
    expect(passSecondFactor).not.toHaveBeenCalled();
  });

  it('a sign-in refused for want of two-step verification is reported, not answered with a passkey prompt', async () => {
    fetchMock.mockResolvedValueOnce(fail(403, 'auth.errSecondFactorRequired'));
    await expect(api('POST', '/auth/google', {})).rejects.toMatchObject({ code: 'auth.errSecondFactorRequired' });
    expect(passSecondFactor).not.toHaveBeenCalled();
    expect(assign).not.toHaveBeenCalled();
  });

  it('enrolment required goes to the account page, unless already there', async () => {
    fetchMock.mockResolvedValueOnce(fail(403, 'auth.errSecondFactorEnrolRequired'));
    void api('GET', '/admin/overview');
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/account/?enrol=1'));

    assign.mockClear();
    vi.stubGlobal('location', { assign, pathname: '/account/', search: '' });
    fetchMock.mockResolvedValueOnce(fail(403, 'auth.errSecondFactorEnrolRequired'));
    await expect(api('GET', '/admin/overview')).rejects.toMatchObject({ code: 'auth.errSecondFactorEnrolRequired' });
    expect(assign).not.toHaveBeenCalled();
  });

  it('a recent sign-in required goes to ?reauth=1; sign-in endpoints never redirect to themselves', async () => {
    fetchMock.mockResolvedValueOnce(fail(401, 'auth.errRecentSignInRequired'));
    void api('POST', '/me/passkeys');
    await vi.waitFor(() => expect(assign).toHaveBeenCalledWith('/login/?reauth=1&next=%2Fadmin%2Freports%2Fdetail%2F%3Fid%3Dr1'));

    assign.mockClear();
    fetchMock.mockResolvedValueOnce(fail(401, 'auth.errInvalidCredentials'));
    await expect(api('POST', '/auth/login', {})).rejects.toMatchObject({ code: 'auth.errInvalidCredentials' });
    expect(assign).not.toHaveBeenCalled();
  });
});

describe('cachedGet and the GET cache', () => {
  it('answers from the cache inside the TTL and asks again after it', async () => {
    vi.useFakeTimers();
    fetchMock.mockImplementation(() => Promise.resolve(json(200, { n: fetchMock.mock.calls.length })));
    expect(await cachedGet('/me')).toEqual({ n: 1 });
    expect(await cachedGet('/me')).toEqual({ n: 1 });
    expect(fetchMock).toHaveBeenCalledTimes(1);
    vi.advanceTimersByTime(CACHE_TTL_MS + 1);
    expect(await cachedGet('/me')).toEqual({ n: 2 });
  });

  it('a successful write drops every cached GET; so does a 401/403', async () => {
    remember('/me', { id: 'a' });
    fetchMock.mockResolvedValueOnce(json(200, {}));
    await api('PATCH', '/me', {});
    expect(sessionStorage.length).toBe(0);

    remember('/me', { id: 'a' });
    fetchMock.mockResolvedValueOnce(fail(403, 'common.errForbidden'));
    await expect(api('GET', '/admin/x')).rejects.toBeInstanceOf(ApiError);
    expect(sessionStorage.length).toBe(0);
  });

  it('signing out clears it even when the request fails; forgetAll leaves other keys alone', async () => {
    sessionStorage.setItem('other', '1');
    remember('/me', { id: 'a' });
    fetchMock.mockRejectedValueOnce(new TypeError('offline'));
    await expect(api('POST', '/auth/logout')).rejects.toBeInstanceOf(ApiError);
    expect(sessionStorage.getItem('uc-admin-cache:/me')).toBeNull();
    remember('/x', 1);
    forgetAll();
    expect(sessionStorage.getItem('other')).toBe('1');
  });

  it('never stores a path that returns user lists or details', async () => {
    fetchMock.mockImplementation(() => Promise.resolve(json(200, { results: [{ email: 'a@b.c' }] })));
    for (const path of ['/admin/users?q=a', '/admin/users/u1', '/admin/teacher-applications', '/admin/audit']) {
      await cachedGet(path);
      remember(path, { results: [] });
    }
    expect(sessionStorage.length).toBe(0);
    expect(fetchMock).toHaveBeenCalledTimes(4);
    await cachedGet('/admin/users?q=a');
    expect(fetchMock).toHaveBeenCalledTimes(5); // asked again, no cache
  });

  it('works without storage (it just does not cache)', async () => {
    vi.spyOn(Storage.prototype, 'setItem').mockImplementation(() => {
      throw new Error('blocked');
    });
    fetchMock.mockResolvedValue(json(200, { v: 1 }));
    expect(await cachedGet('/me')).toEqual({ v: 1 });
  });
});

describe('the school of the page', () => {
  it('goes with every admin call that takes it', async () => {
    setSchool('s1');
    expect(scoped('/admin/users?q=a')).toBe('/admin/users?q=a&school_id=s1');
    expect(scoped('/admin/courses/c1')).toBe('/admin/courses/c1?school_id=s1');
    for (const path of ['/me', '/admin/me', '/admin/schools', '/admin/schools/s2/periods', '/admin/settings/periods', '/admin/reports?kind=user', '/admin/site-notice', '/admin/sso/discover']) {
      expect(scoped(path), path).toBe(path);
    }
    fetchMock.mockImplementation(() => Promise.resolve(json(200, {})));
    await api('PATCH', '/admin/users/u1', {});
    await apiDownload('/admin/trust-pack', 'a.zip').catch(() => undefined);
    expect(calls()).toEqual(['PATCH /api/v1/admin/users/u1?school_id=s1', 'GET /api/v1/admin/trust-pack?school_id=s1']);
  });

  it('keeps the counts of each school apart', async () => {
    fetchMock.mockImplementation(() => Promise.resolve(json(200, { n: fetchMock.mock.calls.length })));
    setSchool('s1');
    expect(await cachedGet('/admin/overview')).toEqual({ n: 1 });
    setSchool('s2');
    expect(await cachedGet('/admin/overview')).toEqual({ n: 2 });
    setSchool('s1');
    expect(await cachedGet('/admin/overview')).toEqual({ n: 1 });
  });

  it.each([
    [403, 'admin.errForbiddenTarget'],
    [400, 'admin.errSchoolRequired'],
  ])('asks whether the school is stale on %i %s, and stays an error when it is not', async (status, code) => {
    const stale = vi.fn().mockResolvedValueOnce(false).mockResolvedValueOnce(true);
    onStaleSchool(stale);
    fetchMock.mockImplementation(() => Promise.resolve(fail(status, code)));
    await expect(api('GET', '/admin/courses')).rejects.toMatchObject({ code });
    const answered = vi.fn();
    void api('GET', '/admin/courses').then(answered, answered);
    await vi.waitFor(() => expect(stale).toHaveBeenCalledTimes(2));
    await new Promise((r) => setTimeout(r));
    expect(answered).not.toHaveBeenCalled();
    onStaleSchool(async () => false);
  });
});

describe('the cached rights (GET /admin/me)', () => {
  const stored = () => sessionStorage.getItem('uc-admin-cache:/admin/me');

  it('are kept for a minute and never with a school', async () => {
    setSchool('s1');
    fetchMock.mockImplementation(() => Promise.resolve(json(200, { platform: false })));
    await cachedGet('/admin/me');
    await cachedGet('/admin/me');
    expect(fetchMock).toHaveBeenCalledTimes(1);
    expect(calls()).toEqual(['GET /api/v1/admin/me']);
    expect(stored()).not.toBeNull();
  });

  it.each([
    ['a 403', () => api('GET', '/admin/users'), () => fail(403, 'common.errForbidden')],
    ['a sign-out', () => api('POST', '/auth/logout'), () => json(204, undefined)],
    ['a sign-in', () => api('POST', '/auth/login', {}), () => json(200, {})],
    ['any change', () => api('PATCH', '/me', {}), () => json(200, {})],
  ])('are dropped by %s', async (_, call, answer) => {
    remember('/admin/me', { platform: true });
    fetchMock.mockImplementation(() => Promise.resolve(answer()));
    await call().catch(() => undefined);
    expect(stored()).toBeNull();
  });
});

describe('time limits: a server that accepts and never answers', () => {
  /** As the browser's fetch: only aborting ends it. */
  const noAnswer = (_: string, init?: RequestInit) =>
    new Promise<Response>((_resolve, reject) => init?.signal?.addEventListener('abort', () => reject(init.signal?.reason as Error)));
  /** The headers arrive, the body never ends. */
  const noBody = (status: number) => (_: string, init?: RequestInit) =>
    Promise.resolve(
      new Response(new ReadableStream({ start: (c) => init?.signal?.addEventListener('abort', () => c.error(init.signal?.reason)) }), { status }),
    );
  /** What became of [p], without waiting for it. */
  const watch = (p: Promise<unknown>) => {
    const seen: { value?: unknown; error?: unknown } = {};
    p.then((value) => (seen.value = value), (error: unknown) => (seen.error = error));
    return seen;
  };
  const unavailable = { status: 0, code: 'common.errUnavailable' };

  beforeEach(() => vi.useFakeTimers());

  it('are 30 s for reading and 120 s for changing', () => {
    expect([READ_LIMIT_MS, CHANGE_LIMIT_MS]).toEqual([30_000, 120_000]);
  });

  it.each([
    ['GET', '/x', 30_000],
    ['POST', '/auth/logout', 30_000],
    ['POST', '/x', 120_000],
    ['PUT', '/x', 120_000],
    ['PATCH', '/x', 120_000],
    ['DELETE', '/x', 120_000],
  ])('%s %s gives up after %i ms, as without a network, and is not sent again', async (method, path, limit) => {
    for (const answer of [noAnswer, noBody(200), noBody(500)]) {
      fetchMock.mockReset().mockImplementation(answer);
      const seen = watch(api(method, path));
      await vi.advanceTimersByTimeAsync(limit - 1);
      expect(seen).toEqual({});
      await vi.advanceTimersByTimeAsync(1);
      expect(seen.error).toBeInstanceOf(ApiError);
      expect(seen.error).toMatchObject(unavailable);
      expect(fetchMock).toHaveBeenCalledTimes(1);
    }
  });

  it('a 401 whose body never ends does not go to sign-in', async () => {
    document.cookie = 'uc_session=1';
    fetchMock.mockImplementation(noBody(401));
    const seen = watch(api('GET', '/me'));
    await vi.advanceTimersByTimeAsync(30_000);
    expect(seen.error).toMatchObject(unavailable);
    expect(calls()).toEqual(['GET /api/v1/me']);
    expect(assign).not.toHaveBeenCalled();
  });

  it('a refresh is an outage after 30 s, not the end of the session; the next call may refresh again', async () => {
    fetchMock.mockImplementation((url: string, init?: RequestInit) =>
      url.endsWith('/auth/refresh') ? noAnswer(url, init) : Promise.resolve(fail(401, 'auth.errTokenExpired')),
    );
    const seen = watch(api('POST', '/x'));
    await vi.advanceTimersByTimeAsync(30_000);
    expect(seen.error).toMatchObject({ status: 503, code: 'common.errUnavailable' });
    expect(calls()).toEqual(['POST /api/v1/x', 'POST /api/v1/auth/refresh']);
    expect(assign).not.toHaveBeenCalled();

    watch(api('GET', '/y'));
    await vi.advanceTimersByTimeAsync(0);
    expect(calls().slice(2)).toEqual(['GET /api/v1/y', 'POST /api/v1/auth/refresh']);
  });

  it('a change that got no answer may have been done: the cached GETs are dropped', async () => {
    remember('/admin/schools', { results: [] });
    fetchMock.mockImplementation(noAnswer);
    watch(api('PATCH', '/admin/schools/s1', {}));
    await vi.advanceTimersByTimeAsync(120_000);
    expect(sessionStorage.length).toBe(0);
  });

  it.each([['the headers', noAnswer], ['the file', noBody(200)]])('a download waits 120 s for %s', async (_, answer) => {
    fetchMock.mockImplementation(answer);
    const seen = watch(apiDownload('/admin/trust-pack', 'a.zip'));
    await vi.advanceTimersByTimeAsync(119_999);
    expect(seen).toEqual({});
    await vi.advanceTimersByTimeAsync(1);
    expect(seen.error).toMatchObject(unavailable);
  });

  it('GET /config gives up after 30 s', async () => {
    fetchMock.mockImplementation(noBody(200));
    const seen = watch(config());
    await vi.advanceTimersByTimeAsync(30_000);
    expect(seen.error).toMatchObject(unavailable);
  });

  it('an answer in time leaves no timer behind', async () => {
    fetchMock.mockResolvedValue(json(200, { a: 1 }));
    await api('GET', '/x');
    expect(vi.getTimerCount()).toBe(0);
  });
});

describe('every request has a limit', () => {
  it('only lib/api.ts calls fetch, once', () => {
    const sources = import.meta.glob(['../src/**/*.ts', '../src/**/*.astro'], { query: '?raw', import: 'default', eager: true }) as Record<string, string>;
    const found = Object.entries(sources).flatMap(([file, text]) => [...text.matchAll(/\bfetch\(/g)].map(() => file));
    expect(found).toEqual(['../src/lib/api.ts']);
  });
});
