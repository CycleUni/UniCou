import { d1 } from '../pg';
/** Personal calendar subscription (C-FBK-03; SDD §22.29, migration 0006): /me/calendar-feed and /calendar/{token}.ics. */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it, vi } from 'vitest';
import type { Env } from '../../src/env';
import { sha256Hex } from '../../src/lib/crypto';
import { uuidv7 } from '../../src/lib/ids';
import { POLICY } from '../../src/lib/policy';
import { setClock } from '../../src/lib/time';
import { limiterStub } from '../../src/middleware/rateLimit';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

interface Feed {
  enabled: boolean;
  url: string | null;
  include_assignments: boolean;
  created_at: number | null;
  last_fetched_at: number | null;
}

// 2026-09-02 10:00 Asia/Taipei, first semester of 115.
const AT = Date.UTC(2026, 8, 2, 2, 0, 0);
let restore: (() => void) | null = null;
afterEach(() => {
  restore?.();
  restore = null;
  vi.restoreAllMocks();
});

const pathOf = (url: string) => new URL(url).pathname.replace('/api/v1', '');

async function setup() {
  restore = setClock(() => AT);
  const owner = await createUser({ role: 'teacher' });
  const student = await createUser();
  const cid = await createCourse(owner, { title: '微積分' });
  await addMember(cid, student, 'student', 1);
  const oh = await bearer(owner);
  const sh = await bearer(student);
  expect(
    (
      await call('PUT', `/courses/${cid}/meetings`, {
        headers: oh,
        body: { meetings: [{ weekday: 1, period_from: 0, period_to: 1, location: 'E301' }] },
      })
    ).status,
  ).toBe(200);
  await call('PUT', '/me/timetable', { headers: sh, body: { entries: [{ title: '社團', weekday: 3, period_from: 8, period_to: 8 }] } });
  return { owner, student, cid, oh, sh };
}

async function assignment(cid: string, by: string, title: string, status: string, dueAt: number | null) {
  await d1
    .prepare(
      `INSERT INTO assignments (id, course_id, title, status, due_at, created_by, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)`,
    )
    .bind(uuidv7(), cid, title, status, dueAt, by, AT, AT)
    .run();
}

