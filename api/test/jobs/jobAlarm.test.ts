/**
 * The JobAlarm runs the time-driven jobs from its own DO alarm (no per-minute cron): with nothing due there is no alarm;
 * writes that create due work move it earlier; a run re-arms at the next due time it computed (jobs/nextDue.ts).
 */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { beforeEach, describe, expect, it } from 'vitest';
import { createApp, API_PREFIX } from '../../src/app';
import { rearmAt, type JobAlarm } from '../../src/durable-objects/JobAlarm';
import { runCron } from '../../src/jobs';
import { NOTHING_DUE, nextDueAt } from '../../src/jobs/nextDue';
import { jobAlarmStub, quietEnv, wakeJobs } from '../../src/lib/jobAlarm';
import { POLICY } from '../../src/lib/policy';
import { JOB_WAKE_ROUTES } from '../../src/middleware/jobsWake';
import { WAKING_CALLS } from '../../src/services/live/liveClient';
import { call } from '../helpers/app';
import { advance, clock, d1Sheet, liveCourse, openSheet, unitPhase, type LiveCourse } from '../helpers/live';

// The test clock: a year ahead of real time, so the runtime never fires these alarms on its own (helpers/live.ts).
let T0 = 0;
const MIN = 60_000;
const fresh = () => env.UNICOU_JOB_ALARM.get(env.UNICOU_JOB_ALARM.idFromName(`t-${crypto.randomUUID()}`));
const timer = () => jobAlarmStub(env);
const alarmAt = () => timer().alarmAt();

// The real timer is one instance shared by the tests of this file: start each with no alarm.
beforeEach(async () => {
  T0 = clock();
  await runInDurableObject(timer(), (_i, state) => state.storage.deleteAlarm());
  // D1 is shared too: sheets and activities an earlier test left scheduled or open would be due here.
  await env.UNICOU_DB.prepare(`UPDATE attendance_sessions SET status = 'cancelled' WHERE status IN ('scheduled', 'open')`).run();
  await env.UNICOU_DB.prepare(`UPDATE activities SET status = 'closed' WHERE status IN ('scheduled', 'open')`).run();
});

describe('JobAlarm DO', () => {
  it('wake() sets the alarm, moves it only earlier, and leaves it alone otherwise', async () => {
    const g = fresh();
    expect(await g.alarmAt()).toBeNull();
    await g.wake(T0 + 10 * MIN, T0);
    expect(await g.alarmAt()).toBe(T0 + 10 * MIN);
    await g.wake(T0 + 20 * MIN, T0); // later: no write
    expect(await g.alarmAt()).toBe(T0 + 10 * MIN);
    await g.wake(T0 + 2 * MIN, T0);
    expect(await g.alarmAt()).toBe(T0 + 2 * MIN);
  });

  it('a wake during a run is kept aside, not written', async () => {
    const g = fresh();
    await runInDurableObject(g, async (instance: JobAlarm) => {
      const busy = instance as unknown as { current: { pending: { at: number; receivedAt: number } | null } | null };
      busy.current = { pending: null };
      await instance.wake(T0 + 5 * MIN, T0 + 10_000);
      await instance.wake(T0 + 3 * MIN, T0 + 20_000);
      expect(busy.current.pending).toEqual({ at: T0 + 3 * MIN, receivedAt: T0 + 20_000 });
      busy.current = null;
    });
    expect(await g.alarmAt()).toBeNull();
  });

  it('a run re-arms to a wake it may have missed, and ignores one its query already saw', () => {
    // Queried after the wake: the answer saw the write.
    expect(rearmAt(T0 + 30 * MIN, { at: T0 + MIN, receivedAt: T0 + 10_000 }, T0 + 20_000)).toBe(T0 + 30 * MIN);
    // Queried before the wake: the write may be missing from the answer.
    expect(rearmAt(T0 + 60 * MIN, { at: T0 + 31 * MIN, receivedAt: T0 + 30_000 }, T0 + 20_000)).toBe(T0 + 31 * MIN);
    expect(rearmAt(T0 + 60 * MIN, null, T0)).toBe(T0 + 60 * MIN);
  });
});

