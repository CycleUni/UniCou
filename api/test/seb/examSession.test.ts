/**
 * The session a Safe Exam Browser / Take a Test sign-in code starts (docs/05-seb-api.md §4.1–§4.3): it is for that one
 * exam, its course and the student only, ends with the student's time on the exam, and never becomes an ordinary
 * session. The codes behind it are short-lived, single-use, and a newer one retires older ones.
 */
import { afterEach, describe, expect, it, vi } from 'vitest';
import { d1 } from '../pg';
import { API, call, errCode, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, liveCourse, playQuestion, uploadFile, type LiveCourse, type Question } from '../helpers/live';
import { readSebFile } from '../../src/services/seb/file';
import { configKeyOf, requestHash } from '../../src/services/seb/keys';
import { POLICY } from '../../src/lib/policy';
import { examScopeAllows } from '../../src/services/seb/examScope';
import { shortCodeFrom } from '../../src/services/seb/login';

const ITEMS = [{ type: 'single', prompt: 'Capital?', points: 1, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] }];

interface Ctx {
  lc: LiveCourse;
  aid: string;
  student: Record<string, string>;
}

async function exam(lc: LiveCourse, extra: Record<string, unknown> = {}): Promise<string> {
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Midterm', items: ITEMS, ...extra },
    headers: lc.staffHeaders,
  });
  return (await res.json<{ id: string }>()).id;
}

async function setup(settings: Record<string, unknown> = { mode: 'required' }, extra: Record<string, unknown> = {}): Promise<Ctx> {
  const lc = await liveCourse(2);
  const aid = await exam(lc, extra);
  await playQuestion(lc, { id: aid } as Question);
  expect((await call('PUT', `/activities/${aid}/seb/settings`, { body: settings, headers: lc.staffHeaders })).status).toBe(200);
  return { lc, aid, student: await bearer(lc.students[0] as { id: string }) };
}

async function launch(x: Ctx) {
  const l = await (await call('POST', `/activities/${x.aid}/seb/launch`, { headers: x.student })).json<{ download_url: string }>();
  const file = await call('GET', `/seb/config/${l.download_url.split('/').pop() as string}`, { browser: false });
  const { settings } = await readSebFile(new Uint8Array(await file.arrayBuffer()));
  return { code: new URL(settings.startURL as string).searchParams.get('exam_login') as string, key: await configKeyOf(settings) };
}

const exchange = (code: string, client = 'native') => call('POST', '/seb/login', { body: { code, client } });

interface Session {
  access_token: string;
  refresh_token: string;
  access_expires_at: number;
  user: { id: string; exam_session?: { activity_id: string; course_id: string; ends_at: number } };
}

async function signIn(x: Ctx): Promise<{ s: Session; h: Record<string, string>; key: string }> {
  const { code, key } = await launch(x);
  const res = await exchange(code);
  expect(res.status).toBe(200);
  const s = await res.json<Session>();
  return { s, h: { Authorization: `Bearer ${s.access_token}` }, key };
}

const withKey = async (x: Ctx, headers: Record<string, string>, key: string, path = '') => ({
  ...headers,
  'X-SafeExamBrowser-ConfigKeyHash': await requestHash(`${API}/api/v1/activities/${x.aid}${path}`, key),
});

const refresh = (token: string) => call('POST', '/auth/refresh', { body: { refresh_token: token } });

describe('the sign-in code', () => {
  it(`lives ${POLICY.SEB_LOGIN_TTL / 60_000} minutes`, async () => {
    const x = await setup();
    const { code } = await launch(x);
    advance(POLICY.SEB_LOGIN_TTL + 1_000);
    expect((await exchange(code)).status).toBe(401);

    const fresh = await launch(x);
    advance(POLICY.SEB_LOGIN_TTL - 10_000);
    expect((await exchange(fresh.code)).status).toBe(200);
  });

  it('counts its minutes from the file download, so waiting for the proctor password does not run it out', async () => {
    const x = await setup();
    const l = await (await call('POST', `/activities/${x.aid}/seb/launch`, { headers: x.student })).json<{ download_url: string }>();
    // The student opens the link, then waits a while before SEB downloads the file.
    advance(POLICY.SEB_LOGIN_TTL - 60_000);
    const file = await call('GET', `/seb/config/${l.download_url.split('/').pop() as string}`, { browser: false });
    const { settings } = await readSebFile(new Uint8Array(await file.arrayBuffer()));
    const code = new URL(settings.startURL as string).searchParams.get('exam_login') as string;
    advance(POLICY.SEB_LOGIN_TTL - 60_000);
    expect((await exchange(code)).status).toBe(200);
  });

  it('a newer launch retires the older unused code', async () => {
    const x = await setup();
    const first = await launch(x);
    const second = await launch(x);
    expect((await exchange(first.code)).status).toBe(401);
    expect((await exchange(second.code)).status).toBe(200);
  });

  it('works once even when it is sent twice at the same time', async () => {
    const x = await setup();
    const { code } = await launch(x);
    const statuses = (await Promise.all([exchange(code), exchange(code), exchange(code)])).map((r) => r.status).sort();
    expect(statuses).toEqual([200, 401, 401]);
  });
});

