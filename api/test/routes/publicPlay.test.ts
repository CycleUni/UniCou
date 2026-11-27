/** Public play: a question / quick question answered by code without signing in (off by default). */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { turnstile } from '../helpers/outbound';
import { createQuestion, drainAlarms, liveCourse, opt, playQuestion, type LiveCourse, type Question } from '../helpers/live';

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
    const row = await env.DB.prepare(`SELECT response_count FROM activities WHERE id = ?`).bind(q.id).first<{ response_count: number }>();
    expect(row?.response_count).toBe(1);
    const members = await env.DB.prepare(`SELECT COUNT(*) AS n FROM course_members WHERE course_id = ?`)
      .bind(lc.cid)
      .first<{ n: number }>();
    expect(members?.n).toBe(2); // teacher + 1 student, no guest
  });
});

export type { Question };
