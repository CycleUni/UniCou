/** One attendance_sessions row, as the check-in code and the sign-in check (middleware/firstRead.ts) read it. */
import { and, eq, isNull } from 'drizzle-orm';
import { attendanceSessions, type Database } from '../../db';

export interface AttendanceRow {
  id: string;
  course_id: string;
  class_session_id: string | null;
  title: string;
  mode: 'manual' | 'quick' | 'gps';
  status: 'scheduled' | 'open' | 'closing' | 'flushing' | 'flush_failed' | 'closed' | 'cancelled';
  on_time_min: number;
  late_min: number;
  record_late: number;
  code_required: number;
  center_lat: number | null;
  center_lng: number | null;
  center_accuracy_m: number | null;
  radius_m: number;
  scheduled_open_at: number | null;
  opened_at: number | null;
  closes_at: number | null;
  closed_at: number | null;
  close_reason: string | null;
  status_changed_at: number;
  flushed_at: number | null;
  record_count: number;
  schedule_id: string | null;
  coords_purged_at: number | null;
  show_on_home: number;
  rev: number;
  created_by: string;
  created_at: number;
}

/** A drizzle attendance_sessions row in the original snake_case, 0/1 shape. */
export function toRow(r: typeof attendanceSessions.$inferSelect): AttendanceRow {
  return {
    id: r.id,
    course_id: r.courseId,
    class_session_id: r.classSessionId,
    title: r.title,
    mode: r.mode,
    status: r.status,
    on_time_min: r.onTimeMin,
    late_min: r.lateMin,
    record_late: r.recordLate ? 1 : 0,
    code_required: r.codeRequired ? 1 : 0,
    center_lat: r.centerLat,
    center_lng: r.centerLng,
    center_accuracy_m: r.centerAccuracyM,
    radius_m: r.radiusM,
    scheduled_open_at: r.scheduledOpenAt,
    opened_at: r.openedAt,
    closes_at: r.closesAt,
    closed_at: r.closedAt,
    close_reason: r.closeReason,
    status_changed_at: r.statusChangedAt,
    flushed_at: r.flushedAt,
    record_count: r.recordCount,
    schedule_id: r.scheduleId,
    coords_purged_at: r.coordsPurgedAt,
    show_on_home: r.showOnHome ? 1 : 0,
    rev: r.rev,
    created_by: r.createdBy,
    created_at: r.createdAt,
  };
}

export const attendanceStmt = (db: Database, id: string) =>
  db
    .select()
    .from(attendanceSessions)
    .where(and(eq(attendanceSessions.id, id), isNull(attendanceSessions.deletedAt)))
    .limit(1);