describe('the exam-only session', () => {
  it('says which exam it is for and opens the exam and its bootstrap', async () => {
    const x = await setup();
    const { s, h, key } = await signIn(x);
    expect(s.user.exam_session).toMatchObject({ activity_id: x.aid, course_id: x.lc.cid });
    const me = await (await call('GET', '/me', { headers: h })).json<Session['user']>();
    expect(me.exam_session).toMatchObject({ activity_id: x.aid, course_id: x.lc.cid });
    expect((await call('GET', `/activities/${x.aid}`, { headers: await withKey(x, h, key) })).status).toBe(200);
    expect((await call('GET', `/activities/${x.aid}/seb/status`, { headers: await withKey(x, h, key, '/seb/status') })).status).toBe(200);
    expect((await call('GET', `/courses/${x.lc.cid}`, { headers: h })).status).toBe(200);
    // The exam list is not this session's to read, so the course page brings none along either.
    const opened = await call('GET', `/courses/${x.lc.cid}?open=true&exams_since=0`, { headers: h });
    expect(opened.status).toBe(200);
    expect(await opened.json()).not.toHaveProperty('exams_today');
    expect((await call('GET', `/courses/${x.lc.cid}/live`, { headers: h })).status).toBe(200);
    expect((await call('POST', `/courses/${x.lc.cid}/live/ticket`, { headers: h })).status).toBe(200);
    // The exam monitor's one endpoint (this exam has no monitor on, so it answers 409, not the scope error).
    const ev = await call('POST', `/activities/${x.aid}/monitor-events`, {
      headers: h,
      body: { device_id: 'd', events: [{ id: 'o', kind: 'open', at: 1 }] },
    });
    expect(await errCode(ev)).not.toBe('auth.errExamSessionScope');
  });

  // The App saves the paper in progress every few seconds (SDD §22.70), in the exam browser too.
  it('saves and reads back the draft of its own exam', async () => {
    const x = await setup();
    const { h, key } = await signIn(x);
    const headers = await withKey(x, h, key, '/draft');
    expect((await call('PUT', `/activities/${x.aid}/draft`, { headers, body: { seq: 1, answers: [] } })).status).toBe(200);
    expect((await call('GET', `/activities/${x.aid}/draft`, { headers })).status).toBe(200);
  });

  it('refuses everything else with auth.errExamSessionScope', async () => {
    const x = await setup();
    const other = await exam(x.lc);
    const { h } = await signIn(x);
    for (const [method, path, body] of [
      ['GET', '/courses'],
      ['GET', '/me/home'],
      ['PATCH', '/me', { display_name: 'x' }],
      ['GET', `/activities/${other}`],
      ['GET', `/courses/${x.lc.cid}/announcements`],
      ['POST', `/activities/${x.aid}/seb/launch`],
      ['POST', `/activities/${x.aid}/seb/short-code`],
      ['POST', '/auth/reauth', { provider: 'password', password: 'x' }],
      ['POST', '/me/live/ticket'],
      // A student's own notes with answers (SDD §22.72).
      ['GET', '/me/question-sets'],
      ['GET', `/me/question-sets/${other}`],
      ['POST', '/me/question-sets/preview', { csv: 'type,prompt' }],
      ['POST', `/me/question-sets/${other}/share`, {}],
      ['POST', '/shared-question-sets/open', { token: 'x' }],
      ['POST', '/shared-question-sets/save', { token: 'x' }],
      ['POST', '/shared-question-sets/picture', { token: 'x', file_id: other }],
      ['POST', `/me/question-sets/${other}/items`, { items: [{ type: 'text', prompt: 'Q' }] }],
      ['DELETE', `/me/question-sets/${other}/items`, { item_ids: [other] }],
    ] as const) {
      const res = await call(method, path, { headers: h, ...(body === undefined ? {} : { body }) });
      expect([method, path, res.status]).toEqual([method, path, 403]);
      expect(await errCode(res)).toBe('auth.errExamSessionScope');
    }
  });

  it('neither stores nor loads pictures of question sets (SDD §22.95), and does not tell that somebody has one', async () => {
    const x = await setup();
    const { h } = await signIn(x);
    const upload = { purpose: 'set_media', content_type: 'image/png', size: 10 };
    expect(await errCode(await call('POST', '/uploads', { headers: h, body: upload }))).toBe('auth.errExamSessionScope');
    // Uploaded before the exam, outside it.
    const mine = async (who: Record<string, string>) => {
      const { file_id } = await (await call('POST', '/uploads', { headers: who, body: upload })).json<{ file_id: string }>();
      await d1.prepare(`UPDATE files SET status = 'committed', committed_at = 1 WHERE id = ?`).bind(file_id).run();
      return file_id;
    };
    const own = await mine(x.student);
    const others = await mine(await bearer(x.lc.students[1] as { id: string }));
    const load = async (id: string) => {
      const res = await call('POST', `/uploads/${id}/download-url`, { headers: h });
      return [res.status, await errCode(res)];
    };
    expect(await load(own)).toEqual([403, 'auth.errExamSessionScope']);
    expect(await load(others)).toEqual([404, 'upload.errNotAvailable']);
    expect(await load(crypto.randomUUID())).toEqual([404, 'upload.errNotAvailable']);
  });

  it('signs out', async () => {
    const x = await setup();
    const { s, h } = await signIn(x);
    expect((await call('POST', '/auth/logout', { headers: h, body: { refresh_token: s.refresh_token } })).status).toBe(204);
    expect((await refresh(s.refresh_token)).status).toBe(401);
  });

  it('stays an exam-only session when it is refreshed', async () => {
    const x = await setup();
    const { s } = await signIn(x);
    advance(POLICY.ACCESS_TTL + 1_000);
    const res = await refresh(s.refresh_token);
    expect(res.status).toBe(200);
    const next = await res.json<Session>();
    expect(next.user.exam_session).toMatchObject({ activity_id: x.aid });
    const res2 = await call('GET', '/courses', { headers: { Authorization: `Bearer ${next.access_token}` } });
    expect(await errCode(res2)).toBe('auth.errExamSessionScope');
  });

  it('ends with the student’s time on the exam, plus a short grace', async () => {
    const x = await setup({ mode: 'required' }, { duration_sec: 600 });
    const { s } = await signIn(x);
    const ends = s.user.exam_session?.ends_at as number;
    expect(s.access_expires_at).toBeLessThanOrEqual(ends);
    // The exam's ten minutes plus the grace, not fourteen days.
    advance(9 * 60_000);
    const mid = await refresh(s.refresh_token);
    expect(mid.status).toBe(200);
    const m = await mid.json<Session>();
    expect(m.access_expires_at).toBeLessThanOrEqual(ends);
    advance(60_000 + POLICY.EXAM_SESSION_GRACE + POLICY.LIVE_SUBMIT_GRACE_MS + 1_000);
    const late = await refresh(m.refresh_token);
    expect(late.status).toBe(401);
    expect(await errCode(late)).toBe('auth.errExamSessionEnded');
  });

  it('a time extension granted after the last refresh still counts: only the access token stops at the old end', async () => {
    const x = await setup({ mode: 'required' }, { duration_sec: 600 });
    const { s } = await signIn(x);
    advance(9 * 60_000);
    const mid = await refresh(s.refresh_token);
    expect(mid.status).toBe(200);
    const m = await mid.json<Session>();
    const uid = (x.lc.students[0] as { id: string }).id;
    const ext = await call('PUT', `/activities/${x.aid}/windows/${uid}`, {
      body: { extra_sec: 600, reason: 'accommodation' },
      headers: x.lc.staffHeaders,
    });
    expect(ext.status).toBe(200);
    // Past the old end (and its grace), inside the new one.
    advance(60_000 + POLICY.EXAM_SESSION_GRACE + POLICY.LIVE_SUBMIT_GRACE_MS + 60_000);
    const after = await refresh(m.refresh_token);
    expect(after.status).toBe(200);
    const a = await after.json<Session>();
    expect(a.user.exam_session?.ends_at).toBeGreaterThan(m.user.exam_session?.ends_at as number);
    expect(a.access_expires_at).toBeLessThanOrEqual(a.user.exam_session?.ends_at as number);
    // Past the new end: over.
    advance(10 * 60_000);
    const late = await refresh(a.refresh_token);
    expect(late.status).toBe(401);
    expect(await errCode(late)).toBe('auth.errExamSessionEnded');
  });

  it('ends when the teacher closes the exam', async () => {
    const x = await setup();
    const { s } = await signIn(x);
    expect((await call('POST', `/activities/${x.aid}/close`, { headers: x.lc.staffHeaders, body: {} })).status).toBe(200);
    advance(POLICY.EXAM_SESSION_GRACE + 1_000);
    expect(await errCode(await refresh(s.refresh_token))).toBe('auth.errExamSessionEnded');
  });

  it(`never lasts longer than ${POLICY.EXAM_SESSION_MAX / 3_600_000} hours`, async () => {
    const x = await setup();
    let { s } = await signIn(x);
    expect(s.user.exam_session?.ends_at).toBeLessThanOrEqual(Date.now() + 366 * 24 * 3_600_000 + POLICY.EXAM_SESSION_MAX);
    for (let t = 0; t < POLICY.EXAM_SESSION_MAX - POLICY.ACCESS_TTL; t += POLICY.ACCESS_TTL) {
      advance(POLICY.ACCESS_TTL);
      const res = await refresh(s.refresh_token);
      expect(res.status).toBe(200);
      s = await res.json<Session>();
    }
    advance(POLICY.ACCESS_TTL + 1_000);
    expect(await errCode(await refresh(s.refresh_token))).toBe('auth.errExamSessionEnded');
  });
});

