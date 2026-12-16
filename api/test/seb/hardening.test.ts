/**
 * SEB hardening (docs/05-seb-api.md §2.5–§2.8): per-student keys, HEAD, pass records, the status endpoint's budget,
 * the one-time nonce and the classroom network allowlist.
 */
import { describe, expect, it } from 'vitest';
import { API, call, errCode, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { launchKey as studentKey } from '../helpers/seb';
import { advance, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';
import { UUID_RE } from '../../src/lib/ids';
import { POLICY } from '../../src/lib/policy';
import { readSebFile } from '../../src/services/seb/file';
import { configKeyOf, requestHash } from '../../src/services/seb/keys';
import { inAllowlist, isCidr } from '../../src/services/seb/network';

const ITEMS = [{ type: 'single', prompt: 'Capital?', points: 1, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] }];
const BEK = 'b'.repeat(64);
const BINDINGS = [
  'UNICOU_API_READ_LIMIT',
  'UNICOU_API_WRITE_LIMIT',
  'UNICOU_API_USER_READ_LIMIT',
  'UNICOU_API_USER_WRITE_LIMIT',
  'UNICOU_CACHE_BYPASS_LIMIT',
  'UNICOU_LIMIT_10_PER_MIN',
  'UNICOU_LIMIT_30_PER_MIN',
  'UNICOU_LIMIT_60_PER_MIN',
  'UNICOU_LIMIT_120_PER_MIN',
];
const SEB_UA = 'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Safari/537.36 SEB/3.7.1';

interface Ctx {
  lc: LiveCourse;
  aid: string;
  url: string;
  staff: Record<string, string>;
  student: Record<string, string>;
  other: Record<string, string>;
  ck: string;
}

async function setup(settings: Record<string, unknown> = { mode: 'required' }): Promise<Ctx> {
  const lc = await liveCourse(2);
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Midterm', items: ITEMS },
    headers: lc.staffHeaders,
  });
  const aid = (await res.json<{ id: string }>()).id;
  await playQuestion(lc, { id: aid } as Question);
  const put = await call('PUT', `/activities/${aid}/seb/settings`, { body: settings, headers: lc.staffHeaders });
  expect(put.status).toBe(200);
  return {
    lc,
    aid,
    url: `${API}/api/v1/activities/${aid}`,
    staff: lc.staffHeaders,
    student: await bearer(lc.students[0] as { id: string }),
    other: await bearer(lc.students[1] as { id: string }),
    ck: (await put.json<{ config_key: string }>()).config_key,
  };
}

const launchKey = (x: Ctx, headers = x.student) => studentKey(x.aid, headers);

const ckHeader = async (url: string, key: string) => ({ 'X-SafeExamBrowser-ConfigKeyHash': await requestHash(url, key) });
const reasonOf = async (res: Response) => (await res.clone().json<{ error: { reason?: string } }>()).error.reason;
const events = async (x: Ctx) =>
  (
    await (
      await call('GET', `/activities/${x.aid}/seb/events`, { headers: x.staff })
    ).json<{ results: { reason: string; user_agent: string | null }[] }>()
  ).results;
const get = (x: Ctx, headers: Record<string, string>, path = '') => call('GET', `/activities/${x.aid}${path}`, { headers });

/** An env in which the SEB budget's RateLimiter DO calls are counted. */
function countingEnv() {
  const pass = { limit: () => Promise.resolve({ success: true }) };
  const bindings = Object.fromEntries(BINDINGS.map((b) => [b, pass]));
  const real = testEnv().UNICOU_RATE_LIMITER;
  const names: string[] = [];
  const limiter = {
    idFromName: (n: string) => {
      names.push(n);
      return real.idFromName(n);
    },
    get: (id: DurableObjectId) => real.get(id),
  } as unknown as typeof real;
  const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1', UNICOU_RATE_LIMITER: limiter });
  return { env, sebCalls: () => names.filter((n) => n.startsWith('seb-check:')).length };
}

