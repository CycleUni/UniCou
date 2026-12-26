import { d1 } from '../pg';
/** T-ATT-09 schedules (expand, list, delete cancels only unstarted), T-ATT-08 GPS map data, coordinate retention. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { POLICY } from '../../src/lib/policy';
import { expandDates, zonedTime } from '../../src/services/attendance/schedules';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { checkIn, clock, closeAndSettle, liveCourse, openSheet } from '../helpers/live';

const CENTER = { lat: 25.013, lng: 121.541, accuracy_m: 10 };
const DAY = 86_400_000;
/** Taipei calendar date `days` from the (frozen) server clock. */
const taipeiDate = (days: number) => new Date(clock() + 8 * 3_600_000 + days * DAY).toISOString().slice(0, 10);
const weekday = (date: string) => new Date(`${date}T00:00:00Z`).getUTCDay();

interface Schedule {
  id: string;
  weekdays: number[];
  sessions: { scheduled: number; started: number; cancelled: number };
  next_open_at: number | null;
  center: unknown;
  created_sessions: { id: string; title: string; scheduled_open_at: number }[];
}

describe('time helpers', () => {
  it('converts Taipei wall-clock time and expands weekdays', () => {
    expect(zonedTime('2026-03-02', '08:10', 'Asia/Taipei')).toBe(Date.UTC(2026, 2, 2, 0, 10));
    // DST: 09:00 in New York is UTC-4 in July, UTC-5 in January.
    expect(zonedTime('2026-07-01', '09:00', 'America/New_York')).toBe(Date.UTC(2026, 6, 1, 13, 0));
    expect(zonedTime('2026-01-05', '09:00', 'America/New_York')).toBe(Date.UTC(2026, 0, 5, 14, 0));
    // 2026-03-02 is a Monday: Mondays and Wednesdays over two weeks.
    expect(expandDates('2026-03-02', '2026-03-15', (1 << 1) | (1 << 3))).toEqual(['2026-03-02', '2026-03-04', '2026-03-09', '2026-03-11']);
  });
});

