/** T-ATT-09: the per-minute cron opens due scheduled sheets through the CourseLive DO (SDD §10.5, §11.2). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { CRON_JOBS } from '../../src/jobs';
import { scheduledAttendanceOpen } from '../../src/jobs/scheduledAttendance';
import { call } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';
import { advance, checkIn, clock, d1Records, d1Sheet, liveCourse, openSheet, unitPhase, type LiveCourse } from '../helpers/live';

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
      ...body,
    },
    headers: lc.staffHeaders,
  });
  if (res.status !== 201) throw new Error(`schedule failed ${res.status} ${await res.text()}`);
  const s = await res.json<{ id: string; created_sessions: { id: string; scheduled_open_at: number }[] }>();
  const first = s.created_sessions[0];
  if (!first) throw new Error('no sessions');
  return { scheduleId: s.id, atid: first.id, at: first.scheduled_open_at };
}

describe('scheduled attendance open (cron)', () => {
  it('is registered on the per-minute cron', () => {
    expect(CRON_JOBS['* * * * *']?.map((j) => j.name)).toContain('scheduled-attendance');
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
    advance(missed.at - clock() + 3 * 60_000);
    const report = await scheduledAttendanceOpen(env);
    expect(report.missed).toBeGreaterThanOrEqual(1);
    expect((await d1Sheet(missed.atid))?.status).toBe('cancelled');
    expect((await d1Sheet(deleted.atid))?.status).toBe('cancelled');
    expect(await unitPhase(lc.stub, missed.atid)).toBeNull();
  });
});
