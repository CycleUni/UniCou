/**
 * Drizzle schema mirroring src/db/migrations (SDD §8.3). Migrations are hand-written SQL and are the
 * source of truth for CHECKs and partial indexes; test/db/schema.test.ts fails if columns drift.
 */
import { sql } from 'drizzle-orm';
import { type AnyPgColumn, index, jsonb, pgTable, primaryKey, smallint, text, timestamp, uniqueIndex } from 'drizzle-orm/pg-core';
import { integer, real } from './columns';

const timestamps = {
  createdAt: integer('created_at').notNull(),
  updatedAt: integer('updated_at').notNull(),
  deletedAt: integer('deleted_at'),
};

// ── Accounts ────────────────────────────────────────────────
export const users = pgTable(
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
    /** Only meaningful for role 'admin' (migrations 0001, 0002): 'super' = owner above all, 'platform' = site ops, 'school' = school staff. */
    adminScope: text('admin_scope', { enum: ['super', 'platform', 'school'] })
      .notNull()
      .default('platform'),
    isActive: integer('is_active', { mode: 'boolean' }).notNull().default(true),
    isBanned: integer('is_banned', { mode: 'boolean' }).notNull().default(false),
    tokenVersion: integer('token_version').notNull().default(0),
    emailVerifiedAt: integer('email_verified_at'),
    activatedAt: integer('activated_at'),
    locale: text('locale', { enum: ['zh-TW', 'en'] })
      .notNull()
      .default('zh-TW'),
    notifyPrefsJson: text('notify_prefs_json'),
    /** Personal class-period table (SDD §22.10, migration 0001); NULL = school default → built-in. */
    periodsJson: text('periods_json'),
    /** Self-selected or admin-assigned school (migration 0001); NULL = none. A school admin manages this school. */
    schoolId: text('school_id').references((): AnyPgColumn => schools.id),
    /** Default of attendance "show on students' Home" (migration 0001): the teacher's last choice, in every course. */
    attendanceShowOnHome: integer('attendance_show_on_home', { mode: 'boolean' }).notNull().default(true),
    /** The teacher's last term calendar pick for a new course (SDD §22.62, migration 0001_init.sql); NULL = their school's. */
    termRegion: text('term_region'),
    /**
     * The teacher's last explicit on-time / late minutes, record-late and code-required for a new attendance sheet or
     * schedule, in every course (migration 0001_init.sql; canonical JSON, see services/accounts/prefs.ts). NULL = POLICY defaults.
     */
    attendanceDefaultsJson: text('attendance_defaults_json'),
    /** Pending (never activated) invited account: deleted by the cleanup job after this time (migration 0001). */
    inviteExpiresAt: integer('invite_expires_at'),
    /** Public handle (SDD §22.13, migration 0001), stored lowercase; NULL = not chosen. Replaces the friend code. */
    username: text('username'),
    /**
     * Who sees the week timetable (migration 0001). New accounts start `private` (SDD §22.46): drizzle writes this
     * default on every insert (`$defaultFn`: in Postgres `.default()` would send DEFAULT, the column's own 'friends'). The column's own DEFAULT in D1 is still 'friends' (changing it means rebuilding
     * `users`), so a raw INSERT must name the value.
     */
    timetableVisibility: text('timetable_visibility', { enum: ['private', 'friends', 'public'] })
      .notNull()
      .$defaultFn(() => 'private'),
    /** Whether requests by username are accepted (migration 0001); a friend pass works either way. */
    friendRequestsOpen: integer('friend_requests_open', { mode: 'boolean' }).notNull().default(true),
    ...timestamps,
    /** SDD §22.10: a Home live socket may be open until then; CourseLive nudges only these members. Last, as in D1. */
    homeLiveUntil: integer('home_live_until'),
    /** Closed tips/notices (0005): a JSON array of short keys. Last, as ALTER TABLE ADD COLUMN puts it (raw INSERT … SELECT lists columns in this order). */
    dismissedHintsJson: text('dismissed_hints_json'),
    /** Newest UniAuth `standing.version` applied from a queue event (migration 0009); NULL = none yet. A lock or sanction event is applied only when its version is larger. */
    uniauthStandingVersion: integer('uniauth_standing_version'),
    /** Placeholder display name marker (migration 0012): 'guest' | 'deleted'; NULL = a chosen name, shown as stored. Last, as ALTER TABLE puts it. */
    displayNameKind: text('display_name_kind', { enum: ['guest', 'deleted'] }),
    /** The account's picture and who sees it, copied from UniAuth (migration 0031); NULL = no picture. Last, as ALTER TABLE puts them. */
    avatarUrl: text('avatar_url'),
    avatarVisibility: text('avatar_visibility', { enum: ['self', 'friends', 'everyone'] })
      .notNull()
      .default('self'),
  },
  (t) => [
    index('ix_users_role').on(t.role, t.createdAt),
    index('ix_users_school').on(t.schoolId),
    uniqueIndex('ux_users_username')
      .on(t.username)
      .where(sql`${t.username} IS NOT NULL`),
    index('ix_users_invite_expiry')
      .on(t.inviteExpiresAt)
      .where(sql`${t.inviteExpiresAt} IS NOT NULL`),
  ],
);

export const refreshTokens = pgTable(
  'refresh_tokens',
  {
    jti: text('jti').primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    familyId: text('family_id').notNull(),
    clientKind: text('client_kind', { enum: ['web', 'native'] }).notNull(),
    deviceLabel: text('device_label'),
    issuedAt: integer('issued_at').notNull(),
    expiresAt: integer('expires_at').notNull(),
    rotatedAt: integer('rotated_at'),
    replacedBy: text('replaced_by'),
    revokedAt: integer('revoked_at'),
    /** AUTH_BACKEND=uniauth (migration 0001_init.sql): UniAuth's token version when this session family started. */
    authTokenVersion: integer('auth_token_version'),
    /** When UniAuth last answered for this session (ms): the fail-open window counts from here. */
    authCheckedAt: integer('auth_checked_at'),
    /** Migration 0001_init.sql: an exam-only family (Safe Exam Browser sign-in, docs/05-seb-api.md §4.2) for this activity. */
    examActivityId: text('exam_activity_id'),
  },
  (t) => [
    index('ix_rt_family').on(t.familyId),
    index('ix_rt_user').on(t.userId, t.revokedAt),
    index('ix_rt_expiry').on(t.expiresAt),
    index('ix_rt_exam_active')
      .on(t.userId, t.examActivityId)
      .where(sql`${t.examActivityId} IS NOT NULL AND ${t.revokedAt} IS NULL`),
  ],
);

export const oneTimeTokens = pgTable(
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

// ── Courses and rosters ──────────────────────────────────────────
export const courses = pgTable('courses', {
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
  /** Course class-period table (SDD §22.10, migration 0001); NULL = school default → built-in. */
  periodsJson: text('periods_json'),
  /** Course archive (SDD §22.11, migration 0001); NULL = active. */
  archivedAt: integer('archived_at'),
  /** Department the course is reported under in the school's learning-alert statistics (migration 0001). */
  department: text('department'),
  rev: integer('rev').notNull().default(0),
  /** School-managed course (SDD §22.20, migration 0001): created by the roster sync, keyed "<term>|<course code>". */
  schoolId: text('school_id').references((): AnyPgColumn => schools.id),
  externalKey: text('external_key'),
  /** Students may write to the course's staff (migration 0002, SDD §22.24). */
  messagesOpen: integer('messages_open', { mode: 'boolean' }).notNull().default(false),
  /** Sample course made with one tap (migration 0001_init.sql, SDD §22.44). */
  isSample: integer('is_sample', { mode: 'boolean' }).notNull().default(false),
  ...timestamps,
  /** The primary teacher deleted their account (migration 0001_init.sql, SDD §22.39): archived until a new one is assigned. */
  ownerDeletedAt: integer('owner_deleted_at'),
  /** SDD §22.62 (migration 0001_init.sql): the term calendar `semester` is written in, and that term's bounds (NULL: names no term). */
  termRegion: text('term_region'),
  termStartsAt: integer('term_starts_at'),
  termEndsAt: integer('term_ends_at'),
  /** Archived by the daily job once its term has ended (lifecycle.archiveEndedTerms); false after the teacher unarchived it past the end. */
  autoArchive: integer('auto_archive', { mode: 'boolean' }).notNull().default(true),
  /** SDD §22.71 (migration 0013): what the bounds above are: a school term, dates picked by hand, or no end at all. */
  dateMode: text('date_mode', { enum: ['term', 'range', 'open'] })
    .notNull()
    .default('term'),
});

export const courseMembers = pgTable(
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
    /** Auditing student (SDD §22.43): takes part like any student, counts in no scoring statistic. */
    auditing: integer('auditing', { mode: 'boolean' }).notNull().default(false),
    /** Trust in `studentNo` (SDD §22.69): claimed (typed at joining) / confirmed (staff or roster) / conflict. NULL = no number. */
    studentNoState: text('student_no_state', { enum: ['claimed', 'confirmed', 'conflict'] }),
    /** Written with every `studentNo` (SDD §22.69): a file, the school sync or staff gave it / the student typed it. NULL = no number, or unknown. */
    studentNoFromRoster: integer('student_no_from_roster', { mode: 'boolean' }),
    /** The number they joined by code with and did not get, as somebody held it (SDD §22.69). Read it with `takenNoSql`; for staff only. */
    studentNoTaken: text('student_no_taken'),
  },
  (t) => [
    primaryKey({ columns: [t.courseId, t.userId] }),
    index('ix_cm_user').on(t.userId, t.status),
    index('ix_cm_course_seat').on(t.courseId, t.status, t.seatNo),
  ],
);

