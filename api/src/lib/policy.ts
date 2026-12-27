/**
 * Policy values — the single source of truth for SDD §12.5.
 * Durations are milliseconds unless the name says otherwise. Sizes are bytes.
 * Values marked "recommended" in the SDD are proposals pending confirmation; change them here only.
 * The frontend receives the subset in {@link PUBLIC_POLICY} via GET /api/v1/config.
 */
import { DAY, HOUR, MINUTE, SECOND } from './time';

const KB = 1024;
const MB = 1024 * KB;
const GB = 1024 * MB;

export interface WindowLimit {
  /** Maximum events per window. */
  readonly limit: number;
  /** Window length in ms. */
  readonly windowMs: number;
}

export interface Backoff {
  readonly initialMs: number;
  readonly maxMs: number;
  /** ± fraction, e.g. 0.2 = ±20%. */
  readonly jitter: number;
  /** Client reconnects only: the first redial after an open socket dropped waits a random 0..this many ms. */
  readonly firstDelayMaxMs?: number;
}

export const POLICY = {
  // ── Authentication ───────────────────────────────────────────────
  ACCESS_TTL: 15 * MINUTE,
  /** The App's access token (kept in secure storage, so a cold start needs no refresh); see sessions.accessTtlSeconds. */
  ACCESS_TTL_NATIVE: 60 * MINUTE,
  REFRESH_TTL: 14 * DAY,
  REFRESH_REPLAY_GRACE: 60 * SECOND,
  REFRESH_TTL_WEB_BEARER: 12 * HOUR,
  RECENT_SIGNIN_WINDOW: 15 * MINUTE,
  /** /auth/reauth with a sign-in on CycleUni's page: how old that sign-in may be when its code arrives. */
  REAUTH_CODE_MAX_AGE: 5 * MINUTE,
  /** A ticket is fetched (or handed out with the page's first read) right before the dial; the App asks again when it is stale. */
  WS_TICKET_TTL: 20 * SECOND,
  UPLOAD_TOKEN_TTL: 15 * MINUTE,
  DOWNLOAD_TOKEN_TTL: 5 * MINUTE,
  /** Download links of drawn-item pictures (item_media, option_media, explanation): 60 s, a leaked link is dead almost at once. */
  EXAM_PICTURE_TOKEN_TTL: 60 * SECOND,
  /**
   * Safe Exam Browser / Take a Test sign-in (docs/05-seb-api.md §4.1): how long the one-time code in a launch, or a short
   * code typed in the exam browser, may wait to be used. A newer code of the same student and exam retires older ones.
   */
  SEB_LOGIN_TTL: 5 * MINUTE,
  /** The session such a code starts is for that exam only; it ends this long after the student's time is up. */
  EXAM_SESSION_GRACE: 2 * MINUTE,
  /** …and never lasts longer than this from the code (a 3-hour extension of a long exam still fits). */
  EXAM_SESSION_MAX: 6 * HOUR,
  // Slides (SDD §22.51.3), deliberately small: page images per deck, and per course.
  SLIDES_PAGES_MAX: 50,
  SLIDES_PAGE_MAX_BYTES: 1024 * 1024,
  SLIDES_DECK_MAX_BYTES: 20 * 1024 * 1024,
  SLIDES_COURSE_MAX_BYTES: 100 * 1024 * 1024,
  SLIDES_DECKS_MAX: 20,
  /**
   * AUTH_BACKEND=uniauth: how long a session keeps refreshing while UniAuth cannot be reached, counted from its last
   * successful check (var UNIAUTH_CHECK_GRACE_HOURS overrides it).
   */
  UNIAUTH_CHECK_GRACE: 6 * HOUR,
  /** A UniAuth call at refresh that takes longer counts as unreachable. */
  UNIAUTH_TIMEOUT: 5 * SECOND,
  /** This many UniAuth calls in a row failing (thrown or timed out) opens the per-isolate breaker ... */
  UNIAUTH_BREAKER_FAILURES: 5,
  /** ... for this long: calls answer 503 at once instead of each waiting out the timeout. */
  UNIAUTH_BREAKER_OPEN: 10 * SECOND,
  /**
   * A roster / TA invitation (a pending, never-activated account) is claimed by signing in with Google or Apple
   * under the same verified address within this long; each re-invite extends it; then the cleanup job deletes it.
   * Long enough that a roster imported during the winter break is still claimable when term starts.
   * With AUTH_BACKEND=uniauth the same date is given to UniAuth (which caps it at 180 days).
   */
  INVITE_TTL: 90 * DAY,
  /**
   * Automatic renewal (hourly cleanup): a pending invitation of a course that opened an activity or a roll call within
   * INVITE_ACTIVITY_WINDOW runs INVITE_TTL again, once at least INVITE_RENEW_EVERY has passed since it was last renewed.
   */
  INVITE_ACTIVITY_WINDOW: 14 * DAY,
  INVITE_RENEW_EVERY: 7 * DAY,
  /** Invitations renewed by one cleanup run (the next run takes the rest). */
  INVITE_RENEW_BATCH: 2000,
  /** Staff are told how many invitations expire within this long. */
  INVITE_EXPIRY_WARNING: 14 * DAY,
  PBKDF2_ITERATIONS: 100_000,
  SECRET_KEY_MIN_LEN: 32,
  /**
   * Version of the Terms of Service and Privacy Policy (published separately; both carry this string). Bump
   * it when either changes materially: every user is asked to accept again (403 auth.errTermsRequired until then).
   */
  TERMS_VERSION: '2026-12-03',

  // ── Deployment and cross-origin (APP_ORIGINS / WEB_AUTH_MODE are environment variables, see env.ts) ──
  APP_BASE_PATH: '/',
  CORS_MAX_AGE_SECONDS: 7200,

  // ── Rate limiting ───────────────────────────────────────────────
  /**
   * Layer 1 (apiThrottle). Sizing (Chihlee, 115-2; head count assumed, egress IPs measured): ~13,000 students, all
   * online at the 08:10 roll call, behind ~4 campus egress IPs → ~3,250 per IP, ×1.5 for uneven NAT spread ≈ 5,000
   * people on one IP. Re-check against the real head count (SDD §12.5, runbook §3).
   *  - API_USER_*: requests with a genuine access token, per user. One client's worst minute: home fan-out
   *    (~20 GETs) + live polling (LIVE_POLL_FALLBACK, 12/min) + staff dashboards; writes are bounded again by the
   *    per-route layers 2/3 (ANSWER_SUBMIT_LIMIT 30/min, CHECKIN_LIMIT 10/min …).
   *  - API_*: everything else, per IP — /config, /health, login, refresh, public play, and stray tokens. About
   *    2 reads + 2 writes per person in the peak minute (config, refresh, sign-in, one retry) × 5,000 = 10,000,
   *    +50% headroom. Still an abuse ceiling: one IP at 250 rps.
   */
  API_USER_READ_LIMIT: { limit: 1200, windowMs: 60 * SECOND },
  API_USER_WRITE_LIMIT: { limit: 300, windowMs: 60 * SECOND },
  API_READ_LIMIT: { limit: 15_000, windowMs: 60 * SECOND },
  API_WRITE_LIMIT: { limit: 15_000, windowMs: 60 * SECOND },
  CACHE_BYPASS_LIMIT: { limit: 20, windowMs: 60 * SECOND },
  /**
   * Sign-in endpoints see only the client IP, and a campus egresses through ~4. Sized for the first morning of
   * term, when every student signs in fresh: ~5,000 per IP (see API_READ_LIMIT) within a minute or so. The real
   * per-identity guards are UniAuth's own limits and Google / Apple's
   * signed ID tokens. Both are Rate Limiting bindings (UNICOU_LIMIT_6000_PER_MIN / _10_PER_MIN), checked
   * first, so a sign-in flood never reaches a Durable Object (each DO hit writes a row).
   */
  LOGIN_IP_LIMIT: { limit: 6000, windowMs: MINUTE },
  LOGIN_ACCOUNT_LIMIT: { limit: 10, windowMs: MINUTE },
  /**
   * /auth/refresh with a token whose signature checks out is limited per refresh family (30/min binding, see
   * routes/auth.ts) — one device refreshes once per ACCESS_TTL, plus replays and parallel tabs. This per-IP
   * ceiling only covers tokens we cannot attribute (forged, malformed, signed with a rotated SECRET_KEY); those
   * are refused before any D1 read, so it is sized like LOGIN_IP_LIMIT so a SECRET_KEY rotation turns into 401s
   * (→ sign in again), not a campus-wide 429 storm. A binding (UNICOU_LIMIT_6000_PER_MIN), like LOGIN_IP_LIMIT.
   */
  AUTH_IP_LIMIT: { limit: 6000, windowMs: MINUTE },
  /** Public play joins per IP (a lecture hall shares one NAT, so generous); PUBLIC_GUESTS_* cap what gets through. Binding. */
  /** The anonymous /health answer is shared this long (a healthy one only); admins always get a live check. */
  HEALTH_CACHE_SECONDS: 20,
  /** Announcements that notify the class by push, per course and hour; the rest are stored and listed without a push. */
  ANNOUNCEMENT_PUSH_LIMIT: { limit: 10, windowMs: HOUR },
  /** The same title and body posted again within this long does not push again. */
  ANNOUNCEMENT_PUSH_DEDUPE_MS: 5 * MINUTE,
  PUBLIC_JOIN_LIMIT: { limit: 300, windowMs: MINUTE },
  /** Wrong public-play codes per IP: past this the lookup stops (guessing a six-character code needs millions of tries). */
  PUBLIC_CODE_FAIL_LIMIT: { limit: 20, windowMs: 10 * MINUTE },
  /** New guests one public activity takes in total, and per minute (a lecture hall of 500 joins in a few minutes). */
  PUBLIC_GUESTS_PER_ACTIVITY: 500,
  PUBLIC_GUESTS_PER_MINUTE: { limit: 60, windowMs: MINUTE },
  LOGIN_FAIL_LIMIT: { limit: 5, windowMs: 15 * MINUTE },
  /** Teacher applications submitted per user (SDD §22.33): withdraw / resubmit loops stay small for reviewers. */
  TEACHER_APPLY_LIMIT: { limit: 10, windowMs: DAY },
  /** SDD §22.42: a pending application older than this is marked overdue in the admin queue. */
  TEACHER_REVIEW_SLA: 48 * HOUR,
  /** /auth/reauth: DO fail:5/15 min (per user). */
  REAUTH_FAIL_LIMIT: { limit: 5, windowMs: 15 * MINUTE },
  JOIN_CODE_FAIL_LIMIT: { limit: 10, windowMs: HOUR },
  /**
   * Wrong SEB keys or nonces per student and exam (docs/05-seb-api.md §2.6): the protected routes and
   * `GET …/seb/status` share it, so neither is a free oracle for forged headers. Requests with no SEB keys at all (an
   * ordinary browser) do not count; a student whose launch went stale after a settings change re-opens SEB well
   * within it.
   */
  SEB_CHECK_FAIL_LIMIT: { limit: 30, windowMs: 10 * MINUTE },
  /**
   * Wrong short codes typed for one exam (docs/05-seb-api.md §4.3), whoever types them: a class's typos stay well
   * inside it, a guesser does not. Only failures are written; a right code costs a read of the counter.
   */
  SEB_SHORT_LOGIN_FAIL_LIMIT: { limit: 300, windowMs: 10 * MINUTE },
  ANSWER_SUBMIT_LIMIT: { limit: 30, windowMs: MINUTE },
  EXAM_SUBMIT_LIMIT: { limit: 10, windowMs: MINUTE },
  CHECKIN_LIMIT: { limit: 10, windowMs: MINUTE },
  ATTEND_CODE_FAIL_LIMIT: { limit: 10, windowMs: 10 * MINUTE },
  /**
   * /calendar/{token}.ics: 120/min per IP on a binding (UNICOU_LIMIT_120_PER_MIN), counting only links that are not found (404); once spent, only
   * not-found requests from that IP get 429. Calendar services poll from shared addresses, so working links are
   * limited per link only and are never refused by it.
   */
  CALENDAR_ICS_MISS_LIMIT: { limit: 120, windowMs: MINUTE },
  /** Declared bytes of a user's pending + committed files in one course; stops one account filling R2. */
  UPLOAD_USER_COURSE_QUOTA_BYTES: 2048 * MB,
  /** Same, summed over everybody in one course. */
  UPLOAD_COURSE_QUOTA_BYTES: 30 * 1024 * MB,
  /** Files of one user in one course, whatever their size (each is a row and an R2 object). */
  UPLOAD_USER_COURSE_FILES_MAX: 5000,
  /** Files a user may have waiting for their PUT at once. */
  UPLOAD_PENDING_MAX: 40,
  /** A committed homework/announcement file nothing refers to after this long is orphaned and then deleted. */
  UNREFERENCED_FILE_TTL: 7 * 24 * HOUR,
  EXPORT_LIMIT: { limit: 20, windowMs: HOUR },
  /** Download my data (SDD §22.50.1): reads many tables, and a person needs it rarely. */
  DATA_EXPORT_LIMIT: { limit: 5, windowMs: HOUR },
  WS_MSG_LIMIT: { limit: 20, windowMs: 10 * SECOND },

  // ── Requests and fields ─────────────────────────────────────────
  JSON_BODY_MAX: 64 * KB,
  SUBMISSION_BODY_MAX: 256 * KB,
  /** Exam draft (PUT /activities/{aid}/draft): max size per request; smaller than a submission, because it is sent every 10-15 seconds. */
  EXAM_DRAFT_BODY_MAX: 128 * KB,
  ROSTER_IMPORT_BODY_MAX: 1 * MB,
  /**
   * Active students per course (join code, manual add, roster import, school sync; SDD §22.62). A roster import
   * row is well under 1 KB, so a full class fits ROSTER_IMPORT_BODY_MAX.
   */
  ROSTER_MAX: 1000,
  /** Staff per course: teachers and TAs together, pending invitations included (SDD §22.73). */
  COURSE_STAFF_MAX: 20,
  /**
   * Caps on what a course, an activity or a person can pile up (SDD §22.73; lib/caps.ts). No real class comes near them; they bound
   * the rows (Neon Free: 0.5 GB) and the lists that are read whole. Rows not deleted count.
   */
  COURSE_ACTIVITIES_MAX: 2000,
  COURSE_ASSIGNMENTS_MAX: 300,
  COURSE_ANNOUNCEMENTS_MAX: 1000,
  COURSE_TOPICS_MAX: 2000,
  TOPIC_REPLIES_MAX: 1000,
  /** One student's messages with the teachers of one course; messages cannot be deleted, so this is never reached in earnest. */
  THREAD_MESSAGES_MAX: 2000,
  /** Without the dated ones an activity's play makes; a copied course keeps those as ordinary folders, hence the margin. */
  COURSE_FOLDERS_MAX: 200,
  /** Sheets, planned ones included; every opened sheet is one row per student. */
  COURSE_ATTENDANCE_MAX: 1000,
  /** One schedule is one time of day: COURSE_MEETINGS_MAX times a week, re-made a few times a term. */
  COURSE_SCHEDULES_MAX: 40,
  /** Courses a student may join by code and not archived. Staff adding or importing them is not refused. */
  JOINED_COURSES_MAX: 100,
  /** Runs of one activity (clear records and play again); every run keeps its answers. */
  ACTIVITY_RUNS_MAX: 100,
  BLOCKS_MAX: 1000,
  OPEN_REPORTS_MAX: 100,
  /** Score corrections of one activity: each keeps a before / after row per paper. */
  SCORE_CORRECTIONS_MAX: 100,
  ROSTER_FREEZES_MAX: 100,
  /** Add/drop reports kept per course, newest first (a daily school sync writes one each run). */
  ROSTER_DIFFS_KEEP: 30,
  /**
   * Courses one teacher may create per term (SDD §22.62), counting deleted ones too (a deleted course only hides,
   * its rows stay), so create–delete loops cannot grow the database without bound. School-managed courses (roster
   * sync) are not counted.
   */
  COURSES_PER_TERM_MAX: 1000,
  /**
   * Courses with dates picked by hand or no end (SDD §22.71): the longest range in days, which is also how far from
   * today a date may be. Those courses are in no term, so COURSES_PER_TERM_MAX counts them over the last
   * COURSE_IDLE_DAYS instead.
   */
  COURSE_RANGE_MAX_DAYS: 1096,
  /** A course with no end is archived after this many days without activity (lifecycle.archiveInactiveCourses). */
  COURSE_IDLE_DAYS: 365,
  /** Weekly meeting times per course (timetable, SDD §22.10; recommended). */
  COURSE_MEETINGS_MAX: 14,
  /** Hand-added classes in one user's timetable (SDD §22.10). */
  PERSONAL_ENTRIES_MAX: 40,
  /** How long, and how many, edited and deleted ones can be put back. */
  TIMETABLE_HISTORY_RETENTION: 30 * DAY,
  TIMETABLE_HISTORY_MAX: 200,
  /** How long a deleted activity, assignment, folder, attendance sheet or schedule can be put back. */
  DELETED_RESTORE_WINDOW: 30 * DAY,
  /** What was changed through an AI tool (docs/11 §8): how long it is shown and can be taken back, and how much one change may hold. */
  AI_CHANGE_RETENTION: 30 * DAY,
  AI_CHANGE_MAX_BYTES: 64 * 1024,
  AI_CHANGE_LIST_MAX: 100,
  /** Friends plus pending requests of one user (SDD §22.13). */
  FRIENDS_MAX: 200,
  /** Usernames (SDD §22.13): length in characters; a–z, 0–9, `_` and `.` (no leading, trailing or double dot). */
  USERNAME_MIN: 3,
  USERNAME_MAX: 20,
  /** Friend pass (QR, SDD §22.13): one HMAC time step; a closed holder's pass is accepted for the current step ± 1. */
  FRIEND_PASS_STEP: 30 * SECOND,
  /** A passed passkey step lasts this long per sign-in session (SDD §22.16). */
  SECOND_FACTOR_TTL: 12 * HOUR,
  WEBAUTHN_CHALLENGE_TTL: 5 * MINUTE,
  PASSKEYS_MAX: 10,
  /** Class-period tables (school / course / personal, SDD §22.10): periods per table, label length in characters. */
  PERIODS_MAX: 20,
  PERIOD_LABEL_MAX: 8,
  /** GET /me/home: entries per list (todo, announcements) / live entries / courses asked for `done` (recommended). */
  HOME_LIST_MAX: 10,
  HOME_LIVE_MAX: 20,
  HOME_LIVE_COURSES_MAX: 10,
  /** GET /me/home staff todo: assignments with submissions, open or due within this long ago (recommended). */
  HOME_REVIEW_WINDOW: 7 * DAY,
  TEXT_ANSWER_MAX_CHARS: 1000,
  PROMPT_MAX_CHARS: 5000,
  OPTIONS_MAX: 20,
  /** P1-5 (SDD §22.53.2): image hotspot items. Sizes are fractions of the image. */
  HOTSPOT_REGIONS_MAX: 10,
  HOTSPOT_MIN_SIZE: 0.005,
  HOTSPOT_TOLERANCE_MAX: 0.1,
  /** P1-31 (SDD §22.59): ordering items. Six steps of this length fit spec_json (8000). */
  ORDERING_STEPS_MIN: 4,
  ORDERING_STEPS_MAX: 6,
  ORDERING_STEP_MAX_CHARS: 200,
  /** P1-6 (SDD §22.53.3): parametric numeric items. */
  NUMERIC_VARIABLES_MAX: 8,
  NUMERIC_CHOICES_MAX: 100_000,
  NUMERIC_FORMULA_MAX_CHARS: 200,
  QUICK_OPTIONS: ['A', 'B', 'C', 'D'],
  ITEMS_PER_ACTIVITY_MAX: 100,
  /** T-QST-13 (SDD §22.27): the free answer of a single-choice "Other", in characters. */
  OTHER_TEXT_MAX_CHARS: 200,
  /** T-EXAM-07 (SDD §22.31): accepted answers of a keyed exam text item (one per line) / characters of the whole key. */
  TEXT_KEY_ANSWERS_MAX: 20,
  TEXT_KEY_MAX_CHARS: 2000,
  /**
   * Copying questions between courses (T-CRS-07, T-EXAM-08; SDD §22.31): activities per copy, items per pick,
   * and the pictures / explanation files copied along per request (count / bytes).
   */
  COPY_ACTIVITIES_MAX: 100,
  QUESTION_PICK_MAX: 100,
  COPY_MEDIA_FILES_MAX: 100,
  COPY_MEDIA_BYTES_MAX: 200 * MB,
  /**
   * Item analysis (question health check, SDD §22.35). Below MIN_RESPONDENTS no rate is given; discrimination also needs
   * MIN_FOR_DISCRIMINATION respondents and MIN_ITEMS scored questions per paper. The rest are the flag thresholds.
   */
  ITEM_ANALYSIS_MIN_RESPONDENTS: 10,
  ITEM_ANALYSIS_MIN_FOR_DISCRIMINATION: 20,
  ITEM_ANALYSIS_MIN_ITEMS: 4,
  ITEM_ANALYSIS_GROUP_SHARE: 0.27,
  ITEM_ANALYSIS_TOO_HARD_BELOW: 0.3,
  ITEM_ANALYSIS_TOO_EASY_ABOVE: 0.9,
  ITEM_ANALYSIS_LOW_DISCRIMINATION_BELOW: 0.2,
  ITEM_ANALYSIS_UNUSED_OPTION_BELOW: 0.05,
  ITEM_ANALYSIS_ATTRACTS_STRONG_GAP: 0.1,
  /**
   * Distractor distribution (SDD §22.41.3): how the wrong answers of a single-choice question spread over its wrong options.
   * Judged only with at least MIN_OPTIONS wrong options, MIN_WRONG wrong picks, and MIN_WRONG_SHARE of respondents
   * picking wrong. Concentrated: one option takes CONCENTRATED_AT of the wrong picks — if students picked among 3
   * wrong options at random, 10 picks would reach that (7 of 10) only about 6 % of the time (4 options: 1.4 %).
   * Scattered: the spread is at least SCATTERED_EVENNESS of a perfectly even one (normalized Shannon entropy) and no
   * option takes more than SCATTERED_TOP_AT_MOST. Anything between gets no advice.
   */
  DISTRACTOR_MIN_OPTIONS: 3,
  DISTRACTOR_MIN_WRONG: 10,
  DISTRACTOR_MIN_WRONG_SHARE: 0.3,
  DISTRACTOR_CONCENTRATED_AT: 0.65,
  DISTRACTOR_SCATTERED_EVENNESS: 0.9,
  DISTRACTOR_SCATTERED_TOP_AT_MOST: 0.5,
  /**
   * Peer instruction and confidence calibration (SDD §22.49). A class "understands" a question when this share answers it
   * right; below MIN_FOR_VERDICT answers no such call is made. An anonymous question with fewer than ANONYMOUS_MIN
   * respondents shows no confidence or round breakdown.
   */
  PEER_UNDERSTOOD_AT: 0.7,
  PEER_MIN_FOR_VERDICT: 5,
  LEARNING_ANONYMOUS_MIN: 5,
  PEER_DISCUSSION_SEC_DEFAULT: 120,
  PEER_DISCUSSION_SEC_MIN: 10,
  PEER_DISCUSSION_SEC_MAX: 900,
  /** SDD §22.57.2: how many ready questions are looked through for verification suggestions. */
  DECISION_SUGGEST_SCAN: 80,
  /** A question is listed as overconfident with this many confidence answers, this share of them sure and wrong. */
  CALIBRATION_MIN_ANSWERS: 10,
  CALIBRATION_OVERCONFIDENT_SHARE: 0.2,
  CALIBRATION_ITEMS_MAX: 20,
  /** When to look at a question again: after a confident mistake, and after a right answer the student doubted. */
  REVIEW_SURE_WRONG_AFTER: 1 * DAY,
  REVIEW_UNSURE_CORRECT_AFTER: 3 * DAY,
  /** Spaced review (SDD §22.52): the third and last wait, after the two above; right again after it = learned. */
  REVIEW_LAST_AFTER: 7 * DAY,
  /** Questions handed out per review session. */
  REVIEW_SESSION_MAX: 20,
  /** Rows of the review book. */
  REVIEW_BOOK_MAX: 200,
  /** Tags at least this alike (character-pair overlap) are interleaved as confusable concepts (P2-18). */
  REVIEW_SIMILAR_TAGS: 0.4,
  /** Class hotspots: fewest answers a question needs, and how many questions are listed. */
  REVIEW_HOTSPOT_MIN_ANSWERS: 5,
  REVIEW_HOTSPOTS_MAX: 20,
  /** The daily study reminder (Asia/Taipei hour) until the student picks another. */
  STUDY_REMINDER_DEFAULT_HOUR: 19,
  /** Exam countdown (P1-22): how far ahead dates are listed, and how many a student may write down. */
  STUDY_HORIZON: 60 * DAY,
  STUDY_EXAMS_MAX: 50,
  STUDY_EXAM_TITLE_MAX_CHARS: 100,
  /** After-class report (P2-5/P2-7): sessions listed, misconceptions ranked. */
  CLASS_REPORT_SESSIONS_MAX: 50,
  CLASS_REPORT_MISCONCEPTIONS_MAX: 10,
  /** Question tags (SDD §22.27): per question / characters per tag. */
  TAGS_MAX: 10,
  TAG_MAX_CHARS: 30,
  /** Misconception tag of an answer option (SDD §22.41.1), characters. */
  MISCONCEPTION_MAX_CHARS: 60,
  /** T-QST-14 (SDD §22.27): questions per imported file / size of the uploaded csv or xlsx. */
  QUESTION_IMPORT_MAX_ROWS: 200,
  QUESTION_IMPORT_BODY_MAX: 1 * MB,
  /** Multi-file zip bundle (SDD §22.27): total inflated XML size across all xlsx files in the bundle. */
  QUESTION_BUNDLE_UNZIPPED_MAX_BYTES: 64 * MB,
  /**
   * Personal question sets (SDD §22.72): sets per person, stored size of one set's questions (UTF-8 JSON), and its title.
   * One file or one append adds at most QUESTION_IMPORT_MAX_ROWS questions; the request size is QUESTION_IMPORT_BODY_MAX.
   */
  QUESTION_SETS_MAX: 50,
  QUESTION_SET_ITEMS_MAX: 500,
  QUESTION_SET_MAX_BYTES: 512 * KB,
  /** Stored questions of all of one person's sets together. */
  QUESTION_SETS_TOTAL_MAX_BYTES: 5 * MB,
  QUESTION_SET_TITLE_MAX_CHARS: 100,
  /** Practice rounds kept per set, the newest ones (SDD §22.99), and how many one save may bring. */
  QUESTION_SET_HISTORY_MAX: 100,
  QUESTION_SET_ROUNDS_PER_SAVE: 20,
  /** Pictures in personal question sets (SDD §22.95): total bytes and file count per person. */
  QUESTION_SET_MEDIA_TOTAL_MAX_BYTES: 100 * MB,
  QUESTION_SET_MEDIA_FILES_MAX: 500,
  /** Pictures whose address comes with an opened set; the App asks for the others when it shows them. Signing each costs CPU time. */
  QUESTION_SET_PICTURE_URLS: 30,
  /**
   * A student's question set nobody has viewed for QUESTION_SET_UNUSED_AFTER gets a notice, and is deleted when it is still not viewed
   * QUESTION_SET_CLEAR_GRACE after that (SDD §22.97).
   */
  QUESTION_SET_UNUSED_AFTER: 365 * DAY,
  QUESTION_SET_CLEAR_GRACE: 30 * DAY,
  /**
   * QTI packages (SDD §22.56): the upload, zip entries, one XML part / all of them, everything inflated (all held in
   * memory), and pictures per package.
   */
  QTI_IMPORT_BODY_MAX: 20 * MB,
  QTI_ZIP_ENTRIES_MAX: 1000,
  QTI_XML_MAX_BYTES: 512 * 1024,
  QTI_XML_TOTAL_MAX_BYTES: 4 * MB,
  QTI_UNZIPPED_MAX_BYTES: 40 * MB,
  QTI_IMAGES_MAX: 100,
  /** QTI export: questions and pictures in one file (the zip is streamed, one picture in memory at a time). */
  QTI_EXPORT_ITEMS_MAX: 1000,
  QTI_EXPORT_IMAGES_MAX: 300,
  QTI_EXPORT_BYTES_MAX: 200 * MB,
  /** Import check (SDD §22.56.3): the newest questions of the course an import is compared with. */
  IMPORT_CHECK_BANK_MAX: 2000,
  /** Gradebook backfill (SDD §22.43): the request carries the xlsx as base64, so the file itself may be about three quarters of this. */
  GRADEBOOK_BODY_MAX: 3 * MB,
  GRADEBOOK_ROWS_MAX: 2000,
  ANNOUNCEMENT_TITLE_MAX: 100,
  ANNOUNCEMENT_BODY_MAX: 10_000,
  /** Discussion board (SDD §22.24): topic title / topic body / one reply or message to the teacher. */
  DISCUSSION_TITLE_MAX: 100,
  DISCUSSION_BODY_MAX: 5000,
  DISCUSSION_REPLY_MAX: 2000,
  GROUPS_MAX: 100,
  GROUP_DEFAULT_NAME: '第 01 組',
  PAGE_LIMIT_DEFAULT: 20,
  PAGE_LIMIT_MAX: 100,
  /** GET /notifications page size when no `limit` is sent; the App sends the same number explicitly. */
  NOTIFICATIONS_PAGE_LIMIT_DEFAULT: 30,

  // ── Courses and attendance ─────────────────────────────────────────
  JOIN_CODE_LENGTH: 6,
  /** Uppercase alphanumerics without 0, O, 1, I (D-10). */
  JOIN_CODE_ALPHABET: 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789',
  ATT_ON_TIME_MIN_DEFAULT: 3,
  ATT_LATE_MIN_DEFAULT: 5,
  ATT_WINDOW_MAX_MIN: 180,
  ATT_GPS_RADIUS_M: 100,
  ATT_GPS_RADIUS_MIN_M: 50,
  ATT_GPS_RADIUS_MAX_M: 500,
  ATT_GPS_MAX_ACCURACY_M: 200,
  ATT_GPS_RETENTION_DAYS: 30,
  /** Rotating attendance code (SDD §10.11): a new code every step; the projector fetches ATT_CODE_BATCH at a time. */
  ATT_CODE_STEP: 10 * SECOND,
  /** The previous code still counts this long after the switch (scan and upload in flight). */
  ATT_CODE_GRACE_MS: 5 * SECOND,
  /** The next code counts this long before its step (a projector clock slightly ahead of the server). */
  ATT_CODE_LEAD_MS: 1 * SECOND,
  /** Codes per projector fetch: the current one and the next five, one request per minute instead of per step. */
  ATT_CODE_BATCH: 6,
  ATT_CODE_DIGITS: 6,
  ATT_SCHEDULE_MAX_SESSIONS: 120,
  /**
   * Scheduled open (cron, SDD §10.5): at most this many sheets per minute (08:10 is the campus-wide peak), opened
   * this many at a time. Each open is a few D1 queries plus one CourseLive RPC, so a full batch takes seconds.
   */
  ATT_SCHEDULE_BATCH_LIMIT: 500,
  ATT_SCHEDULE_OPEN_CONCURRENCY: 25,
  /**
   * A sheet the cron opens up to this long after its scheduled time keeps its full window from the real open
   * (normal cron lag); opened later (waiting on another sheet, a backlog) its deadlines stay where the teacher put
   * them, shifted by at most this much, so a late open never turns late arrivals into on-time ones.
   */
  ATT_SCHEDULE_LAG_GRACE: 2 * MINUTE,
  /** The attendance history shows a scheduled sheet this long before it opens; later ones are in the upcoming list. */
  ATT_UPCOMING_WINDOW: 24 * HOUR,

  /**
   * Scheduled activity play (cron, SDD §10.3): without a close time an open that keeps failing is given up this long
   * after its scheduled time; and a claim (scheduled → ready) not followed by an open for this long is a crashed run's,
   * so it goes back to `scheduled` for the next run to retry or give up on.
   */
  ACTIVITY_SCHEDULE_GRACE_MS: 10 * MINUTE,
  ACTIVITY_SCHEDULE_CLAIM_STALE: 5 * MINUTE,

  // ── Live interaction (DO) ──────────────────────────────────────
  LIVE_SUBMIT_GRACE_MS: 1500,
  /** The same when the teacher ends an exam: no countdown warned the class, so every paper is sent on hearing of it. */
  EXAM_STOP_GRACE_MS: 5 * SECOND,
  /** SDD §22.70: a paper taken from the server's draft may be replaced once by the other device's, this long after. */
  EXAM_DRAFT_REPLACE_MS: 10 * SECOND,
  /** Deadline checks use min(DO clock, Worker receive time + this): skew allowance between Worker and DO (policies/receivedAt.ts). */
  LIVE_RECEIVED_TOLERANCE_MS: 250,
  /** A Worker receive stamp older than this (relative to the DO clock) is ignored. */
  LIVE_RECEIVED_MAX_LAG_MS: 5 * SECOND,
  /** An open activity ends after this long without an answer or a teacher action (SDD §10.3.2). */
  LIVE_IDLE_CLOSE: 12 * HOUR,
  /** Spread of the first flush after a timer/hard-cap close; a manual or session-end close flushes at once. */
  LIVE_FLUSH_JITTER_MS: 3000,
  LIVE_FLUSH_CHUNK_ROWS: 200,
  LIVE_FLUSH_CHUNK_BYTES: 256 * KB,
  LIVE_FLUSH_CHUNKS_PER_TURN: 4,
  /** One evaluate keeps flushing a unit batch after batch until verify, bounded by these two budgets. */
  LIVE_FLUSH_TURN_BUDGET_MS: 2000,
  LIVE_FLUSH_CHUNKS_PER_EVALUATE: 16,
  /** At or below this many remaining rows, the rest of the flush and verify share one runBatch. */
  LIVE_FLUSH_COMBINED_MAX_ROWS: 3000,
  LIVE_FLUSH_BACKOFF: { initialMs: 1 * SECOND, maxMs: 5 * MINUTE, jitter: 0.2 },
  LIVE_FLUSH_FAILED_AFTER: 5 * MINUTE,
  LIVE_SWEEP_STUCK_AFTER: 2 * MINUTE,
  LIVE_PURGE_AFTER: 24 * HOUR,
  /** How much longer an activity's copy may wait for the rest of its class, to be dropped with it. Never an attendance sheet. */
  LIVE_PURGE_WAIT_MAX: 6 * HOUR,
  /** Deleted / archived courses whose open units the sweeper tears down again, per run. */
  LIVE_TEARDOWN_RETRY_LIMIT: 20,
  LIVE_STATS_THROTTLE_MS: 500,
  /** Class feedback (T-FBK-03, S-FBK-02, SDD §22.18): how long a vote stays valid; after that it no longer counts toward the share. */
  LIVE_FEEDBACK_TTL: 10 * MINUTE,
  /** Trend time granularity and number of points kept (2 hours). */
  LIVE_FEEDBACK_TREND_BUCKET_MS: 1 * MINUTE,
  LIVE_FEEDBACK_TREND_MAX: 120,
  // Class pulse (SDD §22.57). The thresholds are starting values, not yet checked against real classes.
  PULSE_DURATION_MS: 30_000,
  PULSE_PUSH_THROTTLE_MS: 1_000,
  /** Fewer answers than this: no breakdown, and none is kept. */
  PULSE_MIN_RESPONDERS: 5,
  PULSE_RESULTS_MAX: 20,
  /** Share answering "don't understand" from which the teacher is told to explain again. */
  PULSE_LOST_AT: 0.3,
  /** Share answering "too fast" (or "too slow") from which the teacher is told to change pace. */
  PULSE_PACE_AT: 0.4,
  PULSE_VOLUME_AT: 0.3,
  /** Anonymous question wall (T-INT-05..03, S-INT-03..02, SDD §22.21): max characters per question, max questions on the whole wall, max per student, cooldown between two questions. */
  LIVE_QA_MAX_CHARS: 200,
  LIVE_QA_MAX_QUESTIONS: 300,
  LIVE_QA_MAX_PER_USER: 10,
  LIVE_QA_ASK_COOLDOWN: 10 * SECOND,
  /** Exam monitoring (T-EXAM-09, S-EXAM-03, D-07, SDD §22.28): leaving the answering screen longer than this is marked suspicious; recorded only, no automatic action. */
  EXAM_MONITOR_SUSPICIOUS_MS: 5 * SECOND,
  /** Max events per report (batched when resending on a weak connection). */
  EXAM_MONITOR_BATCH_MAX: 50,
  /** Max events stored per student per exam paper (per round); beyond that, push only, not stored, so records cannot be flooded. */
  EXAM_MONITOR_MAX_PER_USER: 500,
  /** Max entries returned in the teacher activity feed (newest first). */
  EXAM_MONITOR_FEED_LIMIT: 300,
  /** SDD §22.32.5: an event up to this long after the hand-in is still taken (the last leave before handing in). */
  EXAM_MONITOR_POST_SUBMIT_GRACE: 60 * SECOND,
  /** Longer than this without any report is missing monitoring data (the App sends a beat about every minute). */
  EXAM_MONITOR_GAP_MS: 3 * MINUTE,
  /** A paper open for longer than this without a single report has no monitoring data. */
  EXAM_MONITOR_NO_DATA_MS: 2 * MINUTE,
  /** Per-person item draw (T-EXAM-13, SDD §22.32): max draw groups per exam paper. */
  EXAM_DRAW_GROUPS_MAX: 20,
  /** Exam room (SDD §22.93): the most questions one page of a paper may be set to show. */
  EXAM_PAGE_SIZE_MAX: 50,
  /** Individual time extension (T-EXAM-14): max extension seconds and multiplier range (percent, in steps of 5). */
  EXAM_WINDOW_EXTRA_MAX_SEC: 3 * 3600,
  EXAM_WINDOW_MULTIPLIER_MIN: 110,
  EXAM_WINDOW_MULTIPLIER_MAX: 300,
  /** How far ahead a makeup-exam window may be scheduled; how far before now its start may be at creation (clock skew). */
  EXAM_MAKEUP_AHEAD_MAX: 60 * DAY,
  EXAM_MAKEUP_PAST_SLACK: 60 * SECOND,
  /**
   * Max students per windows:bulk call; max note length in characters. Below ROSTER_MAX on purpose: while the exam runs each
   * student costs one Durable Object call. Time for the whole class is the exam's own extension, not one window each.
   */
  EXAM_WINDOWS_BULK_MAX: 200,
  EXAM_WINDOW_NOTE_MAX: 200,
  LIVE_EVENT_BUFFER: 200,
  /** Personal (`user:<id>`) events have their own small ring, so a burst of answers cannot evict the broadcasts a reconnecting client replays. */
  LIVE_USER_EVENT_BUFFER: 1000,
  LIVE_CONN_MAX_AGE: 2 * HOUR,
  /** Up to this much is taken off each socket's max age at random, so a class that joined together does not expire (and reconnect) together. */
  LIVE_CONN_AGE_JITTER: 10 * MINUTE,
  /**
   * Live sockets one person may hold on one course's CourseLive (and on their own UserLive): a phone, a laptop and a
   * few tabs. A new one past the cap replaces that person's oldest (close 4009), so a reconnect after a dropped
   * network never locks anyone out, and one account cannot pile sockets onto a busy course.
   */
  LIVE_CONN_PER_USER: 5,
  LIVE_DURATION_MAX: 3 * HOUR,
  IDEMPOTENCY_TTL: 24 * HOUR,
  /**
   * Redial delay after the n-th failure: a random point in [0, min(maxMs, initialMs * 2^(n-1))] (full jitter; `jitter: 1`).
   * The first redial after an open socket dropped waits a random 0..firstDelayMaxMs, so a deploy that drops a whole class
   * does not bring it back in one burst.
   */
  WS_RECONNECT_BACKOFF: { initialMs: 500, maxMs: 30 * SECOND, jitter: 1, firstDelayMaxMs: 5 * SECOND },
  LIVE_POLL_FALLBACK: 5 * SECOND,
  /**
   * A content event (announcement / discussion / message) carries the item itself so connected clients read nothing; over this
   * many serialized bytes it goes out as a hint only (ids, title) and the client reads the item when it is on screen.
   */
  LIVE_CONTENT_MAX_BYTES: 8 * KB,
  /** A hint's title / author name is cut to this many characters. */
  LIVE_HINT_TITLE_MAX: 60,
  /**
   * Replies to one topic can come from the whole class at once. The first goes out immediately; the rest of the window are
   * merged into one trailing frame (at most LIVE_CONTENT_BATCH_MAX replies; more and it is a hint), so 1,000 replies in a
   * second cost ~2 broadcasts per topic, not 1,000. Announcements, topics and messages are not coalesced (few, or two people).
   */
  LIVE_HINT_COALESCE_MS: 1500,
  LIVE_CONTENT_BATCH_MAX: 50,
  /**
   * `course.changed` hints (docs/02-SDD.md 9.4.3) and submission rows are coalesced the same way, per scope and audience (per
   * assignment for rows): the first goes out at once, the rest of this window become one trailing frame (rows: at most
   * LIVE_CONTENT_BATCH_MAX of them and LIVE_CONTENT_MAX_BYTES; more and it is a hint). A hint aimed at one person (`user:<id>`)
   * is never held back. 1,000 hand-ins in a minute cost the staff sockets ~2 frames per window, not 1,000.
   */
  LIVE_CHANGED_COALESCE_MS: 1500,
  /** A screen that hears a `course.changed` hint reads once, after a random wait of 0..this (the App's copy: liveChangedSpread). */
  LIVE_CHANGED_SPREAD_MS: 2000,
  /**
   * Roster writes (SDD 9.4.4): a removal gives the removed members' own sockets a `course.changed roster` hint (so their course
   * screen notices at once) before closing them. A bulk removal (school sync) over this many members only closes the sockets.
   */
  LIVE_ROSTER_USER_HINT_MAX: 50,
  /** A screen reads a roster-like list at most once per this long, however many hints arrive (the App's copy: rosterLiveMinGap). */
  LIVE_ROSTER_MIN_GAP_MS: 2000,
  /**
   * Hints aimed at individual people (`user:<id>`: "your score changed") are one tag lookup each inside the ONE call of the write.
   * Past this many people the write sends one hint to the whole `students` audience instead (coalesced like any hint), so a
   * 300-response bulk grade is at most this many extra targets, never 300. See docs/02-SDD.md 9.4.5.
   */
  LIVE_USER_HINT_MAX: 40,
  /**
   * The App's copy (changedReadGap, app/lib/core/realtime/changed_reader.dart): a screen that is kept current by hints (the staff
   * grades table, exam statistics, the grading list) reads at most once per this gap however many hints arrive; a hint inside the
   * gap becomes one trailing read. On top of the 0..LIVE_CHANGED_SPREAD_MS wait. Documented here so the cost estimate is in one place.
   */
  LIVE_CHANGED_READ_GAP_MS: 10_000,
  /**
   * Home hints (SDD §9.4.1, "people outside the course"): a new announcement, assignment, direct message or reply that concerns a member who is
   * NOT in the course's socket becomes one `home.hint` on their Home socket (UserLive, one Durable Object request each).
   * Hints of one course wait this long (trailing window, a setTimeout like the reply window: no alarm, the object may sleep
   * after it) and go out as ONE call per person carrying a count, so a busy discussion costs a person one request per window.
   */
  LIVE_HOME_HINT_WINDOW_MS: 3000,
  /**
   * The most people one window may hint. Over it the whole window's hint for that audience is dropped (not truncated: who
   * hears it would be arbitrary): clients catch up when they open the course or reconnect. Set above the 350 of a 1,000-student
   * course with ~35% on Home, and bounded so one event can never cost more than this many requests.
   */
  LIVE_HOME_FANOUT_MAX: 400,
  /** A reply hints the topic's author and its most recent repliers, at most this many (the rest see it when they open the discussion board). */
  LIVE_HOME_TOPIC_PEOPLE_MAX: 50,

  // ── Questions and scoring ─────────────────────────────────────────
  MULTI_SCORING_DEFAULT: 'all_or_nothing',
  SCORE_DECIMALS: 2,
  /** M5-B06: upper bound of one exam item's points (T-EXAM-01, decimals allowed). */
  EXAM_POINTS_MAX: 1000,
  /** M5-B06: grades per POST /activities/{aid}/grades:bulk (one item, whole class ≤ ROSTER_MAX). */
  GRADES_BULK_MAX: 1000,
  PEER_MAX_SCORE_MIN: 1,
  PEER_MAX_SCORE_MAX: 30,
  PEER_MAX_SCORE_DEFAULT: 10,
  DRAW_COUNT_MAX: 10,
  STATS_SYNC_MAX_ROWS: 50_000,
  STATS_CACHE_TTL_SECONDS: 600,

  // ── Files ───────────────────────────────────────────────
  IMAGE_TYPES: ['image/jpeg', 'image/png', 'image/webp', 'image/heic'],
  IMAGE_MAX_BYTES: 10 * MB,
  AUDIO_TYPES: ['audio/mpeg', 'audio/wav'],
  AUDIO_MAX_BYTES: 20 * MB,
  DOC_TYPES: ['application/pdf'],
  DOC_MAX_BYTES: 20 * MB,
  /**
   * One homework file (brief or submission). PUT /uploads/{fid} streams the file through the Worker, and Cloudflare
   * refuses request bodies over 100 MB on the Free and Pro plans with 413 (developers.cloudflare.com/workers/platform/limits,
   * "Request body size"; it follows the zone's plan, not the Workers plan). 95 MiB stays under that whether the
   * docs mean 10^8 or 2^20 × 100 bytes. On a Business zone (200 MB) this can be raised.
   */
  HOMEWORK_MAX_BYTES: 95 * MB,
  HOMEWORK_LATE: 'reject',
  ANNOUNCEMENT_ATTACH_MAX: 5,
  /** Brief attachments of one assignment (SDD §22.62). */
  ASSIGNMENT_ATTACH_MAX: 20,
  /** Submitted homework files are removed this long after the due date (creation when there is none); SDD §12.6. */
  HW_FILE_RETENTION_DAYS: 365,
  /** Staff are told this long before, and may keep them another HW_FILE_RETENTION_DAYS once, up to HW_FILE_MAX_KEEP_DAYS in all. */
  HW_FILE_NOTICE_DAYS: 30,
  HW_FILE_MAX_KEEP_DAYS: 730,
  PENDING_UPLOAD_TTL: 24 * HOUR,
  /** Roster import preview lifetime (recommended; SDD leaves it open). */
  ROSTER_IMPORT_PREVIEW_TTL: 1 * HOUR,

  // ── Export, notifications, retention ───────────────────────────────────
  EXPORT_RETENTION_DAYS: 7,
  HOMEWORK_ZIP_MAX: 2 * GB,
  CSV_ENCODING: 'utf-8-bom',
  /** D-18: attendance never pushes. */
  PUSH_TRIGGERS: ['announcement.created', 'activity.opened'],
  /** FCM OAuth access token cache in KV `fcm-token` (SDD §12.1, §14.2: 50 minutes). */
  FCM_TOKEN_CACHE_TTL: 50 * MINUTE,
  PUSH_SEND_TIMEOUT: 10 * SECOND,
  /** Oldest device tokens beyond this are dropped on registration (recommended). */
  PUSH_TOKENS_PER_USER_MAX: 10,
  AUDIT_RETENTION_DAYS: 365,
  QUEUE_DEDUPE_TTL: 7 * DAY,
  /** Open reports the course staff's list shows. */
  REPORTS_LIST_MAX: 200,
  /** How much of a reported reply the console's list shows; the whole text is in the single, audited report. */
  REPORT_EXCERPT_CHARS: 200,
  /** Text of a reported question set kept with the report (SDD §22.82), characters. */
  REPORT_SNAPSHOT_MAX_CHARS: 20_000,
  /** Handled reports are deleted after this. */
  REPORT_RETENTION: 180 * DAY,
  /** Expired roster-import previews (they hold student numbers and names) are deleted after this grace. */
  ROSTER_IMPORT_RETENTION: 1 * DAY,
  /** A class list staff kept (SDD §22.89) lasts at most this long; it goes earlier when the term ends or the course is archived. */
  SAVED_ROSTER_RETENTION: 210 * DAY,
  /**
   * Student numbers (course_members.student_no, SDD §22.69; jobs/cleanup.ts) are cleared this long after a student was removed
   * or left, and this long after a course was archived. A deleted course's go at the next cleanup (deletion has no undo).
   */
  STUDENT_NO_REMOVED_RETENTION: 30 * DAY,
  STUDENT_NO_ARCHIVED_RETENTION: 365 * DAY,
  /**
   * Closed teacher applications (approved / rejected / withdrawn, by anyone or automatically) are deleted this long after
   * they closed; pending ones are kept. The decision itself stays in the audit log (AUDIT_RETENTION_DAYS). SDD §22.33.
   */
  TEACHER_APPLICATION_RETENTION: 183 * DAY,
  /** A refused account merge is shown to course staff this long (SDD §22.37). */
  MERGE_REFUSAL_RETENTION: 90 * DAY,
  /** School roster syncs: the summary of one names the e-mail address of every row it could not place (SDD §22.76). */
  ROSTER_SYNC_RETENTION: 90 * DAY,
  /**
   * Public-play guests (users + guests rows) that never answered are deleted this long after joining. A guest token
   * is only a convenience for re-joining one activity (a live session lasts ≤ LIVE_DURATION_MAX, and the idle close
   * is LIVE_IDLE_CLOSE), so 72 hours is beyond any realistic return visit and keeps join floods from piling up rows. Guests that did answer are kept
   * as long as their activity (their rows feed its statistics and the daily consistency check). Deleting the activity or
   * its course has no undo, so its guests then go at the next cleanup run, with no grace period (jobs/deletedData.ts).
   */
  GUEST_RETENTION: 72 * HOUR,
  /** Failed / expired export_jobs rows are deleted this long after they failed or expired (the file is long gone). */
  EXPORT_JOB_RETENTION: 30 * DAY,
  /** A queued / running export older than this is stuck (lost message, crashed consumer) and is marked failed so it can be requested again. */
  EXPORT_STUCK_AFTER: 1 * HOUR,
  CRON_BATCH_LIMIT: 200,
  /** Hourly cron lock lease ttl. runAlone renews it during the run, so this bounds takeover delay after a crash, not run length. */
  HOURLY_JOB_LOCK_TTL: 15 * MINUTE,
  /** Longest the hourly jobs stay asleep when nothing says they have work (jobs/hourly.ts). */
  HOURLY_IDLE_MAX: 6 * HOUR,
  /** Daily cron lock lease ttl, renewed during the run like the hourly one (cleanup itself budgets CLEANUP_BUDGET). */
  DAILY_JOB_LOCK_TTL: 15 * MINUTE,
  /** The daily cleanup stops starting new rounds after this long (each round deletes up to CRON_BATCH_LIMIT rows per step). */
  CLEANUP_BUDGET: 10 * MINUTE,
  /** …and after this many rounds: the hourly cleanup it replaced ran 24 a day. */
  CLEANUP_MAX_ROUNDS: 24,
  /** Expired refresh tokens deleted per round: one is left per access TTL and device in use, more than CRON_BATCH_LIMIT × rounds a day. */
  CLEANUP_TOKEN_BATCH: 5000,
  QUEUE_MAX_RETRIES: 5,
} as const satisfies Record<string, number | string | readonly string[] | WindowLimit | Backoff>;