describe('the time-driven jobs on the alarm', () => {
  async function schedule(lc: LiveCourse) {
    const start = new Date(clock() + 8 * 3_600_000 + 86_400_000).toISOString().slice(0, 10);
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
      },
      headers: lc.staffHeaders,
    });
    expect(res.status).toBe(201);
    const s = await res.json<{ created_sessions: { id: string; scheduled_open_at: number }[] }>();
    const first = s.created_sessions[0];
    if (!first) throw new Error('no sessions');
    return first;
  }

  it('idle: nothing is due, so a run skips the jobs and leaves no alarm', async () => {
    expect(await timer().runNow()).toEqual({
      outcome: [
        { name: 'live-sweeper', ran: false },
        { name: 'scheduled-attendance', ran: false },
        { name: 'scheduled-activities', ran: false },
      ],
      next: null,
    });
    expect(await alarmAt()).toBeNull();
  });

  it('a new schedule wakes it; the sheet opens on time, and the alarm then waits for its deadline', async () => {
    const lc = await liveCourse(1);
    const sheet = await schedule(lc);
    // The write set the alarm for now; that run finds the sheet and re-arms for its open time without running the jobs.
    expect(await alarmAt()).toBeLessThanOrEqual(clock());
    expect(await timer().runNow()).toMatchObject({ next: sheet.scheduled_open_at });
    expect(await alarmAt()).toBe(sheet.scheduled_open_at);
    advance(sheet.scheduled_open_at - clock() + 5_000);
    expect((await timer().runNow()).outcome).toContainEqual({ name: 'scheduled-attendance', ran: true });
    expect((await d1Sheet(sheet.id))?.status).toBe('open');
    expect(await unitPhase(lc.stub, sheet.id)).toBe('open');
    // Open now: the sweeper's backstop is due after its deadline, not every minute.
    const open = await env.UNICOU_DB.prepare('SELECT closes_at FROM attendance_sessions WHERE id = ?')
      .bind(sheet.id)
      .first<{ closes_at: number }>();
    const closesAt = open?.closes_at ?? 0;
    expect(await alarmAt()).toBe(closesAt + POLICY.LIVE_SUBMIT_GRACE_MS + POLICY.LIVE_SWEEP_STUCK_AFTER);
  });

  it('a course whose term ended is archived before the jobs run, and its scheduled sheet is given up, not opened (SDD §22.62)', async () => {
    const lc = await liveCourse(1);
    const sheet = await schedule(lc);
    // The term ended before the sheet's time; nobody opened the course since.
    await env.UNICOU_DB.prepare('UPDATE courses SET term_ends_at = ?, auto_archive = 1 WHERE id = ?')
      .bind(sheet.scheduled_open_at - MIN, lc.cid)
      .run();
    advance(sheet.scheduled_open_at - clock() + 5_000);
    await timer().runNow();
    const course = await env.UNICOU_DB.prepare('SELECT archived_at FROM courses WHERE id = ?')
      .bind(lc.cid)
      .first<{ archived_at: number | null }>();
    expect(course?.archived_at).not.toBeNull();
    expect((await d1Sheet(sheet.id))?.status).toBe('cancelled');
    const audit = await env.UNICOU_DB.prepare(
      `SELECT actor_id, details_json FROM audit_events WHERE target_id = ? AND action = 'course.archive'`,
    )
      .bind(lc.cid)
      .first<{ actor_id: string | null; details_json: string }>();
    expect(audit).toEqual({ actor_id: null, details_json: '{"reason":"term_ended"}' });
  });

  it('a course its teacher kept open after its term still opens its scheduled sheet', async () => {
    const lc = await liveCourse(1);
    const sheet = await schedule(lc);
    await env.UNICOU_DB.prepare('UPDATE courses SET term_ends_at = ?, auto_archive = 0 WHERE id = ?')
      .bind(sheet.scheduled_open_at - MIN, lc.cid)
      .run();
    advance(sheet.scheduled_open_at - clock() + 5_000);
    await timer().runNow();
    expect((await d1Sheet(sheet.id))?.status).toBe('open');
  });

  it('a teacher opening a unit by hand wakes it through the CourseLive client', async () => {
    const lc = await liveCourse(1);
    await openSheet(lc, { on_time_min: 1, late_min: 0 });
    expect(await alarmAt()).toBeLessThanOrEqual(clock());
  });

  it("a run's own opens do not wake it (quiet env)", async () => {
    await wakeJobs(quietEnv(env), clock());
    expect(await alarmAt()).toBeNull();
  });

  it('the hourly reconcile sets the alarm from what D1 says (a wake that never arrived)', async () => {
    const lc = await liveCourse(1);
    const at = clock() + 30 * MIN;
    await env.UNICOU_DB.prepare(
      `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, scheduled_open_at, status_changed_at, created_by, created_at)
       VALUES (?, ?, 'Lost wake', 'quick', 'scheduled', 3, 5, ?, ?, ?, ?)`,
    )
      .bind(crypto.randomUUID(), lc.cid, at, clock(), lc.teacher.id, clock())
      .run();
    expect(await alarmAt()).toBeNull();
    expect(await runCron('17 * * * *', env)).toContainEqual({ name: 'job-alarm-reconcile', ran: true });
    expect(await alarmAt()).toBe(at);
  });
});