describe('per-student keys (item 3)', () => {
  it('a student passes only with the key of the file from their own latest launch, not the class-wide one', async () => {
    const x = await setup();
    const classWide = await get(x, { ...x.student, ...(await ckHeader(x.url, x.ck)) });
    expect(classWide.status).toBe(403);
    expect(await reasonOf(classWide)).toBe('seb.invalid');

    const first = await launchKey(x);
    expect(first.key).not.toBe(x.ck);
    expect((await get(x, { ...x.student, ...(await ckHeader(x.url, first.key)) })).status).toBe(200);
    // Another student's file is not this student's.
    expect((await get(x, { ...x.other, ...(await ckHeader(x.url, first.key)) })).status).toBe(403);

    // A newer launch retires the older file.
    const second = await launchKey(x);
    expect(second.key).not.toBe(first.key);
    expect((await get(x, { ...x.student, ...(await ckHeader(x.url, second.key)) })).status).toBe(200);
    expect((await get(x, { ...x.student, ...(await ckHeader(x.url, first.key)) })).status).toBe(403);
  });

  it('staff keep the class-wide file and key; students cannot download the class-wide file', async () => {
    const x = await setup();
    expect((await call('GET', `/activities/${x.aid}/seb/config`, { headers: x.student })).status).toBe(403);
    const file = await call('GET', `/activities/${x.aid}/seb/config`, { headers: x.staff });
    expect(file.status).toBe(200);
    expect(await configKeyOf((await readSebFile(new Uint8Array(await file.arrayBuffer()))).settings)).toBe(x.ck);
    const status = `${API}/api/v1/activities/${x.aid}/seb/status`;
    const s = await call('GET', `/activities/${x.aid}/seb/status`, { headers: { ...x.staff, ...(await ckHeader(status, x.ck)) } });
    expect(await s.json()).toMatchObject({ satisfied: true });
  });

  it('“either”: the student’s own Config Key or a Browser Exam Key', async () => {
    const x = await setup({ mode: 'required', verify: 'either', bek: [BEK] });
    expect((await get(x, { ...x.student, ...(await ckHeader(x.url, x.ck)) })).status).toBe(403);
    const { key } = await launchKey(x);
    expect((await get(x, { ...x.student, ...(await ckHeader(x.url, key)) })).status).toBe(200);
    expect((await get(x, { ...x.other, 'X-SafeExamBrowser-RequestHash': await requestHash(x.url, BEK) })).status).toBe(200);
  });

  it('“both”: the file stays class-wide (a Browser Exam Key is made from one file), so its key passes with the BEK', async () => {
    const x = await setup({ mode: 'required', verify: 'both', bek: [BEK] });
    const { key, start } = await launchKey(x);
    expect(key).toBe(x.ck);
    expect(start).not.toContain('exam_login');
    const bek = { 'X-SafeExamBrowser-RequestHash': await requestHash(x.url, BEK) };
    expect((await get(x, { ...x.student, ...bek, ...(await ckHeader(x.url, x.ck)) })).status).toBe(200);
    expect((await get(x, { ...x.student, ...bek })).status).toBe(403);
  });
});