/**
 * Built-in class-period table (SDD §12.5, §22.10): used when neither the course / user nor the school
 * (platform_settings `school.periods`) sets one. A common Taiwan university schedule, Asia/Taipei wall clock.
 * Migration 0001_init.sql maps the old free-time meetings onto this table, so keep the two in step.
 */
export const BUILTIN_PERIODS: readonly { label: string; start_time: string; end_time: string }[] = [
  ['08:10', '09:00'],
  ['09:10', '10:00'],
  ['10:20', '11:10'],
  ['11:20', '12:10'],
  ['12:20', '13:10'],
  ['13:20', '14:10'],
  ['14:20', '15:10'],
  ['15:30', '16:20'],
  ['16:30', '17:20'],
  ['17:30', '18:20'],
  ['18:25', '19:15'],
  ['19:20', '20:10'],
  ['20:15', '21:05'],
  ['21:10', '22:00'],
].map(([start_time = '', end_time = ''], i) => ({ label: String(i + 1), start_time, end_time }));

export type PolicyKey = keyof typeof POLICY;

/** Policy values the client needs for display/validation; served by GET /api/v1/config. */
export const PUBLIC_POLICY = {
  TEXT_ANSWER_MAX_CHARS: POLICY.TEXT_ANSWER_MAX_CHARS,
  PROMPT_MAX_CHARS: POLICY.PROMPT_MAX_CHARS,
  OPTIONS_MAX: POLICY.OPTIONS_MAX,
  OTHER_TEXT_MAX_CHARS: POLICY.OTHER_TEXT_MAX_CHARS,
  TEXT_KEY_ANSWERS_MAX: POLICY.TEXT_KEY_ANSWERS_MAX,
  TEXT_KEY_MAX_CHARS: POLICY.TEXT_KEY_MAX_CHARS,
  QUESTION_IMPORT_MAX_ROWS: POLICY.QUESTION_IMPORT_MAX_ROWS,
  QUESTION_IMPORT_BODY_MAX: POLICY.QUESTION_IMPORT_BODY_MAX,
  QUESTION_SETS_MAX: POLICY.QUESTION_SETS_MAX,
  QUESTION_SET_ITEMS_MAX: POLICY.QUESTION_SET_ITEMS_MAX,
  QUESTION_SET_MAX_BYTES: POLICY.QUESTION_SET_MAX_BYTES,
  QUESTION_SETS_TOTAL_MAX_BYTES: POLICY.QUESTION_SETS_TOTAL_MAX_BYTES,
  QUESTION_SET_TITLE_MAX_CHARS: POLICY.QUESTION_SET_TITLE_MAX_CHARS,
  QUESTION_SET_MEDIA_TOTAL_MAX_BYTES: POLICY.QUESTION_SET_MEDIA_TOTAL_MAX_BYTES,
  QUESTION_SET_MEDIA_FILES_MAX: POLICY.QUESTION_SET_MEDIA_FILES_MAX,
  QTI_IMPORT_BODY_MAX: POLICY.QTI_IMPORT_BODY_MAX,
  ROSTER_MAX: POLICY.ROSTER_MAX,
  COURSE_STAFF_MAX: POLICY.COURSE_STAFF_MAX,
  COURSES_PER_TERM_MAX: POLICY.COURSES_PER_TERM_MAX,
  COURSE_RANGE_MAX_DAYS: POLICY.COURSE_RANGE_MAX_DAYS,
  COURSE_IDLE_DAYS: POLICY.COURSE_IDLE_DAYS,
  ASSIGNMENT_ATTACH_MAX: POLICY.ASSIGNMENT_ATTACH_MAX,
  COURSE_MEETINGS_MAX: POLICY.COURSE_MEETINGS_MAX,
  PERSONAL_ENTRIES_MAX: POLICY.PERSONAL_ENTRIES_MAX,
  PERIODS_MAX: POLICY.PERIODS_MAX,
  PERIOD_LABEL_MAX: POLICY.PERIOD_LABEL_MAX,
  JOIN_CODE_LENGTH: POLICY.JOIN_CODE_LENGTH,
  ATT_ON_TIME_MIN_DEFAULT: POLICY.ATT_ON_TIME_MIN_DEFAULT,
  ATT_LATE_MIN_DEFAULT: POLICY.ATT_LATE_MIN_DEFAULT,
  ATT_WINDOW_MAX_MIN: POLICY.ATT_WINDOW_MAX_MIN,
  ATT_GPS_RADIUS_M: POLICY.ATT_GPS_RADIUS_M,
  ATT_GPS_RADIUS_MIN_M: POLICY.ATT_GPS_RADIUS_MIN_M,
  ATT_GPS_RADIUS_MAX_M: POLICY.ATT_GPS_RADIUS_MAX_M,
  ATT_CODE_DIGITS: POLICY.ATT_CODE_DIGITS,
  ATT_CODE_STEP: POLICY.ATT_CODE_STEP,
  ATT_CODE_GRACE_MS: POLICY.ATT_CODE_GRACE_MS,
  LIVE_DURATION_MAX: POLICY.LIVE_DURATION_MAX,
  WS_RECONNECT_BACKOFF: POLICY.WS_RECONNECT_BACKOFF,
  LIVE_POLL_FALLBACK: POLICY.LIVE_POLL_FALLBACK,
  IMAGE_TYPES: POLICY.IMAGE_TYPES,
  IMAGE_MAX_BYTES: POLICY.IMAGE_MAX_BYTES,
  HOMEWORK_MAX_BYTES: POLICY.HOMEWORK_MAX_BYTES,
  DOC_MAX_BYTES: POLICY.DOC_MAX_BYTES,
  PAGE_LIMIT_DEFAULT: POLICY.PAGE_LIMIT_DEFAULT,
  PAGE_LIMIT_MAX: POLICY.PAGE_LIMIT_MAX,
} as const;