describe('attendance schedules (T-ATT-09)', () => {
  it('expands into scheduled sheets at the local time, lists counts, and is visible in the attendance list', async () => {
    const lc = await liveCourse(2);
    const start = taipeiDate(1);
    const end = taipeiDate(14);
    const days = [weekday(start), weekday(taipeiDate(3))];
    const res = await call('POST', `/courses/${lc.cid}/attendance-schedules`, {
      body: { mode: 'quick', start_date: start, end_date: end, weekdays: days, time_of_day: '08:10', on_time_min: 5, late_min: 10 },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(201);
    const s = await res.json<Schedule>();
    expect(s.weekdays).toEqual([...new Set(days)].sort());
    expect(s.created_sessions.length).toBe(
      expandDates(
        start,
        end,
        days.reduce((m, d) => m | (1 << d), 0),
      ).length,
    );
    expect(s.created_sessions[0]).toMatchObject({ title: `${start} 08:10`, scheduled_open_at: zonedTime(start, '08:10', 'Asia/Taipei') });
    expect(s.next_open_at).toBe(s.created_sessions[0]?.scheduled_open_at);
    expect(s).toMatchObject({ show_on_home: true });

    const sheets = await d1
      .prepare(
        `SELECT status, mode, on_time_min, late_min, schedule_id, (SELECT COUNT(*) FROM attendance_records r WHERE r.attendance_id = s.id) AS records
         FROM attendance_sessions s WHERE schedule_id = ?`,
      )
      .bind(s.id)
      .all();
    expect(sheets.results.every((r) => r.status === 'scheduled' && r.on_time_min === 5 && r.late_min === 10 && r.records === 0)).toBe(true);

    const list = await (
      await call('GET', `/courses/${lc.cid}/attendance-schedules`, { headers: lc.staffHeaders })
    ).json<{ results: Schedule[] }>();
    expect(list.results[0]).toMatchObject({ id: s.id, sessions: { scheduled: s.created_sessions.length, started: 0, cancelled: 0 } });

    const att = await (
      await call('GET', `/courses/${lc.cid}/attendance?limit=100`, { headers: lc.staffHeaders })
    ).json<{
      results: { schedule_id: string | null; scheduled_open_at: number | null }[];
    }>();
    expect(att.results.filter((r) => r.schedule_id === s.id)).toHaveLength(s.created_sessions.length);
  });

  it('a term of scheduled sheets does not bury today: recent lists the next day only, upcoming the rest, soonest first', async () => {
    const lc = await liveCourse(1);
    const add = (start: number, end: number) =>
      call('POST', `/courses/${lc.cid}/attendance-schedules`, {
        body: {
          mode: 'quick',
          start_date: taipeiDate(start),
          end_date: taipeiDate(end),
          weekdays: [0, 1, 2, 3, 4, 5, 6],
          time_of_day: '08:10',
        },
        headers: lc.staffHeaders,
      });
    expect((await add(2, 11)).status).toBe(201);
    const manual = await call('POST', `/courses/${lc.cid}/attendance`, { body: { mode: 'manual' }, headers: lc.staffHeaders });
    expect(manual.status).toBe(201);
    type Sheet = { id: string; status: string; scheduled_open_at: number | null };
    const read = async (q: string) =>
      (await call('GET', `/courses/${lc.cid}/attendance?${q}`, { headers: lc.staffHeaders })).json<{
        results: Sheet[];
        next_cursor: string | null;
      }>();
    expect((await read('view=recent')).results.map((r) => r.id)).toEqual([(await manual.json<{ id: string }>()).id]);
    const seen: number[] = [];
    let cursor: string | null = null;
    do {
      const page: Awaited<ReturnType<typeof read>> = await read(`view=upcoming&limit=4${cursor === null ? '' : `&cursor=${cursor}`}`);
      seen.push(...page.results.map((r) => r.scheduled_open_at ?? 0));
      cursor = page.next_cursor;
    } while (cursor !== null);
    expect(seen).toHaveLength(10);
    expect(seen).toEqual([...new Set(seen)].sort((a, b) => a - b));
    // Installed App versions send no view and still get everything.
    expect((await read('limit=100')).results).toHaveLength(11);
  });

  it('show_on_home=false is stored on the schedule and inherited by every expanded sheet', async () => {
    const lc = await liveCourse(1);
    const start = taipeiDate(1);
    const res = await call('POST', `/courses/${lc.cid}/attendance-schedules`, {
      body: {
        mode: 'quick',
        start_date: start,
        end_date: taipeiDate(8),
        weekdays: [weekday(start)],
        time_of_day: '08:10',
        show_on_home: false,
      },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(201);
    const s = await res.json<Schedule & { show_on_home: boolean }>();
    expect(s.show_on_home).toBe(false);
    const rows = await d1
      .prepare(`SELECT show_on_home FROM attendance_sessions WHERE schedule_id = ?`)
      .bind(s.id)
      .all<{ show_on_home: number }>();
    expect(rows.results.length).toBeGreaterThan(0);
    expect(rows.results.every((r) => r.show_on_home === 0)).toBe(true);
    const list = await (
      await call('GET', `/courses/${lc.cid}/attendance-schedules`, { headers: lc.staffHeaders })
    ).json<{ results: { show_on_home: boolean }[] }>();
    expect(list.results[0]?.show_on_home).toBe(false);
  });

  it('code_required is stored on the schedule, inherited by every sheet, and the remembered timing fills the rest', async () => {
    const lc = await liveCourse(1);
    await openSheet(lc, { open: false, on_time_min: 9, late_min: 11 });
    const start = taipeiDate(1);
    const res = await call('POST', `/courses/${lc.cid}/attendance-schedules`, {
      body: {
        mode: 'quick',
        start_date: start,
        end_date: taipeiDate(8),
        weekdays: [weekday(start)],
        time_of_day: '08:10',
        code_required: true,
      },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(201);
    const s = await res.json<Schedule & { code_required: boolean; on_time_min: number; late_min: number }>();
    expect(s).toMatchObject({ code_required: true, on_time_min: 9, late_min: 11 });
    const rows = await d1
      .prepare(`SELECT code_required, on_time_min, late_min FROM attendance_sessions WHERE schedule_id = ?`)
      .bind(s.id)
      .all<{ code_required: number; on_time_min: number; late_min: number }>();
    expect(rows.results.length).toBeGreaterThan(0);
    expect(rows.results.every((r) => r.code_required === 1 && r.on_time_min === 9 && r.late_min === 11)).toBe(true);
    // The schedule's choice is remembered too.
    const me = await (await call('GET', '/me', { headers: lc.staffHeaders })).json<{ attendance_defaults: { code_required: boolean } }>();
    expect(me.attendance_defaults.code_required).toBe(true);
  });

  it('validates the request', async () => {
    const lc = await liveCourse(0);
    const post = (body: Record<string, unknown>) =>
      call('POST', `/courses/${lc.cid}/attendance-schedules`, {
        body: { mode: 'quick', start_date: taipeiDate(1), end_date: taipeiDate(7), weekdays: [1], time_of_day: '09:00', ...body },
        headers: lc.staffHeaders,
      });
    const fields = async (body: Record<string, unknown>) =>
      (await (await post(body)).json<{ error: { fields: Record<string, string> } }>()).error.fields;
    expect(await fields({ mode: 'gps' })).toMatchObject({ center: 'attendance.validation.centerRequired' });
    expect(await fields({ time_of_day: '24:00' })).toMatchObject({ time_of_day: 'attendance.validation.timeFormat' });
    expect(await fields({ end_date: taipeiDate(0), start_date: taipeiDate(2) })).toMatchObject({
      end_date: 'attendance.validation.dateRange',
    });
    expect(await fields({ start_date: '2026-02-30' })).toMatchObject({ start_date: 'attendance.validation.dateFormat' });
    expect(await fields({ weekdays: [7] })).toMatchObject({ 'weekdays.0': 'attendance.validation.weekdays' });
    expect(await fields({ timezone: 'Mars/Olympus' })).toMatchObject({ timezone: 'attendance.validation.timezone' });
    expect(await fields({ radius_m: 20, mode: 'gps', center: CENTER })).toMatchObject({ radius_m: 'attendance.errRadiusRange' });
    // A range that contains no matching weekday.
    expect(
      await fields({ start_date: taipeiDate(1), end_date: taipeiDate(1), weekdays: [(weekday(taipeiDate(1)) + 1) % 7] }),
    ).toMatchObject({
      start_date: 'attendance.validation.scheduleEmpty',
    });
    // Every day for a year > ATT_SCHEDULE_MAX_SESSIONS.
    const tooMany = await (
      await post({ end_date: taipeiDate(300), weekdays: [0, 1, 2, 3, 4, 5, 6] })
    ).json<{
      error: { fields: Record<string, string>; max_sessions: number };
    }>();
    expect(tooMany.error).toMatchObject({
      fields: { end_date: 'attendance.validation.scheduleTooMany' },
      max_sessions: POLICY.ATT_SCHEDULE_MAX_SESSIONS,
    });
  });

  it('deleting a schedule cancels only sheets that have not started', async () => {
    const lc = await liveCourse(1);
    const s = await (
      await call('POST', `/courses/${lc.cid}/attendance-schedules`, {
        body: { mode: 'quick', start_date: taipeiDate(1), end_date: taipeiDate(21), weekdays: [0, 1, 2, 3, 4, 5, 6], time_of_day: '10:00' },
        headers: lc.staffHeaders,
      })
    ).json<Schedule>();
    const first = s.created_sessions[0]?.id ?? '';
    // Teacher opens the first one early by hand (same DO path as the cron).
    expect((await call('POST', `/attendance/${first}/open`, { headers: lc.staffHeaders })).status).toBe(200);

    const del = await call('DELETE', `/attendance-schedules/${s.id}`, { headers: lc.staffHeaders });
    expect(await del.json()).toEqual({ cancelled: s.created_sessions.length - 1 });
    const rows = await d1
      .prepare(`SELECT id, status FROM attendance_sessions WHERE schedule_id = ? ORDER BY scheduled_open_at`)
      .bind(s.id)
      .all<{ id: string; status: string }>();
    expect(rows.results[0]).toEqual({ id: first, status: 'open' });
    expect(rows.results.slice(1).every((r) => r.status === 'cancelled')).toBe(true);
    expect((await call('DELETE', `/attendance-schedules/${s.id}`, { headers: lc.staffHeaders })).status).toBe(404);
    const list = await (
      await call('GET', `/courses/${lc.cid}/attendance-schedules`, { headers: lc.staffHeaders })
    ).json<{ results: unknown[] }>();
    expect(list.results).toEqual([]);
  });

  it('students and outsiders cannot manage schedules', async () => {
    const lc = await liveCourse(1);
    const st = await bearer(lc.students[0] ?? lc.teacher);
    expect((await call('GET', `/courses/${lc.cid}/attendance-schedules`, { headers: st })).status).toBe(403);
    expect(await errCode(await call('DELETE', `/attendance-schedules/${crypto.randomUUID()}`, { headers: lc.staffHeaders }))).toBe(
      'common.errNotFound',
    );
  });

  it('a deleted schedule is put back by staff of its course only', async () => {
    const lc = await liveCourse(1);
    const elsewhere = await liveCourse(0);
    const made = await call('POST', `/courses/${lc.cid}/attendance-schedules`, {
      body: {
        mode: 'quick',
        start_date: taipeiDate(1),
        end_date: taipeiDate(14),
        weekdays: [weekday(taipeiDate(1))],
        time_of_day: '08:10',
        on_time_min: 5,
        late_min: 10,
      },
      headers: lc.staffHeaders,
    });
    const { id } = await made.json<Schedule>();
    expect((await call('DELETE', `/attendance-schedules/${id}`, { headers: lc.staffHeaders })).ok).toBe(true);
    const deleted = async () =>
      (await d1.prepare(`SELECT deleted_at FROM attendance_schedules WHERE id = ?`).bind(id).first<{ deleted_at: number | null }>())
        ?.deleted_at !== null;
    const restore = (headers: Record<string, string>) => call('POST', `/attendance-schedules/${id}/restore`, { headers });
    expect((await restore(await bearer(lc.students[0] ?? lc.teacher))).status).toBe(403);
    expect((await restore(elsewhere.staffHeaders)).status).toBe(404);
    expect(await deleted()).toBe(true);
    expect((await restore(lc.staffHeaders)).status).toBe(200);
    expect(await deleted()).toBe(false);
  });
});

describe('GPS map data (T-ATT-08)', () => {
  it('returns every located check-in with name, seat and flag — live and after settling', async () => {
    const lc = await liveCourse(3);
    const [a, b] = lc.students;
    const s = await openSheet(lc, { mode: 'gps', center: CENTER, radius_m: 100 });
    await checkIn(lc, a ?? lc.teacher, s.id, { lat: CENTER.lat + 0.0005, lng: CENTER.lng, accuracy_m: 10 });
    await checkIn(lc, b ?? lc.teacher, s.id, { lat: CENTER.lat + 0.005, lng: CENTER.lng, accuracy_m: 10 });

    type Map = {
      phase: string;
      center: unknown;
      radius_m: number;
      purged: boolean;
      results: { user_id: string; seat_no: number; lat: number; gps_flag: string; display_name: string }[];
    };
    const live = await (await call('GET', `/attendance/${s.id}/locations`, { headers: lc.staffHeaders })).json<Map>();
    expect(live).toMatchObject({ phase: 'open', center: CENTER, radius_m: 100, purged: false });
    expect(live.results.map((r) => [r.user_id, r.seat_no, r.gps_flag])).toEqual([
      [a?.id, 1, 'none'],
      [b?.id, 2, 'out_of_range'],
    ]);
    expect(live.results[0]?.display_name).toBeTruthy();

    await closeAndSettle(lc, s.id);
    const settled = await (await call('GET', `/attendance/${s.id}/locations`, { headers: lc.staffHeaders })).json<Map>();
    expect(settled.phase).toBe('closed');
    expect(settled.results.map((r) => r.user_id)).toEqual([a?.id, b?.id]);

    const st = await bearer(a ?? lc.teacher);
    expect((await call('GET', `/attendance/${s.id}/locations`, { headers: st })).status).toBe(403);
  });
});

describe('coordinate retention (ATT_GPS_RETENTION_DAYS)', () => {
  it('purges the coordinates of a sheet that closed longer than the retention period ago', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc, { mode: 'gps', center: CENTER });
    await checkIn(lc, st, s.id, { lat: CENTER.lat, lng: CENTER.lng, accuracy_m: 5 });
    await closeAndSettle(lc, s.id);

    // Fresh: kept.
    await cleanup(env);
    const kept = await d1.prepare(`SELECT lat FROM attendance_records WHERE attendance_id = ? AND user_id = ?`).bind(s.id, st.id).first();
    expect(kept).toEqual({ lat: CENTER.lat });

    // Age the sheet past the retention period.
    const old = clock() - (POLICY.ATT_GPS_RETENTION_DAYS + 1) * DAY;
    await d1.prepare(`UPDATE attendance_sessions SET closed_at = ?, flushed_at = ? WHERE id = ?`).bind(old, old, s.id).run();
    const report = await cleanup(env);
    expect(report.coordsPurged).toBeGreaterThanOrEqual(1);
    const rec = await d1
      .prepare(`SELECT lat, lng, accuracy_m, distance_m, status, gps_flag FROM attendance_records WHERE attendance_id = ? AND user_id = ?`)
      .bind(s.id, st.id)
      .first();
    expect(rec).toEqual({ lat: null, lng: null, accuracy_m: null, distance_m: null, status: 'on_time', gps_flag: 'none' });
    const map = await (
      await call('GET', `/attendance/${s.id}/locations`, { headers: lc.staffHeaders })
    ).json<{ purged: boolean; center: unknown; results: unknown[] }>();
    expect(map).toMatchObject({ purged: true, center: null, results: [] });
  });

  it('purges each sheet on its own age, even while the course still takes attendance', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc, { mode: 'gps', center: CENTER });
    await checkIn(lc, st, s.id, { lat: CENTER.lat, lng: CENTER.lng, accuracy_m: 5 });
    await closeAndSettle(lc, s.id);
    const old = clock() - (POLICY.ATT_GPS_RETENTION_DAYS + 1) * DAY;
    await d1.prepare(`UPDATE attendance_sessions SET closed_at = ?, flushed_at = ? WHERE id = ?`).bind(old, old, s.id).run();
    // A sheet of the same course that has just closed.
    const recent = await openSheet(lc, { mode: 'gps', center: CENTER });
    await checkIn(lc, st, recent.id, { lat: CENTER.lat, lng: CENTER.lng, accuracy_m: 5 });
    await closeAndSettle(lc, recent.id);
    await cleanup(env);
    const lat = (id: string) =>
      d1.prepare(`SELECT lat FROM attendance_records WHERE attendance_id = ? AND user_id = ?`).bind(id, st.id).first();
    expect(await lat(s.id)).toEqual({ lat: null });
    expect(await lat(recent.id)).toEqual({ lat: CENTER.lat });
  });
});