export const rosterImports = pgTable('roster_imports', {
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

/** The class list staff chose to keep (SDD §22.89, migration 0020). */
export const courseRosters = pgTable('course_rosters', {
  courseId: text('course_id')
    .primaryKey()
    .references(() => courses.id),
  rows: jsonb('rows').$type<{ student_no: string; name: string; group: string | null }[]>().notNull(),
  savedAt: timestamp('saved_at', { withTimezone: true, mode: 'date' }).notNull(),
});

// ── Roster freezes and add/drop reconciliation (SDD §22.43)──────────────
export const rosterFreezes = pgTable('roster_freezes', {
  id: text('id').primaryKey(),
  courseId: text('course_id')
    .notNull()
    .references(() => courses.id),
  frozenAt: integer('frozen_at').notNull(),
  frozenBy: text('frozen_by').notNull(),
  studentCount: integer('student_count').notNull(),
  studentIdsJson: text('student_ids_json').notNull(),
  unfrozenAt: integer('unfrozen_at'),
  unfrozenBy: text('unfrozen_by'),
});

export const rosterDiffs = pgTable('roster_diffs', {
  id: text('id').primaryKey(),
  courseId: text('course_id')
    .notNull()
    .references(() => courses.id),
  source: text('source', { enum: ['import', 'sync'] }).notNull(),
  applied: integer('applied', { mode: 'boolean' }).notNull().default(true),
  addedJson: text('added_json').notNull().default('[]'),
  removedJson: text('removed_json').notNull().default('[]'),
  missingJson: text('missing_json').notNull().default('[]'),
  createdBy: text('created_by').notNull(),
  createdAt: integer('created_at').notNull(),
});

// ── Groups (T-ROS-08 to 10)─────────────────────────────
export const groups = pgTable('groups', {
  id: text('id').primaryKey(),
  courseId: text('course_id')
    .notNull()
    .references(() => courses.id),
  name: text('name').notNull(),
  sort: integer('sort').notNull().default(0),
  createdAt: integer('created_at').notNull(),
  deletedAt: integer('deleted_at'),
  /** Number of a system default group name (migration 0012), rendered per viewer locale; NULL = a chosen name. Last, as ALTER TABLE puts it. */
  defaultNumber: integer('default_number'),
});

export const groupMembers = pgTable(
  'group_members',
  {
    groupId: text('group_id')
      .notNull()
      .references(() => groups.id),
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    courseId: text('course_id')
      .notNull()
      .references(() => courses.id),
  },
  (t) => [primaryKey({ columns: [t.groupId, t.userId] }), index('ix_gm_user').on(t.userId)],
);

export const folders = pgTable('folders', {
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

/** Weekly meetings (timetable, SDD §22.10) as class-period ranges; weekday 0 = Sunday. */
export const courseMeetings = pgTable(
  'course_meetings',
  {
    id: text('id').primaryKey(),
    courseId: text('course_id')
      .notNull()
      .references(() => courses.id),
    weekday: integer('weekday').notNull(),
    /** 0-based inclusive indices into the course's effective period table (migration 0001). */
    periodFrom: integer('period_from').notNull(),
    periodTo: integer('period_to').notNull(),
    location: text('location'),
    sort: integer('sort').notNull().default(0),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [index('ix_cmt_course').on(t.courseId, t.weekday, t.periodFrom)],
);

/** Personal timetable entries (migration 0001): a user's own classes, as period ranges of their effective table. */
export const personalTimetableEntries = pgTable(
  'personal_timetable_entries',
  {
    id: text('id').primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    title: text('title').notNull(),
    weekday: integer('weekday').notNull(),
    periodFrom: integer('period_from').notNull(),
    periodTo: integer('period_to').notNull(),
    location: text('location'),
    teacher: text('teacher'),
    sort: integer('sort').notNull().default(0),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [index('ix_pte_user').on(t.userId, t.weekday, t.periodFrom)],
);

/** Earlier versions of those entries (migration 0021), for undoing an edit or a deletion. */
export const personalTimetableHistory = pgTable(
  'personal_timetable_history',
  {
    id: text('id').primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.id, { onDelete: 'cascade' }),
    entryId: text('entry_id').notNull(),
    action: text('action', { enum: ['edit', 'delete'] }).notNull(),
    title: text('title').notNull(),
    weekday: integer('weekday').notNull(),
    periodFrom: integer('period_from').notNull(),
    periodTo: integer('period_to').notNull(),
    location: text('location'),
    teacher: text('teacher'),
    sort: integer('sort').notNull().default(0),
    createdAt: integer('created_at').notNull(),
    removedAt: timestamp('removed_at', { withTimezone: true, mode: 'date' }).notNull(),
  },
  (t) => [index('ix_pth_user').on(t.userId, t.removedAt.desc(), t.id), index('ix_pth_removed').on(t.removedAt)],
);

/** Friend pairs (migration 0001): one row per pair, lower user id first. */
export const friendships = pgTable(
  'friendships',
  {
    userLo: text('user_lo')
      .notNull()
      .references(() => users.id),
    userHi: text('user_hi')
      .notNull()
      .references(() => users.id),
    requestedBy: text('requested_by')
      .notNull()
      .references(() => users.id),
    status: text('status', { enum: ['pending', 'accepted'] }).notNull(),
    createdAt: integer('created_at').notNull(),
    acceptedAt: integer('accepted_at'),
  },
  (t) => [primaryKey({ columns: [t.userLo, t.userHi] }), index('ix_friendships_hi').on(t.userHi)],
);

/** Sign-in methods (migrations 0001, 0001_init.sql): at most one identity per provider per account. */
export const userIdentities = pgTable(
  'user_identities',
  {
    /** 'sso' = the e-mail/password stand-in; 'school' = a school's identity provider, subject "<school_id>:<sub>". */
    provider: text('provider', { enum: ['google', 'apple', 'sso', 'school'] }).notNull(),
    subject: text('subject').notNull(),
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    email: text('email'),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.provider, t.subject] }), uniqueIndex('ux_identities_user_provider').on(t.userId, t.provider)],
);

/** Versions UniAuth announced with `consent.changed` (migration 0001_init.sql); see services/accounts/termsVersion.ts. */
export const uniauthTerms = pgTable('uniauth_terms', {
  document: text('document').primaryKey(),
  version: text('version').notNull(),
  changedAt: integer('changed_at').notNull(),
});

/** Terms of Service / Privacy Policy consent (migration 0001): one row per accepted POLICY.TERMS_VERSION. */
export const userConsents = pgTable(
  'user_consents',
  {
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    version: text('version').notNull(),
    acceptedAt: integer('accepted_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.userId, t.version] })],
);

/** Passkeys (migration 0001, SDD §22.16): WebAuthn credentials used as a second factor. */
export const userPasskeys = pgTable(
  'user_passkeys',
  {
    id: text('id').primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    publicKey: text('public_key').notNull(),
    counter: integer('counter').notNull().default(0),
    transports: text('transports'),
    name: text('name').notNull(),
    createdAt: integer('created_at').notNull(),
    lastUsedAt: integer('last_used_at'),
  },
  (t) => [index('ix_passkeys_user').on(t.userId)],
);

export const webauthnChallenges = pgTable('webauthn_challenges', {
  id: text('id').primaryKey(),
  userId: text('user_id')
    .notNull()
    .references(() => users.id),
  kind: text('kind', { enum: ['register', 'verify'] }).notNull(),
  challenge: text('challenge').notNull(),
  expiresAt: integer('expires_at').notNull(),
});

/** Which sign-in session (refresh family) passed the passkey step, and when. */
export const sessionSecondFactors = pgTable('session_second_factors', {
  familyId: text('family_id').primaryKey(),
  userId: text('user_id')
    .notNull()
    .references(() => users.id),
  verifiedAt: integer('verified_at').notNull(),
  /** 'passkey': the local passkey step; 'sign_in': the sign-in itself was not with a password (migration 0016). */
  method: text('method', { enum: ['passkey', 'sign_in'] })
    .notNull()
    .default('passkey'),
});

/** A school (migration 0001): its own class-period table, else the platform default (platform_settings) → built-in. */
export const schools = pgTable(
  'schools',
  {
    id: text('id').primaryKey(),
    name: text('name').notNull(),
    periodsJson: text('periods_json'),
    createdAt: integer('created_at').notNull(),
    updatedAt: integer('updated_at').notNull(),
    updatedBy: text('updated_by'),
    /** The school in UniAuth's shared registry (SDD §22.42, migration 0001_init.sql), e.g. TW-NTU; NULL = only UniCou knows it. */
    uniauthId: text('uniauth_id'),
    uniauthDomainsJson: text('uniauth_domains_json'),
    uniauthStudentDomain: text('uniauth_student_domain'),
    uniauthActive: integer('uniauth_active', { mode: 'boolean' }),
    /** UniCou's own: affiliation values that mean staff (NULL = built-in list). */
    staffAffiliationsJson: text('staff_affiliations_json'),
    autoApproveStaffDomain: integer('auto_approve_staff_domain', { mode: 'boolean' }).notNull().default(false),
    /** The school's term calendar (SDD §22.62, migration 0001_init.sql); NULL = the platform default (tw). */
    termRegion: text('term_region'),
  },
  (t) => [
    uniqueIndex('ux_schools_name').on(sql`lower(${t.name})`),
    uniqueIndex('ux_schools_uniauth')
      .on(t.uniauthId)
      .where(sql`${t.uniauthId} IS NOT NULL`),
  ],
);

/** What the school's sign-in said about a person, via UniAuth (SDD §22.42, migration 0001_init.sql). */
export const userSchoolIdentities = pgTable('user_school_identities', {
  userId: text('user_id')
    .primaryKey()
    .references(() => users.id, { onDelete: 'cascade' }),
  uniauthSchoolId: text('uniauth_school_id'),
  studentNo: text('student_no'),
  affiliation: text('affiliation'),
  verifiedAt: integer('verified_at'),
  /** An admin rejected or demoted them: no automatic promotion to teacher any more. */
  autoTeacherBlockedAt: integer('auto_teacher_blocked_at'),
});

/** Teachers who made themselves one and are not proven yet (SDD §22.108, migration 0037); no row = nothing to prove. */
export const selfTeachers = pgTable('self_teachers', {
  userId: text('user_id')
    .primaryKey()
    .references(() => users.id, { onDelete: 'cascade' }),
  /** When they became a teacher, in ms like the application it comes from. */
  since: integer('since').notNull(),
  /** When they were told that they go back to student; NULL = not yet. */
  notifiedAt: integer('notified_at'),
});

/** Teacher invitation links (SDD §22.114, migration 0043). Milliseconds. */
export const teacherInvites = pgTable(
  'teacher_invites',
  {
    id: text('id').primaryKey(),
    schoolId: text('school_id')
      .notNull()
      .references(() => schools.id, { onDelete: 'cascade' }),
    tokenHash: text('token_hash').notNull(),
    createdBy: text('created_by').references((): AnyPgColumn => users.id, { onDelete: 'set null' }),
    createdAt: integer('created_at').notNull(),
    expiresAt: integer('expires_at').notNull(),
    endedAt: integer('ended_at'),
  },
  (t) => [uniqueIndex('ux_teacher_invites_token').on(t.tokenHash), index('ix_teacher_invites_school').on(t.schoolId, t.createdAt.desc())],
);

/** Teacher applications (A-07, SDD §22.33, migration 0001_init.sql; 0142 dropped unit_title / note): at most one pending row per user. */
export const teacherApplications = pgTable(
  'teacher_applications',
  {
    id: text('id').primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.id, { onDelete: 'cascade' }),
    /** Whose admins review it; NULL = the platform admins. */
    schoolId: text('school_id').references(() => schools.id),
    status: text('status', { enum: ['pending', 'approved', 'rejected', 'withdrawn'] })
      .notNull()
      .default('pending'),
    rejectReason: text('reject_reason'),
    reviewedBy: text('reviewed_by').references((): AnyPgColumn => users.id),
    reviewedAt: integer('reviewed_at'),
    closedVia: text('closed_via', { enum: ['self', 'admin', 'sso', 'roster', 'merge', 'ban', 'delete'] }),
    /** SDD §22.42 (migration 0001_init.sql): the address was on the school's mailbox domain when they applied. */
    schoolEmail: integer('school_email', { mode: 'boolean' }).notNull().default(false),
    /** The rule that approved it without a reviewer. */
    autoRule: text('auto_rule', { enum: ['staff_email'] }),
    /** The invitation link it was sent through (SDD §22.114). */
    inviteId: text('invite_id').references(() => teacherInvites.id, { onDelete: 'set null' }),
    createdAt: integer('created_at').notNull(),
    updatedAt: integer('updated_at').notNull(),
  },
  (t) => [
    uniqueIndex('ux_teacher_apps_pending')
      .on(t.userId)
      .where(sql`${t.status} = 'pending'`),
    index('ix_teacher_apps_user').on(t.userId, t.createdAt),
    index('ix_teacher_apps_status').on(t.status, t.schoolId, t.createdAt),
    index('ix_teacher_apps_invite')
      .on(t.inviteId)
      .where(sql`${t.inviteId} IS NOT NULL`),
  ],
);

/** A school's OAuth 2.0 / OpenID Connect provider (SDD §22.20, migration 0001). */
export const schoolSso = pgTable('school_sso', {
  schoolId: text('school_id')
    .primaryKey()
    .references(() => schools.id),
  enabled: integer('enabled', { mode: 'boolean' }).notNull().default(false),
  buttonLabel: text('button_label'),
  issuer: text('issuer'),
  authorizationEndpoint: text('authorization_endpoint').notNull(),
  tokenEndpoint: text('token_endpoint').notNull(),
  userinfoEndpoint: text('userinfo_endpoint'),
  jwksUri: text('jwks_uri'),
  clientId: text('client_id').notNull(),
  clientSecretSealed: text('client_secret_sealed'),
  scopes: text('scopes').notNull().default('openid email profile'),
  claimsJson: text('claims_json').notNull().default('{}'),
  emailDomainsJson: text('email_domains_json').notNull().default('[]'),
  updatedAt: integer('updated_at').notNull(),
  updatedBy: text('updated_by'),
});

/** A school sign-in in flight (migration 0001): consumed once by the callback. */
export const ssoFlows = pgTable('sso_flows', {
  stateHash: text('state_hash').primaryKey(),
  schoolId: text('school_id').notNull(),
  nonce: text('nonce').notNull(),
  codeVerifier: text('code_verifier').notNull(),
  client: text('client', { enum: ['web', 'native'] }).notNull(),
  bindingHash: text('binding_hash').notNull(),
  returnTo: text('return_to'),
  expiresAt: integer('expires_at').notNull(),
  consumedAt: integer('consumed_at'),
  createdAt: integer('created_at').notNull(),
});

/** Native school sign-in hand-off code (migration 0001). */
export const ssoHandoffs = pgTable('sso_handoffs', {
  codeHash: text('code_hash').primaryKey(),
  userId: text('user_id')
    .notNull()
    .references(() => users.id),
  bindingHash: text('binding_hash').notNull(),
  created: integer('created', { mode: 'boolean' }).notNull().default(false),
  /** School sign-in through UniAuth (migration 0001_init.sql): the token version the session will start with. */
  authTokenVersion: integer('auth_token_version'),
  /** Through UniAuth: when it was proven with something other than a password, else null (migration 0016). */
  provenAt: integer('proven_at'),
  expiresAt: integer('expires_at').notNull(),
  consumedAt: integer('consumed_at'),
  createdAt: integer('created_at').notNull(),
});

/** A school's enrollment API, polled by the roster-sync job (migration 0001). */
export const schoolRosterSources = pgTable('school_roster_sources', {
  schoolId: text('school_id')
    .primaryKey()
    .references(() => schools.id),
  enabled: integer('enabled', { mode: 'boolean' }).notNull().default(false),
  url: text('url').notNull(),
  tokenSealed: text('token_sealed'),
  term: text('term').notNull(),
  /** A sync in progress: the next page to fetch (NULL = start over at the next run). */
  cursor: text('cursor'),
  lastRunAt: integer('last_run_at'),
  updatedAt: integer('updated_at').notNull(),
  updatedBy: text('updated_by'),
});

/** One roster sync run (migration 0001). */
export const schoolRosterSyncs = pgTable('school_roster_syncs', {
  id: text('id').primaryKey(),
  schoolId: text('school_id')
    .notNull()
    .references(() => schools.id),
  source: text('source', { enum: ['upload', 'api'] }).notNull(),
  term: text('term').notNull(),
  status: text('status', { enum: ['done', 'failed'] }).notNull(),
  summaryJson: text('summary_json').notNull(),
  createdBy: text('created_by'),
  createdAt: integer('created_at').notNull(),
});

/** School import (migration 0046, SDD §22.116): where rows come from. Empty until the console edits sources; school_roster_sources is in use until then. */
export const importSources = pgTable('import_sources', {
  id: text('id').primaryKey(),
  schoolId: text('school_id')
    .notNull()
    .references(() => schools.id),
  name: text('name').notNull(),
  kind: text('kind', { enum: ['file', 'api'] }).notNull(),
  enabled: integer('enabled', { mode: 'boolean' }).notNull().default(false),
  configJson: text('config_json').notNull(),
  secretSealed: text('secret_sealed'),
  term: text('term'),
  autoApply: integer('auto_apply', { mode: 'boolean' }).notNull().default(false),
  hour: integer('hour'),
  lastRunAt: integer('last_run_at'),
  updatedBy: text('updated_by'),
  updatedAt: integer('updated_at').notNull(),
});

export type ImportRunStatus = 'collecting' | 'checking' | 'ready' | 'held' | 'applying' | 'done' | 'cancelled' | 'failed';

export const importRuns = pgTable('import_runs', {
  id: text('id').primaryKey(),
  schoolId: text('school_id')
    .notNull()
    .references(() => schools.id),
  sourceId: text('source_id'),
  term: text('term').notNull(),
  fileName: text('file_name'),
  status: text('status').$type<ImportRunStatus>().notNull(),
  expectedRows: integer('expected_rows').notNull(),
  anyTeacher: integer('any_teacher', { mode: 'boolean' }).notNull().default(false),
  heldJson: text('held_json'),
  countsJson: text('counts_json'),
  lease: text('lease'),
  leaseUntil: integer('lease_until'),
  attempts: integer('attempts').notNull().default(0),
  error: text('error'),
  createdBy: text('created_by').notNull(),
  createdAt: integer('created_at').notNull(),
  appliedBy: text('applied_by'),
  appliedAt: integer('applied_at'),
  endedAt: integer('ended_at'),
  updatedAt: integer('updated_at').notNull(),
  rowsPurged: integer('rows_purged', { mode: 'boolean' }).notNull().default(false),
});

export const importRows = pgTable(
  'import_rows',
  {
    runId: text('run_id')
      .notNull()
      .references(() => importRuns.id),
    n: integer('n').notNull(),
    courseCode: text('course_code').notNull(),
    courseTitle: text('course_title').notNull(),
    kind: text('kind', { enum: ['member', 'meeting'] })
      .notNull()
      .default('member'),
    role: text('role', { enum: ['teacher', 'ta', 'student'] }),
    email: text('email'),
    name: text('name'),
    studentNo: text('student_no'),
    weekday: integer('weekday'),
    periodFrom: text('period_from'),
    periodTo: text('period_to'),
    place: text('place'),
    action: text('action', { enum: ['add', 'remove', 'error'] }),
    error: text('error'),
  },
  (t) => [primaryKey({ columns: [t.runId, t.n] })],
);

export const importCourses = pgTable(
  'import_courses',
  {
    runId: text('run_id')
      .notNull()
      .references(() => importRuns.id),
    code: text('code').notNull(),
    title: text('title').notNull(),
    courseId: text('course_id'),
    state: text('state', { enum: ['new', 'changed', 'unchanged', 'refused', 'missing'] }).notNull(),
    seq: integer('seq').notNull(),
    pos: integer('pos'),
    added: integer('added').notNull().default(0),
    removed: integer('removed').notNull().default(0),
    changed: integer('changed').notNull().default(0),
    imported: integer('imported').notNull().default(0),
    rowErrors: integer('row_errors').notNull().default(0),
    errorsJson: text('errors_json').notNull().default('[]'),
    overShare: integer('over_share', { mode: 'boolean' }).notNull().default(false),
    result: text('result', { enum: ['done', 'failed'] }),
    resultAdded: integer('result_added'),
    resultRemoved: integer('result_removed'),
    resultErrors: integer('result_errors'),
    resultError: text('result_error'),
  },
  (t) => [primaryKey({ columns: [t.runId, t.code] })],
);

/** A school's terms (migration 0046); the console that edits them comes with step 2 of the import design. */
export const schoolTerms = pgTable(
  'school_terms',
  {
    schoolId: text('school_id')
      .notNull()
      .references(() => schools.id),
    code: text('code').notNull(),
    name: text('name').notNull(),
    firstDay: text('first_day').notNull(),
    lastDay: text('last_day').notNull(),
  },
  (t) => [primaryKey({ columns: [t.schoolId, t.code] })],
);

/** Deployment-wide settings set by platform admins (migration 0001); key `school.periods` = school period table. */
export const platformSettings = pgTable('platform_settings', {
  key: text('key').primaryKey(),
  valueJson: text('value_json').notNull(),
  updatedAt: integer('updated_at').notNull(),
  updatedBy: text('updated_by'),
});

// ── Audit and queues ──────────────────────────────────────────
export const auditEvents = pgTable('audit_events', {
  id: text('id').primaryKey(),
  actorId: text('actor_id'),
  courseId: text('course_id'),
  action: text('action').notNull(),
  targetType: text('target_type'),
  targetId: text('target_id'),
  detailsJson: text('details_json'),
  ip: text('ip'),
  ua: text('ua'),
  createdAt: integer('created_at').notNull(),
  /** The school an administrator's action concerns (migration 0041); last, as in the table. */
  schoolId: text('school_id'),
});

// ── Reports and blocks (SDD §22.63)──────────────────────────
export const userBlocks = pgTable(
  'user_blocks',
  {
    blockerId: text('blocker_id').notNull(),
    blockedId: text('blocked_id').notNull(),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.blockerId, t.blockedId] }), index('ix_user_blocks_blocked').on(t.blockedId)],
);