describe('the short code typed inside the exam browser', () => {
  const issue = async (x: Ctx) => {
    const res = await call('POST', `/activities/${x.aid}/seb/short-code`, { headers: x.student });
    expect(res.status).toBe(200);
    return res.json<{ code: string; expires_in: number }>();
  };
  const redeem = (aid: string, code: string, client = 'native') =>
    call('POST', '/seb/short-login', { body: { activity_id: aid, code, client } });

  it('signs the student into the exam-only session, once', async () => {
    const x = await setup();
    const { code, expires_in } = await issue(x);
    expect(code).toMatch(/^[A-Z2-9]{4}-[A-Z2-9]{4}$/);
    expect(expires_in).toBe(POLICY.SEB_LOGIN_TTL / 1000);
    const res = await redeem(x.aid, code.toLowerCase().replace('-', ' '));
    expect(res.status).toBe(200);
    const s = await res.json<Session>();
    expect(s.user.id).toBe(x.lc.students[0]?.id);
    expect(s.user.exam_session).toMatchObject({ activity_id: x.aid });
    expect(await errCode(await call('GET', '/courses', { headers: { Authorization: `Bearer ${s.access_token}` } }))).toBe(
      'auth.errExamSessionScope',
    );
    expect((await redeem(x.aid, code)).status).toBe(401);
  });

  it('is for that exam only and short-lived', async () => {
    const x = await setup();
    const other = await exam(x.lc);
    const a = await issue(x);
    expect((await redeem(other, a.code)).status).toBe(401);
    advance(POLICY.SEB_LOGIN_TTL + 1_000);
    expect((await redeem(x.aid, a.code)).status).toBe(401);
  });

  it('retires the student’s older codes, and a later launch retires it', async () => {
    const x = await setup();
    const { code } = await launch(x);
    const short = await issue(x);
    expect((await exchange(code)).status).toBe(401);
    await launch(x);
    expect((await redeem(x.aid, short.code)).status).toBe(401);
  });

  it('works when both keys must match, where the settings file can carry no code', async () => {
    const x = await setup({ mode: 'required', verify: 'both', bek: ['b'.repeat(64)] });
    expect((await launch(x)).code).toBeNull();
    const { code } = await issue(x);
    expect((await redeem(x.aid, code)).status).toBe(200);
  });

  it('draws each letter evenly: bytes past the last whole round of the alphabet are skipped', () => {
    // 31 letters: 248 = 8 × 31, so 248–255 would favour the first eight letters.
    expect(shortCodeFrom(new Uint8Array([255, 0, 248, 1, 2, 3, 4, 5, 6, 30]))).toBe('ABCDEFG9');
    expect(shortCodeFrom(new Uint8Array([0, 1, 2, 250]))).toBeNull();
  });

  afterEach(() => void vi.useRealTimers());

  it('wrong codes for one exam use up a budget; then even a right one waits', async () => {
    // The budget's window starts on the clock (every 10 minutes): hold the time, so that it cannot turn while the codes are tried.
    vi.useFakeTimers({ toFake: ['Date'] });
    const pass = { limit: () => Promise.resolve({ success: true }) };
    const names = ['UNICOU_API_READ_LIMIT', 'UNICOU_API_WRITE_LIMIT', 'UNICOU_API_USER_READ_LIMIT', 'UNICOU_API_USER_WRITE_LIMIT'];
    const env = testEnv({ ...Object.fromEntries(names.map((n) => [n, pass])), RATE_LIMIT_IN_TEST: '1' });
    const x = await setup();
    const { code } = await issue(x);
    const wrong = () => call('POST', '/seb/short-login', { body: { activity_id: x.aid, code: 'AAAA-AAAA', client: 'native' }, env });
    for (let i = 0; i < POLICY.SEB_SHORT_LOGIN_FAIL_LIMIT.limit - 1; i++) expect((await wrong()).status).toBe(401);
    expect([401, 429]).toContain((await wrong()).status);
    const right = await call('POST', '/seb/short-login', { body: { activity_id: x.aid, code, client: 'native' }, env });
    expect(right.status).toBe(429);
  });

  it('only for a student of an exam that uses SEB or Take a Test', async () => {
    const x = await setup({ mode: 'off' });
    expect((await call('POST', `/activities/${x.aid}/seb/short-code`, { headers: x.student })).status).toBe(409);
    expect((await call('POST', `/activities/${x.aid}/seb/short-code`, { headers: x.lc.staffHeaders })).status).toBe(403);
  });
});

