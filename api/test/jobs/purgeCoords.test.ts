import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { purgeAttendanceCoords } from '../../src/services/attendance/attendance';
import { POLICY } from '../../src/lib/policy';
import { DAY } from '../../src/lib/time';
import { d1 } from '../pg';
import { clock, liveCourse } from '../helpers/live';

const old = () => clock() - (POLICY.ATT_GPS_RETENTION_DAYS + 2) * DAY;

async function sheet(lc: Awaited<ReturnType<typeof liveCourse>>, status: string, at: number): Promise<string> {
  const id = crypto.randomUUID();
  await d1
    .prepare(
      `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, center_lat, center_lng, center_accuracy_m, status_changed_at, flushed_at, created_by, created_at)
       VALUES (?, ?, 'S', 'gps', ?, 3, 5, 25.0, 121.5, 10, ?, ?, ?, ?)`,
    )
    .bind(id, lc.cid, status, at, status === 'closed' ? at : null, lc.teacher.id, at)
    .run();
  return id;
}

const centre = (id: string) =>
  d1
    .prepare(`SELECT center_lat, coords_purged_at FROM attendance_sessions WHERE id = ?`)
    .bind(id)
    .first<{ center_lat: number | null; coords_purged_at: number | null }>();

describe('purgeAttendanceCoords', () => {
  it('clears closed, cancelled and flush_failed sheets past retention; keeps recent and live ones', async () => {
    const lc = await liveCourse(0);
    const closed = await sheet(lc, 'closed', old());
    const cancelled = await sheet(lc, 'cancelled', old());
    const failed = await sheet(await liveCourse(0), 'flush_failed', old());
    const recent = await sheet(lc, 'cancelled', clock() - DAY);
    const live = await sheet(await liveCourse(0), 'closing', old());
    await purgeAttendanceCoords(env);
    for (const id of [closed, cancelled, failed])
      expect(await centre(id)).toMatchObject({ center_lat: null, coords_purged_at: expect.any(Number) as number });
    for (const id of [recent, live]) expect(await centre(id)).toMatchObject({ center_lat: 25, coords_purged_at: null });
  });

  it('clears the centre of schedules that are deleted or ended past retention, not active ones', async () => {
    const lc = await liveCourse(0);
    const mk = async (end: string, deletedAt: number | null) => {
      const id = crypto.randomUUID();
      await d1
        .prepare(
          `INSERT INTO attendance_schedules (id, course_id, mode, start_date, end_date, weekdays, time_of_day, on_time_min, late_min, center_lat, center_lng, created_by, created_at, deleted_at)
           VALUES (?, ?, 'gps', '2020-01-01', ?, 127, '09:00', 3, 5, 25.0, 121.5, ?, 1, ?)`,
        )
        .bind(id, lc.cid, end, lc.teacher.id, deletedAt)
        .run();
      return id;
    };
    const ended = await mk('2020-06-01', null);
    const deleted = await mk('2999-01-01', old());
    const active = await mk('2999-01-01', null);
    const res = await purgeAttendanceCoords(env);
    expect(res.schedules).toBeGreaterThanOrEqual(2);
    const lat = async (id: string) =>
      (await d1.prepare(`SELECT center_lat FROM attendance_schedules WHERE id = ?`).bind(id).first<{ center_lat: number | null }>())
        ?.center_lat;
    expect(await lat(ended)).toBeNull();
    expect(await lat(deleted)).toBeNull();
    expect(await lat(active)).toBe(25);
  });
});
