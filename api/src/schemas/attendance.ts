import * as z from 'zod';
import { pageQuery } from '../lib/cursor';
import { POLICY } from '../lib/policy';
import { isoDate, uuid } from './common';

const minutes = z.number().int().min(0).max(POLICY.ATT_WINDOW_MAX_MIN);
const radius = z
  .number()
  .int()
  .min(POLICY.ATT_GPS_RADIUS_MIN_M, 'attendance.errRadiusRange')
  .max(POLICY.ATT_GPS_RADIUS_MAX_M, 'attendance.errRadiusRange');
const lat = z.number().min(-90).max(90);
const lng = z.number().min(-180).max(180);
export const center = z.object({ lat, lng, accuracy_m: z.number().min(0).max(100_000) });

/**
 * Both minutes given: their sum is checked here. One left out: the other comes from the stored sheet or the
 * teacher's remembered choice, so the service checks the merged pair (same field and key).
 */
const windowOk = (b: { on_time_min?: number | undefined; late_min?: number | undefined }) => {
  if (b.on_time_min === undefined || b.late_min === undefined) return true;
  const total = b.on_time_min + b.late_min;
  return total >= 1 && total <= POLICY.ATT_WINDOW_MAX_MIN;
};

export const createAttendanceBody = z
  .object({
    mode: z.enum(['manual', 'quick', 'gps']),
    title: z.string().trim().min(1).max(100).optional(),
    /** Omitted = the teacher's last choice (then 3 / 5 / true / false); a given value becomes that choice (SDD §11.2). */
    on_time_min: minutes.optional(),
    late_min: minutes.optional(),
    record_late: z.boolean().optional(),
    code_required: z.boolean().optional(),
    radius_m: radius.optional(),
    center: center.optional(),
    /** quick/gps open immediately unless false (SDD §11.2). */
    open: z.boolean().default(true),
    /** false = students only see the open sheet inside the course, not on GET /me/home (SDD §22.10). Omitted = the teacher's last choice. */
    show_on_home: z.boolean().optional(),
  })
  .refine(windowOk, { error: 'attendance.validation.windowRange', path: ['late_min'] })
  .refine((b) => !(b.mode === 'gps' && b.open && b.center === undefined), {
    error: 'attendance.validation.centerRequired',
    path: ['center'],
  });

export const updateAttendanceBody = z
  .object({
    /** Required for settings changes; optional when the body only toggles `show_on_home`. */
    rev: z.number().int().min(0).optional(),
    title: z.string().trim().min(1).max(100).optional(),
    on_time_min: minutes.optional(),
    late_min: minutes.optional(),
    record_late: z.boolean().optional(),
    code_required: z.boolean().optional(),
    radius_m: radius.optional(),
    /** Any status, also while open (SDD §22.10). */
    show_on_home: z.boolean().optional(),
  })
  .refine(windowOk, { error: 'attendance.validation.windowRange', path: ['late_min'] })
  .refine((b) => Object.keys(b).some((k) => k !== 'rev'), { error: 'common.validation.nothingToUpdate' })
  .refine((b) => b.rev !== undefined || Object.keys(b).every((k) => k === 'show_on_home'), {
    error: 'attendance.validation.revRequired',
    path: ['rev'],
  });

export const openAttendanceBody = z.object({ center: center.optional(), radius_m: radius.optional() });

export const checkInBody = z.object({
  lat: lat.optional(),
  lng: lng.optional(),
  accuracy_m: z.number().min(0).max(100_000).optional(),
  code: z
    .string()
    .regex(/^\d{6}$/, 'attendance.validation.codeFormat')
    .optional(),
  device_id: z.string().min(1).max(64).optional(),
  /** The app's report that the OS flagged the location as mocked. Stored only as a flag for staff review. */
  mock_location: z.boolean().optional(),
});

/** Marks everybody nobody has marked yet; on time is the only thing it can say. */
export const bulkRecordsBody = z.object({ status: z.literal('on_time') });

/** The answer of the bulk mark, sent back to take it back. */
export const bulkUndoBody = z.object({
  records: z
    .array(z.object({ user_id: uuid, rev: z.number().int().min(1) }))
    .min(1)
    .max(POLICY.ROSTER_MAX),
});

export const patchRecordBody = z
  .object({
    rev: z.number().int().min(0),
    status: z.enum(['on_time', 'late', 'absent', 'leave']).optional(),
    leave_type: z.string().trim().min(1).max(30).nullable().optional(),
    gps_flag: z.literal('confirmed').optional(),
  })
  .refine((b) => b.status !== undefined || b.gps_flag !== undefined || b.leave_type !== undefined, {
    error: 'common.validation.nothingToUpdate',
  })
  .refine((b) => !(b.leave_type && b.status !== undefined && b.status !== 'leave'), {
    error: 'attendance.validation.leaveTypeOnlyForLeave',
    path: ['leave_type'],
  });

export const listQuery = pageQuery;
export const sheetListQuery = pageQuery.extend({ view: z.enum(['recent', 'upcoming']).default('recent') });

// ── schedules (T-ATT-09) ────────────────────────────────
function isTimeZone(tz: string): boolean {
  try {
    new Intl.DateTimeFormat('en-US', { timeZone: tz });
    return true;
  } catch {
    return false;
  }
}

const scheduleDate = isoDate('attendance.validation.dateFormat');
const SCHEDULE_MAX_SPAN_DAYS = 366;

export const createScheduleBody = z
  .object({
    mode: z.enum(['quick', 'gps']),
    start_date: scheduleDate,
    end_date: scheduleDate,
    /** 0 = Sunday … 6 = Saturday. */
    weekdays: z
      .array(z.number().int().min(0, 'attendance.validation.weekdays').max(6, 'attendance.validation.weekdays'))
      .min(1, 'attendance.validation.weekdays')
      .max(7, 'attendance.validation.weekdays'),
    time_of_day: z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'attendance.validation.timeFormat'),
    timezone: z
      .string()
      .min(1)
      .max(64)
      .refine((tz) => isTimeZone(tz), { error: 'attendance.validation.timezone' })
      .default('Asia/Taipei'),
    /** Omitted = the teacher's last choice, as for a sheet. */
    on_time_min: minutes.optional(),
    late_min: minutes.optional(),
    record_late: z.boolean().optional(),
    /** Every expanded sheet asks for the rotating code (SDD §10.11): someone must project it when the sheet opens. */
    code_required: z.boolean().optional(),
    radius_m: radius.optional(),
    /** Required for GPS: unattended sheets have no teacher device at open time. */
    center: center.optional(),
    /** Inherited by every expanded sheet (SDD §22.10). Omitted = the teacher's last choice. */
    show_on_home: z.boolean().optional(),
    /** Opt-in (SDD §22.17): only then does the cron open the sheets on time; otherwise the teacher opens them. */
    auto_open: z.boolean().default(false),
  })
  .refine(windowOk, { error: 'attendance.validation.windowRange', path: ['late_min'] })
  .refine((b) => b.mode !== 'gps' || b.center !== undefined, { error: 'attendance.validation.centerRequired', path: ['center'] })
  .refine((b) => b.end_date >= b.start_date, { error: 'attendance.validation.dateRange', path: ['end_date'] })
  .refine((b) => Date.parse(b.end_date) - Date.parse(b.start_date) <= SCHEDULE_MAX_SPAN_DAYS * 86_400_000, {
    error: 'attendance.validation.dateRange',
    path: ['end_date'],
  });

export const patchScheduleBody = z.object({ auto_open: z.boolean() });
