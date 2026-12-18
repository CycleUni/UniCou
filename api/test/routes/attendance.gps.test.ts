import { setQueryProbe } from '../../src/db';
/** T-ATT-04, S-ATT-02, D-03: GPS check-ins never get rejected for distance — they get flagged. */
import { describe, expect, it } from 'vitest';
import { attendCode, codeStep } from '../../src/lib/attendCode';
import { env } from 'cloudflare:workers';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, checkIn, clock, closeAndSettle, liveCourse, openSheet } from '../helpers/live';
import { POLICY } from '../../src/lib/policy';

const CENTER = { lat: 25.013, lng: 121.541, accuracy_m: 10 };
// ~111 m north per 0.001°
const at = (dLat: number, accuracy_m = 15) => ({ lat: CENTER.lat + dLat, lng: CENTER.lng, accuracy_m });

describe('GPS check-in', () => {
  it('flags none / out_of_range / low_accuracy and requires a location', async () => {
    const lc = await liveCourse(4);
    const [a, b, c, d] = lc.students;
    const s = await openSheet(lc, { mode: 'gps', center: CENTER, radius_m: 150 });
    expect(s.radius_m).toBe(150);
    expect(await (await checkIn(lc, a ?? lc.teacher, s.id, at(0.001))).json()).toMatchObject({ gps_flag: 'none' }); // ~111 m
    expect(await (await checkIn(lc, b ?? lc.teacher, s.id, at(0.002))).json()).toMatchObject({
      gps_flag: 'out_of_range',
      status: 'on_time',
    }); // ~222 m, still accepted
    expect(await (await checkIn(lc, c ?? lc.teacher, s.id, at(0, 500))).json()).toMatchObject({ gps_flag: 'low_accuracy' });
    expect(await errCode(await checkIn(lc, d ?? lc.teacher, s.id, {}))).toBe('attendance.errLocationRequired');

    const page = await (
      await call('GET', `/attendance/${s.id}/records`, { headers: lc.staffHeaders })
    ).json<{ counts: { out_of_range: number } }>();
    expect(page.counts.out_of_range).toBe(1);
  });

  it('staff confirm a flagged record (gps_flag=confirmed)', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc, { mode: 'gps', center: CENTER });
    await checkIn(lc, st, s.id, at(0.01));
    const res = await call('PATCH', `/attendance/${s.id}/records/${st.id}`, {
      body: { rev: 1, gps_flag: 'confirmed' },
      headers: lc.staffHeaders,
    });
    expect(await res.json()).toMatchObject({ gps_flag: 'confirmed', status: 'on_time' });
  });

  it('validates the radius range (50–500) and needs a center to open a GPS sheet', async () => {
    const lc = await liveCourse(0);
    const bad = await call('POST', `/courses/${lc.cid}/attendance`, {
      body: { mode: 'gps', center: CENTER, radius_m: 20 },
      headers: lc.staffHeaders,
    });
    expect(await bad.json()).toMatchObject({ error: { code: 'common.errValidation', fields: { radius_m: 'attendance.errRadiusRange' } } });
    const noCenter = await call('POST', `/courses/${lc.cid}/attendance`, { body: { mode: 'gps' }, headers: lc.staffHeaders });
    expect(await noCenter.json()).toMatchObject({ error: { fields: { center: 'attendance.validation.centerRequired' } } });
  });
});