describe('gate details (item 5)', () => {
  it('HEAD goes through the gate like GET', async () => {
    const x = await setup();
    expect((await call('HEAD', `/activities/${x.aid}`, { headers: x.student })).status).toBe(403);
    const { key } = await launchKey(x);
    expect((await call('HEAD', `/activities/${x.aid}`, { headers: { ...x.student, ...(await ckHeader(x.url, key)) } })).status).toBe(200);
  });

  it('a good key from a browser that does not say it is SEB is noted as suspicious; the first pass is recorded once', async () => {
    const x = await setup();
    const { key } = await launchKey(x);
    const h = await ckHeader(x.url, key);
    expect((await get(x, { ...x.student, ...h, 'User-Agent': SEB_UA })).status).toBe(200);
    expect((await get(x, { ...x.student, ...h, 'User-Agent': SEB_UA })).status).toBe(200);
    let ev = await events(x);
    expect(ev.map((e) => e.reason)).toEqual(['pass.config_key']);
    expect((await get(x, { ...x.student, ...h, 'User-Agent': 'Mozilla/5.0 Chrome/120.0' })).status).toBe(200);
    ev = await events(x);
    expect(ev.map((e) => e.reason).sort()).toEqual(['pass.config_key', 'seb.userAgent']);
  });

  it('the pass and the User-Agent note are one row each per student and exam, under a fixed id', async () => {
    const x = await setup();
    const { key } = await launchKey(x);
    const h = { ...x.student, ...(await ckHeader(x.url, key)), 'User-Agent': 'Mozilla/5.0 Chrome/120.0' };
    expect((await get(x, h)).status).toBe(200);
    const page = async () =>
      (
        await (
          await call('GET', `/activities/${x.aid}/seb/events`, { headers: x.staff })
        ).json<{ results: { id: string; reason: string }[] }>()
      ).results.map((e) => [e.id, e.reason] as const);
    const first = await page();
    advance(5 * 60_000);
    expect((await get(x, h)).status).toBe(200);
    const ev = await page();
    expect(ev.map(([, r]) => r).sort()).toEqual(['pass.config_key', 'seb.userAgent']);
    expect([...ev].sort()).toEqual([...first].sort());
    // The ids are UUIDs like every other row's: the list's cursor carries one.
    for (const [id] of ev) expect(id).toMatch(UUID_RE);
  });

  it('the list pages through the pass and User-Agent notes', async () => {
    const x = await setup();
    const { key } = await launchKey(x);
    expect((await get(x, { ...x.student, 'User-Agent': 'Mozilla/5.0 Chrome/120.0' })).status).toBe(403);
    expect((await get(x, { ...x.student, ...(await ckHeader(x.url, key)), 'User-Agent': 'Mozilla/5.0 Chrome/120.0' })).status).toBe(200);
    const seen: string[] = [];
    let cursor: string | null = null;
    for (let i = 0; i < 5; i++) {
      const res = await call('GET', `/activities/${x.aid}/seb/events?limit=1${cursor === null ? '' : `&cursor=${cursor}`}`, {
        headers: x.staff,
      });
      expect(res.status).toBe(200);
      const body = await res.json<{ results: { reason: string }[]; next_cursor: string | null }>();
      seen.push(...body.results.map((e) => e.reason));
      cursor = body.next_cursor;
      if (cursor === null) break;
    }
    expect(seen.sort()).toEqual(['pass.config_key', 'seb.required', 'seb.userAgent']);
  });

  it('records the way in: Browser Exam Key and Take a Test', async () => {
    const x = await setup({ mode: 'required', verify: 'browser_exam_key', bek: [BEK], take_a_test: { mode: 'required' } });
    expect(
      (await get(x, { ...x.student, 'X-SafeExamBrowser-RequestHash': await requestHash(x.url, BEK), 'User-Agent': SEB_UA })).status,
    ).toBe(200);
    expect((await get(x, { ...x.other, 'X-UniCou-Tat': 'secure' })).status).toBe(200);
    expect((await events(x)).map((e) => e.reason).sort()).toEqual(['pass.browser_exam_key', 'pass.take_a_test']);
  });

  it('Take a Test in record mode does not satisfy a SEB requirement', async () => {
    const x = await setup({ mode: 'required', take_a_test: { mode: 'record' } });
    const res = await get(x, { ...x.student, 'X-UniCou-Tat': 'secure' });
    expect(res.status).toBe(403);
    expect(await reasonOf(res)).toBe('seb.required');
    const s = await call('GET', `/activities/${x.aid}/seb/status`, { headers: { ...x.student, 'X-UniCou-Tat': 'secure' } });
    expect(await s.json()).toMatchObject({ satisfied: false });
  });

  it('status logs a failed check like a protected request does', async () => {
    const x = await setup();
    const status = `${API}/api/v1/activities/${x.aid}/seb/status`;
    const s = await call('GET', `/activities/${x.aid}/seb/status`, {
      headers: { ...x.student, ...(await ckHeader(status, 'c'.repeat(64))) },
    });
    expect(await s.json()).toMatchObject({ satisfied: false, reason: 'seb.invalid' });
    expect((await events(x)).map((e) => e.reason)).toEqual(['seb.invalid']);
  });

  it('wrong keys use up a budget shared by status and the protected routes', async () => {
    const x = await setup();
    const pass = { limit: () => Promise.resolve({ success: true }) };
    const bindings = Object.fromEntries(BINDINGS.map((b) => [b, pass]));
    const env = testEnv({ ...bindings, RATE_LIMIT_IN_TEST: '1' });
    const status = `${API}/api/v1/activities/${x.aid}/seb/status`;
    const bad = await ckHeader(status, 'c'.repeat(64));
    let last = 0;
    for (let i = 0; i <= POLICY.SEB_CHECK_FAIL_LIMIT.limit; i++)
      last = (await call('GET', `/activities/${x.aid}/seb/status`, { headers: { ...x.student, ...bad }, env })).status;
    expect(last).toBe(429);
    const res = await call('GET', `/activities/${x.aid}`, { headers: { ...x.student, ...(await ckHeader(x.url, 'c'.repeat(64))) }, env });
    expect(res.status).toBe(429);
    expect(await errCode(res)).toBe('common.errThrottled');
    // A request with no keys at all (an ordinary browser) does not count and is not throttled.
    expect((await call('GET', `/activities/${x.aid}/seb/status`, { headers: x.student, env })).status).toBe(200);
  });

  it('a good key never touches the budget', async () => {
    const x = await setup();
    const { key } = await launchKey(x);
    const { env, sebCalls } = countingEnv();
    expect((await call('GET', `/activities/${x.aid}`, { headers: { ...x.student, ...(await ckHeader(x.url, key)) }, env })).status).toBe(
      200,
    );
    expect(sebCalls()).toBe(0);
  });

  it('record mode never throttles, however many wrong keys', async () => {
    const x = await setup({ mode: 'record' });
    const { env } = countingEnv();
    const bad = await ckHeader(x.url, 'c'.repeat(64));
    for (let i = 0; i <= POLICY.SEB_CHECK_FAIL_LIMIT.limit + 1; i++)
      expect((await call('GET', `/activities/${x.aid}`, { headers: { ...x.student, ...bad }, env })).status).toBe(200);
  });

  it('a student who relaunches with a good key gets in after earlier wrong keys', async () => {
    const x = await setup();
    const { env } = countingEnv();
    const bad = await ckHeader(x.url, 'c'.repeat(64));
    let last = 0;
    for (let i = 0; i <= POLICY.SEB_CHECK_FAIL_LIMIT.limit; i++)
      last = (await call('GET', `/activities/${x.aid}`, { headers: { ...x.student, ...bad }, env })).status;
    expect(last).toBe(429);
    const { key } = await launchKey(x);
    expect((await call('GET', `/activities/${x.aid}`, { headers: { ...x.student, ...(await ckHeader(x.url, key)) }, env })).status).toBe(
      200,
    );
  });
});