describe('next due time', () => {
  it('is "nothing" with nothing scheduled or open', async () => {
    expect(await nextDueAt(env, clock())).toBe(NOTHING_DUE);
  });

  it('an auto-open sheet past its time (waiting for another sheet) stays due', async () => {
    const lc = await liveCourse(1);
    const t = clock();
    const sid = crypto.randomUUID();
    await env.UNICOU_DB.batch([
      env.UNICOU_DB.prepare(
        `INSERT INTO attendance_schedules (id, course_id, mode, start_date, end_date, weekdays, time_of_day, on_time_min, late_min,
           auto_open, created_by, created_at)
         VALUES (?, ?, 'quick', '2027-01-01', '2027-01-01', 2, '09:00', 3, 5, 1, ?, ?)`,
      ).bind(sid, lc.cid, lc.teacher.id, t),
      env.UNICOU_DB.prepare(
        `INSERT INTO attendance_sessions (id, course_id, schedule_id, title, mode, status, on_time_min, late_min, scheduled_open_at,
           status_changed_at, created_by, created_at)
         VALUES (?, ?, ?, 'Waiting', 'quick', 'scheduled', 3, 5, ?, ?, ?, ?)`,
      ).bind(crypto.randomUUID(), lc.cid, sid, t - MIN, t, lc.teacher.id, t),
    ]);
    expect(await nextDueAt(env, t)).toBe(t);
  });
});

describe('wake points', () => {
  it('every route in JOB_WAKE_ROUTES is a real route of the app', () => {
    const routes = createApp().routes;
    for (const [method, path] of JOB_WAKE_ROUTES) {
      // The wake middleware registers the same method and path, so a real route makes it at least two.
      const n = routes.filter((r) => r.method === method && r.path === `${API_PREFIX}${path}`).length;
      expect(n, `${method} ${path}`).toBeGreaterThanOrEqual(2);
    }
  });

  it('every waking CourseLive call exists on the DO', async () => {
    const { CourseLive } = await import('../../src/durable-objects/live/CourseLive');
    for (const name of WAKING_CALLS)
      expect(typeof (CourseLive.prototype as unknown as Record<string, unknown>)[name], name).toBe('function');
  });
});