export const contentReports = pgTable(
  'content_reports',
  {
    id: text('id').primaryKey(),
    reporterId: text('reporter_id').notNull(),
    kind: text('kind', { enum: ['reply', 'question', 'user', 'question_set'] }).notNull(),
    targetId: text('target_id').notNull(),
    courseId: text('course_id'),
    reason: text('reason', { enum: ['spam', 'harassment', 'inappropriate', 'other'] }).notNull(),
    note: text('note'),
    status: text('status', { enum: ['open', 'resolved'] })
      .notNull()
      .default('open'),
    resolvedBy: text('resolved_by'),
    resolvedAt: integer('resolved_at'),
    createdAt: integer('created_at').notNull(),
    /** A shared question set's owner and its text when it was reported (migration 0018_question_set_sharing.sql); null otherwise. */
    ownerId: text('owner_id'),
    snapshot: text('snapshot'),
  },
  (t) => [
    uniqueIndex('ux_content_reports_once').on(t.reporterId, t.kind, t.targetId),
    index('ix_content_reports_course').on(t.courseId, t.status, t.createdAt),
    index('ix_content_reports_status').on(t.status, t.createdAt),
    index('ix_cr_owner')
      .on(t.ownerId)
      .where(sql`${t.ownerId} IS NOT NULL`),
  ],
);

