/**
 * Drizzle schema mirroring src/db/migrations (SDD §8.3). Migrations are hand-written SQL and are the
 * source of truth for CHECKs and partial indexes; test/db/schema.test.ts fails if columns drift.
 */
import { index, integer, primaryKey, real, sqliteTable, text } from 'drizzle-orm/sqlite-core';

const timestamps = {
  createdAt: integer('created_at').notNull(),
  updatedAt: integer('updated_at').notNull(),
  deletedAt: integer('deleted_at'),
};

// ── 帳號 ────────────────────────────────────────────────
export const users = sqliteTable(
  'users',
  {
    id: text('id').primaryKey(),
    email: text('email').notNull(),
    passwordHash: text('password_hash'),
    passwordParams: text('password_params'),
    displayName: text('display_name').notNull(),
    defaultStudentNo: text('default_student_no'),
    role: text('role', { enum: ['student', 'ta', 'teacher', 'admin'] })
      .notNull()
      .default('student'),
    teacherStatus: text('teacher_status', { enum: ['none', 'pending', 'approved'] })
      .notNull()
      .default('none'),
    isActive: integer('is_active', { mode: 'boolean' }).notNull().default(true),
    isBanned: integer('is_banned', { mode: 'boolean' }).notNull().default(false),
    tokenVersion: integer('token_version').notNull().default(0),
    emailVerifiedAt: integer('email_verified_at'),
    activatedAt: integer('activated_at'),
    locale: text('locale', { enum: ['zh-TW', 'en'] })
      .notNull()
      .default('zh-TW'),
    notifyPrefsJson: text('notify_prefs_json'),
    ...timestamps,
  },
  (t) => [index('ix_users_role').on(t.role, t.createdAt)],
);

export const refreshTokens = sqliteTable(
  'refresh_tokens',
  {
    jti: text('jti').primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    familyId: text('family_id').notNull(),
    clientKind: text('client_kind', { enum: ['web', 'native', 'web_bearer'] }).notNull(),
    deviceLabel: text('device_label'),
    issuedAt: integer('issued_at').notNull(),
    expiresAt: integer('expires_at').notNull(),
    rotatedAt: integer('rotated_at'),
    replacedBy: text('replaced_by'),
    revokedAt: integer('revoked_at'),
  },
  (t) => [index('ix_rt_family').on(t.familyId), index('ix_rt_user').on(t.userId, t.revokedAt), index('ix_rt_expiry').on(t.expiresAt)],
);