describe('the entry page in an exam-only session', () => {
  it('reads what its own exam is, and no other exam', async () => {
    const x = await setup();
    const other = await exam(x.lc);
    const { h } = await signIn(x);
    // No SEB key: it says what the exam is, never a question.
    const res = await call('GET', `/activities/${x.aid}/exam-entry`, { headers: h });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ state: 'ready', title: 'Midterm', question_count: 1 });
    expect(await errCode(await call('GET', `/activities/${other}/exam-entry`, { headers: h }))).toBe('auth.errExamSessionScope');
  });
});

describe('exam-only session scope: calls added when the SEB branches met', () => {
  const scope = { activityId: '11111111-1111-4111-8111-111111111111', courseId: '22222222-2222-4222-8222-222222222222' };
  it('has no nonce route to fetch: a strict_nonce exam gets its token with each answer', () => {
    expect(examScopeAllows(scope, 'POST', `/activities/${scope.activityId}/seb/nonce`)).toBe(false);
  });
  it('reaches the course announcements only when the exam is open book', async () => {
    const closed = await setup();
    const c = await signIn(closed);
    expect((await call('GET', `/courses/${closed.lc.cid}/announcements`, { headers: c.h })).status).toBe(403);
    const open = await setup({ mode: 'required', options: { open_book: true } });
    const o = await signIn(open);
    expect((await call('GET', `/courses/${open.lc.cid}/announcements`, { headers: o.h })).status).toBe(200);
    expect((await call('GET', `/courses/${closed.lc.cid}/announcements`, { headers: o.h })).status).toBe(403);
  });

  it('asks for download URLs of its exam’s course’s files only', async () => {
    const x = await setup();
    const y = await setup();
    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48, 0x44, 0x52, 1, 2, 3, 4]);
    const pdf = (lc: LiveCourse) => uploadFile(lc, lc.teacher, 'announcement', png, 'image/png', 'a.png');
    const mine = await pdf(x.lc);
    const theirs = await pdf(y.lc);
    const { h } = await signIn(x);
    expect((await call('POST', `/uploads/${mine}/download-url`, { headers: h })).status).toBe(200);
    expect(await errCode(await call('POST', `/uploads/${theirs}/download-url`, { headers: h }))).toBe('auth.errExamSessionScope');
  });

  it('reads one announcement of the exam’s own course only, and only when the exam is open book', async () => {
    const post = async (lc: LiveCourse) =>
      (
        await (
          await call('POST', `/courses/${lc.cid}/announcements`, { headers: lc.staffHeaders, body: { title: 'Notes', body: 'x' } })
        ).json<{
          id: string;
        }>()
      ).id;
    const open = await setup({ mode: 'required', options: { open_book: true } });
    const mine = await post(open.lc);
    const closed = await setup();
    const theirs = await post(closed.lc);
    const o = await signIn(open);
    expect((await call('GET', `/announcements/${mine}`, { headers: o.h })).status).toBe(200);
    // Another course's: refused (not a member there, or not the exam's course).
    expect([403, 404]).toContain((await call('GET', `/announcements/${theirs}`, { headers: o.h })).status);
    // Marking it read is a write the exam session does not make.
    expect((await call('PUT', `/announcements/${mine}/read`, { headers: o.h })).status).toBe(403);
    const c = await signIn(closed);
    expect(await errCode(await call('GET', `/announcements/${theirs}`, { headers: c.h }))).toBe('auth.errExamSessionScope');
  });
});
