/** Per-user defaults that follow the user across courses and devices. */
import { and, eq, ne } from 'drizzle-orm';
import { createDb, users, type Database } from '../../db';
import { read } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';

/** Stores [value] as the user's default; no write when it already is. */
export async function rememberAttendanceShowOnHome(env: Env, userId: string, value: boolean): Promise<void> {
  await createDb(env.UNICOU_DB)
    .update(users)
    .set({ attendanceShowOnHome: value })
    .where(and(eq(users.id, userId), ne(users.attendanceShowOnHome, value)));
}

/** What a teacher may leave out of a new sheet or schedule and get their last choice for (SDD §11.2). */
export interface AttendanceDefaults {
  on_time_min: number;
  late_min: number;
  record_late: boolean;
  code_required: boolean;
}

export const ATTENDANCE_DEFAULT_KEYS = ['code_required', 'late_min', 'on_time_min', 'record_late'] as const;

const POLICY_DEFAULTS: AttendanceDefaults = {
  on_time_min: POLICY.ATT_ON_TIME_MIN_DEFAULT,
  late_min: POLICY.ATT_LATE_MIN_DEFAULT,
  record_late: true,
  code_required: false,
};

/** The stored choices (only keys the teacher ever set, each type-checked; anything else is ignored). */
export function parseAttendanceDefaults(json: string | null | undefined): Partial<AttendanceDefaults> {
  if (json === null || json === undefined || json === '') return {};
  let raw: unknown;
  try {
    raw = JSON.parse(json);
  } catch {
    return {};
  }
  if (typeof raw !== 'object' || raw === null) return {};
  const r = raw as Record<string, unknown>;
  const out: Partial<AttendanceDefaults> = {};
  const minutes = (v: unknown) => typeof v === 'number' && Number.isInteger(v) && v >= 0 && v <= POLICY.ATT_WINDOW_MAX_MIN;
  if (minutes(r.on_time_min)) out.on_time_min = r.on_time_min as number;
  if (minutes(r.late_min)) out.late_min = r.late_min as number;
  if (typeof r.record_late === 'boolean') out.record_late = r.record_late;
  if (typeof r.code_required === 'boolean') out.code_required = r.code_required;
  return out;
}

/** Sorted keys, so an unchanged choice compares equal and costs no write. */
function canonical(d: Partial<AttendanceDefaults>): string | null {
  const keys = ATTENDANCE_DEFAULT_KEYS.filter((k) => d[k] !== undefined);
  if (keys.length === 0) return null;
  return JSON.stringify(Object.fromEntries(keys.map((k) => [k, d[k]])));
}

/** The defaults a new sheet starts from for this teacher: their last choices, POLICY for the rest (for GET /me). */
export function effectiveAttendanceDefaults(json: string | null | undefined): AttendanceDefaults {
  return { ...POLICY_DEFAULTS, ...parseAttendanceDefaults(json) };
}

export type AttendanceChoices = Partial<AttendanceDefaults> & { show_on_home?: boolean | undefined };

/** The teacher's last choices, for `resolveAttendanceSettings`. */
export const attendanceDefaultsRead = (db: Database, userId: string) =>
  read(
    [db.select({ show: users.attendanceShowOnHome, json: users.attendanceDefaultsJson }).from(users).where(eq(users.id, userId)).limit(1)],
    ([[row]]) => row,
  );

/**
 * The settings of a new sheet or schedule, given the teacher's row ([row]): every setting the body left out comes from their last
 * explicit choice (then POLICY); every setting the body gave becomes the new choice. At most one D1 row is written,
 * and none when nothing changed. A window that ends up out of range is a 422 on `late_min`, as if the body said it.
 */
export async function resolveAttendanceSettings(
  env: Env,
  userId: string,
  row: ReturnType<ReturnType<typeof attendanceDefaultsRead>['of']>,
  explicit: AttendanceChoices,
  /** Manual sheets: nothing is timed, so the body's values are used but not remembered. */
  opts: { remember: boolean } = { remember: true },
): Promise<AttendanceDefaults & { show_on_home: boolean }> {
  const stored = parseAttendanceDefaults(row?.json);
  const given: Partial<AttendanceDefaults> = {};
  for (const k of ATTENDANCE_DEFAULT_KEYS) if (explicit[k] !== undefined) (given as Record<string, unknown>)[k] = explicit[k];
  const settings: AttendanceDefaults = { ...POLICY_DEFAULTS, ...stored, ...given };
  const total = settings.on_time_min + settings.late_min;
  if (total < 1 || total > POLICY.ATT_WINDOW_MAX_MIN)
    throw new AppError('common.errValidation', { extra: { fields: { late_min: 'attendance.validation.windowRange' } } });
  const show = explicit.show_on_home ?? row?.show ?? true;
  const nextJson = canonical({ ...stored, ...given });
  const set: { attendanceDefaultsJson?: string | null; attendanceShowOnHome?: boolean } = {};
  if (opts.remember && (row?.json ?? null) !== nextJson) set.attendanceDefaultsJson = nextJson;
  if (opts.remember && explicit.show_on_home !== undefined && explicit.show_on_home !== row?.show)
    set.attendanceShowOnHome = explicit.show_on_home;
  if (row !== undefined && Object.keys(set).length > 0) await createDb(env.UNICOU_DB).update(users).set(set).where(eq(users.id, userId));
  return { ...settings, show_on_home: show };
}