describe('short-lived nonce (item 8, strict_nonce)', () => {
  const H = 'X-UniCou-Seb-Nonce';
  const statusOf = (x: Ctx, headers = x.student) => call('GET', `/activities/${x.aid}/seb/status`, { headers });
  /** The token the status endpoint hands a student of a strict_nonce exam. */
  const nonce = async (x: Ctx, headers = x.student) => {
    const n = (await statusOf(x, headers)).headers.get(H);
    expect(n).toBeTruthy();
    return n as string;
  };
  const withNonce = async (x: Ctx, n: string, key: string, headers = x.student) =>
    call('GET', `/activities/${x.aid}?seb_nonce=${n}`, { headers: { ...headers, ...(await ckHeader(`${x.url}?seb_nonce=${n}`, key)) } });

  it('is off by default: no token is handed out and there is no route to fetch one', async () => {
    const x = await setup();
    expect((await statusOf(x)).headers.get(H)).toBeNull();
    expect((await call('POST', `/activities/${x.aid}/seb/nonce`, { headers: x.student })).status).toBe(404);
  });

  it('needs the current token inside the hashed URL, and each protected answer carries the next one', async () => {
    const x = await setup({ mode: 'required', strict_nonce: true });
    const { key } = await launchKey(x);
    const fixed = await get(x, { ...x.student, ...(await ckHeader(x.url, key)) });
    expect(fixed.status).toBe(403);
    expect(await reasonOf(fixed)).toBe('seb.nonce');
    // The refusal itself carries a token, so the App retries once with no extra request.
    const n = fixed.headers.get(H) as string;
    expect(n).toBeTruthy();
    const ok = await withNonce(x, n, key);
    expect(ok.status).toBe(200);
    expect(ok.headers.get(H)).toBeTruthy();
    // Within the same minute the token still works (the documented trade-off: no stored state, no one-time use).
    expect((await withNonce(x, n, key)).status).toBe(200);
  });

  it('runs out after about a minute: the current and the previous 30-second token only', async () => {
    const x = await setup({ mode: 'required', strict_nonce: true });
    const { key } = await launchKey(x);
    const n = await nonce(x);
    advance(30_000);
    expect((await withNonce(x, n, key)).status).toBe(200);
    advance(31_000);
    const late = await withNonce(x, n, key);
    expect(late.status).toBe(403);
    expect(await reasonOf(late)).toBe('seb.nonce');
  });

  it('an expired token of this student is refused quietly: the fresh one comes back, nothing is written', async () => {
    const x = await setup({ mode: 'required', strict_nonce: true });
    const { key } = await launchKey(x);
    const n = await nonce(x);
    const { env, sebCalls } = countingEnv();
    advance(61_000);
    const late = await call('GET', `/activities/${x.aid}?seb_nonce=${n}`, {
      headers: { ...x.student, ...(await ckHeader(`${x.url}?seb_nonce=${n}`, key)) },
      env,
    });
    expect(late.status).toBe(403);
    expect(await reasonOf(late)).toBe('seb.nonce');
    expect(late.headers.get(H)).toBeTruthy();
    // An idle student looks exactly like this, so it is neither recorded nor counted against the budget.
    expect((await events(x)).filter((e) => e.reason === 'seb.nonce')).toEqual([]);
    expect(sebCalls()).toBe(0);
    // A forged token (or none) still is.
    const forged = 'n1.zz.AAAAAAAAAAAAAAAAAAAAAAAA';
    const bad = await call('GET', `/activities/${x.aid}?seb_nonce=${forged}`, {
      headers: { ...x.student, ...(await ckHeader(`${x.url}?seb_nonce=${forged}`, key)) },
      env,
    });
    expect(await reasonOf(bad)).toBe('seb.nonce');
    expect((await events(x)).filter((e) => e.reason === 'seb.nonce')).toHaveLength(1);
    expect(sebCalls()).toBe(1);
  });

  it('a token in the URL but not under the hash does not count', async () => {
    const x = await setup({ mode: 'required', strict_nonce: true });
    const { key } = await launchKey(x);
    const n = await nonce(x);
    const res = await call('GET', `/activities/${x.aid}?seb_nonce=${n}`, { headers: { ...x.student, ...(await ckHeader(x.url, key)) } });
    expect(res.status).toBe(403);
  });

  it('works with the JavaScript API: the token in the page URL', async () => {
    const x = await setup({ mode: 'required', strict_nonce: true });
    const { key } = await launchKey(x);
    const n = await nonce(x);
    const page = `${API}/courses/${x.lc.cid}/exam/${x.aid}?seb_nonce=${n}`;
    const headers = { ...x.student, 'X-UniCou-Seb-Page': page, 'X-UniCou-Seb-Config-Key': await requestHash(page, key) };
    expect((await get(x, headers)).status).toBe(200);
  });

  it('is bound to the student and the exam', async () => {
    const x = await setup({ mode: 'required', strict_nonce: true });
    const { key } = await launchKey(x, x.other);
    const theirs = await nonce(x);
    expect((await withNonce(x, theirs, key, x.other)).status).toBe(403);
    const y = await setup({ mode: 'required', strict_nonce: true });
    const elsewhere = await nonce(y);
    expect((await withNonce(x, elsewhere, key, x.other)).status).toBe(403);
    expect((await withNonce(x, await nonce(x, x.other), key, x.other)).status).toBe(200);
  });

  it('costs no write: status checks the keys without a token and says the exam wants one', async () => {
    const x = await setup({ mode: 'required', strict_nonce: true });
    const { key } = await launchKey(x);
    const status = `${API}/api/v1/activities/${x.aid}/seb/status`;
    const s = await call('GET', `/activities/${x.aid}/seb/status`, { headers: { ...x.student, ...(await ckHeader(status, key)) } });
    expect(await s.json()).toMatchObject({ satisfied: true, strict_nonce: true });
  });
});