// ── read-through cache versions──────────────────────
export const cacheVersions = pgTable('cache_versions', {
  ns: text('ns').primaryKey(),
  version: integer('version').notNull().default(0),
});

export const queueDedupe = pgTable('queue_dedupe', {
  key: text('key').primaryKey(),
  createdAt: integer('created_at').notNull(),
});

// ── Attendance (0002)──────────────────────────────────────────
export const classSessions = pgTable('class_sessions', {
  id: text('id').primaryKey(),
  courseId: text('course_id')
    .notNull()
    .references(() => courses.id),
  date: text('date').notNull(),
  startedAt: integer('started_at').notNull(),
  endedAt: integer('ended_at'),
});

export const attendanceSchedules = pgTable('attendance_schedules', {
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
  // fixed classroom center for unattended GPS sheets.
  centerLat: real('center_lat'),
  centerLng: real('center_lng'),
  centerAccuracyM: real('center_accuracy_m'),
  // sheets expanded from the schedule inherit it.
  showOnHome: integer('show_on_home', { mode: 'boolean' }).notNull().default(true),
  // opt-in — the cron opens the schedule's sheets only while this is on (off by default).
  autoOpen: integer('auto_open', { mode: 'boolean' }).notNull().default(false),
  // sheets expanded from the schedule inherit it.
  codeRequired: integer('code_required', { mode: 'boolean' }).notNull().default(false),
});

export const ATTENDANCE_STATUSES = ['scheduled', 'open', 'closing', 'flushing', 'flush_failed', 'closed', 'cancelled'] as const;

export const attendanceSessions = pgTable('attendance_sessions', {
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
  // ATT_GPS_RETENTION_DAYS purge marker.
  coordsPurgedAt: integer('coords_purged_at'),
  // 0 = not listed in students' GET /me/home (they see it only inside the course).
  showOnHome: integer('show_on_home', { mode: 'boolean' }).notNull().default(true),
});

