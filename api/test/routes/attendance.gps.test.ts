/** T-ATT-04, S-ATT-02, D-03: GPS check-ins never get rejected for distance — they get flagged. */
import { describe, expect, it } from 'vitest';
import { attendCode, codeStep } from '../../src/lib/attendCode';
import { env } from 'cloudflare:workers';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { checkIn, clock, liveCourse, openSheet } from '../helpers/live';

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

describe('dynamic code (A-04)', () => {
  it('requires the current code; wrong codes are counted and limited', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    const s = await openSheet(lc, { code_required: true });
    const code = await (
      await call('GET', `/attendance/${s.id}/code`, { headers: lc.staffHeaders })
    ).json<{ code: string; expires_in_ms: number }>();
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

  it('the code endpoint is staff-only and needs code_required', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    expect(await errCode(await call('GET', `/attendance/${s.id}/code`, { headers: lc.staffHeaders }))).toBe('attendance.errCodeNotEnabled');
    expect((await call('GET', `/attendance/${s.id}/code`, { headers: await bearer(lc.students[0] ?? lc.teacher) })).status).toBe(403);
  });
});