describe('classroom network allowlist', () => {
  it('parses IPv4 and IPv6 ranges', () => {
    for (const ok of ['10.0.0.0/8', '192.168.1.0/24', '203.0.113.7/32', '2001:db8::/32', '::1/128', 'fe80::/10'])
      expect(isCidr(ok)).toBe(true);
    for (const bad of ['10.0.0.0', '10.0.0.0/33', '300.0.0.0/8', '2001:db8::/129', 'abc', '10.0.0.0/8/1', ':::/1'])
      expect(isCidr(bad)).toBe(false);
    expect(inAllowlist('10.2.3.4', ['10.0.0.0/8'])).toBe(true);
    expect(inAllowlist('11.2.3.4', ['10.0.0.0/8'])).toBe(false);
    expect(inAllowlist('2001:db8:1::5', ['2001:db8::/32'])).toBe(true);
    expect(inAllowlist('2001:db9::5', ['2001:db8::/32'])).toBe(false);
    expect(inAllowlist('::ffff:10.1.1.1', ['10.0.0.0/8'])).toBe(true);
    expect(inAllowlist(undefined, ['10.0.0.0/8'])).toBe(false);
  });

  it('refuses a bad range when saving', async () => {
    const x = await setup();
    const res = await call('PUT', `/activities/${x.aid}/seb/settings`, {
      headers: x.staff,
      body: { mode: 'required', ip_allow: ['10.0.0.0/40'] },
    });
    expect(res.status).toBe(400);
    const ok = await call('PUT', `/activities/${x.aid}/seb/settings`, {
      headers: x.staff,
      body: { mode: 'required', ip_allow: [' 10.0.0.0/8 ', '2001:DB8::/32'] },
    });
    expect(await ok.json()).toMatchObject({ ip_allow: ['10.0.0.0/8', '2001:db8::/32'], strict_nonce: false });
  });

  it('refuses students outside it, records it without the address, and lets staff through', async () => {
    const x = await setup({ mode: 'required', ip_allow: ['10.0.0.0/8', '2001:db8::/32'] });
    const { key } = await launchKey(x);
    const h = { ...x.student, ...(await ckHeader(x.url, key)), 'User-Agent': SEB_UA };
    expect((await get(x, { ...h, 'CF-Connecting-IP': '10.9.8.7' })).status).toBe(200);
    expect((await get(x, { ...h, 'CF-Connecting-IP': '2001:db8::9' })).status).toBe(200);
    const out = await get(x, { ...h, 'CF-Connecting-IP': '198.51.100.23' });
    expect(out.status).toBe(403);
    expect(await reasonOf(out)).toBe('seb.network');
    expect(await out.text()).not.toContain('198.51.100.23');
    const ev = await events(x);
    expect(ev.map((e) => e.reason)).toContain('seb.network');
    expect(JSON.stringify(ev)).not.toContain('198.51.100.23');
    expect((await get(x, { ...x.staff, 'CF-Connecting-IP': '198.51.100.23' })).status).toBe(200);
  });
});