export const attendanceRecords = pgTable(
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
    /** 1 when the app reported a mocked location (flag only; migration 0007). */
    mockLocation: integer('mock_location'),
  },
  (t) => [
    primaryKey({ columns: [t.attendanceId, t.userId] }),
    index('ix_ar_user').on(t.userId, t.attendanceId),
    index('ix_ar_device')
      .on(t.attendanceId, t.deviceId)
      .where(sql`${t.deviceId} IS NOT NULL`),
  ],
);

// ── Questions and answers (0003)────────────────────────────────────
export const ACTIVITY_STATUSES = ['draft', 'ready', 'scheduled', 'open', 'closing', 'flushing', 'flush_failed', 'closed'] as const;

export const activities = pgTable(
  'activities',
  {
    id: text('id').primaryKey(),
    courseId: text('course_id')
      .notNull()
      .references(() => courses.id),
    folderId: text('folder_id').references(() => folders.id),
    kind: text('kind', { enum: ['question', 'quick', 'set', 'exam', 'peer'] }).notNull(),
    title: text('title').notNull(),
    status: text('status', { enum: ACTIVITY_STATUSES }).notNull(),
    answerMode: text('answer_mode', { enum: ['individual', 'group'] })
      .notNull()
      .default('individual'),
    anonymous: integer('anonymous', { mode: 'boolean' }).notNull().default(false),
    allowRevise: integer('allow_revise', { mode: 'boolean' }).notNull().default(false),
    revealed: integer('revealed', { mode: 'boolean' }).notNull().default(false),
    showNames: integer('show_names', { mode: 'boolean' }).notNull().default(false),
    durationSec: integer('duration_sec'),
    scheduledOpenAt: integer('scheduled_open_at'),
    scheduledCloseAt: integer('scheduled_close_at'),
    openedAt: integer('opened_at'),
    endsAt: integer('ends_at'),
    closedAt: integer('closed_at'),
    hardCloseAt: integer('hard_close_at'),
    closeReason: text('close_reason', { enum: ['manual', 'timer', 'hard_cap', 'session_end', 'course_deleted'] }),
    statusChangedAt: integer('status_changed_at').notNull(),
    flushedAt: integer('flushed_at'),
    responseCount: integer('response_count'),
    submissionCount: integer('submission_count'),
    classSessionId: text('class_session_id').references(() => classSessions.id),
    runNo: integer('run_no').notNull().default(1),
    settingsJson: text('settings_json'),
    rev: integer('rev').notNull().default(0),
    createdBy: text('created_by')
      .notNull()
      .references(() => users.id),
    ...timestamps,
    /** Public play (0002): answer by code / QR without signing in; off by default. */
    publicEnabled: integer('public_enabled', { mode: 'boolean' }).notNull().default(false),
    publicCode: text('public_code'),
    /** 0004: free tags as a JSON array of strings (T-QST-14 import; T-QST-16 groundwork). */
    tagsJson: text('tags_json'),
    /** (SDD §22.32): the class period ended; the exam may stay open for students with an extension. */
    generalEndedAt: integer('general_ended_at'),
    /** first reveal of this run (kept on un-reveal, cleared by reset): no new or longer windows afterwards. */
    firstRevealedAt: integer('first_revealed_at'),
    /** restricted make-up reopen in progress — JSON {user_ids}: whose rows the DO holds. NULL otherwise. */
    makeupBaseJson: text('makeup_base_json'),
    /** System default title marker (migration 0012): 'untitled' | 'untitled_peer' | 'quick'; NULL = a chosen title, shown as stored. Last, as ALTER TABLE puts it. */
    titleKind: text('title_kind', { enum: ['untitled', 'untitled_peer', 'quick'] }),
    /** The HH:MM stamp of a 'quick' default title (migration 0012); NULL otherwise. */
    titleArg: text('title_arg'),
    /** SDD §22.58.7 (migration 0044): staff switched appeals off for this exam. Last, as ALTER TABLE puts it. */
    appealsOff: integer('appeals_off', { mode: 'boolean' }).notNull().default(false),
  },
  (t) => [
    index('ix_act_course_created')
      .on(t.courseId, t.createdAt.desc(), t.id.desc())
      .where(sql`${t.deletedAt} IS NULL`),
    index('ix_act_class_session')
      .on(t.classSessionId)
      .where(sql`${t.classSessionId} IS NOT NULL`),
    index('ix_act_created_by').on(t.createdBy),
  ],
);