describe('/me/calendar-feed', () => {
  it('is off until turned on; reset replaces the link; off makes it 404', async () => {
    const { sh } = await setup();
    const off = await (await call('GET', '/me/calendar-feed', { headers: sh })).json<Feed>();
    expect(off).toEqual({ enabled: false, url: null, include_assignments: false, created_at: null, last_fetched_at: null });
    expect(await errCode(await call('PATCH', '/me/calendar-feed', { headers: sh, body: { include_assignments: true } }))).toBe(
      'calendar.errFeedNotFound',
    );

    const on = await (await call('POST', '/me/calendar-feed', { headers: sh, body: {} })).json<Feed>();
    expect(on.enabled).toBe(true);
    expect(on.url).toMatch(/^http:\/\/localhost:8787\/api\/v1\/calendar\/[A-Za-z0-9_-]{43}\.ics$/);
    // Only the hash is stored: later reads say the feed is on but cannot show the link again.
    expect(await (await call('GET', '/me/calendar-feed', { headers: sh })).json<Feed>()).toMatchObject({ enabled: true, url: null });
    const stored = await d1.prepare(`SELECT token_hash FROM calendar_feeds`).all<{ token_hash: string }>();
    const token = /calendar\/([A-Za-z0-9_-]{43})\.ics/.exec(on.url ?? '')?.[1] ?? '';
    expect(stored.results.map((r) => r.token_hash)).toContain(await sha256Hex(token));
    expect(JSON.stringify(stored.results)).not.toContain(token);
    expect((await call('GET', pathOf(on.url ?? ''), { browser: false })).status).toBe(200);

    const reset = await (await call('POST', '/me/calendar-feed', { headers: sh, body: {} })).json<Feed>();
    expect(reset.url).not.toBe(on.url);
    expect(await errCode(await call('GET', pathOf(on.url ?? ''), { browser: false }))).toBe('calendar.errFeedNotFound');
    expect((await call('GET', pathOf(reset.url ?? ''), { browser: false })).status).toBe(200);

    expect((await call('DELETE', '/me/calendar-feed', { headers: sh })).status).toBe(204);
    expect((await call('GET', pathOf(reset.url ?? ''), { browser: false })).status).toBe(404);
    expect((await (await call('GET', '/me/calendar-feed', { headers: sh })).json<Feed>()).enabled).toBe(false);
  });

  it('a feed hashed by the migration (SHA-256 hex of the token, computed in SQL) is found by its old URL', async () => {
    const { sh, student } = await setup();
    const token = 'A'.repeat(43);
    await d1
      .prepare(
        `INSERT INTO calendar_feeds (user_id, token_hash, include_assignments, created_at, updated_at)
         VALUES (?, encode(sha256(convert_to(?, 'UTF8')), 'hex'), 0, ?, ?)`,
      )
      .bind(student.id, token, AT, AT)
      .run();
    expect((await call('GET', `/calendar/${token}.ics`, { browser: false })).status).toBe(200);
    expect(await sha256Hex(token)).toHaveLength(64);
    expect(await (await call('GET', '/me/calendar-feed', { headers: sh })).json<Feed>()).toMatchObject({ enabled: true, url: null });
  });

  it('serves the week as text/calendar with weekly rules, Asia/Taipei, cache headers and ETag', async () => {
    const { sh } = await setup();
    const { url } = await (await call('POST', '/me/calendar-feed', { headers: sh, body: {} })).json<Feed>();
    const res = await call('GET', pathOf(url ?? ''), { browser: false });
    expect(res.status).toBe(200);
    expect(res.headers.get('Content-Type')).toBe('text/calendar; charset=utf-8');
    expect(res.headers.get('Cache-Control')).toBe('private, max-age=900');
    expect(res.headers.get('X-Robots-Tag')).toContain('noindex');
    const body = await res.text();
    expect(body).toContain('X-WR-CALNAME:UniCou 課表');
    expect(body).toContain('SUMMARY:微積分');
    expect(body).toContain('DTSTART;TZID=Asia/Taipei:20260803T081000');
    expect(body).toContain('RRULE:FREQ=WEEKLY;UNTIL=20270131T155959Z');
    expect(body).toContain('LOCATION:E301');
    expect(body).toContain('SUMMARY:社團'); // a hand-added class
    expect(body).not.toContain('作業截止');
    // Nothing that identifies the account.
    expect(body).not.toMatch(/@example|student_no/);

    const etag = res.headers.get('ETag') ?? '';
    expect(etag).toMatch(/^".+"$/);
    const again = await call('GET', pathOf(url ?? ''), { browser: false, headers: { 'If-None-Match': etag } });
    expect(again.status).toBe(304);
    // Hours later the DTSTAMP differs but nothing else did: still 304.
    const later = setClock(() => AT + 2 * 3_600_000);
    try {
      const fresh = await call('GET', pathOf(url ?? ''), { browser: false });
      expect(await fresh.text()).not.toBe(body);
      expect(fresh.headers.get('ETag')).toBe(etag);
      expect((await call('GET', pathOf(url ?? ''), { browser: false, headers: { 'If-None-Match': etag } })).status).toBe(304);
    } finally {
      later();
    }

    const fetched = await (await call('GET', '/me/calendar-feed', { headers: sh })).json<Feed>();
    expect(fetched.last_fetched_at).toBe(AT + 2 * 3_600_000); // the later read (marked at most every 10 minutes)
  });

  it('writes a jp course in Asia/Tokyo with its own HH:MM and term bounds', async () => {
    const { student, oh, sh } = await setup();
    const res = await call('POST', '/courses', { headers: oh, body: { title: '日本語', region: 'jp' } });
    expect(res.status).toBe(201);
    const { id: jpCid } = await res.json<{ id: string }>();
    await addMember(jpCid, student, 'student', 2);
    expect(
      (
        await call('PUT', `/courses/${jpCid}/meetings`, {
          headers: oh,
          body: { meetings: [{ weekday: 2, period_from: 0, period_to: 1, location: 'T101' }] },
        })
      ).status,
    ).toBe(200);

    const { url } = await (await call('POST', '/me/calendar-feed', { headers: sh, body: {} })).json<Feed>();
    const body = await (await call('GET', pathOf(url ?? ''), { browser: false })).text();
    expect(body).toContain('TZID:Asia/Tokyo');
    expect(body).toContain('DTSTART;TZID=Asia/Tokyo:20260901T081000');
    expect(body).toContain('DTEND;TZID=Asia/Tokyo:20260901T100000');
    expect(body).toContain('RRULE:FREQ=WEEKLY;UNTIL=20270331T145959Z');
    expect(body).toContain('DTSTART;TZID=Asia/Taipei:20260803T081000');
  });

  it('includes published due dates when chosen, never drafts', async () => {
    const { sh, cid, owner } = await setup();
    await assignment(cid, owner.id, 'HW1', 'published', Date.UTC(2026, 8, 10, 15, 59));
    await assignment(cid, owner.id, 'Draft', 'draft', Date.UTC(2026, 8, 11));
    await assignment(cid, owner.id, 'No due', 'published', null);
    const { url } = await (await call('POST', '/me/calendar-feed', { headers: sh, body: { include_assignments: true } })).json<Feed>();
    const body = await (await call('GET', pathOf(url ?? ''), { browser: false })).text();
    expect(body).toContain('SUMMARY:作業截止：HW1');
    expect(body).toContain('DTSTART:20260910T155900Z');
    expect(body).not.toContain('Draft');
    expect(body).not.toContain('No due');

    const patched = await (await call('PATCH', '/me/calendar-feed', { headers: sh, body: { include_assignments: false } })).json<Feed>();
    expect(patched).toMatchObject({ enabled: true, url: null, include_assignments: false });
    expect(await (await call('GET', pathOf(url ?? ''), { browser: false })).text()).not.toContain('HW1');
  });

  it('unknown or malformed links are 404; a deleted account stops its feed', async () => {
    const { sh, student } = await setup();
    expect(await errCode(await call('GET', `/calendar/${'a'.repeat(43)}.ics`, { browser: false }))).toBe('calendar.errFeedNotFound');
    expect((await call('GET', '/calendar/short.ics', { browser: false })).status).toBe(404);
    expect((await call('GET', `/calendar/${'a'.repeat(43)}.txt`, { browser: false })).status).toBe(404);
    const { url } = await (await call('POST', '/me/calendar-feed', { headers: sh, body: {} })).json<Feed>();
    await d1.prepare('UPDATE users SET is_banned = 1 WHERE id = ?').bind(student.id).run();
    expect((await call('GET', pathOf(url ?? ''), { browser: false })).status).toBe(404);
    expect((await call('GET', '/me/calendar-feed')).status).toBe(401);
  });
});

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
] as const;

