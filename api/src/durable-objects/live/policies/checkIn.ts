/**
 * Check-in acceptance (SDD §10.3.8, §10.12, §11.2) — pure, unit-testable.
 *  - Accepted while phase=open (until closes_at + grace) or phase=closing until effective_end + grace.
 *  - Status: record_late=0 → on_time; else checked_in_at ≤ on_time_until → on_time (boundary is on time), else late.
 *  - GPS never rejects: accuracy > ATT_GPS_MAX_ACCURACY_M → low_accuracy; distance > radius → out_of_range.
 */
import { haversineM } from '../../../lib/geo';
import { POLICY } from '../../../lib/policy';

export type Phase = 'open' | 'closing' | 'flushing' | 'flush_failed' | 'closed';
export type GpsFlag = 'none' | 'out_of_range' | 'low_accuracy' | 'confirmed';

export interface AttendanceConfig {
  course_id: string;
  title: string;
  mode: 'quick' | 'gps';
  on_time_until: number;
  closes_at: number;
  record_late: boolean;
  code_required: boolean;
  center: { lat: number; lng: number; accuracy_m: number } | null;
  radius_m: number;
  roster_count: number;
}

/** The end of "on time" as the App counts down to it. A sheet that records nobody as late is on time to its very end. */
export const onTimeEnd = (onTimeUntil: number, closesAt: number | null, recordLate: boolean): number =>
  recordLate || closesAt === null ? onTimeUntil : closesAt;

export interface Geo {
  lat: number;
  lng: number;
  accuracy_m: number;
}

export type CheckInVerdict =
  | { ok: true; status: 'on_time' | 'late'; gps_flag: GpsFlag; distance_m: number | null }
  | { ok: false; code: 'attendance.errClosed' | 'attendance.errLocationRequired' };

export function judgeCheckIn(input: {
  phase: Phase;
  now: number;
  effectiveEndAt: number | null;
  config: AttendanceConfig;
  geo: Geo | undefined;
}): CheckInVerdict {
  const { phase, now, config: c } = input;
  const grace = POLICY.LIVE_SUBMIT_GRACE_MS;
  if (phase === 'open') {
    if (now > c.closes_at + grace) return { ok: false, code: 'attendance.errClosed' };
  } else if (phase === 'closing') {
    if (input.effectiveEndAt === null || now > input.effectiveEndAt + grace) return { ok: false, code: 'attendance.errClosed' };
  } else {
    return { ok: false, code: 'attendance.errClosed' };
  }

  let gps_flag: GpsFlag = 'none';
  let distance_m: number | null = null;
  if (c.mode === 'gps') {
    if (input.geo === undefined) return { ok: false, code: 'attendance.errLocationRequired' };
    if (c.center !== null) {
      distance_m = Math.round(haversineM(c.center, input.geo) * 10) / 10;
      if (input.geo.accuracy_m > POLICY.ATT_GPS_MAX_ACCURACY_M) gps_flag = 'low_accuracy';
      else if (distance_m > c.radius_m) gps_flag = 'out_of_range';
    }
  }
  const status = !c.record_late || now <= c.on_time_until ? 'on_time' : 'late';
  return { ok: true, status, gps_flag, distance_m };
}