/** Public-play guests (0002): a users row per guest of one activity; the token is only stored hashed. */
export const guests = pgTable(
  'guests',
  {
    id: text('id')
      .primaryKey()
      .references(() => users.id),
    activityId: text('activity_id')
      .notNull()
      .references(() => activities.id),
    tokenHash: text('token_hash').notNull().unique(),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [index('ix_guests_created').on(t.createdAt)],
);

export const activityItems = pgTable('activity_items', {
  id: text('id').primaryKey(),
  activityId: text('activity_id')
    .notNull()
    .references(() => activities.id, { onDelete: 'cascade' }),
  sort: integer('sort').notNull().default(0),
  type: text('type', { enum: ['single', 'multi', 'text', 'image'] }).notNull(),
  prompt: text('prompt').notNull().default(''),
  mediaFileId: text('media_file_id'),
  points: real('points'),
  correctText: text('correct_text'),
  requireImage: integer('require_image', { mode: 'boolean' }).notNull().default(false),
  maxChars: integer('max_chars').notNull().default(1000),
  explanationFileId: text('explanation_file_id'),
  /** 0004 (T-QST-13): a single-choice item offers "Other" with a free answer. */
  allowOther: integer('allow_other', { mode: 'boolean' }).notNull().default(false),
  /** (T-EXAM-13): key of the exam draw group the item belongs to (NULL = fixed item). */
  drawGroup: text('draw_group'),
  /** (SDD §22.53): a newer question type; `type` is then 'text'. Read with `itemType` (db/itemType.ts). */
  extType: text('ext_type', { enum: ['hotspot', 'numeric'] }),
  /** that type's definition, answer key included. */
  specJson: text('spec_json'),
  /** (SDD §22.58): the run in which everyone gets this item's full points (NULL = scored by its key). */
  fullCreditRun: integer('full_credit_run'),
  /** (SDD §22.59): a question type added after those in `extType`; `type` is then 'text'. */
  extKind: text('ext_kind', { enum: ['ordering'] }),
  /** 0026 (SDD §22.96): heading of the part of an exam or set the item belongs to (NULL = outside any part). */
  section: text('section'),
});

export const itemOptions = pgTable('item_options', {
  id: text('id').primaryKey(),
  itemId: text('item_id')
    .notNull()
    .references(() => activityItems.id, { onDelete: 'cascade' }),
  sort: integer('sort').notNull().default(0),
  label: text('label').notNull(),
  mediaFileId: text('media_file_id'),
  isCorrect: integer('is_correct', { mode: 'boolean' }).notNull().default(false),
  /** (SDD §22.41.1): the misunderstanding this wrong option stands for. Staff only. */
  misconception: text('misconception'),
});

export const activityGroupSnapshots = pgTable(
  'activity_group_snapshots',
  {
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    groupId: text('group_id').notNull(),
    groupName: text('group_name').notNull(),
    userId: text('user_id').notNull(),
  },
  (t) => [primaryKey({ columns: [t.activityId, t.runNo, t.userId] }), index('ix_ags_group').on(t.activityId, t.runNo, t.groupId)],
);

export const submissions = pgTable(
  'submissions',
  {
    id: text('id').primaryKey(),
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    respondentKey: text('respondent_key').notNull(),
    userId: text('user_id').notNull(),
    groupId: text('group_id'),
    status: text('status', { enum: ['in_progress', 'submitted', 'graded'] }).notNull(),
    startedAt: integer('started_at'),
    submittedAt: integer('submitted_at'),
    autoScore: real('auto_score'),
    manualScore: real('manual_score'),
    totalScore: real('total_score'),
    orderSeed: integer('order_seed'),
    rev: integer('rev').notNull().default(1),
    /** (T-EXAM-13): the paper's item ids (fixed + drawn, original order); written once, never overwritten. */
    assignedJson: text('assigned_json'),
  },
  (t) => [
    index('ix_sub_in_progress')
      .on(t.userId, t.activityId)
      .where(sql`${t.status} = 'in_progress'`),
  ],
);

/** (T-EXAM-13): drawn items per student, rebuilt from submissions.assigned_json at verify (index only). */
export const examItemAssignments = pgTable(
  'exam_item_assignments',
  {
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    userId: text('user_id').notNull(),
    itemId: text('item_id').notNull(),
    drawGroup: text('draw_group').notNull(),
  },
  (t) => [primaryKey({ columns: [t.activityId, t.runNo, t.userId, t.itemId] }), index('ix_eia_item').on(t.activityId, t.runNo, t.itemId)],
);

/** (T-EXAM-14): an individual extension and / or make-up window of one student in one run. */
export const examWindows = pgTable(
  'exam_windows',
  {
    id: text('id').primaryKey(),
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    userId: text('user_id').notNull(),
    extraSec: integer('extra_sec'),
    multiplierPct: integer('multiplier_pct'),
    makeupStartsAt: integer('makeup_starts_at'),
    makeupEndsAt: integer('makeup_ends_at'),
    reason: text('reason', { enum: ['accommodation', 'leave', 'other'] }).notNull(),
    note: text('note'),
    createdBy: text('created_by').notNull(),
    createdAt: integer('created_at').notNull(),
    updatedAt: integer('updated_at').notNull(),
    rev: integer('rev').notNull().default(1),
  },
  (t) => [
    uniqueIndex('ux_exam_windows_user').on(t.activityId, t.runNo, t.userId),
    index('ix_exam_windows_ends').on(t.makeupEndsAt),
    index('ix_exam_windows_user').on(t.userId),
  ],
);

export const responses = pgTable('responses', {
  id: text('id').primaryKey(),
  submissionId: text('submission_id').notNull(),
  activityId: text('activity_id').notNull(),
  itemId: text('item_id').notNull(),
  runNo: integer('run_no').notNull(),
  respondentKey: text('respondent_key').notNull(),
  userId: text('user_id').notNull(),
  groupId: text('group_id'),
  answerJson: text('answer_json').notNull(),
  isCorrect: integer('is_correct', { mode: 'boolean' }),
  score: real('score'),
  gradedBy: text('graded_by'),
  gradedAt: integer('graded_at'),
  submittedAt: integer('submitted_at').notNull(),
  rev: integer('rev').notNull().default(1),
  /** optimistic lock of manual grading (T-EXAM-05); never part of the flush rev sum. */
  gradeRev: integer('grade_rev').notNull().default(0),
  /** Given as a public-play guest, claimed by an account since or not: counts in no statistic or grade (SDD §22.115). */
  fromGuest: integer('from_guest', { mode: 'boolean' }).notNull().default(false),
});

// ── Peer review (v1.1)────────────────────────────────
export const peerCriteria = pgTable(
  'peer_criteria',
  {
    id: text('id').primaryKey(),
    activityId: text('activity_id')
      .notNull()
      .references(() => activities.id, { onDelete: 'cascade' }),
    sort: integer('sort').notNull().default(0),
    name: text('name').notNull(),
    maxScore: integer('max_score').notNull().default(10),
    descriptionsJson: text('descriptions_json'),
    ratingEnabled: integer('rating_enabled', { mode: 'boolean' }).notNull().default(true),
    commentEnabled: integer('comment_enabled', { mode: 'boolean' }).notNull().default(true),
  },
  (t) => [index('ix_pc_activity').on(t.activityId, t.sort)],
);

export const peerTargets = pgTable(
  'peer_targets',
  {
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull().default(1),
    groupId: text('group_id').notNull(),
    openedAt: integer('opened_at').notNull(),
    closedAt: integer('closed_at'),
  },
  (t) => [primaryKey({ columns: [t.activityId, t.groupId, t.openedAt] })],
);

/** ux_pr (expression index on COALESCE(target_group_id, target_user_id)) lives in the migration only. */
export const peerReviews = pgTable(
  'peer_reviews',
  {
    id: text('id').primaryKey(),
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull().default(1),
    reviewerId: text('reviewer_id').notNull(),
    targetGroupId: text('target_group_id'),
    targetUserId: text('target_user_id'),
    criterionId: text('criterion_id').notNull(),
    score: integer('score'),
    comment: text('comment'),
    submittedAt: integer('submitted_at').notNull(),
    rev: integer('rev').notNull().default(1),
  },
  (t) => [index('ix_pr_activity').on(t.activityId, t.runNo, t.submittedAt)],
);

// ── Exports, files, assignments (0004 to 0006)─────────────────────────
export const exportJobs = pgTable('export_jobs', {
  id: text('id').primaryKey(),
  courseId: text('course_id').notNull(),
  requestedBy: text('requested_by').notNull(),
  kind: text('kind', {
    enum: [
      'grade_summary',
      'attendance',
      'activity_result',
      'exam_scores',
      'weighted_grades',
      'peer_result',
      'roster_groups',
      'homework_zip',
    ],
  }).notNull(),
  format: text('format', { enum: ['csv', 'xlsx', 'zip'] }).notNull(),
  paramsJson: text('params_json').notNull().default('{}'),
  status: text('status', { enum: ['queued', 'running', 'done', 'failed', 'expired'] })
    .notNull()
    .default('queued'),
  r2Key: text('r2_key'),
  fileName: text('file_name'),
  rowCount: integer('row_count'),
  errorCode: text('error_code'),
  attempts: integer('attempts').notNull().default(0),
  createdAt: integer('created_at').notNull(),
  finishedAt: integer('finished_at'),
  expiresAt: integer('expires_at'),
});

export const FILE_PURPOSES = [
  'item_media',
  'option_media',
  'answer_image',
  'announcement',
  'assignment_submission',
  'assignment_brief',
  'explanation',
  'set_media',
] as const;

export const files = pgTable(
  'files',
  {
    id: text('id').primaryKey(),
    ownerId: text('owner_id').notNull(),
    courseId: text('course_id'),
    purpose: text('purpose', { enum: FILE_PURPOSES }).notNull(),
    r2Key: text('r2_key').notNull().unique(),
    contentType: text('content_type').notNull(),
    sizeBytes: integer('size_bytes').notNull(),
    originalName: text('original_name'),
    status: text('status', { enum: ['pending', 'committed', 'orphaned', 'expired'] })
      .notNull()
      .default('pending'),
    createdAt: integer('created_at').notNull(),
    committedAt: integer('committed_at'),
  },
  (t) => [
    index('ix_files_course').on(t.courseId, t.status),
    index('ix_files_set_media_committed')
      .on(t.committedAt)
      .where(sql`${t.purpose} = 'set_media' AND ${t.status} = 'committed'`),
    index('ix_files_orphan_committed')
      .on(t.committedAt)
      .where(sql`${t.status} = 'committed' AND ${t.purpose} IN ('assignment_submission', 'assignment_brief', 'announcement')`),
  ],
);

export const attachments = pgTable(
  'attachments',
  {
    ownerType: text('owner_type', { enum: ['announcement', 'assignment'] }).notNull(),
    ownerId: text('owner_id').notNull(),
    fileId: text('file_id').notNull(),
    sort: integer('sort').notNull().default(0),
  },
  (t) => [primaryKey({ columns: [t.ownerType, t.ownerId, t.fileId] }), index('ix_att_file').on(t.fileId)],
);

export const assignments = pgTable('assignments', {
  id: text('id').primaryKey(),
  courseId: text('course_id').notNull(),
  title: text('title').notNull(),
  body: text('body').notNull().default(''),
  dueAt: integer('due_at'),
  status: text('status', { enum: ['draft', 'published', 'closed'] })
    .notNull()
    .default('draft'),
  rev: integer('rev').notNull().default(0),
  createdBy: text('created_by').notNull(),
  /** 0003 (T-HW-03): optional full marks; null = submission only. */
  maxScore: real('max_score'),
  scoresReleased: integer('scores_released', { mode: 'boolean' }).notNull().default(false),
  ...timestamps,
});

/** 0006: see the migration. keep_until / notified_at / expired_at are epoch ms; all null = nothing happened yet. */
export const assignmentFileRetention = pgTable('assignment_file_retention', {
  assignmentId: text('assignment_id').primaryKey(),
  keepUntil: integer('keep_until'),
  notifiedAt: integer('notified_at'),
  expiredAt: integer('expired_at'),
});

/** Migration 0017: retention of an activity's photo answers (services/activities/imageRetention.ts). */
export const activityImageRetention = pgTable('activity_image_retention', {
  activityId: text('activity_id').primaryKey(),
  keepUntil: integer('keep_until'),
  notifiedAt: integer('notified_at'),
});

export const assignmentSubmissions = pgTable(
  'assignment_submissions',
  {
    assignmentId: text('assignment_id').notNull(),
    userId: text('user_id').notNull(),
    /** The first file; null when only links were handed in (0034). */
    fileId: text('file_id'),
    submittedAt: integer('submitted_at').notNull(),
    version: integer('version').notNull().default(1),
    /** 0003 (T-HW-03): staff grade; kept when the student resubmits. */
    score: real('score'),
    feedback: text('feedback').notNull().default(''),
    gradedBy: text('graded_by'),
    gradedAt: integer('graded_at'),
    /** 0004: every file of the submission, in order, as a JSON array of ids; '[]' = just [fileId]. Last, as ALTER TABLE ADD COLUMN puts it. */
    fileIdsJson: text('file_ids_json').notNull().default('[]'),
    /** 0034: the links handed in, in order, as a JSON array of https URLs. */
    linksJson: text('links_json').notNull().default('[]'),
  },
  (t) => [primaryKey({ columns: [t.assignmentId, t.userId] }), index('ix_as_user').on(t.userId), index('ix_as_file').on(t.fileId)],
);

// ── Weighted grades (T-GRD-08)────────────────────────────
/** One weighted-grade scheme per course (SDD §22.19); config_json is validated by schemas/grades.ts. */
export const gradeSchemes = pgTable('grade_schemes', {
  courseId: text('course_id')
    .primaryKey()
    .references(() => courses.id),
  configJson: text('config_json').notNull(),
  visibleToStudents: integer('visible_to_students', { mode: 'boolean' }).notNull().default(false),
  rev: integer('rev').notNull().default(0),
  updatedBy: text('updated_by'),
  updatedAt: integer('updated_at').notNull(),
});

// ── School export layouts (SDD §22.43)───────────────────────
/** user_id '' = the course's shared layout. config_json is validated by schemas/exports.ts. */
export const exportLayouts = pgTable(
  'export_layouts',
  {
    courseId: text('course_id')
      .notNull()
      .references(() => courses.id),
    kind: text('kind').notNull(),
    userId: text('user_id').notNull().default(''),
    configJson: text('config_json').notNull(),
    updatedBy: text('updated_by').notNull(),
    updatedAt: integer('updated_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.courseId, t.kind, t.userId] })],
);

// ── Learning alerts (T-ALT-01)────────────────────────────
/** Per-course alert rules (SDD §22.23); config_json is validated by schemas/alerts.ts. No row = defaults. */
export const alertSettings = pgTable('alert_settings', {
  courseId: text('course_id')
    .primaryKey()
    .references(() => courses.id),
  configJson: text('config_json').notNull(),
  rev: integer('rev').notNull().default(0),
  updatedBy: text('updated_by'),
  updatedAt: integer('updated_at').notNull(),
});

export const ALERT_RULES = ['consecutive_absence', 'absence_rate', 'answer_rate', 'grade', 'overdue_homework'] as const;
export const ALERT_STATUSES = ['open', 'cared', 'resolved'] as const;

/** One row per (course, student, rule); re-opened as a new episode when a cleared condition fires again. */
export const learningAlerts = pgTable(
  'learning_alerts',
  {
    id: text('id').primaryKey(),
    courseId: text('course_id')
      .notNull()
      .references(() => courses.id),
    userId: text('user_id')
      .notNull()
      .references(() => users.id),
    rule: text('rule', { enum: ALERT_RULES }).notNull(),
    value: real('value').notNull(),
    threshold: real('threshold').notNull(),
    status: text('status', { enum: ALERT_STATUSES }).notNull().default('open'),
    note: text('note'),
    triggeredAt: integer('triggered_at').notNull(),
    checkedAt: integer('checked_at').notNull(),
    clearedAt: integer('cleared_at'),
    handledBy: text('handled_by'),
    handledAt: integer('handled_at'),
    careSentAt: integer('care_sent_at'),
    episode: integer('episode').notNull().default(1),
    rev: integer('rev').notNull().default(0),
    createdAt: integer('created_at').notNull(),
    updatedAt: integer('updated_at').notNull(),
  },
  (t) => [
    uniqueIndex('ux_la_course_user_rule').on(t.courseId, t.userId, t.rule),
    index('ix_la_course_status').on(t.courseId, t.status, t.triggeredAt),
    index('ix_la_triggered').on(t.triggeredAt),
    index('ix_la_user').on(t.userId),
  ],
);

// ── Announcements and push (M5-B10)──────────────────────────────────
export const announcements = pgTable('announcements', {
  id: text('id').primaryKey(),
  courseId: text('course_id').notNull(),
  title: text('title').notNull(),
  body: text('body').notNull().default(''),
  authorId: text('author_id').notNull(),
  rev: integer('rev').notNull().default(0),
  publishedAt: integer('published_at').notNull(),
  updatedAt: integer('updated_at').notNull(),
  deletedAt: integer('deleted_at'),
});

export const announcementReads = pgTable(
  'announcement_reads',
  {
    announcementId: text('announcement_id').notNull(),
    userId: text('user_id').notNull(),
    readAt: integer('read_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.announcementId, t.userId] })],
);

/** When a member last opened a course tab counted as "new since you looked" (migration 0001_init.sql). */
export const courseSeen = pgTable(
  'course_seen',
  {
    userId: text('user_id').notNull(),
    courseId: text('course_id').notNull(),
    tab: text('tab', { enum: ['discussions'] }).notNull(),
    seenAt: integer('seen_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.userId, t.courseId, t.tab] })],
);

// ── Discussions and messages to staff (migration 0002, SDD §22.24)────────────
export const discussionTopics = pgTable(
  'discussion_topics',
  {
    id: text('id').primaryKey(),
    courseId: text('course_id').notNull(),
    title: text('title').notNull(),
    body: text('body').notNull().default(''),
    authorId: text('author_id').notNull(),
    repliesOpen: integer('replies_open', { mode: 'boolean' }).notNull().default(true),
    createdAt: integer('created_at').notNull(),
    updatedAt: integer('updated_at').notNull(),
    deletedAt: integer('deleted_at'),
  },
  (t) => [index('ix_dt_course').on(t.courseId, t.createdAt), index('ix_dt_author').on(t.authorId)],
);

export const discussionReplies = pgTable(
  'discussion_replies',
  {
    id: text('id').primaryKey(),
    topicId: text('topic_id').notNull(),
    authorId: text('author_id').notNull(),
    body: text('body').notNull(),
    createdAt: integer('created_at').notNull(),
    deletedAt: integer('deleted_at'),
  },
  (t) => [index('ix_dr_topic').on(t.topicId, t.createdAt), index('ix_dr_author').on(t.authorId)],
);

export const courseMessages = pgTable(
  'course_messages',
  {
    id: text('id').primaryKey(),
    courseId: text('course_id').notNull(),
    studentId: text('student_id').notNull(),
    senderId: text('sender_id').notNull(),
    body: text('body').notNull(),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [
    index('ix_cm_thread').on(t.courseId, t.studentId, t.createdAt),
    index('ix_cm_student').on(t.studentId),
    index('ix_cm_sender').on(t.senderId),
  ],
);

/** Exam proctoring log (T-EXAM-09, S-EXAM-03; D-07; SDD §22.28, migration 0005; os / browser 0007, §22.30). */
export const examMonitorEvents = pgTable(
  'exam_monitor_events',
  {
    id: text('id').primaryKey(),
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    userId: text('user_id').notNull(),
    kind: text('kind', { enum: ['device', 'leave', 'multi_device'] }).notNull(),
    clientId: text('client_id').notNull(),
    deviceId: text('device_id'),
    client: text('client', { enum: ['web', 'ios', 'android', 'other'] }),
    leftAt: integer('left_at'),
    returnedAt: integer('returned_at'),
    durationMs: integer('duration_ms'),
    deviceCount: integer('device_count'),
    suspicious: integer('suspicious').notNull().default(0),
    receivedAt: integer('received_at').notNull(),
    /** (T-EXAM-12): device type as families only, never the user agent. */
    os: text('os', { enum: ['windows', 'macos', 'linux', 'chromeos', 'ios', 'android', 'other'] }),
    browser: text('browser', { enum: ['chrome', 'edge', 'firefox', 'safari', 'opera', 'samsung', 'other'] }),
    /** a leave that began while UniCou's own picker was open and outlasted its allowance (1, else null). */
    picker: integer('picker'),
    /** after the hand-in, while revising (1, else null): never suspicious, in no total. */
    afterSubmit: integer('after_submit'),
    /** what ended a leave whose own report did not: this device's next `open`, or another device (null = its report). */
    endedBy: text('ended_by', { enum: ['open', 'device'] }),
  },
  (t) => [
    uniqueIndex('ux_eme_client').on(t.activityId, t.runNo, t.userId, t.clientId),
    index('ix_eme_activity').on(t.activityId, t.runNo, t.receivedAt),
    index('ix_eme_user').on(t.userId),
  ],
);

/** (SDD §22.28): proctoring signals that are not a leave — clipboard, full screen, blur and the native App's. */
export const MONITOR_SIGNAL_KINDS = [
  'clipboard',
  'fullscreen_exit',
  'no_fullscreen',
  'picker',
  'blur',
  'multi_window',
  'screenshot',
  'recording',
] as const;
export const MONITOR_CLIPBOARD_ACTIONS = ['paste', 'copy', 'cut'] as const;
/** clipboard: what was done; no_fullscreen: this browser has none. */
export const MONITOR_SIGNAL_ACTIONS = [...MONITOR_CLIPBOARD_ACTIONS, 'unsupported'] as const;

export const examMonitorSignals = pgTable(
  'exam_monitor_signals',
  {
    /** An identity column (it was SQLite's rowid): no index of its own (one row written per signal plus the unique index). */
    id: integer('id').primaryKey().generatedByDefaultAsIdentity(),
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    userId: text('user_id').notNull(),
    kind: text('kind', { enum: MONITOR_SIGNAL_KINDS }).notNull(),
    action: text('action', { enum: MONITOR_SIGNAL_ACTIONS }),
    clientId: text('client_id').notNull(),
    deviceId: text('device_id'),
    client: text('client', { enum: ['web', 'ios', 'android', 'other'] }),
    at: integer('at'),
    count: integer('count').notNull().default(1),
    suspicious: integer('suspicious').notNull().default(0),
    receivedAt: integer('received_at').notNull(),
    /** blur, no_fullscreen and picker: how long in all; null when the App did not say. */
    durationMs: integer('duration_ms'),
    /** a paste of what was copied on this paper (1, else null), as the App says. */
    internal: integer('internal'),
    afterSubmit: integer('after_submit'),
  },
  (t) => [
    uniqueIndex('ux_ems_client').on(t.activityId, t.runNo, t.userId, t.clientId),
    index('ix_ems_activity_received').on(t.activityId, t.runNo, t.receivedAt.desc(), t.id.desc()),
    index('ix_ems_user').on(t.userId),
  ],
);

/** Whether a student's monitoring data is complete (SDD §22.28, services/exams/monitorData.ts); one row per run. */
export const examMonitorBeats = pgTable(
  'exam_monitor_beats',
  {
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    userId: text('user_id').notNull(),
    firstSeenAt: integer('first_seen_at'),
    lastSeenAt: integer('last_seen_at'),
    gapMs: integer('gap_ms').notNull().default(0),
    beats: integer('beats').notNull().default(0),
    handedInAt: integer('handed_in_at'),
  },
  (t) => [primaryKey({ columns: [t.activityId, t.runNo, t.userId] }), index('ix_emb_user').on(t.userId)],
);

export const deviceTokens = pgTable('device_tokens', {
  token: text('token').primaryKey(),
  userId: text('user_id').notNull(),
  platform: text('platform', { enum: ['ios', 'android', 'web'] }).notNull(),
  appVersion: text('app_version'),
  createdAt: integer('created_at').notNull(),
  updatedAt: integer('updated_at').notNull(),
});

/**
 * Lock-screen "question open" pilot (migration 0001_init.sql): a device showing one run of an activity as an iOS Live Activity
 * or an Android Live Update, so closing the question can end it there. Removed on close, on answering, and with the
 * device token.
 */
export const liveActivityDevices = pgTable(
  'live_activity_devices',
  {
    deviceToken: text('device_token').notNull(),
    activityId: text('activity_id').notNull(),
    runNo: integer('run_no').notNull(),
    userId: text('user_id').notNull(),
    apnsToken: text('apns_token'),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.deviceToken, t.activityId] }), index('ix_live_activity_devices_activity').on(t.activityId, t.runNo)],
);

/** Personal calendar subscription (C-FBK-03; SDD §22.29, migration 0006): one row per user while the feed is on. */
// ── Question-import idempotency keys────────────────────────────
/** Question import Idempotency-Key (SDD §22.27): the result of a committed import, kept IDEMPOTENCY_TTL. */
export const questionImportKeys = pgTable(
  'question_import_keys',
  {
    actorId: text('actor_id').notNull(),
    idemKey: text('idem_key').notNull(),
    courseId: text('course_id').notNull(),
    bodyHash: text('body_hash').notNull(),
    resultJson: text('result_json').notNull(),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.actorId, t.idemKey] }), index('ix_question_import_keys_created').on(t.createdAt)],
);

/** Whole-course copy jobs keyed by Idempotency-Key (migration 0001_init.sql, SDD §22.34); resultJson NULL = still copying files. */
export const courseCopies = pgTable(
  'course_copies',
  {
    actorId: text('actor_id').notNull(),
    idemKey: text('idem_key').notNull(),
    sourceCourseId: text('source_course_id').notNull(),
    bodyHash: text('body_hash').notNull(),
    newCourseId: text('new_course_id').notNull(),
    /** Source file id → copied file id (null = the source object is gone). */
    filesJson: text('files_json').notNull().default('{}'),
    resultJson: text('result_json'),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [primaryKey({ columns: [t.actorId, t.idemKey] }), index('ix_course_copies_created').on(t.createdAt)],
);

/** Account merges refused here (migration 0001_init.sql, SDD §22.37). */
export const mergeRefusals = pgTable(
  'merge_refusals',
  {
    requestId: text('request_id').primaryKey(),
    fromUserId: text('from_user_id').notNull(),
    toUserId: text('to_user_id').notNull(),
    reason: text('reason').notNull(),
    createdAt: integer('created_at').notNull(),
  },
  (t) => [
    index('ix_merge_refusals_from').on(t.fromUserId),
    index('ix_merge_refusals_to').on(t.toUserId),
    index('ix_merge_refusals_created').on(t.createdAt),
  ],
);

export const calendarFeeds = pgTable(
  'calendar_feeds',
  {
    userId: text('user_id').primaryKey(),
    /** SHA-256 hex of the token in the subscription URL; the token itself is never stored (migration 0008). */
    tokenHash: text('token_hash').notNull(),
    includeAssignments: integer('include_assignments', { mode: 'boolean' }).notNull().default(false),
    createdAt: integer('created_at').notNull(),
    updatedAt: integer('updated_at').notNull(),
    lastFetchedAt: integer('last_fetched_at'),
  },
  (t) => [uniqueIndex('ux_calendar_feeds_token_hash').on(t.tokenHash)],
);

/**
 * Idempotency-Key for REST create endpoints (middleware/idempotentCreate.ts, migration 0010): the stored answer of a create, kept
 * IDEMPOTENCY_TTL so a retry returns it instead of creating twice. `status` / `response` stay NULL while the first request runs.
 */
export const idempotencyKeys = pgTable(
  'idempotency_keys',
  {
    userId: text('user_id').notNull(),
    key: text('key').notNull(),
    requestHash: text('request_hash').notNull(),
    status: smallint('status'),
    response: jsonb('response'),
    createdAt: timestamp('created_at', { withTimezone: true, mode: 'date' }).notNull().defaultNow(),
    expiresAt: timestamp('expires_at', { withTimezone: true, mode: 'date' }).notNull(),
  },
  (t) => [primaryKey({ columns: [t.userId, t.key] }), index('ix_idempotency_keys_expires').on(t.expiresAt)],
);

/** Notification center inbox (migration 0011): one row per recipient; title/body/link are event-time snapshots. */
export const notifications = pgTable(
  'notifications',
  {
    id: text('id').primaryKey(),
    userId: text('user_id')
      .notNull()
      .references(() => users.id, { onDelete: 'cascade' }),
    kind: text('kind').notNull(),
    courseId: text('course_id'),
    refId: text('ref_id'),
    title: text('title').notNull(),
    body: text('body'),
    link: text('link').notNull().default('/notifications'),
    dedupeKey: text('dedupe_key'),
    createdAt: integer('created_at').notNull(),
    readAt: integer('read_at'),
  },
  (t) => [
    uniqueIndex('ux_notifications_dedupe')
      .on(t.userId, t.dedupeKey)
      .where(sql`${t.dedupeKey} IS NOT NULL`),
    index('ix_notifications_user_created').on(t.userId, t.createdAt, t.id),
    index('ix_notifications_user_unread')
      .on(t.userId, t.createdAt, t.id)
      .where(sql`${t.readAt} IS NULL`),
    index('ix_notifications_created').on(t.createdAt),
  ],
);

/** The inbox push switch (migration 0011); no row = on. Per-kind switches stay in users.notify_prefs_json. */
export const userNotificationPrefs = pgTable('user_notification_prefs', {
  userId: text('user_id')
    .primaryKey()
    .references(() => users.id, { onDelete: 'cascade' }),
  pushEnabled: integer('push_enabled', { mode: 'boolean' }).notNull().default(true),
  updatedAt: integer('updated_at').notNull(),
});

export const allTables = {
  importSources,
  importRuns,
  importRows,
  importCourses,
  schoolTerms,
  guests,
  exportJobs,
  gradeSchemes,
  alertSettings,
  learningAlerts,
  files,
  attachments,
  assignments,
  assignmentSubmissions,
  activities,
  activityItems,
  itemOptions,
  activityGroupSnapshots,
  peerCriteria,
  peerTargets,
  peerReviews,
  submissions,
  responses,
  users,
  refreshTokens,
  oneTimeTokens,
  courses,
  courseMembers,
  rosterImports,
  groups,
  groupMembers,
  folders,
  courseMeetings,
  platformSettings,
  auditEvents,
  queueDedupe,
  classSessions,
  attendanceSchedules,
  attendanceSessions,
  attendanceRecords,
  announcements,
  announcementReads,
  discussionTopics,
  discussionReplies,
  courseMessages,
  examMonitorEvents,
  examMonitorSignals,
  examMonitorBeats,
  deviceTokens,
  liveActivityDevices,
  calendarFeeds,
  courseCopies,
  userConsents,
  uniauthTerms,
  teacherApplications,
  selfTeachers,
  idempotencyKeys,
  notifications,
  userNotificationPrefs,
};
