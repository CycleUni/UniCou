import { d1 } from '../pg';
/** Public play: a question / quick question answered by code without signing in (off by default). */
import { env } from 'cloudflare:workers';
import { describe, expect, it, onTestFinished, vi } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { processExport } from '../../src/services/exports/exports';
import { myStats } from '../../src/services/stats/me';
import { folderStats, studentStats } from '../../src/services/stats/stats';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import {
  answer as memberAnswer,
  connectGuest,
  createQuestion,
  drainAlarms,
  liveCourse,
  opt,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';
import type { TestUser } from '../helpers/fixtures';

const setPublic = (lc: LiveCourse, id: string, enabled: boolean) =>
  call('PATCH', `/activities/${id}/public`, { body: { enabled }, headers: lc.staffHeaders });

async function publicQuestion(lc: LiveCourse) {
  const q = await createQuestion(lc);
  await playQuestion(lc, q);
  const res = await setPublic(lc, q.id, true);
  expect(res.status).toBe(200);
  const { public_code: code } = await res.json<{ public_code: string }>();
  return { q, code };
}

async function join(code: string, extra: Record<string, unknown> = {}) {
  return call('POST', '/public/join', { body: { code, ...extra } });
}

const guestCall = (method: string, path: string, token: string, body?: unknown) =>
  call(method, path, {
    ...(body === undefined ? {} : { body }),
    headers: { 'X-Guest-Token': token, ...(method === 'POST' ? { 'Idempotency-Key': crypto.randomUUID() } : {}) },
  });

describe('teacher switch', () => {
  it('off by default; on gives a 6-letter code shown to staff; off clears it', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    const before = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<Record<string, unknown>>();
    expect(before).toMatchObject({ public_enabled: false, public_code: null });
    const on = await (await setPublic(lc, q.id, true)).json<{ public_enabled: boolean; public_code: string }>();
    expect(on.public_enabled).toBe(true);
    expect(on.public_code).toMatch(/^[A-HJ-NP-Z2-9]{6}$/);
    // Idempotent: the same code while on.
    expect(await (await setPublic(lc, q.id, true)).json()).toEqual(on);
    const after = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json<Record<string, unknown>>();
    expect(after).toMatchObject({ public_enabled: true, public_code: on.public_code });
    expect(await (await setPublic(lc, q.id, false)).json()).toEqual({ public_enabled: false, public_code: null });
  });

  it('only individual question / quick activities without image items; staff only', async () => {
    const lc = await liveCourse(1);
    const img = await createQuestion(lc, {}, { type: 'image', options: [] });
    expect(await errCode(await setPublic(lc, img.id, true))).toBe('public.errNotAllowed');
    const q = await createQuestion(lc);
    const student = await call('PATCH', `/activities/${q.id}/public`, {
      body: { enabled: true },
      headers: await bearer(lc.students[0] ?? lc.teacher),
    });
    expect(student.status).toBe(403);
  });
});