describe('needs review (out of range, low accuracy, mock location, shared device)', () => {
  type Rec = { user_id: string; needs_review: boolean; review_reasons: string[] };
  const records = async (lc: Awaited<ReturnType<typeof liveCourse>>, id: string) =>
    await (
      await call('GET', `/attendance/${id}/records`, { headers: lc.staffHeaders })
    ).json<{ results: Rec[]; counts: { needs_review: number } | null }>();

  it('flags out_of_range, low_accuracy and mock_location while open and after flush; the status stays on_time', async () => {
    const lc = await liveCourse(4);
    const [a, b, c, d] = lc.students.map((u) => u);
    const s = await openSheet(lc, { mode: 'gps', center: CENTER, radius_m: 150 });
    await checkIn(lc, a ?? lc.teacher, s.id, at(0.001)); // fine
    await checkIn(lc, b ?? lc.teacher, s.id, at(0.002)); // out of range
    await checkIn(lc, c ?? lc.teacher, s.id, at(0, 500)); // low accuracy
    await checkIn(lc, d ?? lc.teacher, s.id, { ...at(0.001), mock_location: true });
    const check = async () => {
      const page = await records(lc, s.id);
      const by = new Map(page.results.map((r) => [r.user_id, r]));
      expect(by.get(a?.id ?? '')).toMatchObject({ needs_review: false, review_reasons: [] });
      expect(by.get(b?.id ?? '')).toMatchObject({ needs_review: true, review_reasons: ['out_of_range'] });
      expect(by.get(c?.id ?? '')).toMatchObject({ needs_review: true, review_reasons: ['low_accuracy'] });
      expect(by.get(d?.id ?? '')).toMatchObject({ needs_review: true, review_reasons: ['mock_location'], status: 'on_time' });
      return page;
    };
    expect((await check()).counts?.needs_review).toBe(3);
    await closeAndSettle(lc, s.id);
    await check();
  });

  it('flags students who check in from one device, and staff confirmation clears the flag', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students;
    const s = await openSheet(lc);
    await checkIn(lc, a ?? lc.teacher, s.id, { device_id: 'dev-shared' });
    expect((await records(lc, s.id)).counts?.needs_review).toBe(0); // one user on a device is normal
    await checkIn(lc, b ?? lc.teacher, s.id, { device_id: 'dev-shared' });
    await checkIn(lc, c ?? lc.teacher, s.id, { device_id: 'dev-own' });
    const live = await records(lc, s.id);
    expect(live.counts?.needs_review).toBe(2);
    expect(
      live.results
        .filter((r) => r.review_reasons.includes('shared_device'))
        .map((r) => r.user_id)
        .sort(),
    ).toEqual([a?.id, b?.id].sort());
    await closeAndSettle(lc, s.id);
    const closed = await records(lc, s.id);
    expect(closed.results.filter((r) => r.needs_review)).toHaveLength(2);
    expect(closed.results.find((r) => r.user_id === c?.id)?.needs_review).toBe(false);
    const rec = closed.results.find((r) => r.user_id === a?.id) as Rec & { rev: number };
    const res = await call('PATCH', `/attendance/${s.id}/records/${a?.id}`, {
      body: { rev: rec.rev, gps_flag: 'confirmed' },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(200);
    expect((await records(lc, s.id)).results.find((r) => r.user_id === a?.id)).toMatchObject({ needs_review: false, review_reasons: [] });
  });
});

describe('dynamic code (A-04)', () => {
  it('requires the current code; wrong codes are counted and limited', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    const s = await openSheet(lc, { code_required: true });
    const batch = await (await call('GET', `/attendance/${s.id}/code`, { headers: lc.staffHeaders })).json<{ codes: { code: string }[] }>();
    const code = { code: batch.codes[0]?.code ?? '' };
    expect(code.code).toBe(await attendCode(env.SECRET_KEY, s.id, codeStep(clock())));
    expect(await errCode(await checkIn(lc, a ?? lc.teacher, s.id, {}))).toBe('attendance.errCodeInvalid');
    expect((await checkIn(lc, a ?? lc.teacher, s.id, { code: code.code })).status).toBe(200);

    const e = testEnv({ RATE_LIMIT_IN_TEST: '1', UNICOU_LIMIT_10_PER_MIN: { limit: () => Promise.resolve({ success: true }) } });
    const h = { ...(await bearer(b ?? lc.teacher)) };
    for (let i = 0; i < 10; i++) {
      const r = await call('POST', `/attendance/${s.id}/check-in`, {
        body: { code: '000001' === code.code ? '000002' : '000001' },
        headers: { ...h, 'Idempotency-Key': crypto.randomUUID() },
        env: e,
      });
      expect(r.status).toBe(400);
    }
    const blocked = await call('POST', `/attendance/${s.id}/check-in`, {
      body: { code: code.code },
      headers: { ...h, 'Idempotency-Key': crypto.randomUUID() },
      env: e,
    });
    expect(blocked.status).toBe(429);
  });

  it('hands the projector a batch with the server clock; each code counts only in its own slot (plus grace)', async () => {
    const lc = await liveCourse(3);
    const [a, b, c] = lc.students;
    const s = await openSheet(lc, { code_required: true });
    const res = await call('GET', `/attendance/${s.id}/code`, { headers: lc.staffHeaders });
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const body = await res.json<{
      server_now: number;
      step_ms: number;
      grace_ms: number;
      codes: { code: string; starts_at: number; ends_at: number }[];
    }>();
    expect(body.server_now).toBe(clock());
    expect(body.step_ms).toBe(POLICY.ATT_CODE_STEP);
    expect(body.grace_ms).toBe(POLICY.ATT_CODE_GRACE_MS);
    expect(body.codes).toHaveLength(POLICY.ATT_CODE_BATCH);
    const [, second, third] = body.codes;
    // A code from later in the batch is not usable yet (a leaked batch is worth nothing before its time)…
    expect(await errCode(await checkIn(lc, a ?? lc.teacher, s.id, { code: third?.code ?? '' }))).toBe('attendance.errCodeInvalid');
    // …and is once its slot starts.
    advance((second?.starts_at ?? 0) - clock());
    expect((await checkIn(lc, a ?? lc.teacher, s.id, { code: second?.code ?? '' })).status).toBe(200);
    // Within the grace after its slot it still counts; after, it does not.
    advance((second?.ends_at ?? 0) + POLICY.ATT_CODE_GRACE_MS - 1 - clock());
    expect((await checkIn(lc, b ?? lc.teacher, s.id, { code: second?.code ?? '' })).status).toBe(200);
    advance(1);
    expect(await errCode(await checkIn(lc, c ?? lc.teacher, s.id, { code: second?.code ?? '' }))).toBe('attendance.errCodeInvalid');
  });

  it('the code endpoint writes nothing to D1', async () => {
    const lc = await liveCourse(0);
    const s = await openSheet(lc, { code_required: true });
    const seen: string[] = [];
    setQueryProbe({ query: (q) => seen.push(q), batch: (_n, q) => seen.push(q) });
    try {
      for (let i = 0; i < 3; i++) {
        const r = await call('GET', `/attendance/${s.id}/code`, { headers: lc.staffHeaders });
        expect(r.status).toBe(200);
      }
    } finally {
      setQueryProbe(undefined);
    }
    expect(seen.length).toBeGreaterThan(0);
    expect(seen.filter((q) => /^\s*(insert|update|delete|replace)\b/i.test(q))).toEqual([]);
  });

  it('the code endpoint is staff-only and needs code_required', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    expect(await errCode(await call('GET', `/attendance/${s.id}/code`, { headers: lc.staffHeaders }))).toBe('attendance.errCodeNotEnabled');
    expect((await call('GET', `/attendance/${s.id}/code`, { headers: await bearer(lc.students[0] ?? lc.teacher) })).status).toBe(403);
  });
});