/** Limits on; the Rate Limiting bindings record their keys and refuse a key past `budget(key)` hits. */
function limitedEnv(budget: (key: string) => number = () => Infinity) {
  const keys: string[] = [];
  const fakes = Object.fromEntries(
    BINDINGS.map((b) => [
      b,
      {
        limit: ({ key }: { key: string }) => {
          keys.push(key);
          return Promise.resolve({ success: keys.filter((k) => k === key).length <= budget(key) });
        },
      },
    ]),
  ) as unknown as Pick<Env, (typeof BINDINGS)[number]>;
  return { keys, env: testEnv({ ...fakes, RATE_LIMIT_IN_TEST: '1' }) };
}

describe('/calendar/{token}.ics limits', () => {
  const misses = (ip: string) => limiterStub(env, `calendar-ics-miss:ip:${ip}`);
  const { limit, windowMs } = POLICY.CALENDAR_ICS_MISS_LIMIT;

  it('working links are limited per link only and never count against the IP', async () => {
    const { sh } = await setup();
    const { url } = await (await call('POST', '/me/calendar-feed', { headers: sh, body: {} })).json<Feed>();
    const { keys, env: e } = limitedEnv();
    const ip = '198.51.100.40';
    for (let i = 0; i < 3; i++) {
      expect((await call('GET', pathOf(url ?? ''), { browser: false, env: e, headers: { 'CF-Connecting-IP': ip } })).status).toBe(200);
    }
    expect(keys.filter((k) => k.startsWith('calendar-ics:'))).toHaveLength(3);
    expect(keys.some((k) => k.startsWith('calendar-ics') && k.includes(ip))).toBe(false);
    expect((await misses(ip).peek(limit, windowMs)).count).toBe(0);
  });

  it('links that are not found count per IP on a binding; once spent, only misses from that IP are refused', async () => {
    const { sh } = await setup();
    const { url } = await (await call('POST', '/me/calendar-feed', { headers: sh, body: {} })).json<Feed>();
    const ip = '198.51.100.41';
    const missKey = `calendar-ics-miss:ip:${ip}`;
    const { keys, env: e } = limitedEnv((k) => (k === missKey ? 2 : Infinity));
    const get = (path: string, from = ip) => call('GET', path, { browser: false, env: e, headers: { 'CF-Connecting-IP': from } });
    expect((await get(`/calendar/${'b'.repeat(43)}.ics`)).status).toBe(404);
    expect((await get('/calendar/short.ics')).status).toBe(404);
    expect(keys.filter((k) => k === missKey)).toHaveLength(2);
    const refused = await get(`/calendar/${'c'.repeat(43)}.ics`);
    expect(refused.status).toBe(429);
    expect(await errCode(refused)).toBe('common.errThrottled');
    expect((await get('/calendar/short.ics')).status).toBe(429);
    // The working link on the same (shared) IP is unaffected; other IPs' misses are still plain 404s.
    expect((await get(pathOf(url ?? ''))).status).toBe(200);
    expect((await get(`/calendar/${'c'.repeat(43)}.ics`, '198.51.100.42')).status).toBe(404);
    // Nothing was written to a Durable Object.
    expect((await misses(ip).peek(limit, windowMs)).count).toBe(0);
  });
});
