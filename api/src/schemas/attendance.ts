import { z } from 'zod';
import { pageQuery } from '../lib/cursor';
import { POLICY } from '../lib/policy';

const minutes = z.number().int().min(0).max(POLICY.ATT_WINDOW_MAX_MIN);
const radius = z
  .number()
  .int()
  .min(POLICY.ATT_GPS_RADIUS_MIN_M, 'attendance.errRadiusRange')
  .max(POLICY.ATT_GPS_RADIUS_MAX_M, 'attendance.errRadiusRange');
const lat = z.number().min(-90).max(90);
const lng = z.number().min(-180).max(180);
export const center = z.object({ lat, lng, accuracy_m: z.number().min(0).max(100_000) });

const windowOk = (b: { on_time_min?: number | undefined; late_min?: number | undefined }) => {
  const total = (b.on_time_min ?? POLICY.ATT_ON_TIME_MIN_DEFAULT) + (b.late_min ?? POLICY.ATT_LATE_MIN_DEFAULT);
  return total >= 1 && total <= POLICY.ATT_WINDOW_MAX_MIN;
};

export const createAttendanceBody = z
  .object({
    mode: z.enum(['manual', 'quick', 'gps']),
    title: z.string().trim().min(1).max(100).optional(),
    on_time_min: minutes.default(POLICY.ATT_ON_TIME_MIN_DEFAULT),
    late_min: minutes.default(POLICY.ATT_LATE_MIN_DEFAULT),
    record_late: z.boolean().default(true),
    code_required: z.boolean().default(false),
    radius_m: radius.optional(),
    center: center.optional(),
    /** quick/gps open immediately unless false (SDD §11.2). */
    open: z.boolean().default(true),
  })
  .refine(windowOk, { message: 'attendance.validation.windowRange', path: ['late_min'] })
  .refine((b) => !(b.mode === 'gps' && b.open && b.center === undefined), {
    message: 'attendance.validation.centerRequired',
    path: ['center'],
  });

export const updateAttendanceBody = z
  .object({
    rev: z.number().int().min(0),
    title: z.string().trim().min(1).max(100).optional(),
    on_time_min: minutes.optional(),
    late_min: minutes.optional(),
    record_late: z.boolean().optional(),
    code_required: z.boolean().optional(),
    radius_m: radius.optional(),
  })
  .refine(windowOk, { message: 'attendance.validation.windowRange', path: ['late_min'] });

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
});

export const patchRecordBody = z
  .object({
    rev: z.number().int().min(0),
    status: z.enum(['on_time', 'late', 'absent', 'leave']).optional(),
    leave_type: z.string().trim().min(1).max(30).nullable().optional(),
    gps_flag: z.literal('confirmed').optional(),
  })
  .refine((b) => b.status !== undefined || b.gps_flag !== undefined || b.leave_type !== undefined, {
    message: 'common.validation.nothingToUpdate',
  })
  .refine((b) => !(b.leave_type && b.status !== undefined && b.status !== 'leave'), {
    message: 'attendance.validation.leaveTypeOnlyForLeave',
    path: ['leave_type'],
  });

export const listQuery = pageQuery;
