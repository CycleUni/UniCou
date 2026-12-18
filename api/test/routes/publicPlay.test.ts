import { d1 } from '../pg';
/** Public play: a question / quick question answered by code without signing in (off by default). */
import { afterEach, describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { turnstile } from '../helpers/outbound';
import { connectGuest, createQuestion, drainAlarms, liveCourse, opt, playQuestion, type LiveCourse, type Question } from '../helpers/live';

let restore: (() => void) | undefined;
afterEach(() => {
  restore?.();
  restore = undefined;
});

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
  const m = turnstile();
  restore = m.restore;
  return call('POST', '/public/join', { body: { code, turnstile_token: 't', ...extra } });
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
  it('join with Turnstile, read without the key, answer once, see the result after the reveal', async () => {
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

  it('rejoining with the guest token needs no Turnstile and keeps the same guest', async () => {
    const lc = await liveCourse(0);
    const { code } = await publicQuestion(lc);
    const first = await (await join(code)).json<{ guest_token: string; display_name: string }>();
    expect(first.display_name).toBe('訪客');
    restore?.();
    restore = undefined;
    const again = await call('POST', '/public/join', { body: { code, guest_token: first.guest_token } });
    expect(await again.json()).toMatchObject({ guest_token: first.guest_token });
  });

  it('wrong or switched-off codes, failed Turnstile and foreign tokens are refused', async () => {
    const lc = await liveCourse(0);
    const { q, code } = await publicQuestion(lc);
    expect(await errCode(await join('ZZZZZZ'))).toBe('public.errCodeInvalid');
    const m = turnstile(false);
    restore = m.restore;
    expect(await errCode(await call('POST', '/public/join', { body: { code, turnstile_token: 't' } }))).toBe('auth.errTurnstileFailed');
    restore();
    restore = undefined;
    expect((await call('POST', '/public/join', { body: { code } })).status).toBe(400);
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
    const post = (c: string) =>
      call('POST', '/public/join', { body: { code: c, turnstile_token: 't' }, headers: { 'CF-Connecting-IP': ip }, env: e });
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
    restore?.();
    restore = undefined;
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
    restore?.();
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