describe('guests', () => {
  it('join, read without the key, answer once, see the result after the reveal', async () => {
    const lc = await liveCourse(1);
    const { q, code } = await publicQuestion(lc);
    const res = await join(code.toLowerCase(), { nickname: '小明' });
    expect(res.status).toBe(200);
    const j = await res.json<{ activity_id: string; guest_token: string; display_name: string }>();
    expect(j).toMatchObject({ activity_id: q.id, display_name: '小明' });

    const view = await (
      await guestCall('GET', `/public/activities/${q.id}`, j.guest_token)
    ).json<{
      activity: { items: { options: Record<string, unknown>[] }[]; revealed: boolean };
      mine: { results: unknown[] };
      stats: unknown;
    }>();
    expect(view.activity.items[0]?.options.every((o) => !('is_correct' in o))).toBe(true);
    expect(view.mine.results).toEqual([]);
    expect(view.stats).toBeNull();

    const ans = { item_id: q.items[0]?.id ?? '', answer: { options: [opt(q, 'A')] } };
    expect((await guestCall('POST', `/public/activities/${q.id}/responses`, j.guest_token, ans)).status).toBe(200);
    expect(await errCode(await guestCall('POST', `/public/activities/${q.id}/responses`, j.guest_token, ans))).toBe(
      'live.errAlreadyAnswered',
    );

    // Staff see the guest by nickname among the answers.
    const list = await (
      await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders })
    ).json<{
      results: { display_name?: string }[];
    }>();
    expect(list.results.map((r) => r.display_name)).toContain('小明');

    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    const after = await (
      await guestCall('GET', `/public/activities/${q.id}`, j.guest_token)
    ).json<{
      mine: { results: { is_correct?: boolean | null }[] };
      stats: { stats: { answered_count: number } } | null;
    }>();
    expect(after.mine.results).toHaveLength(1);
    expect(after.stats?.stats.answered_count).toBe(1);
  });

  it('rejoining with the guest token keeps the same guest', async () => {
    const lc = await liveCourse(0);
    const { code } = await publicQuestion(lc);
    const first = await (await join(code)).json<{ guest_token: string; display_name: string }>();
    expect(first.display_name).toBe('訪客');
    const again = await call('POST', '/public/join', { body: { code, guest_token: first.guest_token } });
    expect(await again.json()).toMatchObject({ guest_token: first.guest_token });
  });

  it('wrong or switched-off codes and foreign tokens are refused', async () => {
    const lc = await liveCourse(0);
    const { q, code } = await publicQuestion(lc);
    expect(await errCode(await join('ZZZZZZ'))).toBe('public.errCodeInvalid');
    const j = await (await join(code)).json<{ guest_token: string }>();
    expect(await errCode(await guestCall('GET', `/public/activities/${q.id}`, 'x'.repeat(43)))).toBe('public.errGuestInvalid');
    // Another public activity does not accept this guest.
    const other = await publicQuestion(lc);
    expect(await errCode(await guestCall('GET', `/public/activities/${other.q.id}`, j.guest_token))).toBe('public.errGuestInvalid');
    // Switched off: the code and the guest stop working.
    await setPublic(lc, q.id, false);
    expect(await errCode(await join(code))).toBe('public.errCodeInvalid');
    expect(await errCode(await guestCall('GET', `/public/activities/${q.id}`, j.guest_token))).toBe('public.errCodeInvalid');
  });

  it('wrong codes are counted per IP and the lookup stops after PUBLIC_CODE_FAIL_LIMIT', async () => {
    const lc = await liveCourse(0);
    const { code } = await publicQuestion(lc);
    const e = testEnv({ RATE_LIMIT_IN_TEST: '1' });
    const ip = `203.0.113.${Math.floor(Math.random() * 200) + 1}`;
    const post = (c: string) => call('POST', '/public/join', { body: { code: c }, headers: { 'CF-Connecting-IP': ip }, env: e });
    for (let i = 0; i < POLICY.PUBLIC_CODE_FAIL_LIMIT.limit; i++) expect(await errCode(await post('ZZZZZZ'))).toBe('public.errCodeInvalid');
    expect(await errCode(await post(code))).toBe('common.errThrottled'); // even the right code waits
  });

  it('a public activity takes at most PUBLIC_GUESTS_PER_ACTIVITY guests; a returning guest is not counted', async () => {
    const lc = await liveCourse(0);
    const { q, code } = await publicQuestion(lc);
    const first = await (await join(code)).json<{ guest_token: string }>();
    const t = Date.now();
    await d1
      .prepare(
        `WITH g AS (SELECT gen_random_uuid()::text AS id, i FROM generate_series(1, ?::int) AS i),
              u AS (INSERT INTO users (id, email, display_name, role, is_active, created_at, updated_at)
                    SELECT id, 'guest-' || id || '@guest.invalid', 'g', 'student', 1, ?, ? FROM g)
         INSERT INTO guests (id, activity_id, token_hash, created_at) SELECT id, ?, 'h' || id, ? FROM g`,
      )
      .bind(POLICY.PUBLIC_GUESTS_PER_ACTIVITY - 1, t, t, q.id, t)
      .run();
    expect(await errCode(await join(code))).toBe('common.errThrottled');
    const again = await call('POST', '/public/join', { body: { code, guest_token: first.guest_token } });
    expect(again.status).toBe(200);
  });

  it('guests count in the activity results but not as course members, users in admin, or course stats', async () => {
    const lc = await liveCourse(1);
    const { q, code } = await publicQuestion(lc);
    const j = await (await join(code)).json<{ guest_token: string }>();
    await guestCall('POST', `/public/activities/${q.id}/responses`, j.guest_token, {
      item_id: q.items[0]?.id ?? '',
      answer: { options: [opt(q, 'B')] },
    });
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const row = await d1.prepare(`SELECT response_count FROM activities WHERE id = ?`).bind(q.id).first<{ response_count: number }>();
    expect(row?.response_count).toBe(1);
    const members = await d1.prepare(`SELECT COUNT(*) AS n FROM course_members WHERE course_id = ?`).bind(lc.cid).first<{ n: number }>();
    expect(members?.n).toBe(2); // teacher + 1 student, no guest
    // Folder statistics count course members only: no answers yet, whatever the guest did.
    const folders = await (
      await call('GET', `/courses/${lc.cid}/stats/folders`, { headers: lc.staffHeaders })
    ).json<{ results: { responses: number }[] }>();
    expect(folders.results.reduce((n, f) => n + f.responses, 0)).toBe(0);
  });
});