export const oneTimeTokens = sqliteTable(
  'one_time_tokens',
  {
    id: text('id').primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    purpose: text('purpose', { enum: ['activate', 'verify_email', 'reset_password'] }).notNull(),
    tokenHash: text('token_hash').notNull().unique(),
    expiresAt: integer('expires_at').notNull(),
    consumedAt: integer('consumed_at'),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [index('ix_ott_user_purpose').on(t.userId, t.purpose, t.consumedAt)],
);

// ── 課程與名單 ──────────────────────────────────────────
export const courses = sqliteTable('courses', {
  id: text('id').primaryKey(),
  ownerId: text('owner_id')
    .notNull()
    .references(() => users.id),
  title: text('title').notNull(),
  semester: text('semester'),
  description: text('description'),
  joinCode: text('join_code'),
  joinCodeEnabled: integer('join_code_enabled', { mode: 'boolean' }).notNull().default(true),
  visibleToStudents: integer('visible_to_students', { mode: 'boolean' }).notNull().default(true),
  studentHistoryEnabled: integer('student_history_enabled', { mode: 'boolean' }).notNull().default(true),
  settingsJson: text('settings_json'),
  statsRev: integer('stats_rev').notNull().default(0),
  rev: integer('rev').notNull().default(0),
  ...timestamps,
});

export const courseMembers = sqliteTable(
  'course_members',
  {
    courseId: text('course_id')
      .notNull()
      .references(() => courses.id),
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    courseRole: text('course_role', { enum: ['owner', 'ta', 'student'] }).notNull(),
    seatNo: integer('seat_no'),
    studentNo: text('student_no'),
    joinedVia: text('joined_via', { enum: ['import', 'manual', 'join_code', 'owner', 'invite'] }).notNull(),
    status: text('status', { enum: ['active', 'removed'] })
      .notNull()
      .default('active'),
    createdAt: integer('created_at').notNull(),
    removedAt: integer('removed_at'),
  },
  (t) => [
    primaryKey({ columns: [t.courseId, t.userId] }),
    index('ix_cm_user').on(t.userId, t.status),
    index('ix_cm_course_seat').on(t.courseId, t.status, t.seatNo),
  ],
);

export const rosterImports = sqliteTable('roster_imports', {
  id: text('id').primaryKey(),
  courseId: text('course_id')
    .notNull()
    .references(() => courses.id),
  createdBy: text('created_by')
    .notNull()
    .references(() => users.id),
  rowsJson: text('rows_json').notNull(),
  summaryJson: text('summary_json').notNull(),
  status: text('status', { enum: ['preview', 'committed', 'expired'] })
    .notNull()
    .default('preview'),
  expiresAt: integer('expires_at').notNull(),
  createdAt: integer('created_at').notNull(),
});

export const folders = sqliteTable('folders', {
  id: text('id').primaryKey(),
  courseId: text('course_id')
    .notNull()
    .references(() => courses.id),
  name: text('name').notNull(),
  sort: integer('sort').notNull().default(0),
  autoDate: text('auto_date'),
  createdAt: integer('created_at').notNull(),
  deletedAt: integer('deleted_at'),
});

// ── 稽核與佇列 ──────────────────────────────────────────
export const auditEvents = sqliteTable('audit_events', {
  id: text('id').primaryKey(),
  actorId: text('actor_id'),
  courseId: text('course_id'),
  action: text('action').notNull(),
  targetType: text('target_type'),
  targetId: text('target_id'),
  detailsJson: text('details_json'),
  ip: text('ip'),
  ua: text('ua'),
  requestId: text('request_id'),
  createdAt: integer('created_at').notNull(),
});

export const queueDedupe = sqliteTable('queue_dedupe', {
  key: text('key').primaryKey(),
  createdAt: integer('created_at').notNull(),
});

// ── 點名（0002）──────────────────────────────────────────
export const classSessions = sqliteTable('class_sessions', {
  id: text('id').primaryKey(),
  courseId: text('course_id')
    .notNull()
    .references(() => courses.id),
  date: text('date').notNull(),
  startedAt: integer('started_at').notNull(),
  endedAt: integer('ended_at'),
});

export const attendanceSchedules = sqliteTable('attendance_schedules', {
  id: text('id').primaryKey(),
  courseId: text('course_id')
    .notNull()
    .references(() => courses.id),
  mode: text('mode', { enum: ['quick', 'gps'] }).notNull(),
  startDate: text('start_date').notNull(),
  endDate: text('end_date').notNull(),
  weekdays: integer('weekdays').notNull(),
  timeOfDay: text('time_of_day').notNull(),
  timezone: text('timezone').notNull().default('Asia/Taipei'),
  onTimeMin: integer('on_time_min').notNull(),
  lateMin: integer('late_min').notNull(),
  recordLate: integer('record_late', { mode: 'boolean' }).notNull().default(true),
  radiusM: integer('radius_m').notNull().default(100),
  createdBy: text('created_by')
    .notNull()
    .references(() => users.id),
  createdAt: integer('created_at').notNull(),
  deletedAt: integer('deleted_at'),
});

export const ATTENDANCE_STATUSES = ['scheduled', 'open', 'closing', 'flushing', 'flush_failed', 'closed', 'cancelled'] as const;

export const attendanceSessions = sqliteTable('attendance_sessions', {
  id: text('id').primaryKey(),
  courseId: text('course_id')
    .notNull()
    .references(() => courses.id),
  classSessionId: text('class_session_id').references(() => classSessions.id),
  title: text('title').notNull(),
  mode: text('mode', { enum: ['manual', 'quick', 'gps'] }).notNull(),
  status: text('status', { enum: ATTENDANCE_STATUSES }).notNull(),
  onTimeMin: integer('on_time_min').notNull(),
  lateMin: integer('late_min').notNull(),
  recordLate: integer('record_late', { mode: 'boolean' }).notNull().default(true),
  codeRequired: integer('code_required', { mode: 'boolean' }).notNull().default(false),
  centerLat: real('center_lat'),
  centerLng: real('center_lng'),
  centerAccuracyM: real('center_accuracy_m'),
  radiusM: integer('radius_m').notNull().default(100),
  scheduledOpenAt: integer('scheduled_open_at'),
  openedAt: integer('opened_at'),
  closesAt: integer('closes_at'),
  closedAt: integer('closed_at'),
  closeReason: text('close_reason', { enum: ['manual', 'timer', 'hard_cap', 'course_deleted'] }),
  statusChangedAt: integer('status_changed_at').notNull(),
  flushedAt: integer('flushed_at'),
  recordCount: integer('record_count').notNull().default(0),
  scheduleId: text('schedule_id').references(() => attendanceSchedules.id),
  rev: integer('rev').notNull().default(0),
  createdBy: text('created_by')
    .notNull()
    .references(() => users.id),
  createdAt: integer('created_at').notNull(),
  deletedAt: integer('deleted_at'),
});

export const attendanceRecords = sqliteTable(
  'attendance_records',
  {
    attendanceId: text('attendance_id')
      .notNull()
      .references(() => attendanceSessions.id),
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    status: text('status', { enum: ['on_time', 'late', 'absent', 'leave'] }).notNull(),
    leaveType: text('leave_type'),
    checkedInAt: integer('checked_in_at'),
    source: text('source', { enum: ['self', 'staff', 'system'] })
      .notNull()
      .default('system'),
    lat: real('lat'),
    lng: real('lng'),
    accuracyM: real('accuracy_m'),
    distanceM: real('distance_m'),
    gpsFlag: text('gps_flag', { enum: ['none', 'out_of_range', 'low_accuracy', 'confirmed'] })
      .notNull()
      .default('none'),
    deviceId: text('device_id'),
    updatedBy: text('updated_by'),
    updatedAt: integer('updated_at').notNull(),
    rev: integer('rev').notNull().default(0),
  },
  (t) => [primaryKey({ columns: [t.attendanceId, t.userId] }), index('ix_ar_user').on(t.userId, t.attendanceId)],
);

export const allTables = {
  users,
  refreshTokens,
  oneTimeTokens,
  courses,
  courseMembers,
  rosterImports,
  folders,
  auditEvents,
  queueDedupe,
  classSessions,
  attendanceSchedules,
  attendanceSessions,
  attendanceRecords,
};
