/**
 * T-ATT-09: the per-minute cron opens due scheduled sheets through the CourseLive DO (SDD §10.5, §11.2), only for
 * schedules with auto_open on (opt-in, SDD §22.17), in parallel, without letting waiting sheets take batch slots.
 */
import { env } from 'cloudflare:workers';
import { beforeEach, describe, expect, it } from 'vitest';
import { DUE_JOBS } from '../../src/jobs';
import { jobAlarmStub } from '../../src/lib/jobAlarm';
import { scheduledAttendanceOpen } from '../../src/jobs/scheduledAttendance';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';
import {
  advance,
  checkIn,
  clock,
  closeAndSettle,
  d1Records,
  d1Sheet,
  liveCourse,
  openSheet,
  unitPhase,
  type LiveCourse,
} from '../helpers/live';

const CENTER = { lat: 25.013, lng: 121.541, accuracy_m: 10 };
const taipeiDate = (days: number) => new Date(clock() + 8 * 3_600_000 + days * 86_400_000).toISOString().slice(0, 10);

async function schedule(lc: LiveCourse, body: Record<string, unknown> = {}) {
  const start = taipeiDate(1);
  const res = await call('POST', `/courses/${lc.cid}/attendance-schedules`, {
    body: {
      mode: 'quick',
      start_date: start,
      end_date: start,
      weekdays: [new Date(`${start}T00:00:00Z`).getUTCDay()],
      time_of_day: '09:00',
      on_time_min: 3,
      late_min: 5,
      auto_open: true,
      ...body,
    },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`schedule failed ${res.status} ${await res.text()}`);
  const s = await res.json<{ id: string; auto_open: boolean; created_sessions: { id: string; scheduled_open_at: number }[] }>();
  const first = s.created_sessions[0];
  if (!first) throw new Error('no sessions');
  return { scheduleId: s.id, atid: first.id, at: first.scheduled_open_at, autoOpen: s.auto_open };
}

const GRACE = POLICY.ATT_SCHEDULE_LAG_GRACE;

// D1 is shared by the tests of this file and every test's clock starts near the same instant, so sheets an earlier
// test left `scheduled` would be due here too: retire them so each report counts only this test's sheets.
beforeEach(async () => {
  await env.UNICOU_DB.prepare(`UPDATE attendance_sessions SET status = 'cancelled' WHERE status = 'scheduled'`).run();
});
const MIN = 60_000;

async function sheetTimes(atid: string) {
  return env.UNICOU_DB.prepare(`SELECT status, opened_at, closes_at FROM attendance_sessions WHERE id = ?`)
    .bind(atid)
    .first<{ status: string; opened_at: number | null; closes_at: number | null }>();
}

/** Temporarily override a POLICY value (the object is a plain const at runtime). */
async function withPolicy(key: keyof typeof POLICY, value: number, fn: () => Promise<void>) {
  const p = POLICY as unknown as Record<string, unknown>;
  const prev = p[key];
  p[key] = value;
  try {
    await fn();
  } finally {
    p[key] = prev;
  }
}

describe('scheduled attendance open (cron)', () => {
  it('is one of the jobs the JobAlarm runs', () => {
    expect(DUE_JOBS.map((j) => j.name)).toContain('scheduled-attendance');
  });

  it('leaves sheets alone until due, then opens them via the DO with the roster as of open time', async () => {
    const lc = await liveCourse(2);
    const { atid, at } = await schedule(lc);
    expect(await scheduledAttendanceOpen(env)).toMatchObject({ opened: 0 });
    expect((await d1Sheet(atid))?.status).toBe('scheduled');

    // A student joins after the schedule was created; one leaves.
    const late = await createUser();
    await addMember(lc.cid, late, 'student', 10);
    const leaver = lc.students[1];
    await env.UNICOU_DB.prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(lc.cid, leaver?.id ?? '')
      .run();

    advance(at - clock() + 20_000); // the cron fires up to a minute late
    const report = await scheduledAttendanceOpen(env);
    expect(report).toMatchObject({ due: 1, opened: 1, failed: 0 });
    const sheet = await env.UNICOU_DB.prepare(`SELECT status, opened_at, closes_at FROM attendance_sessions WHERE id = ?`)
      .bind(atid)
      .first<{ status: string; opened_at: number; closes_at: number }>();
    expect(sheet?.status).toBe('open');
    // The window starts at the actual open time, not at scheduled_open_at.
    expect(sheet?.opened_at).toBe(clock());
    expect(sheet?.closes_at).toBe(clock() + 8 * 60_000);
    expect(await unitPhase(lc.stub, atid)).toBe('open');
    expect((await d1Records(atid)).map((r) => r.user_id).sort()).toEqual([lc.students[0]?.id, late.id].sort());

    // Students can check in; a second run is a no-op.
    expect((await checkIn(lc, late, atid)).status).toBe(200);
    expect(await scheduledAttendanceOpen(env)).toMatchObject({ due: 0 });
  });

  it('opens GPS schedules with the stored classroom centre and radius', async () => {
    const lc = await liveCourse(1);
    const { atid, at } = await schedule(lc, { mode: 'gps', center: CENTER, radius_m: 200 });
    advance(at - clock());
    expect(await scheduledAttendanceOpen(env)).toMatchObject({ opened: 1 });
    const row = await env.UNICOU_DB.prepare(`SELECT status, center_lat, center_lng, radius_m FROM attendance_sessions WHERE id = ?`)
      .bind(atid)
      .first();
    expect(row).toEqual({ status: 'open', center_lat: CENTER.lat, center_lng: CENTER.lng, radius_m: 200 });
    const res = await checkIn(lc, lc.students[0] ?? lc.teacher, atid, { lat: CENTER.lat + 0.001, lng: CENTER.lng, accuracy_m: 10 });
    expect(await res.json()).toMatchObject({ gps_flag: 'none' });
  });

  it('waits while another sheet is live (A-10) and opens once it has settled', async () => {
    const lc = await liveCourse(1);
    const { atid, at } = await schedule(lc, { on_time_min: 30, late_min: 30 });
    advance(at - clock() - 60_000);
    lc.staffHeaders = await bearer(lc.teacher); // the clock jumped a day: mint a fresh token
    const manual = await openSheet(lc, { on_time_min: 1, late_min: 0 });
    advance(60_000);
    expect((await scheduledAttendanceOpen(env)).waiting).toBeGreaterThanOrEqual(1);
    expect((await d1Sheet(atid))?.status).toBe('scheduled');

    await call('POST', `/attendance/${manual.id}/close`, { headers: lc.staffHeaders });
    const { drainAlarms } = await import('../helpers/live');
    await drainAlarms(lc.stub);
    expect((await d1Sheet(manual.id))?.status).toBe('closed');
    expect((await scheduledAttendanceOpen(env)).opened).toBeGreaterThanOrEqual(1);
    expect((await d1Sheet(atid))?.status).toBe('open');
  });

  it('cancels a sheet whose whole window was missed, and never opens deleted schedules', async () => {
    const lc = await liveCourse(1);
    const missed = await schedule(lc, { time_of_day: '09:00', on_time_min: 1, late_min: 1 });
    const deleted = await schedule(lc, { time_of_day: '09:01' });
    expect((await call('DELETE', `/attendance-schedules/${deleted.scheduleId}`, { headers: lc.staffHeaders })).status).toBe(200);
    advance(missed.at - clock() + 2 * MIN + GRACE);
    const report = await scheduledAttendanceOpen(env);
    expect(report.missed).toBeGreaterThanOrEqual(1);
    expect((await d1Sheet(missed.atid))?.status).toBe('cancelled');
    expect((await d1Sheet(deleted.atid))?.status).toBe('cancelled');
    expect(await unitPhase(lc.stub, missed.atid)).toBeNull();
  });

  it('runs from the JobAlarm entry point', async () => {
    const lc = await liveCourse(1);
    const { atid, at } = await schedule(lc);
    advance(at - clock() + 5_000);
    expect((await jobAlarmStub(env).runNow()).outcome).toContainEqual({ name: 'scheduled-attendance', ran: true });
    expect((await d1Sheet(atid))?.status).toBe('open');
    expect(await unitPhase(lc.stub, atid)).toBe('open');
  });
});

describe('auto_open is opt-in (SDD §22.17)', () => {
  it('a new schedule is off by default: due sheets stay scheduled until the teacher turns it on', async () => {
    const lc = await liveCourse(1);
    const { scheduleId, atid, at, autoOpen } = await schedule(lc, { auto_open: undefined });
    expect(autoOpen).toBe(false);
    advance(at - clock() + 5_000);
    lc.staffHeaders = await bearer(lc.teacher);
    expect(await scheduledAttendanceOpen(env)).toMatchObject({ due: 0, opened: 0 });
    expect((await d1Sheet(atid))?.status).toBe('scheduled');
    expect(await unitPhase(lc.stub, atid)).toBeNull();

    const on = await call('PATCH', `/attendance-schedules/${scheduleId}`, { body: { auto_open: true }, headers: lc.staffHeaders });
    expect(on.status).toBe(200);
    expect(await on.json()).toMatchObject({ id: scheduleId, auto_open: true, sessions: { scheduled: 1 } });
    expect(await scheduledAttendanceOpen(env)).toMatchObject({ due: 1, opened: 1 });
    expect((await d1Sheet(atid))?.status).toBe('open');
  });

  it('turning it off stops future opens; the teacher can still open a sheet by hand', async () => {
    const lc = await liveCourse(1);
    const { scheduleId, atid, at } = await schedule(lc);
    lc.staffHeaders = await bearer(lc.teacher);
    const off = await call('PATCH', `/attendance-schedules/${scheduleId}`, { body: { auto_open: false }, headers: lc.staffHeaders });
    expect(await off.json()).toMatchObject({ auto_open: false });
    const list = await (
      await call('GET', `/courses/${lc.cid}/attendance-schedules`, { headers: lc.staffHeaders })
    ).json<{
      results: { id: string; auto_open: boolean }[];
    }>();
    expect(list.results.find((r) => r.id === scheduleId)?.auto_open).toBe(false);

    advance(at - clock() + 5_000);
    lc.staffHeaders = await bearer(lc.teacher);
    expect(await scheduledAttendanceOpen(env)).toMatchObject({ opened: 0 });
    expect((await call('POST', `/attendance/${atid}/open`, { body: {}, headers: lc.staffHeaders })).status).toBe(200);
    expect((await d1Sheet(atid))?.status).toBe('open');
    expect(await unitPhase(lc.stub, atid)).toBe('open');
  });

  it('an unopened sheet of a schedule that is off is still cancelled once its window has passed', async () => {
    const lc = await liveCourse(1);
    const { atid, at } = await schedule(lc, { auto_open: false, on_time_min: 1, late_min: 1 });
    advance(at - clock() + 2 * MIN + GRACE);
    expect(await scheduledAttendanceOpen(env)).toMatchObject({ missed: 1, opened: 0 });
    expect((await d1Sheet(atid))?.status).toBe('cancelled');
  });

  it('PATCH validates its body and writes one audit event per real change', async () => {
    const lc = await liveCourse(1);
    const { scheduleId } = await schedule(lc, { auto_open: false });
    const bad = await call('PATCH', `/attendance-schedules/${scheduleId}`, { body: { auto_open: 'yes' }, headers: lc.staffHeaders });
    expect(bad.status).toBe(400);
    for (const v of [true, true, false])
      expect(
        (await call('PATCH', `/attendance-schedules/${scheduleId}`, { body: { auto_open: v }, headers: lc.staffHeaders })).status,
      ).toBe(200);
    const audits = await env.UNICOU_DB.prepare(
      `SELECT COUNT(*) AS n FROM audit_events WHERE action = 'attendance.schedule.update' AND target_id = ?`,
    )
      .bind(scheduleId)
      .first<{ n: number }>();
    expect(audits?.n).toBe(2);
    expect((await call('DELETE', `/attendance-schedules/${scheduleId}`, { headers: lc.staffHeaders })).status).toBe(200);
    const gone = await call('PATCH', `/attendance-schedules/${scheduleId}`, { body: { auto_open: true }, headers: lc.staffHeaders });
    expect(gone.status).toBe(404); // the deleted schedule no longer resolves
  });
});

describe('batching and concurrency', () => {
  it('opens a whole wave in one run, many courses in parallel', async () => {
    const courses = [];
    for (let i = 0; i < 12; i++) courses.push(await liveCourse(1));
    const sheets = [];
    for (const lc of courses) sheets.push(await schedule(lc, { time_of_day: '08:10' }));
    advance((sheets[0]?.at ?? 0) - clock() + 10_000);
    await withPolicy('ATT_SCHEDULE_OPEN_CONCURRENCY', 4, async () => {
      expect(await scheduledAttendanceOpen(env)).toMatchObject({ due: 12, opened: 12, waiting: 0, failed: 0, backlog: false });
    });
    for (const [i, lc] of courses.entries()) expect(await unitPhase(lc.stub, sheets[i]?.atid ?? '')).toBe('open');
  });

  it('waiting sheets never take batch slots; the rest of the wave goes next minute', async () => {
    // Course A: a manual sheet is live, so its 09:00 sheet must wait (A-10).
    const a = await liveCourse(1);
    const waitingA = await schedule(a, { time_of_day: '09:00', on_time_min: 30, late_min: 30 });
    const others = [];
    for (let i = 0; i < 3; i++) {
      const lc = await liveCourse(1);
      others.push({ lc, ...(await schedule(lc, { time_of_day: '09:01' })) });
    }
    advance(waitingA.at - clock() - MIN);
    a.staffHeaders = await bearer(a.teacher);
    const manual = await openSheet(a, { on_time_min: 30, late_min: 0 });
    advance((others[0]?.at ?? 0) - clock() + 5_000);

    await withPolicy('ATT_SCHEDULE_BATCH_LIMIT', 2, async () => {
      // Before the fix A's older sheet sorted first and took a slot every minute.
      const first = await scheduledAttendanceOpen(env);
      expect(first).toMatchObject({ due: 4, opened: 2, waiting: 1, backlog: true });
      expect((await d1Sheet(waitingA.atid))?.status).toBe('scheduled');
      const second = await scheduledAttendanceOpen(env);
      expect(second).toMatchObject({ due: 2, opened: 1, waiting: 1, backlog: false });
    });
    for (const o of others) expect((await d1Sheet(o.atid))?.status).toBe('open');
    expect((await d1Sheet(manual.id))?.status).toBe('open');
  });

  it('puts at most one sheet per course in a batch (the earliest); the next waits for it to settle', async () => {
    const lc = await liveCourse(1);
    const first = await schedule(lc, { time_of_day: '09:00' });
    const second = await schedule(lc, { time_of_day: '09:01' });
    advance(second.at - clock() + 5_000);
    expect(await scheduledAttendanceOpen(env)).toMatchObject({ due: 2, opened: 1, waiting: 1, failed: 0 });
    expect((await d1Sheet(first.atid))?.status).toBe('open');
    expect((await d1Sheet(second.atid))?.status).toBe('scheduled');
  });
});

describe('window of a sheet opened late', () => {
  it('within the lag grace: the full window runs from the real open', async () => {
    const lc = await liveCourse(1);
    const { atid, at } = await schedule(lc, { on_time_min: 3, late_min: 5 });
    advance(at - clock() + 50_000);
    await scheduledAttendanceOpen(env);
    expect(await sheetTimes(atid)).toEqual({ status: 'open', opened_at: clock(), closes_at: clock() + 8 * MIN });
  });

  it('after waiting on another sheet: the teacher’s deadlines hold (shifted by the grace), late arrivals stay late', async () => {
    const lc = await liveCourse(2);
    const { atid, at } = await schedule(lc, { on_time_min: 3, late_min: 10 });
    advance(at - clock() - MIN);
    lc.staffHeaders = await bearer(lc.teacher);
    const manual = await openSheet(lc, { on_time_min: 30, late_min: 0 });
    advance(6 * MIN); // 5 min past the scheduled time
    expect(await scheduledAttendanceOpen(env)).toMatchObject({ waiting: 1, opened: 0 });

    await closeAndSettle(lc, manual.id);
    expect(await scheduledAttendanceOpen(env)).toMatchObject({ opened: 1 });
    const anchor = at + GRACE;
    expect(await sheetTimes(atid)).toEqual({ status: 'open', opened_at: clock(), closes_at: anchor + 13 * MIN });
    // on_time ended at anchor + 3 min, before the real open: a check-in now is late.
    expect(clock()).toBeGreaterThan(anchor + 3 * MIN);
    const student = lc.students[0] ?? lc.teacher;
    expect(await (await checkIn(lc, student, atid)).json()).toMatchObject({ status: 'late' });
  });

  it('the DO refuses a scheduled open whose whole anchored window has already passed', async () => {
    const lc = await liveCourse(1);
    const { atid } = await schedule(lc);
    const res = await lc.stub.openAttendance({
      courseId: lc.cid,
      attendanceId: atid,
      title: 'x',
      mode: 'quick',
      onTimeMin: 1,
      lateMin: 1,
      recordLate: true,
      codeRequired: false,
      radiusM: 100,
      center: null,
      rosterCount: 1,
      classSessionId: null,
      anchorAt: clock() - 3 * MIN,
    });
    expect(res).toEqual({ ok: false, code: 'attendance.errNotOpenable' });
    expect(await unitPhase(lc.stub, atid)).toBeNull();
    expect((await d1Sheet(atid))?.status).toBe('scheduled');
  });
});