export type { Question };

interface Joined {
  guest_token: string;
  display_name: string;
  activity_id: string;
}
const joined = async (code: string, extra: Record<string, unknown> = {}) => (await join(code, extra)).json<Joined>();

const answer = (q: Question, token: string, key: string) =>
  guestCall('POST', `/public/activities/${q.id}/responses`, token, { item_id: q.items[0]?.id ?? '', answer: { options: [opt(q, key)] } });

async function close(lc: LiveCourse, id: string) {
  expect((await call('POST', `/activities/${id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

async function claim(user: Parameters<typeof bearer>[0], ...tokens: string[]) {
  const res = await call('POST', '/me/guest-claims', { body: { guest_tokens: tokens }, headers: await bearer(user) });
  expect(res.status).toBe(200);
  return (await res.json<{ results: string[] }>()).results;
}

const rows = async (activityId: string) =>
  (
    await d1
      .prepare(`SELECT user_id, respondent_key, answer_json FROM responses WHERE activity_id = ? ORDER BY submitted_at, id`)
      .bind(activityId)
      .all<{ user_id: string; respondent_key: string; answer_json: string }>()
  ).results;

const counts = (activityId: string) =>
  d1
    .prepare(`SELECT response_count, submission_count FROM activities WHERE id = ?`)
    .bind(activityId)
    .first<{ response_count: number; submission_count: number }>();

const next = async (token: string) => call('GET', '/public/next', { headers: { 'X-Guest-Token': token } });

describe('nicknames are other people’s text', () => {
  it('control, bidirectional and zero-width characters are refused; an emoji with a joiner is not', async () => {
    const lc = await liveCourse(0);
    const { code } = await publicQuestion(lc);
    for (const nickname of ['a\nb', 'a\u0000', 'a\u202Eb', 'a\u200Bb', 'a\u2028b', '\uD800'])
      expect(await errCode(await join(code, { nickname }))).toBe('common.errValidation');
    expect((await join(code, { nickname: '👩\u200D🏫 王' })).status).toBe(200);
  });

  it('are not on the projector unless the question shows names', async () => {
    const lc = await liveCourse(0);
    const { q, code } = await publicQuestion(lc);
    await answer(q, (await joined(code, { nickname: '投影暱稱' })).guest_token, 'A');
    const projector = () => call('GET', `/activities/${q.id}/responses?view=projector`, { headers: lc.staffHeaders });
    expect(await (await projector()).text()).not.toContain('投影暱稱');
    await call('PATCH', `/activities/${q.id}/live`, { body: { show_names: true }, headers: lc.staffHeaders });
    expect(await (await projector()).text()).toContain('投影暱稱');
  });
});

describe('a guest token reaches guest routes only', () => {
  it('is no sign-in anywhere else', async () => {
    const lc = await liveCourse(0);
    const { q, code } = await publicQuestion(lc);
    const { guest_token: token } = await joined(code);
    const calls: [string, string][] = [
      ['GET', '/me'],
      ['GET', `/activities/${q.id}`],
      ['GET', `/activities/${q.id}/responses`],
      ['GET', `/activities/${q.id}/public`],
      ['GET', `/courses/${lc.cid}`],
      ['POST', '/me/guest-claims'],
    ];
    for (const [method, path] of calls)
      for (const headers of [{ 'X-Guest-Token': token }, { Authorization: `Bearer ${token}` }] as Record<string, string>[]) {
        const res = await call(method, path, { headers, ...(method === 'POST' ? { body: { guest_tokens: [token] } } : {}) });
        expect(res.status, `${method} ${path}`).toBe(401);
      }
  });
});

describe('the teacher’s count', () => {
  it('GET /activities/{aid}/public says whether guests are let in, the code and how many joined; staff only', async () => {
    const lc = await liveCourse(1);
    const { q, code } = await publicQuestion(lc);
    await join(code);
    await join(code);
    const get = (headers: Record<string, string>) => call('GET', `/activities/${q.id}/public`, { headers });
    expect(await (await get(lc.staffHeaders)).json()).toEqual({ public_enabled: true, public_code: code, guests: 2 });
    expect((await get(await bearer(lc.students[0] ?? lc.teacher))).status).toBe(403);
    await setPublic(lc, q.id, false);
    expect(await (await get(lc.staffHeaders)).json()).toEqual({ public_enabled: false, public_code: null, guests: 2 });
  });

  it('a question with a picture takes no guests (they could not download it)', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    await d1.prepare(`UPDATE activity_items SET media_file_id = ? WHERE activity_id = ?`).bind(crypto.randomUUID(), q.id).run();
    expect(await errCode(await setPublic(lc, q.id, true))).toBe('public.errNotAllowed');
  });
});

describe('GET /public/next', () => {
  it('names the newest open guest question of the same class, even once the joined one stopped taking guests', async () => {
    const lc = await liveCourse(0);
    const first = await publicQuestion(lc);
    const { guest_token: token } = await joined(first.code);
    expect(await (await next(token)).json()).toEqual({ next: null });
    // Another class, and an open question without the switch: neither is offered.
    const elsewhere = await liveCourse(0);
    await publicQuestion(elsewhere);
    const closedToGuests = await createQuestion(lc);
    await playQuestion(lc, closedToGuests);
    expect(await (await next(token)).json()).toEqual({ next: null });
    const second = await publicQuestion(lc);
    await setPublic(lc, first.q.id, false);
    expect(await (await next(token)).json()).toEqual({ next: { activity_id: second.q.id, code: second.code } });
    await close(lc, second.q.id);
    expect(await (await next(token)).json()).toEqual({ next: null });
    expect(await errCode(await next('x'.repeat(43)))).toBe('public.errGuestInvalid');
    // Past the retention the token says nothing any more.
    await d1
      .prepare(`UPDATE guests SET created_at = ? WHERE activity_id = ?`)
      .bind(Date.now() - POLICY.GUEST_RETENTION - 1000, first.q.id)
      .run();
    expect(await errCode(await next(token))).toBe('public.errGuestInvalid');
  });
});

describe('POST /me/guest-claims', () => {
  it('waits while the question runs, then moves exactly the answers of the token held, once', async () => {
    const lc = await liveCourse(2);
    const [me, other] = lc.students as [TestUser, TestUser];
    const { q, code } = await publicQuestion(lc);
    const mine = await joined(code, { nickname: '同名' });
    const theirs = await joined(code, { nickname: '同名' });
    await answer(q, mine.guest_token, 'A');
    await answer(q, theirs.guest_token, 'B');
    expect(await claim(me, mine.guest_token)).toEqual(['pending']);
    await close(lc, q.id);
    expect(await claim(me, mine.guest_token, 'x'.repeat(43))).toEqual(['claimed', 'gone']);
    const after = await rows(q.id);
    expect(after.map((r) => r.user_id)).toContain(me.id);
    // The other guest of the same nickname is untouched.
    expect(after.filter((r) => r.user_id === me.id)).toHaveLength(1);
    expect(after.filter((r) => r.respondent_key === `u:${me.id}`)).toHaveLength(1);
    expect(await counts(q.id)).toEqual({ response_count: 2, submission_count: 2 });
    // The guest is gone: the token claims and reads nothing more, for anyone.
    expect(await claim(other, mine.guest_token)).toEqual(['gone']);
    expect(await errCode(await guestCall('GET', `/public/activities/${q.id}`, mine.guest_token))).toBe('public.errGuestInvalid');
    const left = await d1
      .prepare(`SELECT COUNT(*) AS n FROM users WHERE email LIKE 'guest-%' AND id = ?`)
      .bind(me.id)
      .first<{ n: number }>();
    expect(left?.n).toBe(0);
  });

  it('keeps the account’s own answer, and the counts follow', async () => {
    const lc = await liveCourse(1);
    const [me] = lc.students as [TestUser];
    const { q, code } = await publicQuestion(lc);
    const guest = await joined(code);
    await answer(q, guest.guest_token, 'B');
    const own = await call('POST', `/activities/${q.id}/responses`, {
      body: { item_id: q.items[0]?.id ?? '', answer: { options: [opt(q, 'A')] } },
      headers: { ...(await bearer(me)), 'Idempotency-Key': crypto.randomUUID() },
    });
    expect(own.status).toBe(200);
    await close(lc, q.id);
    expect(await claim(me, guest.guest_token)).toEqual(['claimed']);
    const after = await rows(q.id);
    expect(after).toHaveLength(1);
    expect(after[0]?.answer_json).toContain(opt(q, 'A'));
    expect(await counts(q.id)).toEqual({ response_count: 1, submission_count: 1 });
  });

  it('of two guest answers to one question the first moves; two claims at once move it to one account', async () => {
    const lc = await liveCourse(2);
    const [me, other] = lc.students as [TestUser, TestUser];
    const { q, code } = await publicQuestion(lc);
    const a = await joined(code);
    const b = await joined(code);
    await answer(q, a.guest_token, 'A');
    await answer(q, b.guest_token, 'B');
    await close(lc, q.id);
    expect(await claim(me, a.guest_token, b.guest_token)).toEqual(['claimed', 'claimed']);
    expect((await rows(q.id)).map((r) => r.user_id)).toEqual([me.id]);
    expect(await counts(q.id)).toEqual({ response_count: 1, submission_count: 1 });

    const second = await publicQuestion(lc);
    const g = await joined(second.code);
    await answer(second.q, g.guest_token, 'A');
    await close(lc, second.q.id);
    const both = await Promise.all([claim(me, g.guest_token), claim(other, g.guest_token)]);
    expect(both.flat().sort()).toEqual(['claimed', 'gone']);
    expect(await rows(second.q.id)).toHaveLength(1);
    expect(await counts(second.q.id)).toEqual({ response_count: 1, submission_count: 1 });
  });

  it('moves nothing to the class’s staff, nothing past the retention, and needs a sign-in', async () => {
    const lc = await liveCourse(1);
    const { q, code } = await publicQuestion(lc);
    const g = await joined(code);
    await answer(q, g.guest_token, 'A');
    await close(lc, q.id);
    expect(await claim(lc.teacher, g.guest_token)).toEqual(['staff']);
    await d1
      .prepare(`UPDATE guests SET created_at = ? WHERE activity_id = ?`)
      .bind(Date.now() - POLICY.GUEST_RETENTION - 1000, q.id)
      .run();
    expect(await claim((lc.students as [TestUser])[0], g.guest_token)).toEqual(['gone']);
    expect((await rows(q.id)).map((r) => r.user_id)).not.toContain((lc.students as [TestUser])[0].id);
    expect((await call('POST', '/me/guest-claims', { body: { guest_tokens: [g.guest_token] } })).status).toBe(401);
  });
});

describe('a hall behind one address', () => {
  it('300 new guests in a minute fit the per-question rate, the next waits', async () => {
    expect(POLICY.PUBLIC_GUESTS_PER_MINUTE.limit).toBe(POLICY.PUBLIC_JOIN_LIMIT.limit);
    const lc = await liveCourse(0);
    const { q, code } = await publicQuestion(lc);
    const e = testEnv({ RATE_LIMIT_IN_TEST: '1', UNICOU_LIMIT_300_PER_MIN: { limit: () => Promise.resolve({ success: true }) } });
    const stub = e.UNICOU_RATE_LIMITER.get(e.UNICOU_RATE_LIMITER.idFromName(`public-guests-minute:${q.id}`));
    // The window is the clock's minute: pinned, so a slow machine cannot cross into the next one midway.
    const { windowMs } = POLICY.PUBLIC_GUESTS_PER_MINUTE;
    vi.useFakeTimers({ toFake: ['Date'] });
    vi.setSystemTime(Math.ceil(Date.now() / windowMs) * windowMs + 1000);
    onTestFinished(() => void vi.useRealTimers());
    for (let i = 0; i < POLICY.PUBLIC_GUESTS_PER_MINUTE.limit - 1; i++)
      await stub.hit(POLICY.PUBLIC_GUESTS_PER_MINUTE.limit, POLICY.PUBLIC_GUESTS_PER_MINUTE.windowMs, Date.now());
    const post = () => call('POST', '/public/join', { body: { code }, env: e });
    expect((await post()).status).toBe(200);
    expect(await errCode(await post())).toBe('common.errThrottled');
  });
});

describe('guest socket (no polling)', () => {
  it('hears only {activity_id} nudges for its own activity; never other activities, staff or course data', async () => {
    const lc = await liveCourse(1);
    const { q, code } = await publicQuestion(lc);
    const j = await (await join(code)).json<{ guest_token: string }>();
    const { res, socket } = await connectGuest(q.id, j.guest_token);
    expect(res.status).toBe(101);
    socket?.send('hello', {});
    const snap = await socket?.next('snapshot');
    expect(snap?.data).toEqual({ activity_id: q.id });

    // Another activity of the same course: nothing reaches the guest.
    const other = await createQuestion(lc);
    await playQuestion(lc, other);
    // Its own activity: revealing nudges it, with no payload beyond the id.
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
    const nudge = await socket?.next('activity.updated');
    expect(nudge?.data).toEqual({ activity_id: q.id });
    expect(socket?.messages.every((m) => (m.data as { activity_id?: string }).activity_id === q.id)).toBe(true);
    expect(
      socket?.messages.some(
        (m) =>
          m.type.startsWith('attendance.') ||
          (m.type === 'stats.update' && JSON.stringify(m.data) !== JSON.stringify({ activity_id: q.id })),
      ),
    ).toBe(false);

    // Not an online course member.
    const gid = (await d1.prepare(`SELECT id FROM guests WHERE activity_id = ?`).bind(q.id).first<{ id: string }>())?.id;
    const online = await lc.stub.onlineUsers();
    expect(online).toMatchObject({ ok: true });
    expect((online as { value: string[] }).value).not.toContain(gid);
  });

  it('tickets are per activity: a course ticket or another activity fails; switching public off closes it (4003)', async () => {
    const lc = await liveCourse(1);
    const { q, code } = await publicQuestion(lc);
    const j = await (await join(code)).json<{ guest_token: string }>();
    // A course ticket never opens a guest socket, a guest ticket never another activity.
    const course = await call('POST', `/courses/${lc.cid}/live/ticket`, { headers: lc.staffHeaders });
    const { ticket } = await course.json<{ ticket: string }>();
    const { openSocket } = await import('../helpers/live');
    expect(await errCode((await openSocket(`/public/activities/${q.id}/ws`, ticket)).res)).toBe('live.errTicketInvalid');
    const t = await (
      await call('POST', `/public/activities/${q.id}/ticket`, { headers: { 'X-Guest-Token': j.guest_token } })
    ).json<{ ticket: string }>();
    const other = await publicQuestion(lc);
    expect(await errCode((await openSocket(`/public/activities/${other.q.id}/ws`, t.ticket)).res)).toBe('live.errTicketInvalid');
    // And a guest ticket never opens the course channel.
    expect((await openSocket(`/courses/${lc.cid}/live/ws`, t.ticket)).res.status).not.toBe(101);

    const { socket } = await connectGuest(q.id, j.guest_token);
    socket?.send('hello', {});
    await socket?.next('snapshot');
    await setPublic(lc, q.id, false);
    expect((await socket?.closed)?.code).toBe(4003);
  });
});

describe('rate limits', () => {
  it('count per guest, not per IP (a classroom shares one NAT address)', async () => {
    const lc = await liveCourse(0);
    const { q, code } = await publicQuestion(lc);
    const a = await (await join(code)).json<{ guest_token: string }>();
    const b = await (await join(code)).json<{ guest_token: string }>();
    const keys: string[] = [];
    const limiter: RateLimit = {
      limit: ({ key }) => {
        keys.push(key);
        return Promise.resolve({ success: true });
      },
    };
    const env = testEnv({ RATE_LIMIT_IN_TEST: '1', UNICOU_API_READ_LIMIT: limiter, UNICOU_LIMIT_120_PER_MIN: limiter });
    const ip = { 'CF-Connecting-IP': '203.0.113.9' };
    for (const t of [a.guest_token, b.guest_token]) {
      const res = await call('GET', `/public/activities/${q.id}`, { env, headers: { ...ip, 'X-Guest-Token': t } });
      expect(res.status).toBe(200);
    }
    const perGuest = keys.filter((k) => k.startsWith('public-read:'));
    expect(perGuest).toHaveLength(2);
    expect(new Set(perGuest).size).toBe(2);
    expect(perGuest.every((k) => k.startsWith('public-read:u:'))).toBe(true);
  });
});

describe('an answer given as a guest counts in no statistic or grade (SDD §22.115)', () => {
  const get = async <T>(path: string, headers: Record<string, string>) => {
    const res = await call('GET', path, { headers });
    expect(res.status, path).toBe(200);
    return res.json<T>();
  };

  async function exportText(lc: LiveCourse, kind: string) {
    const testing = testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue });
    const created = await call('POST', `/courses/${lc.cid}/exports`, { body: { kind }, headers: lc.staffHeaders, env: testing });
    const job = await created.json<{ id: string }>();
    expect(await processExport(env, job.id, 1)).toBe('done');
    return (await call('GET', `/exports/${job.id}/download`, { headers: lc.staffHeaders })).text();
  }

  /** What the class’s figures say of the one student. */
  async function figures(lc: LiveCourse, me: TestUser, activityId: string) {
    // The services, past the edge cache of the routes.
    const students = await studentStats(env, lc.cid, { limit: 50 });
    const folders = await folderStats(env, lc.cid);
    const grades = await get<{ results: { scores: { correct_rate: number | null }; total: number | null }[] }>(
      `/courses/${lc.cid}/grades`,
      lc.staffHeaders,
    );
    const analysis = await get<{ items: { answered_count: number }[] }>(`/activities/${activityId}/item-analysis`, lc.staffHeaders);
    return {
      student: students.results.map((r) => ({ answered: r.answered, correct: r.correct, rate: r.correct_rate })),
      folders: folders.results.map((f) => ({ answer_rate: f.answer_rate, correct_rate: f.correct_rate })),
      own: await myStats(env, lc.cid, me.id),
      grade: grades.results.map((r) => ({ correct_rate: r.scores.correct_rate, total: r.total })),
      warning: (await get<{ results: unknown[] }>(`/courses/${lc.cid}/early-warning`, lc.staffHeaders)).results,
      analysed: analysis.items.map((i) => i.answered_count),
    };
  }

  it('four guests answer every option and the member claims the right one: nothing counts, the answer stays theirs', async () => {
    const lc = await liveCourse(1);
    const [me] = lc.students as [TestUser];
    const { q, code } = await publicQuestion(lc);
    const tokens: string[] = [];
    for (const label of ['A', 'B', 'C', 'D']) {
      const guest = await joined(code);
      await answer(q, guest.guest_token, label);
      tokens.push(guest.guest_token);
    }
    await close(lc, q.id);
    expect((await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders })).status).toBe(200);
    const before = await figures(lc, me, q.id);
    const exportsBefore = [await exportText(lc, 'grade_summary'), await exportText(lc, 'weighted_grades')];

    expect(await claim(me, tokens[1] as string)).toEqual(['claimed']);

    const after = await figures(lc, me, q.id);
    expect(after).toEqual(before);
    expect(after.student).toEqual([{ answered: 0, correct: 0, rate: null }]);
    expect(after.grade[0]?.correct_rate).toBeNull();
    expect(after.analysed).toEqual([0]);
    expect([await exportText(lc, 'grade_summary'), await exportText(lc, 'weighted_grades')]).toEqual(exportsBefore);
    const mine = await get<{ results: { is_correct: boolean | null }[] }>(`/activities/${q.id}/my-response`, await bearer(me));
    expect(mine.results.map((r) => r.is_correct)).toEqual([true]);

    // The same question answered normally, in the next one, counts as ever.
    const next = await createQuestion(lc);
    await playQuestion(lc, next);
    expect((await memberAnswer(me, next, { options: [opt(next, 'B')] })).status).toBe(200);
    await close(lc, next.id);
    expect((await call('PATCH', `/activities/${next.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders })).status).toBe(200);
    const counted = await figures(lc, me, next.id);
    expect(counted.student).toEqual([{ answered: 1, correct: 1, rate: 1 }]);
    expect(counted.grade[0]?.correct_rate).toBe(1);
    expect(counted.analysed).toEqual([1]);
  });

  it('a claimed answer keeps the mark when the question reopens for a second vote; a new run starts without it', async () => {
    const lc = await liveCourse(1);
    const [me] = lc.students as [TestUser];
    const { q, code } = await publicQuestion(lc);
    const guest = await joined(code);
    await answer(q, guest.guest_token, 'B');
    await close(lc, q.id);
    expect(await claim(me, guest.guest_token)).toEqual(['claimed']);
    const post = (path: string, body?: unknown) =>
      call('POST', `/activities/${q.id}/${path}`, { headers: lc.staffHeaders, ...(body === undefined ? {} : { body }) });
    expect((await post('open')).status).toBe(200);
    // Marks every answer anew, whoever sent it.
    expect((await post('rounds', { action: 'discuss', discussion_sec: 30 })).status).toBe(200);
    await close(lc, q.id);
    const kept = (await rows(q.id)).map((r) => r.user_id);
    expect(kept).toEqual([me.id]);
    expect((await studentStats(env, lc.cid, { limit: 50 })).results.map((r) => r.answered)).toEqual([0]);

    expect((await post('reset')).status).toBe(200);
    await playQuestion(lc, q);
    expect((await memberAnswer(me, q, { options: [opt(q, 'B')] })).status).toBe(200);
    await close(lc, q.id);
    expect((await studentStats(env, lc.cid, { limit: 50 })).results.map((r) => r.answered)).toEqual([1]);
  });
});
