/**
 * CourseLive — one Durable Object per course (SDD §10). Owns every live unit — attendance sheets and
 * activities — from `open` until D1 verifies the flushed data and flips the unit to `closed`.
 *
 * Invariants
 *  - Accepted writes (check-ins, answers, overrides) are committed to DO storage inside transactionSync
 *    BEFORE replying.
 *  - No D1 writes happen while a unit is open, except the synchronous open itself.
 *  - The only way D1 reaches `closed` is the verification statement (counts + rev sum must match the seal).
 *  - Closing is decoupled from settling: close/end-session/teardown answer after beginClose + the `closing`
 *    status write; grace, seal, flush and verify run on the alarm. Delete/reset asked for while a unit
 *    settles are recorded as intents and applied at markClosed, behind that same verify.
 *  - All state needed to resume lives in DO storage; the alarm is re-derived from it after every step.
 */
import { specFields, type HotspotSpec } from './policies/questionTypes';
import { itemType } from '../../db/itemType';
import { DurableObject } from 'cloudflare:workers';
import { and, asc, eq, gt, inArray, isNull, notInArray, sql } from 'drizzle-orm';
import {
  activities,
  activityGroupSnapshots,
  activityItems,
  attendanceSessions,
  courseMembers,
  courses,
  createDb,
  examWindows as examWindowsT,
  itemOptions,
  users,
  type Database,
  writtenRows,
  withDb,
} from '../../db';
import type { Env } from '../../env';
import { dbOf } from '../../lib/faults';
import { uuidv7 } from '../../lib/ids';
import { log } from '../../lib/log';
import { writeLiveMetric } from '../../lib/metrics';
import { POLICY } from '../../lib/policy';
import { now as clockNow } from '../../lib/time';
import { userLiveName } from './UserLive';
import { homeNudgesFor, homeUnitId, type HomeChange, type HomeNudgeInput } from './homeNudge';
import { HomeHintQueue, homeHintsFor, type HomeHint, type HomeHintSpec } from './homeHints';
import type { HomeNudge } from './UserLive';
import { drawValues, expectedAnswer, fillPrompt, itemSeed, valueSeed } from './policies/numeric';
import { shownCards, type OrderingSpec, type OrderingStep } from './policies/ordering';
import { acceptAnswer, choiceCorrectness, respondentOf, type Answer, type Respondent } from './policies/acceptAnswer';
import { backoffDelay, flushJitter } from './policies/backoff';
import { judgeCheckIn, onTimeEnd, type AttendanceConfig, type Geo } from './policies/checkIn';
import { chunkRows } from './policies/chunk';
import { isLive, keyHeld, LIVE } from './policies/keyLock';
import { deadlineClock } from './policies/receivedAt';
import { SCHEMA_VERSION, schemaIsCurrent } from './schemaVersion';
import { computeStats, type ActivityStats } from './policies/stats';
import { wsAllow, wsRatePersist, type WindowState } from './policies/wsRate';
import { projectorCursor, projectorSeen, type ProjectorCursor, type ProjectorState } from './projector';
import {
  attNumber,
  CLOSE,
  fail,
  isStaffRole,
  makeRoomForSocket,
  ok,
  readAttachment,
  SUBPROTOCOL,
  type Actor,
  type Audience,
  type CloseReason,
  type ContentTarget,
  type ContentType,
  type HintAudience,
  type RpcResult,
} from './protocol';
import {
  requestJson,
  requestOf,
  Store,
  type AcceptedRequest,
  type AnswerRow,
  type CheckinRow,
  type ExamWindowRow,
  type SubmissionRow,
  type UnitKind,
  type UnitRow,
} from './store';
import { runBatch, statusRank, withStatsBump, type Stmt, type UnitAdapter } from './units/adapter';
import { activityAdapter, activityOpenStmts, hydrateRows, type ActivityConfig, type LiveGroup } from './units/activity';
import { awaitsRevote, markFirst, parseAnswer, storedAnswer, supportsLearning, type Confidence, type TwoRound } from './units/learning';
import { asksReason } from '../../services/learning/explainSetting';
import { collectsConfidence } from '../../services/learning/settings';
import { withReason } from './units/explain';
import { attendanceAdapter, openStmt } from './units/attendance';
import { FeedbackStore, trendMinute, type FeedbackChoice, type FeedbackMine, type FeedbackStats } from './units/feedback';
import { PulseStore, type PulseAnswer, type PulseMine, type PulseStats } from './units/pulse';
import { publicQuestion, QaStore, type QaPatch, type QaQuestion, type QaView } from './units/qa';
import { DRAW_EVENT, personalizeDraw, pickedOption, pickedOther, runDraw, type DrawInput, type DrawResult } from './units/draw';
import {
  acceptPeerReview,
  hydratePeerReviews,
  isPeerConfig,
  isPeerUnit,
  loadPeerConfig,
  peerAdapter,
  peerOf,
  PEER_TARGETS_EVENT,
  publicCriteria,
  targetsEvent,
  targetViews,
  groupOfUser as peerGroupOf,
  type PeerCriterion,
  type PeerMode,
  type PeerTargetView,
  type ScoreInput,
} from './units/peer';
import { PeerStore, type PeerReviewRow } from './units/peerStore';
import {
  addedSecOf,
  drawItems,
  earlyScoreOf,
  examAccess,
  examSettingsOf,
  examCloseGrace,
  examWindow,
  extraMsOf,
  lastMoment,
  latestEndFor,
  orderSeed,
  playedSettingsJson,
  scoreAnswerJson,
  studentDeadline,
  type EarlyScore,
  type ExamReview,
  type ExamTiming,
  type PersonalWindow,
  type ExamWindowState,
} from './policies/exam';
import { ensureExamColumns } from './units/examStore';
import {
  deleteDraft,
  deleteDrafts,
  draftClocks,
  draftsOf,
  getDraft,
  putDraft,
  type ExamDraftRow,
  type StoredDraftAnswer,
} from './units/examDraft';
import { hiddenExamTitle, isAutoTitle, studentTitle } from '../../services/activities/titles';
import { uiLocale, type UiLocale } from '../../lib/localeText';
import { isUniqueViolation } from '../../services/roster/members';
import { liveLock, type LiveLock } from '../../services/seb/access';
import { enqueueLiveEnd } from '../../services/notify/liveActivities';
import { noteHandIns } from '../../services/exams/monitorData';

/** meta key: consecutive failed alarm runs (backoff for the self-rescheduled alarm). */
const ALARM_FAILURES = 'alarm_failures';

/** Phases where the unit is settling: accepted writes are sealed/flushing, D1 is not verified `closed` yet. */
const SETTLING_PHASES = ['closing', 'flushing', 'flush_failed'];

/**
 * A teacher action taken while its unit settles, recorded in meta (`intent:<unitId>`) and applied the moment
 * the unit verifies `closed` (markClosed) — delete/reset no longer wait for the flush, and the flush itself
 * is never shortcut: the intent only ever runs behind the same verify as any other close. `next_at` /
 * `attempts` drive the alarm retry when applying fails or the unit is not known here yet.
 */
type PendingIntent =
  | { type: 'delete'; kind: UnitKind; course_id: string; next_at: number; attempts: number }
  | { type: 'reset'; course_id: string; run_no: number; next_at: number; attempts: number };
const intentKey = (unitId: string) => `intent:${unitId}`;

/** Value of `stats_due:<unit>` while the counts go by the timer (queueStats); a time = due on the alarm. */
const STATS_LIVE = '';

const ADAPTERS: Record<UnitKind, UnitAdapter> = { attendance: attendanceAdapter, activity: activityAdapter };
// M5-B07: a `peer` activity flushes reviews instead of answers.
const adapterOf = (u: { kind: UnitKind; config_json: string }): UnitAdapter => (isPeerUnit(u) ? peerAdapter : ADAPTERS[u.kind]);

interface OpenMakeupInput {
  courseId: string;
  activityId: string;
  runNo: number;
  config: ActivityConfig;
  userIds: string[];
  /** The run's windows as the Worker read them; used only if this object cannot read them itself. */
  windows: ExamWindowRow[];
  generalEndedAt: number;
  openedAt: number;
  endsAt: number | null;
}

interface Attachment {
  uid: string;
  staff: boolean;
  name: string;
  /**
   * The viewer's locale, set by the Worker at dial time (Actor.locale) and kept here so it survives hibernation
   * with the socket; rendering never queries the database per message. Optional: a socket serialized before
   * this field existed (or a guest) has none and renders as zh-TW, exactly as before.
   */
  locale?: UiLocale;
  device: string | null;
  connectedAt: number;
  expiresAt: number;
  view: 'console' | 'projector' | 'student';
  rate: WindowState;
  /**
   * Its hello has not been answered yet (waitingSockets). Absent = answered: also what a socket serialized before this
   * field existed gets.
   */
  waiting?: true;
  /**
   * This copy of the App also shows Home, and is the only one of this person that does (`home.alone` in UserLive.ts): what
   * changes on Home goes over this socket instead of through their UserLive (nudgeHome).
   */
  home?: true;
  /**
   * Public-play guest (SDD public answering): the one activity this socket may hear about. Guests get only events of
   * that activity, stripped to `{activity_id}` — a nudge to re-read GET /public/activities/{aid} — and an
   * empty snapshot; never course data, other activities, attendance, rosters or draws.
   */
  guestOf?: string;
}

/**
 * An attachment as older code may have left it (readAttachment in protocol.ts). Identity, role and expiry cannot
 * be defaulted — a socket without them is closed and redials with a current attachment — and neither can a
 * mistyped `guestOf`, which must never be dropped into a member socket. The rest defaults the way the readers
 * already treat it: no locale renders zh-TW (uiLocale), no view is the role's plain view, no rate window is a
 * fresh one, and no connect time makes the socket the oldest when room is made for a new one.
 */
function parseAttachment(raw: Record<string, unknown>): Attachment | null {
  const { uid, staff, guestOf } = raw;
  const expiresAt = attNumber(raw.expiresAt);
  if (typeof uid !== 'string' || uid === '' || typeof staff !== 'boolean' || expiresAt === null) return null;
  if (guestOf !== undefined && (typeof guestOf !== 'string' || guestOf === '')) return null;
  const rate = raw.rate as { start?: unknown; count?: unknown } | null;
  const rateStart = attNumber(rate?.start);
  const rateCount = attNumber(rate?.count);
  return {
    uid,
    staff,
    name: typeof raw.name === 'string' ? raw.name : '',
    locale: uiLocale(typeof raw.locale === 'string' ? raw.locale : undefined),
    device: typeof raw.device === 'string' ? raw.device : null,
    connectedAt: attNumber(raw.connectedAt) ?? 0,
    expiresAt,
    view: raw.view === 'console' || raw.view === 'projector' || raw.view === 'student' ? raw.view : staff ? 'console' : 'student',
    rate: rateStart !== null && rateCount !== null ? { start: rateStart, count: rateCount } : { start: 0, count: 0 },
    ...(raw.waiting === true ? { waiting: true as const } : {}),
    ...(raw.home === true ? { home: true as const } : {}),
    ...(guestOf !== undefined ? { guestOf } : {}),
  };
}

/** Events a guest is nudged by (its activity's lifecycle, reveal / key changes, results, its own answer). */
const NONE_DONE: ReadonlySet<string> = new Set();
/** Longest message taken from a course socket, in characters or bytes (UserLive has the same limit). */
const MAX_MESSAGE_SIZE = 2048;
const NO_SOCKETS: ReadonlySet<WebSocket> = new Set();
/** Course events that change what Home lists (open sheets / activities), by the kind Home is told. */
const HOME_EVENTS = new Map<string, 'attendance' | 'activity'>([
  ['attendance.opened', 'attendance'],
  ['attendance.closed', 'attendance'],
  ['activity.opened', 'activity'],
  ['activity.closed', 'activity'],
  ['activity.reset', 'activity'],
]);
const HOME_NUDGE_DELAY_MS = 250;
const HOME_NUDGE_BATCH = 50;

/**
 * Events whose items may carry a revealed key: a student who has not answered yet gets them without it. A student's
 * copy of the revealed ones also carries their own marks (`my_correct`), so nobody re-reads their answers over REST.
 */
const KEY_EVENTS = new Set(['activity.opened', 'activity.updated', 'activity.settled']);

/** meta key of an activity's copy of the SEB lock (SDD §22.45). */
const sebKey = (activityId: string) => `seb:${activityId}`;

/** What a student who needs SEB gets instead of the questions: the client reads them over REST, which checks SEB. */
const WITHHELD = { items: [], seb_locked: true as const };

/**
 * The event without any answer key: every option's `is_correct`, a hotspot's regions and the correct order of an
 * ordering item (its shuffled `cards` stay). A new item type with a key field adds it here.
 */
function withoutKey(data: unknown): unknown {
  const d = data as { items?: ({ options?: Record<string, unknown>[] } & Record<string, unknown>)[] } | null;
  if (!d?.items) return data;
  return {
    ...d,
    items: d.items.map(({ hotspot: _h, ordering: _o, ...i }) => ({ ...i, options: i.options?.map(({ is_correct: _k, ...o }) => o) })),
  };
}

const GUEST_EVENTS = new Set([
  'activity.opened',
  'activity.updated',
  'activity.closed',
  'activity.settled',
  'activity.reset',
  'stats.update',
  'answer.accepted',
]);

export interface OpenAttendanceInput {
  courseId: string;
  attendanceId: string;
  title: string;
  mode: 'quick' | 'gps';
  onTimeMin: number;
  lateMin: number;
  recordLate: boolean;
  codeRequired: boolean;
  radiusM: number;
  center: { lat: number; lng: number; accuracy_m: number } | null;
  rosterCount: number;
  classSessionId: string | null;
  /**
   * Scheduled opens only (jobs/scheduledAttendance.ts): the window is measured from min(now, anchorAt) instead of
   * now, so a sheet opened well after its scheduled time keeps the teacher's deadlines. Omitted = from now.
   */
  anchorAt?: number | undefined;
}

export interface CheckInInput {
  courseId: string;
  attendanceId: string;
  actor: Actor;
  geo?: Geo;
  deviceId: string | null;
  /** The app reported that the OS flagged the location as mocked (stored only as a flag). */
  mockLocation?: boolean | undefined;
  idemKey: string;
  bodyHash: string;
  /** Epoch ms the Worker received the request (policies/receivedAt.ts). Omitted = DO clock only. */
  receivedAt?: number;
}

/** Students hear how many have answered, except in an exam (nothing of the class shows) and a peer review (it has its own counts). */
const tellsClass = (c: ActivityConfig): boolean => c.kind !== 'exam' && c.kind !== 'peer';

/** Of an attendance sheet's counts: who is in, or excused. */
const presentOf = (counts: Record<string, number>): number => (counts.on_time ?? 0) + (counts.late ?? 0) + (counts.leave ?? 0);

/** One changed record as `attendance.updated` carries it. */
type AttendanceChange = Pick<CheckinRow, 'user_id' | 'status' | 'gps_flag'>;

export interface CheckInResult {
  status: 'on_time' | 'late' | 'absent' | 'leave';
  checked_in_at: number | null;
  gps_flag: CheckinRow['gps_flag'];
  replayed: boolean;
}

export interface OverrideInput {
  courseId: string;
  attendanceId: string;
  userId: string;
  expectedRev: number;
  status?: 'on_time' | 'late' | 'absent' | 'leave';
  leaveType?: string | null;
  gpsFlag?: 'confirmed';
  actor: Actor;
}

export interface OpenActivityInput {
  courseId: string;
  activityId: string;
  runNo: number;
  /** true when the D1 row is `closed` (second play of the same run, SDD §10.3.7). */
  reopen: boolean;
  config: ActivityConfig;
  folderId: string | null;
}

/** T-EXAM-12 (SDD §22.30): papers and who is away right now, for the monitor dashboard. */
export type ExamMonitorState =
  | { gone: true }
  | {
      gone: false;
      phase: string;
      run_no: number;
      papers: { user_id: string; status: string; started_at: number | null; submitted_at: number | null }[];
      away: { user_id: string; at: number }[];
      /** The class period ended while others still write (Postgres may learn of it a little later). */
      general_ended_at: number | null;
      /** Each paper's own deadline, also once it has passed (null = no limit). */
      deadlines: { user_id: string; ends_at: number | null }[];
      /** The class end (null = none) and the exam's length in this run, added time included (null = no limit). */
      unit_ends_at: number | null;
      duration_sec: number | null;
    };

/** One student's time on an exam as lists, home and the entry page need it (SDD §22.94). */
export interface ExamTimeFor {
  /** Null = never opened. */
  status: string | null;
  open: boolean;
  state: ExamWindowState;
  ends_at: number | null;
}

export interface ActivityLiveState {
  activity_id: string;
  run_no: number;
  phase: string;
  opened_at: number;
  ends_at: number | null;
  allow_revise: boolean;
  revealed: boolean;
  show_names: boolean;
  /** SDD §22.49 (present only when on). */
  confidence?: true;
  /** SDD §22.54.3 (present only when on): answers may carry a one-line reason. */
  reason?: true;
  /** SDD §22.57.2 (present only when on): answering stopped for the teacher's decision. */
  held?: true;
  two_round?: TwoRound;
  /** SDD §22.94, an exam whose time counts from the start: its length in this run (added time included) and the class end. */
  timing?: 'personal';
  duration_sec?: number | null;
  latest_end_at?: number | null;
  /** What of `duration_sec` the teacher added in this run. */
  added_sec?: number;
}

export interface SubmitAnswerInput {
  courseId: string;
  activityId: string;
  actor: Actor;
  itemId: string;
  answer: Answer;
  /** SDD §22.49: stored only when the activity collects confidence. */
  confidence?: Confidence;
  /** SDD §22.54.3: stored only when the activity asks for it. */
  reason?: string;
  idemKey: string;
  bodyHash: string;
  /** Image answers: ids the Worker verified as the actor's committed answer_image uploads (SDD §13.1). */
  usableFileIds?: string[];
  /** Epoch ms the Worker received the request (policies/receivedAt.ts). Omitted = DO clock only. */
  receivedAt?: number;
}

export interface SubmitResult {
  response_id: string;
  rev: number;
  accepted_at: number;
  ends_at: number | null;
  revise_allowed: boolean;
  /** The group answered for (answer_mode = group), else null. */
  group_id: string | null;
  replayed: boolean;
}

/** Whole-set submission (T-QST-11): every answer is validated first, then all are written in one transaction. */
export interface SubmitSetInput {
  courseId: string;
  activityId: string;
  actor: Actor;
  answers: { itemId: string; answer: Answer }[];
  idemKey: string;
  bodyHash: string;
  usableFileIds?: string[];
  /** Sets: epoch ms the Worker received the request (policies/receivedAt.ts); an exam's hand-in does not read it. */
  receivedAt?: number;
  /** SDD §22.70, exams: the held draft is the paper; `answers` only when there is none. */
  fromDraft?: boolean;
  /** SDD §22.70, exams: the items this device changed; the rest of the paper is what the server has. Not with `fromDraft`. */
  changed?: string[];
}

/** SDD §22.70: the App's best-effort server copy of a paper still being written. */
export interface ExamDraftInput {
  courseId: string;
  activityId: string;
  actor: Actor;
  answers: { itemId: string; answer: Answer }[];
  /** The App's monotonic counter; an older request never replaces a newer draft. */
  seq: number;
  /** The draft the device builds on (null = none); undefined = an App that does not say. */
  base?: number | null;
  runNo?: number;
  usableFileIds?: string[];
  /** The answer brings the student's time too (examWindowFor), for the monitor's beat that came along. */
  withWindow?: boolean;
}

export interface ExamDraftResult {
  saved_at: number;
  seq: number;
  /** Items the draft now holds. */
  saved: number;
  /** Items left out because their answer does not fit the question (the App keeps its local copy). */
  rejected: string[];
  /** Nothing was stored: another device saved since `base`. `draft` is what is held. */
  stale?: true;
  draft?: HeldDraft;
  /** Only `withWindow`, and only for the Worker. */
  window?: ExamWindowFor;
}

export interface HeldDraft {
  answers: { item_id: string; answer: Answer }[];
  saved_at: number;
  seq: number;
}
export interface ExamDraftView {
  draft: HeldDraft | null;
}

export interface SubmitSetResult {
  submission_id: string;
  rev: number;
  accepted_at: number;
  ends_at: number | null;
  revise_allowed: boolean;
  group_id: string | null;
  answers: { item_id: string; response_id: string; rev: number }[];
  /** SDD §22.70: the paper is the held draft, not what was sent. */
  from_draft?: true;
  /** SDD §22.70: only the items in `changed` are from what was sent, the rest from the held draft or the paper before. */
  merged?: true;
  /** `exam.score_on_submit`: what is marked so far. */
  early_score?: EarlyScore;
  replayed: boolean;
}

/** M5-B06: GET of an exam by a student (S-EXAM-01). */
export type ExamStartResult =
  | { gone: true }
  | {
      gone: false;
      phase: string;
      run_no: number;
      order_seed: number;
      submission: { submission_id: string; status: string; started_at: number | null; submitted_at: number | null; rev: number } | null;
      /** T-EXAM-13: the paper's item ids (null = every item: no draw groups, or no paper yet). */
      assigned: string[] | null;
      /** T-EXAM-14: the student's window right now (SDD §22.32.1). */
      window: { state: ExamWindowState; ends_at: number | null };
      /** Whether the student may write now (their time; a paper handed in is not judged here). */
      open: boolean;
      /** For how long answers from the student's other device may still go into this paper ({@link CourseLive.replaceableMs}). */
      replaceable_ms: number;
      general_ended_at: number | null;
      makeup: boolean;
      /** The class end (null = none) and the exam's length in this run, added time included (null = no limit). */
      latest_end_at: number | null;
      duration_sec: number | null;
    };

/** T-EXAM-14: one student's paper and window, for the Worker's checks (monitor, window edits). */
export type ExamWindowFor =
  | { gone: true }
  | {
      gone: false;
      phase: string;
      run_no: number;
      status: string | null;
      submitted_at: number | null;
      allow_revise: boolean;
      open: boolean;
      state: ExamWindowState;
      ends_at: number | null;
      makeup: boolean;
      general_ended_at: number | null;
      /** The class's countdown (null = untimed; in a make-up, the make-up's own end) and the student's window. */
      unit_ends_at: number | null;
      personal: PersonalWindow | null;
      /** When the paper was opened, and the exam's length in this run (added time included; null = no limit). */
      started_at: number | null;
      duration_sec: number | null;
      /** Their own deadline, also once it has passed; for a paper not started, the last moment to start. */
      last_moment: number | null;
    };

/** T-EXAM-14 `exam.window` (staff and the student): a window changed. */
export interface ExamWindowEvent {
  activity_id: string;
  run_no: number;
  user_id: string;
  state: ExamWindowState;
  my_ends_at: number | null;
}

export type LiveRecord = Omit<CheckinRow, 'lseq' | 'attendance_id' | 'request_json'>;
export type LiveAnswer = Omit<AnswerRow, 'lseq' | 'request_json'>;

export type ReadAttendanceResult =
  { gone: true } | { gone: false; phase: string; records: LiveRecord[]; counts: Record<string, number>; shared_device_user_ids: string[] };

export type ReadActivityResult =
  | { gone: true }
  | { gone: false; phase: string; run_no: number; view: 'stats'; stats: ActivityStats }
  | { gone: false; phase: string; run_no: number; view: 'responses'; answers: LiveAnswer[] }
  | { gone: false; phase: string; run_no: number; view: 'mine'; answers: LiveAnswer[] };

export interface SnapshotAttendance {
  attendance_id: string;
  phase: string;
  title: string;
  mode: 'quick' | 'gps';
  opened_at: number;
  on_time_until: number;
  closes_at: number;
  code_required: boolean;
  counts?: Record<string, number>;
  /** Students: how many are in, and of how many (never who). */
  present?: number;
  roster?: number;
  mine?: { status: string; checked_in_at: number | null; gps_flag: string } | null;
}

export interface SnapshotActivity {
  activity_id: string;
  run_no: number;
  phase: string;
  title: string;
  kind: ActivityConfig['kind'];
  answer_mode: 'individual' | 'group';
  anonymous: boolean;
  allow_revise: boolean;
  revealed: boolean;
  opened_at: number;
  ends_at: number | null;
  items: PublicItem[];
  /** SDD §22.45: the questions are only readable inside Safe Exam Browser / Take a Test; `items` is empty. */
  seb_locked?: true;
  /** T-EXAM-14 (students of an exam): their window and deadline (SDD §22.32.3). */
  my_window?: { state: ExamWindowState; ends_at: number | null };
  my_ends_at?: number | null;
  /** SDD §22.94: the student's time is over while the exam may go on for others (`phase` says `closed`). */
  ended_reason?: 'time_up';
  results_pending?: true;
  /** What the student sees after the exam: `score` = no questions once they handed in or their time is over. */
  review?: ExamReview;
  /** Students of an exam: whether their paper counts as handed in, by hand or at the deadline. */
  handed_in?: boolean;
  /**
   * An exam whose time counts from the start: its length in this run and the class end; for a student with their own
   * extension in both ({@link CourseLive.studentTime}).
   */
  timing?: 'personal';
  duration_sec?: number | null;
  latest_end_at?: number | null;
  /** Students: own answers, or the group's answers for answer_mode = group (S-LIVE-08). */
  mine?: { item_id: string; rev: number; revoted?: true }[];
  /** SDD §22.49: answers may carry a confidence level / the discussion started (round 2 opens at its end). */
  confidence?: true;
  reason?: true;
  held?: true;
  two_round?: TwoRound;
  /** Students in a group activity: their snapshotted group, null if in none (cannot answer). */
  group?: { group_id: string; group_name: string } | null;
  /** Staff; students too except in an exam or a peer review, with the size of the class (or its number of groups). */
  answered_count?: number;
  roster_count?: number;
  /** M5-B07: peer activities only. */
  peer?: SnapshotPeer;
}

/** Peer review state in the WS snapshot (T-PEER-03, S-PEER-01/02). */
export interface SnapshotPeer {
  mode: PeerMode;
  criteria: PeerCriterion[];
  /** Groups reviewable right now (same as the last `peer.targets`). */
  targets: PeerTargetView[];
  /** Students: their snapshotted group (intra: whose teammates they rate; inter: the group they may not rate). */
  my_group?: { group_id: string; group_name: string; user_ids: string[] } | null;
  /** Students: targets already rated, as `g:<group>` / `u:<user>` keys — never the scores (S-PEER-02). */
  reviewed?: string[];
  /** Staff: distinct reviewers so far. */
  reviewer_count?: number;
}

export interface PeerTargetsInput {
  courseId: string;
  activityId: string;
  groupIds: string[];
}

export interface PeerTargetsState {
  activity_id: string;
  run_no: number;
  mode: PeerMode;
  group_ids: string[];
  targets: PeerTargetView[];
}

export interface SubmitPeerReviewInput {
  courseId: string;
  activityId: string;
  actor: Actor;
  targetGroupId?: string | undefined;
  targetUserId?: string | undefined;
  scores: ScoreInput[];
  idemKey: string;
  bodyHash: string;
}

export interface SubmitPeerReviewResult {
  activity_id: string;
  target_group_id: string | null;
  target_user_id: string | null;
  rev: number;
  accepted_at: number;
  ends_at: number | null;
  revise_allowed: boolean;
  replayed: boolean;
}

export type LivePeerReview = Omit<PeerReviewRow, 'lseq' | 'target_key'>;

export type ReadPeerResult =
  | { gone: true }
  | { gone: false; phase: string; run_no: number; reviews: LivePeerReview[]; targets: PeerTargetView[]; groups: LiveGroup[] };

export interface Snapshot {
  server_now: number;
  attendance: SnapshotAttendance[];
  activities: SnapshotActivity[];
  /** Class feedback (SDD §22.18): shares and trend for staff, the own choice for students. */
  feedback: FeedbackStats | FeedbackMine;
  /** The 30-second pulse (SDD §22.57): totals of ended ones for staff; running / already answered for students. */
  pulse: PulseStats | PulseMine;
  /** Anonymous Q&A wall (SDD §22.21): never the authors; students get their own `mine` / `voted` flags. */
  qa: QaView;
}

interface PublicItem {
  pending_values?: true;
  id: string;
  type: string;
  prompt: string;
  max_chars: number;
  require_image: boolean;
  /** T-QST-13. */
  allow_other: boolean;
  media_file_id: string | null;
  /** Exams only (M5-B06). */
  points?: number | null;
  /** SDD §22.96: heading of the item's part (absent = outside any part). */
  section?: string;
  /** P1-5: only with the key. */
  hotspot?: HotspotSpec;
  /** P1-31: an ordering item's cards, shuffled; `ordering` (the correct order) only with the key. */
  cards?: OrderingStep[];
  ordering?: OrderingSpec;
  options: { id: string; label: string; media_file_id: string | null; is_correct?: boolean }[];
}

const LIVE_KINDS: readonly string[] = LIVE;

/** An exam's unit: its deadline follows the individual windows (SDD §22.32.3). */
const isExamUnit = (u: UnitRow) => u.kind === 'activity' && (JSON.parse(u.config_json) as ActivityConfig).kind === 'exam';

/** How long after it ended a unit still takes what was sent in time. */
const closeGrace = (u: UnitRow) => (isExamUnit(u) ? examCloseGrace(u.close_reason) : POLICY.LIVE_SUBMIT_GRACE_MS);

/** Answers may still arrive: open, or in the grace after the end. */
const takesAnswers = (u: UnitRow) => u.phase === 'open' || u.phase === 'closing';

interface StatsEvent {
  type: string;
  data: unknown;
  audience: Audience;
}

/** `answer.accepted` (S-LIVE-05, S-LIVE-08). */
const acceptedFrame = (activityId: string, a: { item_id: string; rev: number; group_id: string | null }) => ({
  activity_id: activityId,
  item_id: a.item_id,
  rev: a.rev,
  ...(a.group_id !== null ? { group_id: a.group_id } : {}),
});

/** When everything held can go at once: the last `purge_after`, or never while a unit is not closed. */
const sharedPurgeAt = (units: readonly UnitRow[]) =>
  Math.max(...units.map((u) => (u.phase === 'closed' && u.purge_after !== null ? u.purge_after : Number.POSITIVE_INFINITY)));

/**
 * When a closed unit's copy goes. An attendance sheet at its own time, whatever else is held: it may say where students stood.
 * An activity waits for the shared purge, which costs almost no rows, but no longer than LIVE_PURGE_WAIT_MAX.
 */
const purgeAt = (u: UnitRow, shared: number) => {
  const own = u.purge_after ?? Number.POSITIVE_INFINITY;
  return u.kind === 'attendance' ? own : Math.min(own + POLICY.LIVE_PURGE_WAIT_MAX, shared);
};

const attCfg = (u: UnitRow): AttendanceConfig => JSON.parse(u.config_json) as AttendanceConfig;
function actCfg(u: UnitRow): ActivityConfig {
  const c = JSON.parse(u.config_json) as ActivityConfig;
  // An exam's hand-in is final (SDD §22.94), also one opened by an older version with revising on.
  if (c.kind === 'exam') c.allow_revise = false;
  return c;
}

/** The time of this exam counts from each student's own start (SDD §22.94). */
const isPersonal = (c: ActivityConfig) => c.exam?.timing === 'personal';
/** The exam's length in this run, added time included; null = no limit. */
const lengthSec = (c: ActivityConfig) => (c.duration_sec === null ? null : c.duration_sec + (c.added_sec ?? 0));
const reviewOf = (c: ActivityConfig): ExamReview => c.exam?.review ?? 'full';
/** meta key: when the next held draft of an exam is due to be handed in for its student. */
const collectKey = (unitId: string) => `exam_due:${unitId}`;

function toLive(r: CheckinRow): LiveRecord {
  const { lseq: _l, attendance_id: _a, request_json: _r, ...rest } = r;
  return rest;
}

const heldDraft = (row: ExamDraftRow): HeldDraft => ({
  answers: (JSON.parse(row.answers_json) as StoredDraftAnswer[]).map((a) => ({
    item_id: a.itemId,
    answer: JSON.parse(a.answerJson) as Answer,
  })),
  saved_at: row.saved_at,
  seq: row.seq,
});

function toLiveAnswer(r: AnswerRow): LiveAnswer {
  const { lseq: _l, request_json: _r, ...rest } = r;
  return rest;
}

/** Items as students may see them: correct answers only after `revealed` (T-LIVE-07). */
function publicItems(c: ActivityConfig, withCorrect: boolean): PublicItem[] {
  return c.items.map((i) => ({
    id: i.id,
    type: i.type,
    prompt: i.prompt,
    max_chars: i.max_chars,
    require_image: i.type === 'image' || i.require_image === true,
    allow_other: i.allow_other === true,
    media_file_id: i.media_file_id ?? null,
    ...(c.kind === 'exam' ? { points: i.points ?? null } : {}),
    ...(i.section != null ? { section: i.section } : {}),
    ...(withCorrect && i.hotspot !== undefined ? { hotspot: i.hotspot } : {}),
    ...(i.ordering !== undefined ? { cards: shownCards(i.ordering) } : {}),
    ...(withCorrect && i.ordering !== undefined ? { ordering: i.ordering } : {}),
    // P1-6: the class's copy holds the template; each student's copy gets their own numbers (ownNumbers).
    ...(i.type === 'numeric' ? { pending_values: true as const } : {}),
    options: i.options.map((o) => ({
      id: o.id,
      label: o.label,
      media_file_id: o.media_file_id ?? null,
      ...(withCorrect ? { is_correct: o.is_correct } : {}),
    })),
  }));
}

/**
 * P1-6: numeric items as one respondent sees them, as `GET /activities/{aid}` gives them: the prompt with their own
 * numbers and, with the key, their own answer (`expected`); never the ranges or the formula. So a class opening a
 * numeric question reads nothing over REST. Without a respondent (no group yet) an item stays `pending_values`.
 */
function ownNumbers<T extends { id: string; prompt: string; pending_values?: true }>(
  c: ActivityConfig,
  items: T[],
  seed: string | null,
  withKey: boolean,
): T[] {
  if (seed === null || !items.some((i) => i.pending_values)) return items;
  return items.map((i) => {
    const spec = c.items.find((x) => x.id === i.id)?.numeric;
    if (!i.pending_values || spec === undefined) return i;
    const { pending_values: _p, ...rest } = i;
    const values = drawValues(spec, itemSeed(seed, i.id));
    return { ...rest, prompt: fillPrompt(i.prompt, spec, values), ...(withKey ? { expected: expectedAnswer(spec, values) } : {}) } as T;
  });
}

const answerModeOf = (c: ActivityConfig): 'individual' | 'group' => c.answer_mode ?? 'individual';

/** Users who share a respondent key: the group's snapshotted members, or the user alone. */
function membersOf(c: ActivityConfig, who: Respondent, userId: string): string[] {
  if (who.groupId === null) return [userId];
  return c.groups?.find((g) => g.id === who.groupId)?.user_ids ?? [userId];
}

/** SDD §22.49: the parts of the config every viewer needs; no question content, so nothing for SEB to withhold. */
const learningState = (c: ActivityConfig): { confidence?: true; reason?: true; held?: true; two_round?: TwoRound } => ({
  ...(c.held_at !== undefined ? { held: true as const } : {}),
  ...(c.confidence === true ? { confidence: true as const } : {}),
  ...(c.reason === true ? { reason: true as const } : {}),
  ...(c.two_round !== undefined ? { two_round: c.two_round } : {}),
});

function groupOf(c: ActivityConfig, userId: string): LiveGroup | null {
  return answerModeOf(c) === 'group' ? ((c.groups ?? []).find((g) => g.user_ids.includes(userId)) ?? null) : null;
}

export class CourseLive extends DurableObject<Env> {
  private readonly store: Store;
  private readonly peer: PeerStore;
  private readonly feedback: FeedbackStore;
  private readonly pulse: PulseStore;
  private readonly qa: QaStore;
  /** Queued state-machine work (see exclusive): targeted evaluates outrank a full sweep. */
  private readonly queue: {
    key: string | null;
    priority: number;
    enqueuedAt: number;
    label: string;
    run: () => Promise<unknown>;
    resolve: (v: never) => void;
    reject: (e: unknown) => void;
    promise: Promise<unknown>;
  }[] = [];
  private queueRunning = false;
  /** When the armed alarm fires, as last set by scheduleAlarm (memory only; null after a wake). */
  private alarmAt: number | null = null;
  /** D1 round trips made by the evaluate now running (metric; reset at its start). */
  private roundTrips = 0;

  /** sendKeyAfterAnswer's last computed payloads per activity (memory only: a woken object just recomputes). */
  private readonly keyStats = new Map<
    string,
    { at: number; run: number; config: string; updated: Record<string, unknown>; stats: Record<string, unknown> }
  >();

  /** Changed attendance records waiting for their timer, by sheet and student (queueAttendance). */
  private readonly attendanceQueued = new Map<string, Map<string, AttendanceChange>>();

  /** Units whose counts this instance has pushed; true = the next push is waiting for its timer (queueStats). */
  private readonly statsQueued = new Map<string, boolean>();
  /** The counts last worked out per unit, for a class that comes back at once (statsSeen). */
  private readonly statsLast = new Map<string, { at: number; run: number; config: string; events: StatsEvent[] }>();

  /** What students last heard of a unit's class (memory only), so a snapshot costs them no scan of its rows (classCount). */
  private readonly classCounts = new Map<string, { run: number; count: number }>();

  /** Home changes waiting to be sent, by unit id (see nudgeHome). */
  private readonly homeChanges = new Map<string, HomeChange>();

  /** The course this object is bound to, once read or written (memory only; meta stays authoritative). */
  private boundCourseId: string | null = null;

  /**
   * Per-push frame lookups (unit rows, key-lock verdicts, SEB locks), live only while one push or replay
   * runs synchronously: a class-wide frame otherwise re-reads the same unit and lock once per student.
   */
  private frameCache: {
    units: Map<string, UnitRow | null>;
    locked: Map<string, boolean>;
    seb: Map<string, string | null>;
  } | null = null;

  /**
   * Rate windows not yet persisted to their socket attachment (see wsRatePersist). Weak, so a closed
   * socket's entry goes with it; lost on hibernation, when the attachment's last persisted window resumes.
   */
  private readonly rateMem = new WeakMap<WebSocket, WindowState>();

  /** The last window turn of each exam that has one running (windowTurn). */
  private readonly windowTurns = new Map<string, Promise<void>>();

  /** Units whose closing write is on its way to the database (verifyFlush); resolved, never rejected, once its outcome is known. */
  private readonly verifying = new Map<string, Promise<void>>();

  /** See waitingSockets(); null until this instance first needs it. */
  private waiting: Set<WebSocket> | null = null;

  constructor(ctx: DurableObjectState, env: Env) {
    super(ctx, env);
    // DDL and column pragmas only when the storage was last migrated by other code (schemaVersion.ts).
    const migrate = !schemaIsCurrent(ctx.storage.sql);
    this.store = new Store(ctx.storage.sql);
    if (migrate)
      ctx.storage.transactionSync(() => {
        this.store.init();
      });
    this.peer = new PeerStore(ctx.storage.sql);
    this.feedback = new FeedbackStore(ctx.storage.sql, migrate); // SDD §22.18
    this.pulse = new PulseStore(ctx.storage.sql, migrate); // SDD §22.57
    this.qa = new QaStore(ctx.storage.sql, migrate); // SDD §22.21
    if (migrate) {
      ensureExamColumns(ctx.storage.sql); // M5-B06
      this.store.setMeta('schema_v', SCHEMA_VERSION);
    }
    // Heartbeats never wake the object (SDD §10.8).
    ctx.setWebSocketAutoResponse(new WebSocketRequestResponsePair('ping', 'pong'));
  }

  /** The database binding as this object sees it (dbOf: test fault injection; a no-op in production). */
  private get d1(): Hyperdrive {
    return dbOf(this.env.UNICOU_DB);
  }

  private get db(): Database {
    return createDb(this.d1);
  }

  private bindCourse(courseId: string): void {
    // The binding never changes once set, so after the first read or write it is checked from memory:
    // every RPC used to spend a meta read on it.
    if (this.boundCourseId !== null) {
      if (this.boundCourseId !== courseId) throw new Error('CourseLive course mismatch');
      return;
    }
    const current = this.store.meta('course_id');
    if (current === null) this.store.setMeta('course_id', courseId);
    else if (current !== courseId) throw new Error('CourseLive course mismatch');
    this.boundCourseId = courseId;
  }

  private courseId(): string {
    if (this.boundCourseId !== null) return this.boundCourseId;
    const current = this.store.meta('course_id');
    if (current !== null) this.boundCourseId = current;
    return current ?? '';
  }

  /**
   * Serialize state-machine work (alarm, settle RPC) so two flush turns never overlap — as a priority queue,
   * not a FIFO chain: a targeted evaluate (one unit: settle RPC, a close's follow-up) jumps ahead of a queued
   * full sweep, and a running flush yields at its next batch boundary while targeted work waits (flushTurn),
   * so closing one unit never queues behind another unit's flush. Same-key work already queued coalesces
   * (it reads state when it runs, so the second caller needs no turn of its own).
   */
  private exclusive<T>(fn: () => Promise<T>, opts: { priority?: number; key?: string; label?: string } = {}): Promise<T> {
    const key = opts.key ?? null;
    if (key !== null) {
      const queued = this.queue.find((q) => q.key === key);
      if (queued !== undefined) return queued.promise as Promise<T>;
    }
    let resolve!: (v: T) => void;
    let reject!: (e: unknown) => void;
    const promise = new Promise<T>((res, rej) => {
      resolve = res;
      reject = rej;
    });
    const entry = {
      key,
      priority: opts.priority ?? 1,
      enqueuedAt: Date.now(),
      label: opts.label ?? 'full',
      run: fn as () => Promise<unknown>,
      resolve: resolve as (v: never) => void,
      reject,
      promise: promise as Promise<unknown>,
    };
    this.queue.push(entry);
    void this.pumpQueue();
    return promise;
  }

  private async pumpQueue(): Promise<void> {
    if (this.queueRunning) return;
    this.queueRunning = true;
    try {
      for (;;) {
        // Highest priority first; FIFO inside one priority.
        let best = -1;
        for (let i = 0; i < this.queue.length; i++)
          if (best < 0 || (this.queue[i]?.priority ?? 0) > (this.queue[best]?.priority ?? 0)) best = i;
        if (best < 0) return;
        const [entry] = this.queue.splice(best, 1);
        if (entry === undefined) return;
        writeLiveMetric(this.env, 'evaluate_queue', Date.now() - entry.enqueuedAt, entry.label);
        try {
          entry.resolve((await entry.run()) as never);
        } catch (e) {
          entry.reject(e);
        }
      }
    } finally {
      this.queueRunning = false;
    }
  }

  /** Targeted work is waiting: a running flush yields at its next batch boundary. */
  private urgentQueued(): boolean {
    return this.queue.some((q) => q.priority >= 2);
  }

  /** One D1 round trip, counted for the evaluate metric. The explicit return type mirrors runBatch's overload. */
  private batch<const T extends readonly Stmt[]>(db: Database, stmts: T): Promise<{ -readonly [K in keyof T]: Awaited<T[K]> }> {
    this.roundTrips++;
    return runBatch(db, stmts);
  }

  // ── events ───────────────────────────────────────────
  /** Every socket with a usable attachment; a bad one is logged, closed and left out (readAttachment). */
  private sockets(): { ws: WebSocket; att: Attachment }[] {
    const out: { ws: WebSocket; att: Attachment }[] = [];
    for (const ws of this.ctx.getWebSockets()) {
      const att = readAttachment(ws, parseAttachment);
      if (att !== null) out.push({ ws, att });
    }
    return out;
  }

  /**
   * Sockets of a group, by tag: `ctx.getWebSockets(tag)` hands out the live sockets without reading any attachment, so a
   * broadcast to a class costs one JSON.stringify and N sends, not N deserialisations.
   */
  private tagged(tag: string): WebSocket[] {
    return this.ctx.getWebSockets(tag);
  }

  /**
   * Sockets whose hello has not been answered: they get no stored event (seq > 0). A client takes the seq of whatever
   * reaches it as its last_seq, so one event ahead of the replay made it drop the whole replay as duplicates. Nothing is
   * lost: `resume` replays what they missed, or sends a snapshot. Kept in memory (usually empty), so a class-wide push
   * still reads no attachment; read from the attachments once after the object woke.
   */
  private waitingSockets(): Set<WebSocket> {
    if (this.waiting !== null) return this.waiting;
    this.waiting = new Set();
    for (const ws of this.ctx.getWebSockets()) {
      try {
        if ((ws.deserializeAttachment() as { waiting?: unknown } | null)?.waiting === true) this.waiting.add(ws);
      } catch {
        // An unusable attachment is readAttachment's to close.
      }
    }
    return this.waiting;
  }

  /** `stored` false: a frame that is out of date by the next one; it has no seq and is never replayed. */
  private push(type: string, data: unknown, audience: Audience, stored = true): void {
    // One frame cache for the whole synchronous fan-out; a nested push (none today) shares it, since
    // storage cannot change between the two.
    if (this.frameCache !== null) {
      this.pushInner(type, data, audience, stored);
      return;
    }
    this.frameCache = { units: new Map(), locked: new Map(), seb: new Map() };
    try {
      this.pushInner(type, data, audience, stored);
    } finally {
      this.frameCache = null;
    }
  }

  private pushInner(type: string, data: unknown, audience: Audience, stored: boolean): void {
    if (audience === 'all') {
      const kind = HOME_EVENTS.get(type);
      const unitId = homeUnitId(kind, data);
      if (kind !== undefined && unitId !== null)
        this.nudgeHome(kind, unitId, type.endsWith('.opened') ? 'open' : type.endsWith('.closed') ? 'close' : 'refetch');
    }
    const ts = clockNow();
    const seq = stored ? this.store.next('seq') : 0;
    if (stored) this.store.appendEvent(seq, type, audience, data, ts, POLICY.LIVE_EVENT_BUFFER, POLICY.LIVE_USER_EVENT_BUFFER);
    const msg = JSON.stringify({ v: 1, type, seq, ts, data });
    const waiting = stored ? this.waitingSockets() : NO_SOCKETS;
    // Per-socket path: the recipient's attachment decides (canSee) and may change the frame.
    const each = (sockets: WebSocket[]) => {
      for (const ws of sockets) {
        if (waiting.has(ws)) continue;
        // One bad attachment (or one frame that fails to build) skips that socket, never the rest of the class.
        try {
          const att = readAttachment(ws, parseAttachment);
          if (att === null || !this.canSee(att, audience, type, data)) continue;
          // activity.opened is personal for staff too: its neutral exam title renders in each viewer's locale.
          const personal =
            type === DRAW_EVENT || type === 'activity.opened' || att.guestOf !== undefined || (KEY_EVENTS.has(type) && !att.staff);
          this.send(ws, personal ? this.frameFor(att, type, seq, ts, data) : msg);
        } catch (e) {
          log('warn', { msg: 'live.push_socket_failed', type, err: String(e) });
        }
      }
    };
    // Fast path: everyone in the group sees the same frame, so no attachment is read.
    const same = (sockets: WebSocket[]) => {
      for (const ws of sockets) if (!waiting.has(ws)) this.send(ws, msg);
    };
    // Students see one frame unless the event is personalized (draw, the key) or gated by their own answer (stats.update).
    const studentsUniform = type !== DRAW_EVENT && !KEY_EVENTS.has(type) && type !== 'stats.update';
    if (audience === 'all') {
      (type === DRAW_EVENT || type === 'activity.opened' ? each : same)(this.tagged('role:staff'));
      (studentsUniform ? same : each)(this.tagged('role:student'));
      each(this.tagged('role:guest'));
    } else if (audience === 'staff') (type === DRAW_EVENT || type === 'activity.opened' ? each : same)(this.tagged('role:staff'));
    else if (audience === 'students') (studentsUniform ? same : each)(this.tagged('role:student'));
    else if (audience === 'projector') each(this.tagged('role:staff'));
    else each(this.tagged(audience)); // `user:<id>`: the tag is the audience string
  }

  /**
   * Home (SDD §22.10) lists what is open in every course: tell the UserLive of each member who may have Home open
   * (users.home_live_until, set when a Home socket connects), not every member: a Durable Object call costs a request
   * whether or not a socket is there. Changes of one turn are coalesced and sent after the event, off the hot path.
   *
   * The nudge carries the row itself, filtered as GET /me/home filters it (homeNudgesFor), so a class of 1,000 with Home
   * open does not re-read /me/home the moment a teacher opens attendance: one query here, none per student. Only what
   * a nudge cannot say for a member (a student's exam: their own window; a reset run) is a bare nudge that re-reads.
   *
   * Most of a class is here already: a member whose App takes its Home changes over this socket (Attachment.home) gets the
   * same frame on it, which costs no request.
   */
  private nudgeHome(kind: HomeChange['kind'], unitId: string, op: HomeChange['op']): void {
    const first = this.homeChanges.size === 0;
    this.homeChanges.set(unitId, { kind, op });
    if (!first) return;
    this.ctx.waitUntil(
      // Its own database scope: the caller's has closed by the time the delay is over.
      withDb(this.ctx, async () => {
        await new Promise((r) => setTimeout(r, HOME_NUDGE_DELAY_MS));
        const changes = new Map(this.homeChanges);
        this.homeChanges.clear();
        const courseId = this.courseId();
        if (courseId === '') return;
        try {
          const db = createDb(this.d1);
          const opened = (k: 'attendance' | 'activity') =>
            [...changes].filter(([, c]) => c.kind === k && c.op === 'open').map(([id]) => id);
          const sheetIds = opened('attendance');
          const activityIds = opened('activity');
          // One statement (an empty list matches no row).
          const [rows, course, sheets, acts] = await runBatch(db, [
            db
              .select({ uid: courseMembers.userId, role: courseMembers.courseRole, locale: users.locale })
              .from(courseMembers)
              .innerJoin(users, eq(users.id, courseMembers.userId))
              .where(
                and(
                  eq(courseMembers.courseId, courseId),
                  eq(courseMembers.status, 'active'),
                  gt(users.homeLiveUntil, clockNow()),
                  isNull(users.deletedAt),
                  eq(users.isActive, true),
                  eq(users.isBanned, false),
                ),
              ),
            db
              .select({ title: courses.title, visible: courses.visibleToStudents })
              .from(courses)
              .where(and(eq(courses.id, courseId), isNull(courses.deletedAt)))
              .limit(1),
            db
              .select({
                id: attendanceSessions.id,
                title: attendanceSessions.title,
                status: attendanceSessions.status,
                opened_at: attendanceSessions.openedAt,
                closes_at: attendanceSessions.closesAt,
                show_on_home: attendanceSessions.showOnHome,
              })
              .from(attendanceSessions)
              .where(and(inArray(attendanceSessions.id, sheetIds), isNull(attendanceSessions.deletedAt))),
            db
              .select({
                id: activities.id,
                kind: activities.kind,
                title: activities.title,
                status: activities.status,
                opened_at: activities.openedAt,
                ends_at: activities.endsAt,
              })
              .from(activities)
              .where(and(inArray(activities.id, activityIds), isNull(activities.deletedAt))),
          ]);
          const c = course[0];
          if (c === undefined) return;
          const input: HomeNudgeInput = {
            courseId,
            courseTitle: c.title,
            visibleToStudents: c.visible,
            changes,
            sheets: new Map(sheets.map((r) => [r.id, r])),
            activities: new Map(acts.map((r) => [r.id, r])),
          };
          const openedIds = [...sheetIds, ...activityIds];
          const here = this.homeSockets();
          const away: { uid: string; nudges: HomeNudge[]; hints: HomeHint[] }[] = [];
          for (const { uid, role, locale } of rows) {
            const done = role === 'student' && openedIds.length > 0 ? new Set(this.doneIn(uid, openedIds)) : NONE_DONE;
            const nudges = homeNudgesFor(input, role, done, uiLocale(locale));
            const ws = here.get(uid);
            if (ws === undefined) away.push({ uid, nudges, hints: [] });
            else for (const n of nudges) this.send(ws, JSON.stringify({ v: 1, type: 'home.changed', seq: 0, ts: clockNow(), data: n }));
          }
          await this.notifyUserLives(away);
        } catch (e) {
          // Home also refreshes on its own (pull, focus); a lost nudge only delays it.
          log('warn', { msg: 'live.home_nudge_failed', err: String(e) });
        }
      }),
    );
  }

  /** One UserLive call (= one Durable Object request) per person with something to say, HOME_NUDGE_BATCH at a time. */
  private async notifyUserLives(calls: { uid: string; nudges: HomeNudge[]; hints: HomeHint[] }[]): Promise<void> {
    const ns = this.env.UNICOU_USER_LIVE;
    const todo = calls.filter((c) => c.nudges.length > 0 || c.hints.length > 0);
    for (let i = 0; i < todo.length; i += HOME_NUDGE_BATCH) {
      await Promise.allSettled(
        todo.slice(i, i + HOME_NUDGE_BATCH).map(({ uid, nudges, hints }) => ns.get(ns.idFromName(userLiveName(uid))).notify(nudges, hints)),
      );
    }
  }

  /** Home hints waiting for their window (queueHomeHints). */
  private readonly homeHints = new HomeHintQueue();

  /**
   * A content event that concerns people outside the course socket becomes a Home hint (homeHints.ts): collected for
   * LIVE_HOME_HINT_WINDOW_MS, then ONE recipient statement and ONE UserLive call per person. A setTimeout in waitUntil, like the
   * reply window: no alarm and no storage write, so the object can sleep right after it.
   */
  private queueHomeHints(specs: readonly HomeHintSpec[]): void {
    if (specs.length === 0) return;
    const first = this.homeHints.size === 0;
    for (const s of specs) this.homeHints.add(s);
    if (!first) return;
    this.ctx.waitUntil(
      withDb(this.ctx, async () => {
        await new Promise((r) => setTimeout(r, POLICY.LIVE_HOME_HINT_WINDOW_MS));
        const pending = this.homeHints.take();
        const courseId = this.courseId();
        if (courseId === '' || this.tornDown()) return;
        try {
          // Taken now, after the wait: someone who opened the course meanwhile got the event itself.
          const connected = this.connectedUserIds();
          const hints = await homeHintsFor(createDb(this.d1), courseId, pending, connected, clockNow());
          await this.notifyUserLives([...hints].map(([uid, list]) => ({ uid, nudges: [], hints: list })));
        } catch (e) {
          // Clients also catch up when they open the course; a lost hint only delays the badge.
          log('warn', { msg: 'live.home_hint_failed', err: String(e) });
        }
      }),
    );
  }

  /** A unit row through the frame cache when one is live (push / replay), straight from storage otherwise. */
  private unitCached(unitId: string): UnitRow | null {
    const cache = this.frameCache;
    if (cache === null) return this.store.unit(unitId);
    let u = cache.units.get(unitId);
    if (u === undefined) {
      u = this.store.unit(unitId);
      cache.units.set(unitId, u);
    }
    return u;
  }

  /**
   * Revealed before the run settled: a student sees the key (and the class's answers) only once they — or their
   * group — have answered, so revealing never hands it to someone who has yet to answer. Settled: everyone, with
   * activity.settled. Exams: locked for every student until then (a started paper is not a hand-in, and a handed-in
   * paper must not show the other items' class results while classmates are still writing, SDD §22.9).
   */
  private keyLocked(activityId: unknown, uid: string): boolean {
    if (typeof activityId !== 'string') return false;
    const cache = this.frameCache;
    const key = `${activityId}\n${uid}`;
    const hit = cache?.locked.get(key);
    if (hit !== undefined) return hit;
    const u = this.unitCached(activityId);
    let locked: boolean;
    if (u === null || u.kind !== 'activity' || !isLive(u.phase)) locked = false;
    else {
      const c = actCfg(u);
      const who = c.kind === 'exam' ? null : respondentOf(c, uid);
      locked = keyHeld(c.kind, u.phase, who !== null && this.store.submission(u.unit_id, u.run_no, who.key) !== null);
    }
    cache?.locked.set(key, locked);
    return locked;
  }

  /**
   * Recipient-specific frame (only `draw.result` differs per recipient: its `you` flag, SDD §9.4). `replay` marks a stored
   * event sent again: its `ts` is when it happened, so a client must not set its clock by it. Left out otherwise.
   */
  private frameFor(att: Attachment, type: string, seq: number, ts: number, data: unknown, replay?: true): string {
    if (att.guestOf !== undefined) return JSON.stringify({ v: 1, type, seq, ts, replay, data: { activity_id: att.guestOf } });
    let d = type === DRAW_EVENT ? personalizeDraw(data as DrawResult, att.uid) : data;
    if (type === 'activity.opened') d = this.titleFrame(d, att.locale);
    if (KEY_EVENTS.has(type) && !att.staff) {
      // `examFrame` takes the key out as well when the exam never shows it.
      d = this.keyLocked((data as { activity_id?: unknown }).activity_id, att.uid) ? withoutKey(d) : d;
      // A settled exam's event is the bare settlement (settledView): no paper, no window to fill in.
      if (type !== 'activity.settled') d = this.examFrame(d, att.uid);
      d = this.sebFrame(d, att.uid);
      d = this.numbersFrame(d, att.uid);
      d = this.marksFrame(type, d, att.uid);
    }
    return JSON.stringify({ v: 1, type, seq, ts, replay, data: d });
  }

  /**
   * One viewer's copy of activity.opened: the stored event carries the zh-TW neutral exam title plus
   * `title_neutral` when that title is the neutral one (never a teacher's own title, which is shown as written).
   * An event stored before the marker existed is re-derived from the unit while it is still here; after the unit
   * is purged such a replay keeps the stored zh-TW title, as it did before locales.
   */
  private titleFrame(data: unknown, locale: UiLocale | undefined): unknown {
    const loc = uiLocale(locale);
    if (loc === 'zh-TW') return data;
    const d = data as { activity_id?: unknown; title?: unknown; title_neutral?: unknown } | null;
    if (typeof d?.title !== 'string') return data;
    if (d.title_neutral === true) return { ...d, title: hiddenExamTitle(loc) };
    if (typeof d.activity_id !== 'string') return data;
    const u = this.unitCached(d.activity_id);
    if (u === null || u.kind !== 'activity') return data;
    const c = actCfg(u);
    const title = studentTitle(
      c.kind,
      c.title,
      c.items.map((i) => i.prompt),
      loc,
    );
    return title === d.title ? data : { ...d, title };
  }

  /** A snapshot's items for one viewer: the key once it reaches them, a drawn paper's own items, their own numbers. */
  private snapshotItems(u: UnitRow, c: ActivityConfig, uid: string, staff: boolean, mine: Set<string> | null): PublicItem[] {
    const withKey = staff || (c.revealed && reviewOf(c) === 'full' && !this.keyLocked(u.unit_id, uid));
    const items = publicItems(c, withKey).filter((i) => mine === null || mine.has(i.id));
    if (staff) return items;
    const who = respondentOf(c, uid);
    return ownNumbers(c, items, who === null ? null : valueSeed(u.unit_id, u.run_no, who.key), withKey);
  }

  /** A student's copy of an event's numeric items: their own numbers (ownNumbers), the key only if this copy has it. */
  private numbersFrame(data: unknown, uid: string): unknown {
    const d = data as { activity_id?: unknown; items?: { id: string; prompt: string; pending_values?: true }[] } | null;
    if (typeof d?.activity_id !== 'string' || d.items === undefined) return data;
    const u = this.unitCached(d.activity_id);
    if (u === null || u.kind !== 'activity') return data;
    const c = actCfg(u);
    const who = respondentOf(c, uid);
    const seed = who === null ? null : valueSeed(u.unit_id, u.run_no, who.key);
    const items = ownNumbers(c, d.items, seed, c.revealed && reviewOf(c) === 'full' && !this.keyLocked(u.unit_id, uid));
    return items === d.items ? data : { ...d, items };
  }

  /**
   * A student's marks, once the key reaches them (revealed, settled or a changed key): item id → is_correct of their
   * (group's) answers. One read of the respondent's answers, sent with the class's event, so a class does not re-read
   * `GET …/responses/me` the moment a teacher reveals. Never for exams or peer reviews (their results stay on REST),
   * nor in a copy without the key. A replay after the run left DO storage carries none: the client reads REST then.
   */
  private marksFrame(type: string, data: unknown, uid: string): unknown {
    const d = data as { activity_id?: unknown; items?: unknown } | null;
    if (typeof d?.activity_id !== 'string' || (type !== 'activity.settled' && d.items === undefined)) return data;
    const u = this.unitCached(d.activity_id);
    if (u === null || u.kind !== 'activity') return data;
    const c = actCfg(u);
    if (!c.revealed || c.kind === 'exam' || c.kind === 'peer' || this.keyLocked(u.unit_id, uid)) return data;
    const who = respondentOf(c, uid);
    if (who === null) return data;
    const itemIds = new Set(c.items.map((i) => i.id));
    const marks: Record<string, boolean | null> = {};
    for (const a of this.store.answersFor(u.unit_id, u.run_no, who.key))
      if (itemIds.has(a.item_id)) marks[a.item_id] = a.is_correct === null ? null : a.is_correct === 1;
    return { ...d, my_correct: marks };
  }

  /**
   * SDD §22.32: a student's copy of an exam's `activity.opened` / `activity.updated` — only the items of their paper
   * (none before they start it), their window, and `closed` once their time is over while others
   * still write (extension phase, make-up).
   */
  private examFrame(data: unknown, uid: string): unknown {
    const d = data as { activity_id?: unknown; items?: { id: string }[]; phase?: unknown } | null;
    if (typeof d?.activity_id !== 'string') return data;
    const u = this.unitCached(d.activity_id);
    // A replay after the run left DO storage: whether this student had a paper is no longer known here, so no items.
    if (u === null) return d.items !== undefined && (data as { kind?: unknown }).kind === 'exam' ? { ...d, items: [] } : data;
    if (u.kind !== 'activity') return data;
    const c = actCfg(u);
    if (c.kind !== 'exam') return data;
    const acc = this.access(u, c, uid, clockNow());
    const out: Record<string, unknown> = {
      ...(reviewOf(c) === 'full' ? d : (withoutKey(d) as typeof d)),
      my_window: { state: acc.state, ends_at: acc.ends_at },
      my_ends_at: acc.ends_at,
      handed_in: this.handedIn(u, uid),
      ...this.studentTime(u, c, uid, acc.state),
    };
    if (d.items !== undefined) {
      const mine = this.paperItems(u, c, uid);
      if (this.paperWithheld(u, c, uid, acc.open)) out.items = [];
      else if (mine !== null) out.items = (out.items as { id: string }[]).filter((i) => mine.has(i.id));
    }
    // With the time counting from the start it is over for one student while the class goes on, so every event says so.
    const over = isPersonal(c)
      ? d.phase === 'open' || (d.phase === undefined && d.items !== undefined && u.phase === 'open')
      : (c.general_ended_at != null || c.makeup !== undefined) && d.phase === 'open';
    if (!acc.open && over) {
      out.phase = 'closed';
      out.ended_reason = 'time_up';
      out.results_pending = true;
    }
    return out;
  }

  /** Whether the student's paper of this run is handed in, by hand or at the deadline. */
  private handedIn(u: UnitRow, uid: string): boolean {
    const sub = this.store.submission(u.unit_id, u.run_no, `u:${uid}`);
    return sub !== null && sub.status !== 'in_progress';
  }

  /** `personal` (SDD §22.94): the length and the latest end for this student, their extension and added time included. */
  private studentTime(u: UnitRow, c: ActivityConfig, uid: string, state: ExamWindowState) {
    if (!isPersonal(c)) return {};
    const personal = this.personal(u, c, uid);
    const length = lengthSec(c);
    return {
      timing: 'personal' as const,
      duration_sec: length === null ? null : length + Math.round((personal?.extra_ms ?? 0) / 1000),
      latest_end_at: latestEndFor(
        { endsAt: u.ends_at, generalEndedAt: c.general_ended_at ?? null },
        personal,
        c.makeup !== undefined || state === 'makeup',
      ),
    };
  }

  /** `exam.review = 'score'`: no question for a student who handed in or whose time is over (SDD §22.94). */
  private paperWithheld(u: UnitRow, c: ActivityConfig, uid: string, open: boolean): boolean {
    if (reviewOf(c) !== 'score') return false;
    return !open || this.handedIn(u, uid);
  }

  // ── Safe Exam Browser (SDD §22.45) ───────────────────
  /**
   * A socket cannot prove SEB (WebSockets carry no SEB headers), so while an activity requires it the live channel
   * sends no question to any student who is not exempt. The lock is a copy in DO storage: sending never reads D1.
   * No copy (not loaded, or the load failed) withholds too.
   */
  private sebWithholds(activityId: string, uid: string): boolean {
    const cache = this.frameCache;
    let raw = cache?.seb.get(activityId);
    if (raw === undefined) {
      raw = this.store.meta(sebKey(activityId));
      cache?.seb.set(activityId, raw);
    }
    if (raw === null) return true;
    const lock = JSON.parse(raw) as LiveLock;
    return lock.enforced && !lock.exempt.includes(uid);
  }

  private sebFrame(data: unknown, uid: string): unknown {
    const d = data as { activity_id?: unknown; items?: unknown } | null;
    if (typeof d?.activity_id !== 'string' || d.items === undefined || !this.sebWithholds(d.activity_id, uid)) return data;
    return { ...d, ...WITHHELD };
  }

  /**
   * Reads the lock again. On failure the old copy is dropped rather than kept: a stale copy could still say "not
   * required" after staff turned SEB on. Without a copy the activity withholds, and ensureSeb reads it again before
   * the next snapshot. Returns whether the read worked.
   */
  private async loadSeb(activityId: string): Promise<boolean> {
    try {
      this.store.setMeta(sebKey(activityId), JSON.stringify(await liveLock({ ...this.env, UNICOU_DB: this.d1 }, activityId)));
      return true;
    } catch (e) {
      this.store.deleteMeta(sebKey(activityId));
      log('warn', { msg: 'live.seb_load_failed', unit: activityId, err: String(e) });
      return false;
    }
  }

  /** Activities opened before this copy existed (or whose load failed) get it before the next snapshot. */
  private async ensureSeb(): Promise<void> {
    for (const u of this.store.units())
      if (u.kind === 'activity' && u.phase !== 'closed' && this.store.meta(sebKey(u.unit_id)) === null) await this.loadSeb(u.unit_id);
  }

  /** SDD §22.51.1: reads or moves the cursor of one teacher's projector. */
  projector(input: { courseId: string; userId: string; set?: ProjectorCursor }): RpcResult<ProjectorState> {
    this.bindCourse(input.courseId);
    return ok(projectorCursor(this.store, this.sockets(), input.userId, this.tornDown() ? undefined : input.set, clockNow()));
  }

  /** The Worker calls this after the SEB settings or exemptions of an activity changed. */
  async syncSeb(input: { courseId: string; activityId: string }): Promise<RpcResult<null>> {
    this.bindCourse(input.courseId);
    if (!this.tornDown() && !(await this.loadSeb(input.activityId))) return fail('common.errUnavailable', { reason: 'seb.liveSync' });
    return ok(null);
  }

  private canSee(att: Attachment, audience: string, type: string, data: unknown): boolean {
    if (att.guestOf !== undefined) {
      if (audience !== 'all' && audience !== `user:${att.uid}`) return false;
      // Student-only copies (e.g. revealed stats) still pass: the guest re-reads its own view anyway.
      return GUEST_EVENTS.has(type) && (data as { activity_id?: unknown } | null)?.activity_id === att.guestOf;
    }
    // Students' copy of revealed stats: not before they have answered (see keyLocked). An exam that keeps its key has none
    // (statsEvents).
    if (type === 'stats.update' && !att.staff && this.keyLocked((data as { activity_id?: unknown } | null)?.activity_id, att.uid))
      return false;
    if (audience === 'all') return true;
    if (audience === 'staff') return att.staff;
    if (audience === 'students') return !att.staff;
    if (audience === 'projector') return att.staff && att.view === 'projector';
    return audience === `user:${att.uid}`;
  }

  private send(ws: WebSocket, msg: string): void {
    try {
      ws.send(msg);
    } catch {
      // socket already closing
    }
  }

  private blankUnit(
    id: string,
    kind: UnitKind,
    t: number,
  ): Omit<UnitRow, 'phase' | 'opened_at' | 'ends_at' | 'hard_close_at' | 'config_json'> {
    return {
      unit_id: id,
      kind,
      run_no: 1,
      effective_end_at: null,
      close_reason: null,
      sealed_at: null,
      sealed_count: null,
      sealed_rev_sum: null,
      sealed_sub_count: null,
      flush_step: null,
      flush_cursor: 0,
      flush_attempts: 0,
      next_retry_at: null,
      purge_after: null,
      phase_changed_at: t,
    };
  }

  // ── attendance: open / close ─────────────────────────
  async openAttendance(
    input: OpenAttendanceInput,
  ): Promise<RpcResult<{ phase: string; opened_at: number; on_time_until: number; closes_at: number }>> {
    this.bindCourse(input.courseId);
    if (this.tornDown()) return fail('common.errNotFound');
    const existing = this.store.unit(input.attendanceId);
    if (existing !== null) {
      const c = attCfg(existing);
      return existing.phase === 'open'
        ? ok({ phase: 'open', opened_at: existing.opened_at, on_time_until: c.on_time_until, closes_at: c.closes_at })
        : fail('attendance.errClosed');
    }
    if (this.store.units().some((u) => u.kind === 'attendance' && LIVE_KINDS.includes(u.phase))) return fail('attendance.errAnotherOpen');

    const t = clockNow();
    const start = input.anchorAt === undefined ? t : Math.min(t, input.anchorAt);
    const lateFrom = start + input.onTimeMin * 60_000;
    const closesAt = Math.min(lateFrom + input.lateMin * 60_000, t + POLICY.ATT_WINDOW_MAX_MIN * 60_000);
    const onTimeUntil = onTimeEnd(lateFrom, closesAt, input.recordLate);
    if (closesAt <= t) return fail('attendance.errNotOpenable'); // a scheduled sheet whose whole window has passed
    const config: AttendanceConfig = {
      course_id: input.courseId,
      title: input.title,
      mode: input.mode,
      on_time_until: onTimeUntil,
      closes_at: closesAt,
      record_late: input.recordLate,
      code_required: input.codeRequired,
      center: input.center,
      radius_m: input.radiusM,
      roster_count: input.rosterCount,
    };
    // 1) DO first …
    this.store.insertUnit({
      ...this.blankUnit(input.attendanceId, 'attendance', t),
      phase: 'open',
      opened_at: t,
      ends_at: closesAt,
      hard_close_at: t + POLICY.ATT_WINDOW_MAX_MIN * 60_000, // the attendance hard cap is ATT_WINDOW_MAX (SDD §10.3.2)
      config_json: JSON.stringify(config),
    });
    // 2) … then D1; on failure undo the local open (SDD §10.3.6).
    try {
      const res = await openStmt(this.db, input.attendanceId, {
        openedAt: t,
        closesAt,
        radiusM: input.radiusM,
        center: input.center,
        classSessionId: input.classSessionId,
      });
      if (writtenRows(res) !== 1) {
        this.store.deleteUnit(input.attendanceId);
        return fail('attendance.errNotOpenable');
      }
    } catch (e) {
      this.store.deleteUnit(input.attendanceId);
      if (isUniqueViolation(e)) return fail('attendance.errAnotherOpen');
      log('error', { msg: 'live.open_d1_failed', unit: input.attendanceId, err: String(e) });
      return fail('common.errUnavailable');
    }
    this.push(
      'attendance.opened',
      {
        attendance_id: input.attendanceId,
        title: input.title,
        mode: input.mode,
        opened_at: t,
        on_time_until: onTimeUntil,
        closes_at: closesAt,
        code_required: input.codeRequired,
      },
      'all',
    );
    this.tellClassCount(input.attendanceId);
    await this.scheduleAlarm();
    return ok({ phase: 'open', opened_at: t, on_time_until: onTimeUntil, closes_at: closesAt });
  }

  async closeAttendance(input: {
    courseId: string;
    attendanceId: string;
    reason: CloseReason;
  }): Promise<RpcResult<{ status: string; closed_at: number | null }>> {
    return this.closeUnit(input.courseId, input.attendanceId, 'attendance', input.reason);
  }

  private async closeUnit(
    courseId: string,
    unitId: string,
    kind: UnitKind,
    reason: CloseReason | 'session_end',
  ): Promise<RpcResult<{ status: string; closed_at: number | null }>> {
    this.bindCourse(courseId);
    const unit = this.store.unit(unitId) ?? (await this.adopt(unitId, kind));
    if (unit === null) return fail('common.errNotFound');
    if (unit.phase === 'open') this.beginClose(unit, reason, clockNow());
    // Decoupled from settlement: the grace, seal, flush and verify run on the alarm, not on this response.
    // Only the `closing` status write goes out now (one batched round trip), so D1 readers see the close at
    // once; a failure leaves it in the outbox for the alarm and never fails the close itself.
    await this.processOutbox(clockNow(), new Set([unitId]));
    await this.scheduleAlarm();
    const u = this.store.unit(unitId);
    return ok({ status: u?.phase ?? 'closed', closed_at: u?.effective_end_at ?? unit.effective_end_at });
  }

  private beginClose(u: UnitRow, reason: CloseReason | 'session_end', effectiveEnd: number): void {
    const t = clockNow();
    // A make-up reopen leaves the class period's close reason (and every other class column) alone (SDD §22.32.3).
    const makeup = this.makeupUsers(u);
    this.ctx.storage.transactionSync(() => {
      // SDD §22.57.2: a held question already noted it when answering stopped.
      if (this.env.DECISION_CARD_ENABLED === '1' && u.kind === 'activity') {
        const c = actCfg(u);
        if (supportsLearning(c) && c.held_at === undefined) this.noteJoined(u);
      }
      this.store.patchUnit(u.unit_id, { phase: 'closing', effective_end_at: effectiveEnd, close_reason: reason, phase_changed_at: t });
      this.store.enqueueOutbox(u.unit_id, u.kind, 'closing', ['open'], makeup === null ? { close_reason: reason } : {}, t);
    });
    // Lock-screen "question open" (iOS Live Activity / Android Live Update): end it on the devices showing it.
    if (u.kind === 'activity') {
      const courseId = this.courseId();
      if (courseId !== '') this.ctx.waitUntil(enqueueLiveEnd(this.env, { course_id: courseId, activity_id: u.unit_id, run: u.run_no }));
    }
    const ev = adapterOf(u).events;
    this.pushTo(
      `${ev}.closed`,
      { [`${ev}_id`]: u.unit_id, ...(u.kind === 'activity' ? { run_no: u.run_no } : {}), closed_at: effectiveEnd, reason },
      makeup,
    );
  }

  /** The make-up students of a restricted reopen (SDD §22.32.3), or null for any other unit. */
  private makeupUsers(u: UnitRow): string[] | null {
    if (u.kind !== 'activity') return null;
    return actCfg(u).makeup?.user_ids ?? null;
  }

  /** To everyone (`users` null), or — a make-up reopen — only to staff and those students. */
  private pushTo(type: string, data: unknown, users: readonly string[] | null): void {
    if (users === null) {
      this.push(type, data, 'all');
      return;
    }
    this.push(type, data, 'staff');
    for (const uid of users) this.push(type, data, `user:${uid}`);
  }

  /**
   * Seal the data set at effective_end + grace; no write is accepted afterwards (SDD §10.3.3). A teacher who
   * stopped the unit by hand (or ended the class, or deleted the course) is waiting on the result, so the
   * flush is due at once; the jitter only spreads timer/hard-cap closes, which nobody is watching and which
   * can land together — scaled by how much seals at once (`dueCount` units due in this evaluate, and the
   * rows this unit will flush), so a lone small unit barely waits and a pile-up spreads wider. The
   * `flushing` status write rides the first flush batch (see flushingLead) instead of its own outbox turn.
   * The seal stays one step on purpose: the sealed totals must describe exactly the set the flush copies,
   * and a two-stage seal (provisional counts, then final) would let verify pass against a set that was
   * still changing — the grace already bounds the wait, so the risk buys nothing.
   */
  private seal(u: UnitRow, dueCount = 1): void {
    const t = clockNow();
    if (isExamUnit(u)) this.settleExamDrafts(u); // SDD §22.70: before the counts below
    const a = adapterOf(u);
    const totals = a.totals(this.store, u);
    const immediate = u.close_reason === 'manual' || u.close_reason === 'session_end' || u.close_reason === 'course_deleted';
    const load = Math.max(dueCount, Math.ceil(totals.count / POLICY.LIVE_FLUSH_CHUNK_ROWS));
    this.store.deleteMeta(collectKey(u.unit_id));
    this.store.patchUnit(u.unit_id, {
      phase: 'flushing',
      sealed_at: t,
      sealed_count: totals.count,
      sealed_rev_sum: totals.revSum,
      sealed_sub_count: totals.subCount,
      flush_step: a.steps[0] ?? 'verify',
      flush_cursor: 0,
      flush_attempts: 0,
      next_retry_at: immediate ? t : t + flushJitter(Math.random, load / 2),
      phase_changed_at: t,
    });
    if (u.kind === 'activity' && !isPeerUnit(u)) this.store.setMeta(`stats_due:${u.unit_id}`, String(t)); // final counts to staff
  }

  /** The accepted request with this key behind a check-in or an answer: the row's own, or a later one's (idem). */
  private priorRequest(row: CheckinRow | AnswerRow | null, unitId: string, userId: string, key: string): AcceptedRequest | null {
    return row === null ? null : (requestOf(row, unitId, userId, key) ?? this.store.idem(userId, key));
  }

  // ── attendance: writes ───────────────────────────────
  checkIn(input: CheckInInput): RpcResult<CheckInResult> {
    this.bindCourse(input.courseId);
    const t = clockNow();
    const unit = this.store.unit(input.attendanceId);
    if (unit === null || unit.kind !== 'attendance') return fail('attendance.errClosed');
    const existing = this.store.checkin(input.attendanceId, input.actor.userId);
    const prior = this.priorRequest(existing, input.attendanceId, input.actor.userId, input.idemKey);
    if (prior !== null) {
      if (prior.hash !== input.bodyHash || prior.unit_id !== input.attendanceId) return fail('common.errIdempotencyMismatch');
      return ok({ ...(JSON.parse(prior.response_json) as CheckInResult), replayed: true });
    }
    if (existing !== null && existing.source !== 'system') {
      // Already checked in (or set by staff): report the current state, change nothing (so its key needs no keeping either).
      if (!['open', 'closing'].includes(unit.phase)) return fail('attendance.errClosed');
      return ok({ status: existing.status, checked_in_at: existing.checked_in_at, gps_flag: existing.gps_flag, replayed: false });
    }
    const verdict = judgeCheckIn({
      phase: unit.phase,
      now: deadlineClock(t, input.receivedAt),
      effectiveEndAt: unit.effective_end_at,
      config: attCfg(unit),
      geo: input.geo,
    });
    if (!verdict.ok) return fail(verdict.code);
    const result: CheckInResult = { status: verdict.status, checked_in_at: t, gps_flag: verdict.gps_flag, replayed: false };
    this.ctx.storage.transactionSync(() => {
      this.store.upsertCheckin({
        attendance_id: input.attendanceId,
        user_id: input.actor.userId,
        lseq: this.store.next('lseq'),
        status: verdict.status,
        leave_type: null,
        checked_in_at: t,
        source: 'self',
        lat: input.geo?.lat ?? null,
        lng: input.geo?.lng ?? null,
        accuracy_m: input.geo?.accuracy_m ?? null,
        distance_m: verdict.distance_m,
        gps_flag: verdict.gps_flag,
        device_id: input.deviceId,
        updated_by: input.actor.userId,
        updated_at: t,
        rev: (existing?.rev ?? 0) + 1,
        mock_location: input.mockLocation === undefined ? null : input.mockLocation ? 1 : 0,
        request_json: requestJson(input.actor.userId, input.idemKey, input.bodyHash, result),
      });
    });
    this.queueAttendance(input.attendanceId, { user_id: input.actor.userId, status: verdict.status, gps_flag: verdict.gps_flag });
    return ok(result);
  }

  overrideAttendance(input: OverrideInput): RpcResult<LiveRecord> {
    this.bindCourse(input.courseId);
    const unit = this.store.unit(input.attendanceId);
    if (unit?.phase !== 'open') return fail('attendance.errSettling');
    const t = clockNow();
    const existing = this.store.checkin(input.attendanceId, input.userId);
    const currentRev = existing?.rev ?? 0;
    if (currentRev !== input.expectedRev) return fail('common.errConflict', { current_rev: currentRev });
    const status = input.status ?? existing?.status ?? 'absent';
    const row: CheckinRow = {
      attendance_id: input.attendanceId,
      user_id: input.userId,
      lseq: 0,
      status,
      leave_type: status === 'leave' ? (input.leaveType ?? existing?.leave_type ?? null) : null,
      checked_in_at: existing?.checked_in_at ?? (status === 'on_time' || status === 'late' ? t : null),
      source: 'staff',
      lat: existing?.lat ?? null,
      lng: existing?.lng ?? null,
      accuracy_m: existing?.accuracy_m ?? null,
      distance_m: existing?.distance_m ?? null,
      gps_flag: input.gpsFlag ?? existing?.gps_flag ?? 'none',
      device_id: existing?.device_id ?? null,
      mock_location: existing?.mock_location ?? null,
      updated_by: input.actor.userId,
      updated_at: t,
      rev: currentRev + 1,
    };
    this.ctx.storage.transactionSync(() => {
      row.lseq = this.store.next('lseq');
      this.store.upsertCheckin(row);
    });
    this.queueAttendance(input.attendanceId, { user_id: input.userId, status: row.status, gps_flag: row.gps_flag });
    return ok(toLive(row));
  }

  /**
   * Tells staff of a changed record at most LIVE_STATS_THROTTLE_MS later, with the counts worked out once for everyone who
   * checked in meanwhile: like queueStats a timer in memory and frames that are not stored, so a check-in writes only its own
   * row. Staff who come back get the counts and the latest changes as they are (sendAttendance).
   */
  private queueAttendance(attendanceId: string, changed: AttendanceChange): void {
    const waiting = this.attendanceQueued.get(attendanceId);
    if (waiting !== undefined) {
      waiting.set(changed.user_id, changed);
      return;
    }
    const changes = new Map([[changed.user_id, changed]]);
    this.attendanceQueued.set(attendanceId, changes);
    this.ctx.waitUntil(
      new Promise<void>((resolve) =>
        setTimeout(() => {
          this.attendanceQueued.delete(attendanceId);
          resolve();
          const u = this.store.unit(attendanceId);
          if (u === null) return;
          const counts = this.counts(u);
          for (const c of changes.values())
            this.push('attendance.updated', { attendance_id: attendanceId, counts, changed: c }, 'staff', false);
          this.pushClassCount(u, presentOf(counts));
        }, POLICY.LIVE_STATS_THROTTLE_MS),
      ),
    );
  }

  /**
   * How many of the class are in, for students (never who): the figure of the last push, else counted once. Every push of
   * the staff's counts has just worked it out, so telling the class reads no row more.
   */
  private classCount(u: UnitRow): number {
    const last = this.classCounts.get(u.unit_id);
    if (last?.run === u.run_no) return last.count;
    const count = u.kind === 'attendance' ? presentOf(this.counts(u)) : this.store.respondentCount(u.unit_id, u.run_no);
    this.classCounts.set(u.unit_id, { run: u.run_no, count });
    return count;
  }

  private classCountEvent(u: UnitRow, count: number): { type: string; data: Record<string, unknown> } {
    return u.kind === 'attendance'
      ? { type: 'attendance.count', data: { attendance_id: u.unit_id, present: count, roster: attCfg(u).roster_count } }
      : {
          type: 'stats.count',
          data: { activity_id: u.unit_id, run_no: u.run_no, answered_count: count, roster_count: actCfg(u).roster_count },
        };
  }

  /** Tells students how many are in when that changed. Not stored: whoever comes back is told again (sendStats, sendAttendance). */
  private pushClassCount(u: UnitRow, count: number): void {
    const last = this.classCounts.get(u.unit_id);
    if (last?.run === u.run_no && last.count === count) return;
    this.classCounts.set(u.unit_id, { run: u.run_no, count });
    this.tellClassCount(u.unit_id);
  }

  /** Something just opened (perhaps again, with rows in it), or its count moved. */
  private tellClassCount(unitId: string): void {
    const u = this.store.unit(unitId);
    if (u === null) return;
    const e = this.classCountEvent(u, this.classCount(u));
    this.push(e.type, e.data, 'students', false);
  }

  /**
   * Whoever comes back while a sheet runs. Staff: its counts, and the latest changed records, since those they missed were not
   * stored. Students: how many are in.
   */
  private sendAttendance(ws: WebSocket, att: Attachment): void {
    if (att.guestOf !== undefined) return;
    const t = clockNow();
    for (const u of this.store.units()) {
      if (u.kind !== 'attendance' || u.phase === 'closed') continue;
      if (!att.staff) {
        const e = this.classCountEvent(u, this.classCount(u));
        this.send(ws, this.frameFor(att, e.type, 0, t, e.data));
        continue;
      }
      const head = { attendance_id: u.unit_id, counts: this.counts(u) };
      for (const changed of this.store.latestCheckins(u.unit_id, POLICY.LIVE_EVENT_BUFFER))
        this.send(ws, this.frameFor(att, 'attendance.updated', 0, t, { ...head, changed }));
    }
  }

  private counts(u: UnitRow): Record<string, number> {
    const c = this.store.statusCounts(u.unit_id);
    const present = (c.on_time ?? 0) + (c.late ?? 0) + (c.leave ?? 0);
    const roster = attCfg(u).roster_count;
    return {
      on_time: c.on_time ?? 0,
      late: c.late ?? 0,
      leave: c.leave ?? 0,
      absent: Math.max(0, roster - present),
      out_of_range: c.out_of_range ?? 0,
      needs_review: c.needs_review ?? 0,
      roster,
    };
  }

  readAttendance(input: { courseId: string; attendanceId: string; userIds?: string[] }): RpcResult<ReadAttendanceResult> {
    this.bindCourse(input.courseId);
    const unit = this.store.unit(input.attendanceId);
    if (unit === null) return ok({ gone: true });
    return ok({
      gone: false,
      phase: unit.phase,
      records: this.store.checkins(input.attendanceId, input.userIds).map(toLive),
      counts: this.counts(unit),
      shared_device_user_ids: this.store.sharedDeviceUsers(input.attendanceId),
    });
  }

  // ── activities (T-LIVE-01～08, S-LIVE-01～06) ─────────
  async openActivity(input: OpenActivityInput): Promise<RpcResult<ActivityLiveState>> {
    this.bindCourse(input.courseId);
    if (this.tornDown()) return fail('common.errNotFound');
    const existing = this.store.unit(input.activityId);
    if (existing !== null) {
      if (existing.phase === 'open' && existing.run_no === input.runNo) return ok(this.activityState(existing));
      if (existing.phase !== 'closed') return fail('live.errSettling');
    }
    if (await this.finishIntent(input.activityId, input.runNo)) return fail('live.errSettling');
    if (existing !== null) {
      // A closed local copy is never a data source for a re-open: discard it, hydrate from D1 (SDD §10.3.5).
      this.store.deleteUnit(input.activityId);
    }
    const t = clockNow();
    const personal = isPersonal(input.config);
    // SDD §22.94: a countdown from each start has no end for the class but the one the teacher set.
    const endsAt = personal
      ? (input.config.exam?.latest_end_at ?? null)
      : input.config.duration_sec === null
        ? null
        : t + input.config.duration_sec * 1000;
    // Before the unit exists, so no snapshot ever sees it without the lock.
    await this.loadSeb(input.activityId);
    let hardCloseAt = t + POLICY.LIVE_IDLE_CLOSE;
    const hydrated = input.reopen ? await hydrateRows(this.db, input.activityId, input.runNo) : { subs: [], answers: [] };
    const peer = isPeerConfig(input.config);
    const peerReviews = peer && input.reopen ? await hydratePeerReviews(this.d1, input.activityId, input.runNo) : [];
    // A double tap: the other request opened it while this one was reading.
    const raced = this.store.unit(input.activityId);
    if (raced !== null)
      return raced.phase === 'open' && raced.run_no === input.runNo ? ok(this.activityState(raced)) : fail('live.errSettling');
    this.ctx.storage.transactionSync(() => {
      this.store.insertUnit({
        ...this.blankUnit(input.activityId, 'activity', t),
        run_no: input.runNo,
        phase: 'open',
        opened_at: t,
        ends_at: endsAt,
        hard_close_at: hardCloseAt,
        config_json: JSON.stringify(input.config),
      });
      for (const s of hydrated.subs) this.store.upsertSubmission({ ...s, lseq: this.store.next('lseq') });
      for (const a of hydrated.answers) this.store.upsertAnswer({ ...a, lseq: this.store.next('lseq') });
      for (const r of peerReviews) this.peer.upsertReview({ ...r, lseq: this.store.next('lseq') });
      // Intra-group review starts with every group open; inter waits for the teacher.
      if (peer && peerOf(input.config).mode === 'intra')
        for (const g of input.config.groups ?? [])
          this.peer.upsertTarget({
            activity_id: input.activityId,
            run_no: input.runNo,
            group_id: g.id,
            opened_at: t,
            closed_at: null,
            lseq: this.store.next('lseq'),
          });
    });
    // T-EXAM-14: windows set before the exam opened (ready / scheduled) apply from the first second.
    if (input.config.kind === 'exam')
      await this.windowTurn(input.activityId, async () => {
        this.applyExamWindows(input.activityId, input.runNo, await this.readExamWindows(input.activityId, input.runNo));
      });
    const opened = this.store.unit(input.activityId);
    if (personal && opened !== null) {
      hardCloseAt = Math.max(hardCloseAt, this.classEndWithExtras(opened, input.config));
      this.store.patchUnit(input.activityId, { hard_close_at: hardCloseAt });
    }
    try {
      const db = this.db;
      const [res] = await runBatch(
        db,
        activityOpenStmts(db, {
          id: input.activityId,
          runNo: input.runNo,
          t,
          endsAt,
          hardCloseAt,
          classSessionId: input.config.class_session_id,
          folderId: input.folderId,
          allowRevise: input.config.allow_revise,
          durationSec: input.config.duration_sec,
          // The class end this run is played with (a reopen may have dropped or moved it).
          ...(personal && input.config.exam !== undefined
            ? { settingsJson: playedSettingsJson(input.config.exam, endsAt, input.config.added_sec ?? 0) }
            : {}),
          reopen: input.reopen,
          courseId: input.courseId,
          groups: answerModeOf(input.config) === 'group' || peer ? input.config.groups : undefined,
        }),
      );
      if (writtenRows(res) !== 1) {
        this.store.deleteUnit(input.activityId);
        return fail('live.errNotOpenable');
      }
    } catch (e) {
      this.store.deleteUnit(input.activityId);
      log('error', { msg: 'live.open_d1_failed', unit: input.activityId, err: String(e) });
      return fail('common.errUnavailable');
    }
    const unit = this.store.unit(input.activityId);
    if (unit === null) return fail('common.errInternal');
    const c = input.config;
    this.push(
      'activity.opened',
      {
        activity_id: input.activityId,
        run_no: input.runNo,
        // Sent to students too (titles.ts). The stored event keeps the zh-TW rendering; titleFrame re-renders
        // a neutral exam title per viewer, and the marker is what tells it apart from a teacher's own title.
        title: studentTitle(
          c.kind,
          c.title,
          c.items.map((i) => i.prompt),
        ),
        ...(c.kind === 'exam' &&
        isAutoTitle(
          c.title,
          c.items.map((i) => i.prompt),
        )
          ? { title_neutral: true }
          : {}),
        kind: c.kind,
        answer_mode: answerModeOf(c),
        anonymous: c.anonymous,
        allow_revise: c.kind !== 'exam' && c.allow_revise,
        revealed: c.revealed,
        ends_at: endsAt,
        ...learningState(c),
        // T-EXAM-13: a drawing exam's items reach a student only with their own paper (GET /activities/{aid}).
        items: (c.exam?.draw_groups.length ?? 0) > 0 ? [] : publicItems(c, c.revealed),
        ...(peer
          ? {
              peer: { mode: peerOf(c).mode, criteria: publicCriteria(c), targets: targetViews(c, this.peer.openTargets(input.activityId)) },
            }
          : {}),
      },
      'all',
    );
    if (tellsClass(c)) this.tellClassCount(input.activityId);
    await this.scheduleAlarm();
    return ok(this.activityState(unit));
  }

  async closeActivity(input: {
    courseId: string;
    activityId: string;
    reason: CloseReason;
    /** T-EXAM-14: end every student's time too (extensions included). */
    force?: boolean;
  }): Promise<RpcResult<{ status: string; closed_at: number | null; general_ended_at?: number | null }>> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u !== null && u.phase === 'open' && input.force !== true) {
      const c = actCfg(u);
      // SDD §22.32.3: the "end" action ends the class period; students with an extension (or a running make-up) go on.
      if (c.kind === 'exam' && c.makeup === undefined) {
        const t = clockNow();
        if (c.general_ended_at != null) return ok({ status: 'open', closed_at: null, general_ended_at: c.general_ended_at });
        const latest = this.latestPersonalEnd(u, c, t, t);
        if (latest !== null && latest > t) {
          await this.endClassPeriod(u, c, t, 'manual', latest);
          await this.scheduleAlarm();
          return ok({ status: 'open', closed_at: null, general_ended_at: t });
        }
      }
    }
    return this.closeUnit(input.courseId, input.activityId, 'activity', input.reason);
  }

  /** Revealed and not settled yet: the respondent who just answered now gets the key and the class's answers (never for exams). */
  private sendKeyAfterAnswer(u: UnitRow, c: ActivityConfig, uids: readonly string[]): void {
    if (!c.revealed || !takesAnswers(u) || c.kind === 'exam') return;
    // The class-wide numbers are recomputed at most once per LIVE_STATS_THROTTLE_MS (like stats.update); in between
    // the answer reuses them. The throttled stats.update that every answer arms follows with the exact counts.
    const t = clockNow();
    let hit = this.keyStats.get(u.unit_id);
    if (hit === undefined || hit.run !== u.run_no || hit.config !== u.config_json || t - hit.at >= POLICY.LIVE_STATS_THROTTLE_MS) {
      const { items, answered_count, roster_count } = computeStats(c, this.store.answers(u.unit_id, u.run_no), { includeUsers: false });
      hit = {
        at: t,
        run: u.run_no,
        config: u.config_json,
        updated: { ...this.activityState(u), items: publicItems(c, true) },
        stats: { activity_id: u.unit_id, run_no: u.run_no, items, answered_count, roster_count, audience: 'students' },
      };
      this.keyStats.set(u.unit_id, hit);
    }
    for (const uid of uids) {
      this.push('activity.updated', hit.updated, `user:${uid}`);
      this.push('stats.update', hit.stats, `user:${uid}`);
    }
  }

  private activityState(u: UnitRow): ActivityLiveState {
    const c = actCfg(u);
    return {
      activity_id: u.unit_id,
      run_no: u.run_no,
      phase: u.phase,
      opened_at: u.opened_at,
      ends_at: u.ends_at,
      allow_revise: c.allow_revise,
      revealed: c.revealed,
      show_names: c.show_names,
      ...learningState(c),
      ...(isPersonal(c)
        ? { timing: 'personal' as const, duration_sec: lengthSec(c), latest_end_at: u.ends_at, added_sec: c.added_sec ?? 0 }
        : {}),
    };
  }

  /** T-LIVE-03/07/08: extend, reveal, allow revise, show names. Extending never passes the idle deadline. */
  async updateActivityLive(input: {
    courseId: string;
    activityId: string;
    revealed?: boolean;
    showNames?: boolean;
    allowRevise?: boolean;
    extendSec?: number;
    /** A quick question's key, as option ids of its one item (empty = no key); the answers are re-marked. */
    correctOptionIds?: string[];
  }): Promise<RpcResult<ActivityLiveState>> {
    this.bindCourse(input.courseId);
    // The closing write carries the flags it was built with, so a change taken now would be overwritten by it. Written, the run is
    // closed and the database holds the flags (patchLive); lost, the next attempt carries the change. No await from here to patchUnit.
    for (let w = this.verifying.get(input.activityId); w !== undefined; w = this.verifying.get(input.activityId)) await w;
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity' || !LIVE_KINDS.includes(u.phase)) return fail('live.errClosed');
    // The key changes answers' marks, so only while nothing is being sealed or copied to D1.
    if (
      (input.extendSec !== undefined || (input.allowRevise !== undefined && !isExamUnit(u)) || input.correctOptionIds !== undefined) &&
      u.phase !== 'open'
    )
      return fail('live.errSettling');
    let c = actCfg(u);
    const keyChanged = input.correctOptionIds !== undefined;
    if (input.correctOptionIds !== undefined) {
      const key = input.correctOptionIds;
      const item = c.items[0];
      if (c.kind !== 'quick' || item === undefined || (item.type !== 'single' && item.type !== 'multi'))
        return fail('live.errKindMismatch');
      c = { ...c, items: [{ ...item, options: item.options.map((o) => ({ ...o, is_correct: key.includes(o.id) })) }] };
      this.store.regradeAnswers(u.unit_id, item.id, u.run_no, (json) =>
        choiceCorrectness((JSON.parse(json) as { options?: string[] }).options ?? [], key),
      );
    }
    // T-EXAM-14: once the class period ended only individual windows remain (SDD §22.32.3).
    if (input.extendSec !== undefined && (c.general_ended_at != null || c.makeup !== undefined)) return fail('live.errClosed');
    let endsAt = u.ends_at;
    if (input.extendSec !== undefined && isPersonal(c)) {
      // SDD §22.94: everybody's length, and the class end if there is one. Kept for this run only.
      if (c.duration_sec === null && endsAt === null)
        return fail('common.errValidation', { fields: { extend_sec: 'exam.validation.extendNoLimit' } });
      const added = (c.added_sec ?? 0) + input.extendSec;
      if (((c.duration_sec ?? 0) + added) * 1000 > POLICY.LIVE_IDLE_CLOSE) return fail('live.errExtendBeyondCap');
      c = { ...c, added_sec: added };
      if (endsAt !== null) endsAt += input.extendSec * 1000;
    } else if (input.extendSec !== undefined) {
      endsAt = Math.max(endsAt ?? clockNow(), clockNow()) + input.extendSec * 1000;
      // Extending is itself activity: the idle deadline becomes now + LIVE_IDLE_CLOSE.
      if (endsAt > Math.max(u.hard_close_at, clockNow() + POLICY.LIVE_IDLE_CLOSE)) return fail('live.errExtendBeyondCap');
    }
    const wasRevealed = c.revealed;
    // SDD §22.94: a paper started since the Worker looked still holds the publishing back.
    if (input.revealed === true && !wasRevealed && isPersonal(c) && u.phase === 'open') {
      const running = this.latestRunning(u, c, clockNow());
      if (running !== null) return fail('exam.errWindowsPending', { user_ids: [], latest_end_at: running });
    }
    const next: ActivityConfig = {
      ...c,
      revealed: input.revealed ?? c.revealed,
      show_names: input.showNames ?? c.show_names,
      allow_revise: c.kind !== 'exam' && (input.allowRevise ?? c.allow_revise),
    };
    const moved = { ...u, ends_at: endsAt };
    this.store.patchUnit(u.unit_id, {
      config_json: JSON.stringify(next),
      ends_at: endsAt,
      ...(isPersonal(next) ? { hard_close_at: Math.max(u.hard_close_at, this.classEndWithExtras(moved, next)) } : {}),
    });
    if (input.extendSec !== undefined) this.armCollect({ ...moved, config_json: JSON.stringify(next) }, next);
    const state = this.activityState({ ...u, config_json: JSON.stringify(next), ends_at: endsAt });
    const sendItems = next.revealed && (!wasRevealed || keyChanged);
    // Staff get the key; an exam that keeps it from students takes it out of their copy (examFrame).
    this.push('activity.updated', { ...state, ...(sendItems ? { kind: next.kind, items: publicItems(next, true) } : {}) }, 'all');
    if ((next.revealed && !wasRevealed) || keyChanged) this.store.setMeta(`stats_due:${u.unit_id}`, String(clockNow()));
    this.touchActivity(u.unit_id);
    await this.scheduleAlarm();
    return ok(this.activityState(this.store.unit(u.unit_id) ?? u));
  }

  /**
   * Marks a stats push due on the alarm, inside the caller's transaction: for what must be sent whatever happens to this
   * instance. True only when this call set it: only then can the alarm need re-arming.
   */
  private armStats(unitId: string, t: number): boolean {
    if ((this.store.meta(`stats_due:${unitId}`) ?? STATS_LIVE) !== STATS_LIVE) return false;
    this.store.setMeta(`stats_due:${unitId}`, String(t + POLICY.LIVE_STATS_THROTTLE_MS));
    return true;
  }

  /** Records that this run has counts to show, inside the caller's transaction: one row a run, not one per push. */
  private markStats(unitId: string): void {
    this.statsLast.delete(unitId);
    if (this.store.meta(`stats_due:${unitId}`) === null) this.store.setMeta(`stats_due:${unitId}`, STATS_LIVE);
  }

  /**
   * The counts while people answer, at most once per LIVE_STATS_THROTTLE_MS (SDD §10.7): a timer in memory and a frame that
   * is not stored, so a push writes no row. Nothing depends on it: a client that comes back gets the counts as they are
   * (sendStats), a restart leaves the mark for the next evaluate (pushDueStats), and the final counts go by the alarm (seal).
   */
  private queueStats(unitId: string): void {
    if (this.statsQueued.get(unitId) === true) return;
    this.statsQueued.set(unitId, true);
    this.ctx.waitUntil(
      new Promise<void>((resolve) =>
        setTimeout(() => {
          const u = this.statsQueued.get(unitId) === true ? this.store.unit(unitId) : null;
          this.statsQueued.set(unitId, false);
          resolve();
          if (u !== null && takesAnswers(u)) this.pushStats(u, false);
        }, POLICY.LIVE_STATS_THROTTLE_MS),
      ),
    );
  }

  submitAnswer(input: SubmitAnswerInput): RpcResult<SubmitResult> {
    this.bindCourse(input.courseId);
    const t = clockNow();
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity') return fail('live.errClosed');
    const c = actCfg(u);
    // Sets, exams and peer reviews have their own submit paths (submitSet / submitExam / submitPeerReview).
    if (c.kind === 'set' || c.kind === 'exam' || c.kind === 'peer') return fail('live.errKindMismatch');
    const who = respondentOf(c, input.actor.userId);
    const rk = who?.key ?? `u:${input.actor.userId}`;
    const existing = who === null ? null : this.store.answer(input.activityId, input.itemId, u.run_no, rk);
    const prior = this.priorRequest(existing, input.activityId, input.actor.userId, input.idemKey);
    if (prior !== null) {
      if (prior.hash !== input.bodyHash || prior.unit_id !== input.activityId) return fail('common.errIdempotencyMismatch');
      return ok({ ...(JSON.parse(prior.response_json) as SubmitResult), replayed: true });
    }
    // SDD §22.57.2: held for the teacher's decision (answers already on the way still arrive, as at a close).
    if (c.held_at !== undefined && u.phase === 'open' && t > c.held_at + POLICY.LIVE_SUBMIT_GRACE_MS) return fail('live.errHeld');
    // SDD §22.49: nobody votes during the discussion; after it, everyone may vote once more (not once they saw the key).
    if (c.two_round !== undefined && u.phase === 'open' && t < c.two_round.discussion_ends_at) return fail('live.errDiscussing');
    const revoting = c.two_round !== undefined && !c.revealed && existing !== null && awaitsRevote(existing.answer_json);
    const verdict = acceptAnswer({
      phase: u.phase,
      now: deadlineClock(t, input.receivedAt),
      endsAt: u.ends_at,
      effectiveEndAt: u.effective_end_at,
      closeReason: u.close_reason,
      config: c,
      seed: valueSeed(u.unit_id, u.run_no, rk),
      itemId: input.itemId,
      answer: input.answer,
      alreadyAnswered: existing !== null && !revoting,
      noGroup: who === null,
      usableFiles: new Set(input.usableFileIds ?? []),
    });
    if (!verdict.ok || who === null) {
      if (verdict.ok) return fail('live.errNoGroup');
      return fail(
        verdict.code,
        verdict.field ? { fields: { [verdict.field]: verdict.reason ?? 'live.validation.invalidAnswer' } } : undefined,
      );
    }
    const sub = this.store.submission(u.unit_id, u.run_no, rk);
    const subId = sub?.id ?? uuidv7();
    const responseId = existing?.id ?? uuidv7();
    const rev = (existing?.rev ?? 0) + 1;
    const result: SubmitResult = {
      response_id: responseId,
      rev,
      accepted_at: t,
      ends_at: u.ends_at,
      revise_allowed: c.allow_revise,
      group_id: who.groupId,
      replayed: false,
    };
    this.ctx.storage.transactionSync(() => {
      this.store.upsertSubmission({
        activity_id: u.unit_id,
        run_no: u.run_no,
        respondent_key: rk,
        id: subId,
        lseq: this.store.next('lseq'),
        user_id: input.actor.userId,
        group_id: who.groupId,
        status: 'submitted',
        started_at: sub?.started_at ?? t,
        submitted_at: t,
        rev: (sub?.rev ?? 0) + 1,
      });
      this.store.upsertAnswer({
        item_id: input.itemId,
        run_no: u.run_no,
        respondent_key: rk,
        activity_id: u.unit_id,
        id: responseId,
        submission_id: subId,
        lseq: this.store.next('lseq'),
        user_id: input.actor.userId,
        group_id: who.groupId,
        answer_json: withReason(
          storedAnswer(verdict.answerJson, c.confidence ? input.confidence : undefined, existing?.answer_json ?? null),
          c.reason ? input.reason : undefined,
        ),
        is_correct: verdict.isCorrect,
        submitted_at: t,
        rev,
        ...(existing === null ? { request_json: requestJson(input.actor.userId, input.idemKey, input.bodyHash, result) } : {}),
      });
      if (existing !== null)
        this.store.putIdem(input.actor.userId, input.idemKey, input.activityId, input.bodyHash, result, t + POLICY.IDEMPOTENCY_TTL);
      this.markStats(u.unit_id);
    });
    // The answerer's other devices — and, for a group, every snapshotted member (S-LIVE-08). Not stored: a device that was away
    // is told from the answers themselves (sendOwnAnswers).
    for (const uid of membersOf(c, who, input.actor.userId))
      this.push('answer.accepted', acceptedFrame(u.unit_id, { item_id: input.itemId, rev, group_id: who.groupId }), `user:${uid}`, false);
    this.sendKeyAfterAnswer(u, c, membersOf(c, who, input.actor.userId));
    this.queueStats(u.unit_id);
    this.touchActivity(input.activityId);
    return ok(result);
  }

  // ── confidence and peer instruction (SDD §22.49) ─────
  /** The teacher switched confidence on or off while the question is up. Not live here = nothing to do. */
  setConfidence(input: { courseId: string; activityId: string; enabled: boolean }): RpcResult<null> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity' || u.phase !== 'open') return ok(null);
    const c = actCfg(u);
    if (!supportsLearning(c) || (c.confidence === true) === input.enabled) return ok(null);
    const next: ActivityConfig = { ...c, confidence: input.enabled };
    this.store.patchUnit(u.unit_id, { config_json: JSON.stringify(next) });
    this.push('activity.updated', this.activityState({ ...u, config_json: JSON.stringify(next) }), 'all');
    return ok(null);
  }

  /** SDD §22.54.3: the teacher switched the reason line on or off while the question is up. */
  setAsksReason(input: { courseId: string; activityId: string; enabled: boolean }): RpcResult<null> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity' || u.phase !== 'open') return ok(null);
    const { reason, ...c } = actCfg(u);
    if (!supportsLearning(c) || (reason === true) === input.enabled) return ok(null);
    const config_json = JSON.stringify(input.enabled ? { ...c, reason: true } : c);
    this.store.patchUnit(u.unit_id, { config_json });
    this.push('activity.updated', this.activityState({ ...u, config_json }), 'all');
    return ok(null);
  }

  /**
   * Starts the discussion between the two votes: what everyone answered becomes the round-1 vote, answering pauses for
   * `discussionSec`, then reopens until the teacher ends the question (the question's own countdown is dropped).
   */
  async startDiscussion(input: { courseId: string; activityId: string; discussionSec: number }): Promise<RpcResult<ActivityLiveState>> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity' || u.phase !== 'open') return fail('live.errClosed');
    const c = actCfg(u);
    if (!supportsLearning(c)) return fail('learning.errNotSupported');
    // A second tap is the first one.
    if (c.two_round !== undefined) return ok(this.activityState(u));
    if (c.revealed) return fail('learning.errRevealed');
    const t = clockNow();
    if (u.ends_at !== null && t > u.ends_at) return fail('live.errTimeUp');
    const { held_at: _held, ...rest } = c; // choosing to discuss ends the hold
    const next: ActivityConfig = { ...rest, two_round: { discussion_ends_at: t + input.discussionSec * 1000 } };
    this.ctx.storage.transactionSync(() => {
      this.store.patchUnit(u.unit_id, { config_json: JSON.stringify(next), ends_at: null });
      for (const a of this.store.answers(u.unit_id, u.run_no))
        // A higher rev, so a run played a second time flushes the round-1 votes over its D1 rows.
        this.store.upsertAnswer({ ...a, answer_json: markFirst(a.answer_json), rev: a.rev + 1, lseq: this.store.next('lseq') });
    });
    const state = this.activityState({ ...u, config_json: JSON.stringify(next), ends_at: null });
    // `discussion_started`: where a device that was away learns of its round-1 vote (resume).
    this.push('activity.updated', { ...state, discussion_started: true }, 'all');
    this.touchActivity(u.unit_id);
    await this.scheduleAlarm();
    return ok(state);
  }

  /** Ends the discussion early. */
  endDiscussion(input: { courseId: string; activityId: string }): RpcResult<ActivityLiveState> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity' || u.phase !== 'open') return fail('live.errClosed');
    const c = actCfg(u);
    if (c.two_round === undefined) return fail('learning.errNoDiscussion');
    const t = clockNow();
    if (t >= c.two_round.discussion_ends_at) return ok(this.activityState(u));
    const next: ActivityConfig = { ...c, two_round: { discussion_ends_at: t } };
    this.store.patchUnit(u.unit_id, { config_json: JSON.stringify(next) });
    const state = this.activityState({ ...u, config_json: JSON.stringify(next) });
    this.push('activity.updated', state, 'all');
    this.touchActivity(u.unit_id);
    return ok(state);
  }

  /**
   * SDD §22.57.2: stops taking answers without ending the question (so the class can still discuss and vote again),
   * and notes how many had joined. Its countdown is dropped. Calling it again changes nothing.
   */
  async holdForDecision(input: { courseId: string; activityId: string }): Promise<RpcResult<ActivityLiveState>> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity' || u.phase !== 'open') return fail('live.errClosed');
    const c = actCfg(u);
    if (!supportsLearning(c)) return fail('learning.errNotSupported');
    if (c.held_at !== undefined) return ok(this.activityState(u));
    if (c.revealed) return fail('learning.errRevealed');
    const t = clockNow();
    if (c.two_round !== undefined && t < c.two_round.discussion_ends_at) return fail('live.errDiscussing');
    const config_json = JSON.stringify({ ...c, held_at: t });
    this.ctx.storage.transactionSync(() => {
      this.noteJoined(u);
      this.store.patchUnit(u.unit_id, { config_json, ends_at: null });
    });
    const state = this.activityState({ ...u, config_json, ends_at: null });
    this.push('activity.updated', state, 'all');
    this.touchActivity(u.unit_id);
    await this.scheduleAlarm();
    return ok(state);
  }

  /** How many students joined this run: connected now or answered. Read once when answering stops, never per answer. */
  private noteJoined(u: UnitRow): void {
    const keys = new Set(this.store.answers(u.unit_id, u.run_no).map((a) => a.respondent_key));
    for (const { att } of this.sockets())
      if (!att.staff && (att.guestOf === undefined || att.guestOf === u.unit_id)) keys.add(`u:${att.uid}`);
    this.store.setMeta(`joined:${u.unit_id}`, `${u.run_no}:${keys.size}`);
  }

  private joinedAtStop(activityId: string, runNo: number): number | null {
    const [run, n] = (this.store.meta(`joined:${activityId}`) ?? '').split(':');
    return Number(run) === runNo && n !== undefined ? Number(n) : null;
  }

  /** SDD §22.57.2: the count noted when answering stopped, also after the run has been flushed. */
  readJoined(input: { courseId: string; activityId: string; runNo: number }): number | null {
    this.bindCourse(input.courseId);
    return this.joinedAtStop(input.activityId, input.runNo);
  }

  /** The current run's answers for the staff report (class totals are computed by the Worker). */
  readLearning(input: {
    courseId: string;
    activityId: string;
  }): RpcResult<{ gone: true } | { gone: false; two_round: TwoRound | null; answers: LiveAnswer[] }> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity') return ok({ gone: true });
    return ok({
      gone: false,
      two_round: actCfg(u).two_round ?? null,
      answers: this.store.answers(u.unit_id, u.run_no).map(toLiveAnswer),
    });
  }

  // ── M5-B05: question sets (T-QST-11) and reset (T-LIVE-13) ──
  /**
   * Whole-set submission. Same acceptance rules as single answers (SDD §10.4) applied to every item; one
   * submission row per respondent (rev +1 per accepted submission) and one answer row per item. Without
   * allow_revise a respondent submits once. Nothing is written unless every answer is valid.
   */
  submitSet(input: SubmitSetInput): RpcResult<SubmitSetResult> {
    this.bindCourse(input.courseId);
    const t = clockNow();
    const prior = this.store.idem(input.actor.userId, input.idemKey);
    if (prior !== null) {
      if (prior.hash !== input.bodyHash || prior.unit_id !== input.activityId) return fail('common.errIdempotencyMismatch');
      return ok({ ...(JSON.parse(prior.response_json) as SubmitSetResult), replayed: true });
    }
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity') return fail('live.errClosed');
    const c = actCfg(u);
    if (c.kind !== 'set') return fail('live.errKindMismatch');
    const who = respondentOf(c, input.actor.userId);
    const rk = who?.key ?? `u:${input.actor.userId}`;
    const sub = who === null ? null : this.store.submission(u.unit_id, u.run_no, rk);
    const usableFiles = new Set(input.usableFileIds ?? []);
    const accepted: { itemId: string; answerJson: string; isCorrect: number | null; existing: AnswerRow | null }[] = [];
    for (const [i, a] of input.answers.entries()) {
      const verdict = acceptAnswer({
        phase: u.phase,
        now: deadlineClock(t, input.receivedAt),
        endsAt: u.ends_at,
        effectiveEndAt: u.effective_end_at,
        closeReason: u.close_reason,
        config: c,
        seed: valueSeed(u.unit_id, u.run_no, rk),
        itemId: a.itemId,
        answer: a.answer,
        alreadyAnswered: sub !== null,
        noGroup: who === null,
        usableFiles,
      });
      if (!verdict.ok) {
        const field = verdict.field ? `answers.${i}.${verdict.field}` : undefined;
        return fail(verdict.code, field ? { fields: { [field]: verdict.reason ?? 'live.validation.invalidAnswer' } } : undefined);
      }
      accepted.push({ itemId: a.itemId, ...verdict, existing: this.store.answer(u.unit_id, a.itemId, u.run_no, rk) });
    }
    if (who === null) return fail('live.errNoGroup');
    const subId = sub?.id ?? uuidv7();
    const subRev = (sub?.rev ?? 0) + 1;
    const answers = accepted.map((a) => ({ item_id: a.itemId, response_id: a.existing?.id ?? uuidv7(), rev: (a.existing?.rev ?? 0) + 1 }));
    const result: SubmitSetResult = {
      submission_id: subId,
      rev: subRev,
      accepted_at: t,
      ends_at: u.ends_at,
      revise_allowed: c.allow_revise,
      group_id: who.groupId,
      answers,
      replayed: false,
    };
    this.ctx.storage.transactionSync(() => {
      this.store.upsertSubmission({
        activity_id: u.unit_id,
        run_no: u.run_no,
        respondent_key: rk,
        id: subId,
        lseq: this.store.next('lseq'),
        user_id: input.actor.userId,
        group_id: who.groupId,
        status: 'submitted',
        started_at: sub?.started_at ?? t,
        submitted_at: t,
        rev: subRev,
      });
      accepted.forEach((a, i) => {
        const out = answers[i];
        if (out === undefined) return;
        this.store.upsertAnswer({
          item_id: a.itemId,
          run_no: u.run_no,
          respondent_key: rk,
          activity_id: u.unit_id,
          id: out.response_id,
          submission_id: subId,
          lseq: this.store.next('lseq'),
          user_id: input.actor.userId,
          group_id: who.groupId,
          answer_json: a.answerJson,
          is_correct: a.isCorrect,
          submitted_at: t,
          rev: out.rev,
        });
      });
      this.store.putIdem(input.actor.userId, input.idemKey, input.activityId, input.bodyHash, result, t + POLICY.IDEMPOTENCY_TTL);
      this.markStats(u.unit_id);
    });
    for (const uid of membersOf(c, who, input.actor.userId))
      this.push(
        'submission.accepted',
        { activity_id: u.unit_id, submission_id: subId, rev: subRev, ...(who.groupId !== null ? { group_id: who.groupId } : {}) },
        `user:${uid}`,
      );
    this.sendKeyAfterAnswer(u, c, membersOf(c, who, input.actor.userId));
    this.queueStats(u.unit_id);
    this.touchActivity(input.activityId);
    return ok(result);
  }

  /**
   * T-LIVE-13 clear records: `closed` → `ready` with run_no + 1 (SDD §11.1). Only a settled run may be reset;
   * the DO is the writer of every post-open transition, so the conditional D1 flip happens here. Earlier
   * runs stay in D1 under their run_no; the local closed copy is dropped and everyone is told.
   */
  async resetActivity(input: {
    courseId: string;
    activityId: string;
    runNo: number;
  }): Promise<RpcResult<{ run_no: number; pending?: boolean }>> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u !== null && u.phase === 'open') return fail('live.errStillOpen');
    const next = input.runNo + 1;
    if (u !== null && SETTLING_PHASES.includes(u.phase)) {
      // Still settling: record the intent and answer now; markClosed applies it behind the verify, so no
      // accepted answer is lost and the teacher does not wait out the grace/flush to ask for the reset.
      if (u.run_no !== input.runNo) return fail('live.errNotClosed');
      this.recordIntent(input.activityId, {
        type: 'reset',
        course_id: input.courseId,
        run_no: input.runNo,
        next_at: clockNow(),
        attempts: 0,
      });
      await this.scheduleAlarm();
      return ok({ run_no: next, pending: true });
    }
    // Drop the closed local copy first (it is never a data source again, SDD §10.3.5), so an open that
    // interleaves with the D1 round trip below cannot have its fresh unit deleted afterwards.
    if (u !== null) this.store.deleteUnit(input.activityId);
    try {
      if (!(await this.applyReset(input.courseId, input.activityId, input.runNo))) return fail('live.errNotClosed');
    } catch (e) {
      log('error', { msg: 'live.reset_d1_failed', unit: input.activityId, err: String(e) });
      return fail('common.errUnavailable');
    }
    this.store.deleteMeta(intentKey(input.activityId));
    this.push('activity.reset', { activity_id: input.activityId, run_no: next }, 'all');
    await this.scheduleAlarm();
    return ok({ run_no: next });
  }

  /**
   * Delete an attendance sheet / activity whose unit is still settling: record the intent, answer now, and
   * soft-delete behind the verify at markClosed. A unit already `closed` here is deleted at once; a unit
   * this object does not know (D1 says settling) still records the intent — the sweeper adopts and settles
   * it, or the intent retry finds D1 `closed`, and either way the delete lands. `open` is refused: the
   * teacher stops the unit first, as before.
   */
  async requestDeleteUnit(input: { courseId: string; unitId: string; kind: UnitKind }): Promise<RpcResult<{ pending: boolean }>> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.unitId) ?? (await this.adopt(input.unitId, input.kind));
    if (u !== null && u.phase === 'open') return fail(input.kind === 'attendance' ? 'attendance.errSettling' : 'live.errStillOpen');
    const intent: PendingIntent = {
      type: 'delete',
      kind: input.kind,
      course_id: input.courseId,
      next_at: clockNow(),
      attempts: 0,
    };
    if (u !== null && u.phase === 'closed') {
      try {
        if (await this.applyDeleteIntent(input.unitId, intent)) {
          this.store.deleteMeta(intentKey(input.unitId));
          await this.scheduleAlarm();
          return ok({ pending: false });
        }
      } catch (e) {
        log('error', { msg: 'live.delete_d1_failed', unit: input.unitId, err: String(e) });
        return fail('common.errUnavailable');
      }
    }
    this.recordIntent(input.unitId, intent);
    await this.scheduleAlarm();
    return ok({ pending: true });
  }

  /**
   * Record a pending intent; idempotent per unit and type. A different intent for the same unit replaces
   * the earlier one — the teacher's latest action wins (delete after reset deletes; reset after delete
   * keeps the activity for its next run).
   */
  private recordIntent(unitId: string, intent: PendingIntent): void {
    const existing = this.intentOf(unitId);
    if (existing !== null && existing.type === intent.type) return;
    this.store.setMeta(intentKey(unitId), JSON.stringify(intent));
  }

  private intentOf(unitId: string): PendingIntent | null {
    const raw = this.store.meta(intentKey(unitId));
    if (raw === null) return null;
    try {
      return JSON.parse(raw) as PendingIntent;
    } catch {
      return null;
    }
  }

  /** A key range, not LIKE: LIKE reads every meta row (two are left per activity ever run). */
  private pendingIntents(): { unitId: string; intent: PendingIntent }[] {
    return this.ctx.storage.sql
      .exec<{ k: string; v: string }>(`SELECT k, v FROM meta WHERE k >= 'intent:' AND k < 'intent;'`)
      .toArray()
      .flatMap((r) => {
        try {
          return [{ unitId: r.k.slice('intent:'.length), intent: JSON.parse(r.v) as PendingIntent }];
        } catch {
          return [];
        }
      });
  }

  /**
   * Apply every due intent whose unit is no longer settling (closed here, or unknown here with D1 already
   * closed). Intents of settling units wait for markClosed. A failure defers with backoff; the alarm
   * candidate in scheduleAlarm guarantees the retry.
   */
  private async applyPendingIntents(t: number, onlyUnitId?: string): Promise<void> {
    for (const { unitId, intent } of this.pendingIntents()) {
      if (onlyUnitId !== undefined && unitId !== onlyUnitId) continue;
      if (intent.next_at > t) continue;
      const u = this.store.unit(unitId);
      if (u !== null && u.phase !== 'closed') continue;
      await this.applyIntent(unitId, intent, t);
    }
  }

  /** Apply one intent now (markClosed, or a due retry). Never throws: failure defers with backoff. */
  private async applyIntent(unitId: string, intent: PendingIntent, t: number): Promise<void> {
    try {
      const done = intent.type === 'reset' ? await this.applyResetIntent(unitId, intent) : await this.applyDeleteIntent(unitId, intent);
      if (done) {
        if (this.stillOwed(unitId, intent)) this.store.deleteMeta(intentKey(unitId));
        log('info', { msg: 'live.intent_applied', unit: unitId, intent: intent.type, attempts: intent.attempts });
        return;
      }
    } catch (e) {
      log('warn', { msg: 'live.intent_retry', unit: unitId, intent: intent.type, err: String(e) });
    }
    if (!this.stillOwed(unitId, intent)) return;
    const attempts = intent.attempts + 1;
    this.store.setMeta(intentKey(unitId), JSON.stringify({ ...intent, attempts, next_at: t + backoffDelay(attempts) }));
  }

  /** Not carried out or replaced by another caller while this one waited for the database. */
  private stillOwed(unitId: string, intent: PendingIntent): boolean {
    return JSON.stringify(this.intentOf(unitId)) === JSON.stringify(intent);
  }

  /** The settled copy of a unit, never one that opened while the caller waited for the database. */
  private dropClosedCopy(unitId: string, runNo?: number): void {
    const u = this.store.unit(unitId);
    if (u?.phase === 'closed' && (runNo === undefined || u.run_no === runNo)) this.store.deleteUnit(unitId);
  }

  /**
   * Before a run opens again: a reset or delete of it that its close could not carry out is done now, in the order the teacher asked.
   * Left waiting, it would hit the answers given after the reopening. True = there was one, so what the caller read of
   * the activity is out of date (or it is still owed): the caller refuses, and the next try sees what is left.
   */
  private async finishIntent(activityId: string, runNo: number): Promise<boolean> {
    const intent = this.intentOf(activityId);
    if (intent === null) return false;
    if (intent.type === 'reset' && intent.run_no !== runNo) {
      // That run was reset by another path: nothing is owed.
      this.store.deleteMeta(intentKey(activityId));
      return false;
    }
    await this.applyIntent(activityId, intent, clockNow());
    await this.scheduleAlarm();
    return true;
  }

  /** Reset behind the verify. True when applied or already superseded (reset/deleted by another path). */
  private async applyResetIntent(unitId: string, intent: Extract<PendingIntent, { type: 'reset' }>): Promise<boolean> {
    if (await this.applyReset(intent.course_id, unitId, intent.run_no)) {
      this.dropClosedCopy(unitId, intent.run_no);
      this.push('activity.reset', { activity_id: unitId, run_no: intent.run_no + 1 }, 'all');
      return true;
    }
    const [row] = await this.db
      .select({ status: activities.status, run_no: activities.runNo, deleted_at: activities.deletedAt })
      .from(activities)
      .where(eq(activities.id, unitId))
      .limit(1);
    this.roundTrips++;
    // Already reset (ready at the next run), deleted, or gone: the intent is moot. Still settling: retry.
    return row === undefined || row.deleted_at !== null || row.run_no !== intent.run_no || row.status === 'ready';
  }

  /**
   * Soft-delete behind the verify, with the statistics bump only when this statement is the one that
   * deletes. True when deleted or already deleted/gone; false while D1 has not reached `closed` yet.
   * An activity that was reset before the request arrived is `ready`, and is deleted all the same.
   */
  private async applyDeleteIntent(unitId: string, intent: Extract<PendingIntent, { type: 'delete' }>): Promise<boolean> {
    const t = clockNow();
    const db = this.db;
    if (intent.kind === 'attendance') {
      const s = attendanceSessions;
      const [res] = await this.batch(db, [
        // The run leaves the course statistics, only if this applied (SDD §12.2).
        withStatsBump(
          db
            .update(s)
            .set({ deletedAt: t })
            .where(and(eq(s.id, unitId), eq(s.status, 'closed'), isNull(s.deletedAt)))
            .returning({ id: s.id }),
          intent.course_id,
        ),
      ]);
      if (writtenRows(res) === 1) {
        this.dropClosedCopy(unitId);
        return true;
      }
      const [row] = await db.select({ status: s.status, deleted_at: s.deletedAt }).from(s).where(eq(s.id, unitId)).limit(1);
      this.roundTrips++;
      return row === undefined || row.deleted_at !== null;
    }
    const a = activities;
    const [res] = await this.batch(db, [
      // The run leaves the course statistics, only if this applied (SDD §12.2).
      withStatsBump(
        db
          .update(a)
          .set({ deletedAt: t, updatedAt: t })
          .where(and(eq(a.id, unitId), notInArray(a.status, [...LIVE]), isNull(a.deletedAt)))
          .returning({ id: a.id }),
        intent.course_id,
      ),
    ]);
    if (writtenRows(res) === 1) {
      this.dropClosedCopy(unitId);
      return true;
    }
    const [row] = await db.select({ status: a.status, deleted_at: a.deletedAt }).from(a).where(eq(a.id, unitId)).limit(1);
    this.roundTrips++;
    return row === undefined || row.deleted_at !== null;
  }

  /** `closed` → `ready` with run_no + 1 (T-LIVE-13), conditional on the run still being the closed one. */
  private async applyReset(courseId: string, activityId: string, runNo: number): Promise<boolean> {
    const t = clockNow();
    const next = runNo + 1;
    const input = { courseId, activityId, runNo };
    const db = this.db;
    const [res] = await this.batch(db, [
      // The run leaves the course statistics, only if this applied (SDD §12.2).
      withStatsBump(
        db
          .update(activities)
          .set({
            status: 'ready',
            runNo: next,
            revealed: false,
            openedAt: null,
            endsAt: null,
            closedAt: null,
            hardCloseAt: null,
            closeReason: null,
            flushedAt: null,
            responseCount: null,
            submissionCount: null,
            classSessionId: null,
            // SDD §22.32: windows, draws and the first reveal belong to the run; the next run starts clean.
            generalEndedAt: null,
            firstRevealedAt: null,
            makeupBaseJson: null,
            // SDD §22.94: so do the class end and the time added.
            settingsJson: sql`CASE WHEN ${activities.kind} = 'exam' THEN (${activities.settingsJson}::jsonb - 'latest_end_at' - 'added_sec')::text ELSE ${activities.settingsJson} END`,
            statusChangedAt: t,
            rev: sql`${activities.rev} + 1`,
            updatedAt: t,
          })
          .where(
            and(
              eq(activities.id, input.activityId),
              eq(activities.courseId, input.courseId),
              eq(activities.runNo, input.runNo),
              eq(activities.status, 'closed'),
              isNull(activities.deletedAt),
            ),
          )
          .returning({ id: activities.id }),
        input.courseId,
      ),
    ]);
    return writtenRows(res) === 1;
  }

  // ── M5-B06: scored exams (T-EXAM-01～04, S-EXAM-01) ──
  /**
   * The student opened the paper (SDD §11.1 paper-submission state `[*] → in_progress`): record started_at and the
   * order seed once. Idempotent; never creates anything outside `open`. `{gone: true}` = not live here.
   */
  startExam(input: { courseId: string; activityId: string; actor: Actor; create?: boolean }): RpcResult<ExamStartResult> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity') return ok({ gone: true });
    const c = actCfg(u);
    if (c.kind !== 'exam') return fail('live.errKindMismatch');
    const rk = `u:${input.actor.userId}`;
    const seed = orderSeed(u.unit_id, u.run_no, input.actor.userId);
    let sub = this.store.submission(u.unit_id, u.run_no, rk);
    let acc = this.access(u, c, input.actor.userId, clockNow());
    // SDD §22.32.1: a paper is only started while the exam is open for this student (and the draw happens here).
    if (sub === null && input.create !== false && u.phase === 'open' && acc.open) {
      const t = clockNow();
      const assigned = this.drawFor(u, c, input.actor.userId);
      this.ctx.storage.transactionSync(() => {
        this.store.upsertSubmission({
          activity_id: u.unit_id,
          run_no: u.run_no,
          respondent_key: rk,
          id: uuidv7(),
          lseq: this.store.next('lseq'),
          user_id: input.actor.userId,
          group_id: null,
          status: 'in_progress',
          started_at: t,
          submitted_at: null,
          rev: 1,
          order_seed: seed,
          assigned_json: assigned,
        });
      });
      sub = this.store.submission(u.unit_id, u.run_no, rk);
      // Starting a paper counts as activity; re-reading it does not.
      this.touchActivity(input.activityId);
      if (isPersonal(c)) {
        // Their time runs from now: the student's other devices learn until when (examFrame).
        acc = this.access(u, c, input.actor.userId, t);
        this.push('activity.updated', this.activityState(u), `user:${input.actor.userId}`);
      }
    }
    return ok({
      gone: false,
      phase: u.phase,
      run_no: u.run_no,
      order_seed: sub?.order_seed ?? seed,
      submission:
        sub === null
          ? null
          : { submission_id: sub.id, status: sub.status, started_at: sub.started_at, submitted_at: sub.submitted_at, rev: sub.rev },
      assigned: this.assignedOf(sub),
      window: { state: acc.state, ends_at: acc.ends_at },
      open: acc.open,
      replaceable_ms: this.replaceableMs(u, c, sub, clockNow()),
      general_ended_at: c.general_ended_at ?? null,
      makeup: c.makeup !== undefined,
      duration_sec: lengthSec(c),
      latest_end_at: this.studentTime(u, c, input.actor.userId, acc.state).latest_end_at ?? null,
    });
  }

  /**
   * SDD §22.70: the other device's answers replace, whole and once, a paper just taken from the server's draft. Only for a
   * moment, which for a paper collected at the student's own deadline runs from that deadline: a paper handed in is no
   * longer monitored. How much of that moment is left (0 = the paper is final); until then no score of it is told (§22.94).
   */
  private replaceableMs(u: UnitRow, c: ActivityConfig, sub: SubmissionRow | null, t: number): number {
    if (u.phase !== 'open' && u.phase !== 'closing') return 0;
    if (sub === null || sub.status === 'in_progress' || sub.from_draft !== 1 || c.revealed) return 0;
    const deadline = isPersonal(c) ? this.deadlineOf(u, c, sub.user_id, t) : null;
    const from = Math.min(sub.submitted_at ?? 0, deadline ?? Number.MAX_SAFE_INTEGER);
    return Math.max(0, from + POLICY.EXAM_DRAFT_REPLACE_MS + 1 - t);
  }

  /**
   * Whole-paper hand-in (S-EXAM-01). Rules as SDD §10.4 for every answer; one hand-in, which is final (an
   * `in_progress` paper is not yet handed in). Items left out stay unanswered. Choice items get their automatic score now (D-06); nothing is written unless all is valid.
   */
  async submitExam(input: SubmitSetInput): Promise<RpcResult<SubmitSetResult>> {
    this.bindCourse(input.courseId);
    const t = clockNow();
    const prior = this.store.idem(input.actor.userId, input.idemKey);
    if (prior !== null) {
      if (prior.hash !== input.bodyHash || prior.unit_id !== input.activityId) return fail('common.errIdempotencyMismatch');
      return ok({ ...(JSON.parse(prior.response_json) as SubmitSetResult), replayed: true });
    }
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity') return fail('live.errClosed');
    const c = actCfg(u);
    if (c.kind !== 'exam') return fail('live.errKindMismatch');
    const rk = `u:${input.actor.userId}`;
    const sub = this.store.submission(u.unit_id, u.run_no, rk);
    const handedIn = sub !== null && sub.status !== 'in_progress';
    const timing = this.examTiming(u, c, t, sub?.started_at ?? null);
    const personal = this.personal(u, c, input.actor.userId);
    const deadline = isPersonal(c) ? studentDeadline(timing, personal) : null;
    const replaces = input.fromDraft !== true && (input.changed ?? input.answers).length > 0 && this.replaceableMs(u, c, sub, t) > 0;
    const window = examWindow({ ...timing, handedIn, allowRevise: replaces, personal });
    const onItsWay = window === 'live.errTimeUp' && replaces && deadline !== null;
    if (window !== null && !onItsWay) return fail(window);
    // T-EXAM-13: only the student's own items (a paper handed in without opening it is drawn now).
    const assignedJson = sub?.assigned_json ?? (sub === null ? this.drawFor(u, c, input.actor.userId) : null);
    const changed = input.changed === undefined ? null : new Set(input.changed);
    if (assignedJson != null && input.fromDraft !== true) {
      const mine = new Set(JSON.parse(assignedJson) as string[]);
      if ([...input.answers.map((a) => a.itemId), ...(changed ?? [])].some((id) => !mine.has(id))) return fail('exam.errItemNotAssigned');
    }
    const strange = (input.changed ?? []).findIndex((id) => !c.items.some((x) => x.id === id));
    if (strange >= 0) return fail('live.errInvalidAnswer', { fields: { [`changed.${strange}`]: 'live.validation.invalidAnswer' } });
    const rule = c.exam?.multi_scoring ?? 'all_or_nothing';
    // A blank paper at the end is a page nobody wrote on, handing itself in: the answers saved from the student's other
    // device or tab are the paper then, as {@link settleExamDrafts} would have made them.
    const acc = examAccess(timing, personal);
    const over = u.phase === 'closing' || !acc.open || (acc.ends_at !== null && t >= acc.ends_at);
    const wanted = changed !== null ? !handedIn : input.fromDraft === true || (over && !handedIn && input.answers.length === 0);
    const draft = wanted ? getDraft(this.ctx.storage.sql, u.unit_id, u.run_no, input.actor.userId) : null;
    // What the server has of this paper; null = the paper is what was sent. With `changed` it is the draft, or the paper this
    // one replaces.
    const held: StoredDraftAnswer[] | null =
      draft !== null
        ? (JSON.parse(draft.answers_json) as StoredDraftAnswer[])
        : changed === null || !handedIn
          ? null
          : this.store.answersFor(u.unit_id, u.run_no, rk).map((a) => ({ itemId: a.item_id, answerJson: a.answer_json }));
    const kept = (held ?? [])
      .filter((a) => changed?.has(a.itemId) !== true)
      .map((a) => ({ itemId: a.itemId, answer: JSON.parse(a.answerJson) as Answer }));
    const sent = held === null ? input.answers : input.answers.filter((a) => changed?.has(a.itemId) === true);
    const paper = [...kept, ...sent];
    if (assignedJson != null && input.fromDraft === true) {
      const mine = new Set(JSON.parse(assignedJson) as string[]);
      if (paper.some((a) => !mine.has(a.itemId))) return fail('exam.errItemNotAssigned');
    }
    const usableFiles = new Set(input.usableFileIds ?? []);
    for (const a of kept) if ('file_id' in a.answer && typeof a.answer.file_id === 'string') usableFiles.add(a.answer.file_id);
    const accepted: { itemId: string; answerJson: string; isCorrect: number | null; score: number | null; existing: AnswerRow | null }[] =
      [];
    for (const [i, a] of paper.entries()) {
      // The window was decided above by examWindow (individual deadlines included); only the answer is checked here.
      const verdict = acceptAnswer({
        phase: 'open',
        now: t,
        endsAt: null,
        effectiveEndAt: null,
        closeReason: null,
        config: c,
        seed: valueSeed(u.unit_id, u.run_no, rk),
        itemId: a.itemId,
        answer: a.answer,
        alreadyAnswered: false,
        usableFiles,
      });
      if (!verdict.ok) {
        if (i < kept.length) continue; // as settleExamDrafts: one answer that no longer fits does not cost the paper
        const at = input.answers.findIndex((x) => x.itemId === a.itemId);
        const field = verdict.field ? `answers.${at}.${verdict.field}` : undefined;
        return fail(verdict.code, field ? { fields: { [field]: verdict.reason ?? 'live.validation.invalidAnswer' } } : undefined);
      }
      const item = c.items.find((x) => x.id === a.itemId);
      accepted.push({
        itemId: a.itemId,
        answerJson: verdict.answerJson,
        isCorrect: verdict.isCorrect,
        score: item === undefined ? null : scoreAnswerJson(item, verdict.answerJson, rule),
        existing: this.store.answer(u.unit_id, a.itemId, u.run_no, rk),
      });
    }
    const subId = sub?.id ?? uuidv7();
    const subRev = (sub?.rev ?? 0) + 1;
    const answers = accepted.map((a) => ({ item_id: a.itemId, response_id: a.existing?.id ?? uuidv7(), rev: (a.existing?.rev ?? 0) + 1 }));
    const result: SubmitSetResult = {
      submission_id: subId,
      rev: subRev,
      accepted_at: t,
      ends_at: u.ends_at,
      revise_allowed: c.allow_revise,
      group_id: null,
      answers,
      ...(held === null ? {} : changed !== null ? { merged: true as const } : { from_draft: true as const }),
      replayed: false,
    };
    let statsArmed = false as boolean;
    this.ctx.storage.transactionSync(() => {
      this.store.upsertSubmission({
        activity_id: u.unit_id,
        run_no: u.run_no,
        respondent_key: rk,
        id: subId,
        lseq: this.store.next('lseq'),
        user_id: input.actor.userId,
        group_id: null,
        status: 'submitted',
        started_at: sub?.started_at ?? t,
        submitted_at: t,
        rev: subRev,
        order_seed: sub?.order_seed ?? orderSeed(u.unit_id, u.run_no, input.actor.userId),
        assigned_json: assignedJson,
        from_draft: draft !== null && input.fromDraft === true ? 1 : null,
      });
      if (replaces) this.store.keepAnswers(u.unit_id, u.run_no, rk, new Set(accepted.map((a) => a.itemId)));
      accepted.forEach((a, i) => {
        const out = answers[i];
        if (out === undefined) return;
        this.store.upsertAnswer({
          item_id: a.itemId,
          run_no: u.run_no,
          respondent_key: rk,
          activity_id: u.unit_id,
          id: out.response_id,
          submission_id: subId,
          lseq: this.store.next('lseq'),
          user_id: input.actor.userId,
          group_id: null,
          answer_json: a.answerJson,
          is_correct: a.isCorrect,
          submitted_at: t,
          rev: out.rev,
          score: a.score,
        });
      });
      // Not while the other device may still change it: the page reads it a moment later (my-response).
      if (c.exam?.score_on_submit === true && this.replaceableMs(u, c, this.store.submission(u.unit_id, u.run_no, rk), t) === 0)
        result.early_score = earlyScoreOf(this.itemsOf(c, assignedJson), this.store.answersFor(u.unit_id, u.run_no, rk));
      this.store.putIdem(input.actor.userId, input.idemKey, input.activityId, input.bodyHash, result, t + POLICY.IDEMPOTENCY_TTL);
      // With the class period over, the last paper in may end the exam: the alarm looks (evaluateExam).
      if (c.general_ended_at != null || c.makeup !== undefined) statsArmed = this.armStats(u.unit_id, t);
      else this.markStats(u.unit_id);
    });
    this.push('submission.accepted', { activity_id: u.unit_id, submission_id: subId, rev: subRev }, `user:${input.actor.userId}`);
    this.push('exam.submitted', { activity_id: u.unit_id, run_no: u.run_no, submitted_count: this.handedInCount(u) }, 'staff');
    this.clearAway(u, input.actor.userId, input.actor.displayName, t);
    if (statsArmed) await this.scheduleAlarm();
    else this.queueStats(u.unit_id);
    this.touchActivity(input.activityId);
    return ok(result);
  }

  /** The items of a student's paper: the drawn ones, or every item. */
  private itemsOf(c: ActivityConfig, assignedJson: string | null | undefined): ActivityConfig['items'] {
    if (assignedJson == null) return c.items;
    const mine = new Set(JSON.parse(assignedJson) as string[]);
    return c.items.filter((i) => mine.has(i.id));
  }

  /** T-EXAM-12: a handed-in paper is no longer "off the paper right now". */
  private clearAway(u: UnitRow, userId: string, displayName: string, t: number): void {
    const wasAway = this.ctx.storage.sql
      .exec(`DELETE FROM live_monitor_away WHERE activity_id = ? AND user_id = ? RETURNING user_id`, u.unit_id, userId)
      .toArray();
    if (wasAway.length > 0)
      this.push(
        'monitor.away',
        { activity_id: u.unit_id, run_no: u.run_no, user_id: userId, display_name: displayName, away: false, at: t },
        'staff',
      );
  }

  /**
   * SDD §22.70: keep the latest answers of a paper in progress on the server. Only while the exam is `open` for
   * this student (their own window included) and before hand-in; answers that do not fit their question are
   * left out and reported. Nothing here is a response: staff, stats and the flush never read a draft.
   */
  async putExamDraft(input: ExamDraftInput): Promise<RpcResult<ExamDraftResult>> {
    this.bindCourse(input.courseId);
    const t = clockNow();
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity') return fail('live.errClosed');
    const c = actCfg(u);
    if (c.kind !== 'exam') return fail('live.errKindMismatch');
    if (input.runNo !== undefined && input.runNo !== u.run_no) return fail('exam.errStaleRun');
    if (u.phase !== 'open') return fail('live.errClosed');
    const rk = `u:${input.actor.userId}`;
    let sub = this.store.submission(u.unit_id, u.run_no, rk);
    const window = examWindow({
      ...this.examTiming(u, c, t, sub?.started_at ?? null),
      handedIn: sub !== null && sub.status !== 'in_progress',
      allowRevise: false,
      personal: this.personal(u, c, input.actor.userId),
    });
    if (window !== null) return fail(window);
    if (sub === null) {
      // Saving before the paper was opened: open it now (the draw happens here, as startExam does).
      this.startExam({ courseId: input.courseId, activityId: input.activityId, actor: input.actor });
      sub = this.store.submission(u.unit_id, u.run_no, rk);
      if (sub === null) return fail('live.errTimeUp');
    }
    const assigned = sub.assigned_json != null ? new Set(JSON.parse(sub.assigned_json) as string[]) : null;
    const usableFiles = new Set(input.usableFileIds ?? []);
    const kept: StoredDraftAnswer[] = [];
    const rejected: string[] = [];
    const seen = new Set<string>();
    for (const a of input.answers) {
      if (seen.has(a.itemId)) continue;
      seen.add(a.itemId);
      if (assigned !== null && !assigned.has(a.itemId)) return fail('exam.errItemNotAssigned');
      const verdict = acceptAnswer({
        phase: 'open',
        now: t,
        endsAt: null,
        effectiveEndAt: null,
        closeReason: null,
        config: c,
        seed: valueSeed(u.unit_id, u.run_no, rk),
        itemId: a.itemId,
        answer: a.answer,
        alreadyAnswered: false,
        usableFiles,
      });
      if (verdict.ok) kept.push({ itemId: a.itemId, answerJson: verdict.answerJson });
      else rejected.push(a.itemId);
    }
    const { row, stale } = putDraft(
      this.ctx.storage.sql,
      {
        activity_id: u.unit_id,
        run_no: u.run_no,
        user_id: input.actor.userId,
        answers_json: JSON.stringify(kept),
        seq: input.seq,
        saved_at: t,
      },
      input.base,
    );
    const extra = input.withWindow === true ? { window: this.windowFor(u, input.actor.userId) } : {};
    if (stale) {
      const draft = heldDraft(row);
      return ok({ stale: true, saved_at: row.saved_at, seq: row.seq, saved: draft.answers.length, rejected: [], draft, ...extra });
    }
    if (isPersonal(c)) {
      // From the first draft on, the alarm hands this paper in at the student's own deadline (one read per save after that).
      const due = this.collectAt(c, this.examTiming(u, c, t, sub.started_at), this.personal(u, c, input.actor.userId));
      const armed = this.store.meta(collectKey(u.unit_id));
      if (due !== null && (armed === null || due < Number(armed))) {
        this.store.setMeta(collectKey(u.unit_id), String(due));
        await this.scheduleAlarm();
      }
    }
    return ok({ saved_at: row.saved_at, seq: row.seq, saved: kept.length, rejected, ...extra });
  }

  /** The student's own draft (restoring a paper on another device); nobody else's, and none once the exam has settled. */
  getExamDraft(input: { courseId: string; activityId: string; userId: string }): RpcResult<ExamDraftView> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity' || u.phase !== 'open') return ok({ draft: null });
    const row = getDraft(this.ctx.storage.sql, u.unit_id, u.run_no, input.userId);
    if (row === null) return ok({ draft: null });
    const c = actCfg(u);
    if (reviewOf(c) === 'score' && this.paperWithheld(u, c, input.userId, this.access(u, c, input.userId, clockNow()).open))
      return ok({ draft: null });
    return ok({ draft: heldDraft(row) });
  }

  /**
   * Seal-time settle of drafts (SDD §22.70): a student who never handed in but saved a draft gets it as their
   * submission, scored like any hand-in. A paper already handed in is never touched. Runs before the seal counts, in one
   * transaction; every draft of the unit is dropped after.
   */
  private settleExamDrafts(u: UnitRow): void {
    const c = actCfg(u);
    const drafts = draftsOf(this.ctx.storage.sql, u.unit_id, u.run_no);
    if (drafts.length === 0) return;
    const sealed = u.effective_end_at ?? clockNow();
    let settled = 0;
    this.ctx.storage.transactionSync(() => {
      for (const d of drafts) {
        // submitted_at = when the draft was saved; with the time counting from the start, when the student's time ended.
        const at = isPersonal(c)
          ? Math.max(d.saved_at, Math.min(this.deadlineOf(u, c, d.user_id, clockNow()) ?? sealed, sealed))
          : d.saved_at;
        if (this.settleDraft(u, c, d, at, null) !== null) settled++;
      }
      deleteDrafts(this.ctx.storage.sql, u.unit_id);
    });
    if (settled > 0) log('info', { msg: 'live.exam_drafts_settled', unit: u.unit_id, settled, drafts: drafts.length });
  }

  /**
   * One held draft becomes its student's submission; null when they handed in already or none of its answers can be used.
   * Inside the caller's transaction; the caller drops the draft.
   */
  private settleDraft(
    u: UnitRow,
    c: ActivityConfig,
    d: ExamDraftRow,
    submittedAt: number,
    fromDraft: 1 | null,
  ): { id: string; rev: number } | null {
    const rule = c.exam?.multi_scoring ?? 'all_or_nothing';
    const rk = `u:${d.user_id}`;
    const sub = this.store.submission(u.unit_id, u.run_no, rk);
    if (sub !== null && sub.status !== 'in_progress') return null;
    const stored = JSON.parse(d.answers_json) as StoredDraftAnswer[];
    const usableFiles = new Set<string>();
    for (const a of stored) {
      const fid = (JSON.parse(a.answerJson) as { file_id?: string }).file_id;
      if (fid !== undefined) usableFiles.add(fid);
    }
    const rows: { itemId: string; answerJson: string; isCorrect: number | null; score: number | null }[] = [];
    for (const a of stored) {
      const item = c.items.find((x) => x.id === a.itemId);
      if (item === undefined) continue;
      const verdict = acceptAnswer({
        phase: 'open',
        now: d.saved_at,
        endsAt: null,
        effectiveEndAt: null,
        closeReason: null,
        config: c,
        seed: valueSeed(u.unit_id, u.run_no, rk),
        itemId: a.itemId,
        answer: JSON.parse(a.answerJson) as Answer,
        alreadyAnswered: false,
        usableFiles,
      });
      if (!verdict.ok) continue;
      rows.push({
        itemId: a.itemId,
        answerJson: verdict.answerJson,
        isCorrect: verdict.isCorrect,
        score: scoreAnswerJson(item, verdict.answerJson, rule),
      });
    }
    if (rows.length === 0) return null;
    const done = { id: sub?.id ?? uuidv7(), rev: (sub?.rev ?? 0) + 1 };
    this.store.upsertSubmission({
      activity_id: u.unit_id,
      run_no: u.run_no,
      respondent_key: rk,
      id: done.id,
      lseq: this.store.next('lseq'),
      user_id: d.user_id,
      group_id: null,
      status: 'submitted',
      started_at: sub?.started_at ?? d.saved_at,
      submitted_at: submittedAt,
      rev: done.rev,
      order_seed: sub?.order_seed ?? orderSeed(u.unit_id, u.run_no, d.user_id),
      assigned_json: sub?.assigned_json ?? null,
      from_draft: fromDraft,
    });
    for (const r of rows) {
      const existing = this.store.answer(u.unit_id, r.itemId, u.run_no, rk);
      this.store.upsertAnswer({
        item_id: r.itemId,
        run_no: u.run_no,
        respondent_key: rk,
        activity_id: u.unit_id,
        id: existing?.id ?? uuidv7(),
        submission_id: done.id,
        lseq: this.store.next('lseq'),
        user_id: d.user_id,
        group_id: null,
        answer_json: r.answerJson,
        is_correct: r.isCorrect,
        submitted_at: submittedAt,
        rev: (existing?.rev ?? 0) + 1,
        score: r.score,
      });
    }
    return done;
  }

  // ── time from the start: collecting one paper at its student's own deadline (SDD §22.94) ──
  /**
   * When a held draft is handed in for its student: the first moment after their deadline plus the grace their page has for
   * its own hand-in, so what they are told with it already says that their time is over.
   */
  private collectAt(c: ActivityConfig, timing: ExamTiming, personal: PersonalWindow | null): number | null {
    const deadline = studentDeadline(timing, personal);
    if (deadline === null) return null;
    const grace = deadline === c.general_ended_at ? examCloseGrace(c.general_end_reason ?? 'timer') : POLICY.LIVE_SUBMIT_GRACE_MS;
    return deadline + grace + 1;
  }

  /** The papers in progress with a held draft and when each is due (null = its student has no deadline). */
  private collectDues(u: UnitRow, c: ActivityConfig, t: number): { userId: string; at: number | null }[] {
    const windows = this.personalWindows(u, c);
    return draftClocks(this.ctx.storage.sql, u.unit_id, u.run_no).map((d) => ({
      userId: d.user_id,
      at: this.collectAt(c, this.examTiming(u, c, t, d.started_at), windows.get(d.user_id) ?? null),
    }));
  }

  /** Sets when the alarm must next hand a paper in, after deadlines moved. Only papers with a draft count. */
  private armCollect(u: UnitRow, c: ActivityConfig): void {
    if (!isPersonal(c)) return;
    const dues = this.collectDues(u, c, clockNow()).flatMap((d) => (d.at === null ? [] : [d.at]));
    if (dues.length === 0) this.store.deleteMeta(collectKey(u.unit_id));
    else this.store.setMeta(collectKey(u.unit_id), String(Math.min(...dues)));
  }

  /**
   * Hands in the held draft of every student whose time is over, and of nobody else. The draft goes in the same transaction,
   * also when none of its answers can be used, so a repeated or late alarm finds nothing left to do.
   */
  private async collectDue(u: UnitRow, c: ActivityConfig, t: number): Promise<void> {
    const armed = this.store.meta(collectKey(u.unit_id));
    if (armed === null || t < Number(armed)) return;
    const due = this.collectDues(u, c, t).filter((d): d is { userId: string; at: number } => d.at !== null && d.at <= t);
    const collected: { userId: string; at: number; id: string; rev: number }[] = [];
    let statsArmed = false as boolean;
    this.ctx.storage.transactionSync(() => {
      for (const { userId, at } of due) {
        const draft = getDraft(this.ctx.storage.sql, u.unit_id, u.run_no, userId);
        if (draft === null) continue;
        const done = this.settleDraft(u, c, draft, at, 1);
        deleteDraft(this.ctx.storage.sql, u.unit_id, u.run_no, userId);
        if (done !== null) collected.push({ userId, at, ...done });
      }
      if (collected.length > 0) statsArmed = this.armStats(u.unit_id, t);
      this.armCollect(u, c);
    });
    for (const { userId, id, rev } of collected) {
      this.push('submission.accepted', { activity_id: u.unit_id, submission_id: id, rev, from_draft: true }, `user:${userId}`);
      this.clearAway(u, userId, '', t);
    }
    // Their time is over, whether or not there was a paper to take (examFrame).
    for (const { userId } of due) this.push('activity.updated', this.activityState(u), `user:${userId}`);
    if (collected.length === 0) return;
    this.push('exam.submitted', { activity_id: u.unit_id, run_no: u.run_no, submitted_count: this.handedInCount(u) }, 'staff');
    log('info', { msg: 'live.exam_papers_collected', unit: u.unit_id, collected: collected.length, stats_armed: statsArmed });
    // Time added later must not read as time without a sign of life.
    if (c.exam?.monitor === true)
      await noteHandIns(
        { ...this.env, UNICOU_DB: this.d1 },
        u.unit_id,
        u.run_no,
        collected.map(({ userId, at }) => ({ userId, at })),
      );
  }

  private handedInCount(u: UnitRow): number {
    return this.ctx.storage.sql
      .exec<{ n: number }>(
        `SELECT COUNT(*) AS n FROM live_submissions WHERE activity_id = ? AND run_no = ? AND status <> 'in_progress'`,
        u.unit_id,
        u.run_no,
      )
      .one().n;
  }

  readActivity(input: {
    courseId: string;
    activityId: string;
    view: 'stats' | 'responses' | 'mine';
    userId?: string;
    itemId?: string;
    after?: { at: number; id: string };
    limit?: number;
    includeUsers?: boolean;
  }): RpcResult<ReadActivityResult> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity') return ok({ gone: true });
    const base = { gone: false as const, phase: u.phase, run_no: u.run_no };
    if (input.view === 'stats')
      return ok({
        ...base,
        view: 'stats',
        stats: computeStats(actCfg(u), this.store.answers(u.unit_id, u.run_no), {
          includeUsers: input.includeUsers ?? false,
          diagnose: u.phase === 'closed',
        }),
      });
    if (input.view === 'mine') {
      // Group activities: the group's answers, whoever of its members sent them (S-LIVE-08).
      const who = respondentOf(actCfg(u), input.userId ?? '');
      return ok({
        ...base,
        view: 'mine',
        answers: who === null ? [] : this.store.answersFor(u.unit_id, u.run_no, who.key).map(toLiveAnswer),
      });
    }
    return ok({
      ...base,
      view: 'responses',
      answers: this.store.answersPage(u.unit_id, u.run_no, input.itemId ?? null, input.after ?? null, input.limit ?? 50).map(toLiveAnswer),
    });
  }

  /** Class ends: close its `question` / `quick` activities (SDD §10.3.2). Attendance is unaffected. */
  async endClassSession(input: { courseId: string; classSessionId: string }): Promise<RpcResult<{ closed: string[] }>> {
    this.bindCourse(input.courseId);
    const t = clockNow();
    const closed: string[] = [];
    for (const u of this.store.units()) {
      if (u.kind !== 'activity' || u.phase !== 'open') continue;
      const c = actCfg(u);
      // Only question/quick end with the class; set / exam / peer may outlive it (SDD §10.3.2).
      if ((c.kind === 'question' || c.kind === 'quick') && c.class_session_id === input.classSessionId) {
        this.beginClose(u, 'session_end', t);
        closed.push(u.unit_id);
      }
    }
    if (closed.length > 0) this.push('session.ended', { class_session_id: input.classSessionId }, 'all');
    this.closeFeedback(); // feedback belongs to the class (SDD §22.18)
    this.clearPulse();
    this.clearQa(); // so does the Q&A wall (SDD §22.21)
    // Settlement runs on the alarm (see closeUnit); only the `closing` writes go out with this response.
    if (closed.length > 0) await this.processOutbox(clockNow(), new Set(closed));
    await this.scheduleAlarm();
    return ok({ closed });
  }

  async snapshot(actor: Actor): Promise<RpcResult<Snapshot>> {
    await this.ensureSeb();
    return this.buildSnapshot(actor);
  }

  private buildSnapshot(actor: Actor): RpcResult<Snapshot> {
    const staff = isStaffRole(actor.courseRole);
    const units = this.store.units().filter((u) => u.phase !== 'closed');
    const attendance = units
      .filter((u) => u.kind === 'attendance')
      .map((u): SnapshotAttendance => {
        const c = attCfg(u);
        const mine = staff ? undefined : this.store.checkin(u.unit_id, actor.userId);
        return {
          attendance_id: u.unit_id,
          phase: u.phase,
          title: c.title,
          mode: c.mode,
          opened_at: u.opened_at,
          on_time_until: c.on_time_until,
          closes_at: c.closes_at,
          code_required: c.code_required,
          ...(staff
            ? { counts: this.counts(u) }
            : {
                present: this.classCount(u),
                roster: c.roster_count,
                mine: mine ? { status: mine.status, checked_in_at: mine.checked_in_at, gps_flag: mine.gps_flag } : null,
              }),
        };
      });
    const t = clockNow();
    const activities = units
      .filter((u) => u.kind === 'activity')
      // SDD §22.32.3: a student whose time is over does not see an exam that only others may still write.
      .filter((u) => {
        if (staff) return true;
        const c = actCfg(u);
        if (c.kind !== 'exam' || (c.general_ended_at == null && c.makeup === undefined)) return true;
        // With the time counting from the start, their own paper says that their time is over (below).
        if (isPersonal(c) && this.store.submission(u.unit_id, u.run_no, `u:${actor.userId}`) !== null) return true;
        return this.access(u, c, actor.userId, t).open;
      })
      .map((u): SnapshotActivity => {
        const c = actCfg(u);
        const acc = !staff && c.kind === 'exam' ? this.access(u, c, actor.userId, t) : null;
        const withheld = acc !== null && this.paperWithheld(u, c, actor.userId, acc.open);
        const mine = withheld ? new Set<string>() : acc !== null ? this.paperItems(u, c, actor.userId) : null;
        const over = acc !== null && isPersonal(c) && !acc.open && u.phase === 'open';
        const who = respondentOf(c, actor.userId);
        // A snapshot is per viewer: staff need the respondent count, a student their own answers. Reading
        // the class's answers for either made every reconnect cost a full scan of the run.
        const myAnswers = staff || withheld || who === null ? [] : this.store.answersFor(u.unit_id, u.run_no, who.key);
        const group = groupOf(c, actor.userId);
        return {
          activity_id: u.unit_id,
          run_no: u.run_no,
          phase: over ? 'closed' : u.phase,
          ...(over ? { ended_reason: 'time_up' as const, results_pending: true as const } : {}),
          title: staff
            ? c.title
            : studentTitle(
                c.kind,
                c.title,
                c.items.map((i) => i.prompt),
                uiLocale(actor.locale),
              ),
          kind: c.kind,
          answer_mode: answerModeOf(c),
          anonymous: c.anonymous,
          allow_revise: c.allow_revise,
          revealed: c.revealed,
          opened_at: u.opened_at,
          ends_at: u.ends_at,
          ...learningState(c),
          ...(!staff && this.sebWithholds(u.unit_id, actor.userId)
            ? WITHHELD
            : { items: this.snapshotItems(u, c, actor.userId, staff, mine) }),
          ...(acc !== null
            ? {
                my_window: { state: acc.state, ends_at: acc.ends_at },
                my_ends_at: acc.ends_at,
                review: reviewOf(c),
                handed_in: this.handedIn(u, actor.userId),
                ...this.studentTime(u, c, actor.userId, acc.state),
              }
            : {}),
          ...(staff && isPersonal(c) ? { timing: 'personal' as const, duration_sec: lengthSec(c), latest_end_at: u.ends_at } : {}),
          ...(staff
            ? { answered_count: this.store.respondentCount(u.unit_id, u.run_no) }
            : {
                mine: myAnswers.map((a) => ({
                  item_id: a.item_id,
                  rev: a.rev,
                  ...(c.two_round !== undefined && parseAnswer(a.answer_json).revoted === true ? { revoted: true as const } : {}),
                })),
                ...(tellsClass(c) ? { answered_count: this.classCount(u), roster_count: c.roster_count } : {}),
                ...(answerModeOf(c) === 'group' ? { group: group ? { group_id: group.id, group_name: group.name } : null } : {}),
              }),
          ...(isPeerConfig(c) ? { peer: this.peerSnapshot(u, c, actor.userId, staff) } : {}),
        };
      });
    const feedback = staff ? this.feedback.stats() : this.feedback.view(actor.userId, clockNow());
    const qa = this.qa.view(actor.userId, staff);
    const pulse = staff ? this.pulse.stats() : this.pulse.view(actor.userId);
    return ok({ server_now: clockNow(), attendance, activities, feedback, pulse, qa });
  }

  // ── state machine ────────────────────────────────────
  /** Re-evaluate every unit (sweeper entry point; SDD §10.3.6). Adopts `unitId` from D1 if unknown here. */
  async settle(input: {
    courseId: string;
    unitId?: string;
    kind?: UnitKind;
  }): Promise<RpcResult<{ units: { unit_id: string; phase: string; hard_close_at: number }[] }>> {
    this.bindCourse(input.courseId);
    if (input.unitId !== undefined && this.store.unit(input.unitId) === null) await this.adopt(input.unitId, input.kind ?? 'attendance');
    await this.evaluate(input.unitId);
    // hard_close_at: an open activity's current idle deadline, for the sweeper to copy to D1.
    return ok({ units: this.store.units().map((u) => ({ unit_id: u.unit_id, phase: u.phase, hard_close_at: u.hard_close_at })) });
  }

  /**
   * An answer or a teacher action on an open activity: it now ends only after LIVE_IDLE_CLOSE without
   * another one (`hard_close_at` is the idle deadline, SDD §10.3.2). Only moves the deadline later; an
   * earlier alarm just re-evaluates and reschedules. D1's copy is refreshed by the sweeper (see settle).
   */
  private touchActivity(unitId: string): void {
    // One conditional update instead of a read plus a write on every answer (extendIdle keeps the
    // open-activity and only-later guards in the statement itself).
    this.store.extendIdle(unitId, clockNow() + POLICY.LIVE_IDLE_CLOSE);
  }

  /**
   * The platform retries a throwing alarm only 6 times, then drops it until something schedules a new one
   * (Cloudflare docs: Alarms). So a failure is caught here and the alarm re-armed by this object, backing off
   * like a flush retry so a persistent error can neither drop the alarm nor spin. The live sweeper cron stays
   * the last resort for an alarm lost any other way.
   */
  override async alarm(): Promise<void> {
    if (this.alarmAt !== null) writeLiveMetric(this.env, 'alarm_lag', Math.max(0, clockNow() - this.alarmAt));
    this.alarmAt = null;
    try {
      await this.evaluate();
      writeLiveMetric(this.env, 'sockets', this.ctx.getWebSockets().length);
      if (this.store.meta(ALARM_FAILURES)) this.store.deleteMeta(ALARM_FAILURES);
    } catch (e) {
      const failures = Number(this.store.meta(ALARM_FAILURES) || 0) + 1;
      this.store.setMeta(ALARM_FAILURES, String(failures));
      log('error', { msg: 'live.alarm_failed', failures, err: e instanceof Error ? e.message : String(e) });
      writeLiveMetric(this.env, 'alarm_failed', failures);
      await this.scheduleAlarm(clockNow() + backoffDelay(failures));
    }
  }

  /**
   * One state-machine turn. With `unitId` it is targeted: only that unit (and its outbox/intent) moves, at
   * queue priority above a full sweep, so one unit's close never waits on — or drags along — every other
   * unit's flush. Without it (alarm, sweeper) every unit is considered, due settling work first.
   */
  private evaluate(unitId?: string): Promise<void> {
    const label = unitId === undefined ? 'full' : 'targeted';
    return this.exclusive(
      async () => {
        const began = Date.now();
        this.roundTrips = 0;
        try {
          const t = clockNow();
          let all = this.store.units();
          if (unitId === undefined && all.length > 0 && t >= sharedPurgeAt(all)) {
            this.ctx.storage.transactionSync(() => {
              this.store.dropUnits();
            });
            all = [];
          }
          const dueCount = all.filter(
            (u) =>
              (u.phase === 'closing' && u.effective_end_at !== null && t >= u.effective_end_at + closeGrace(u)) ||
              ((u.phase === 'flushing' || u.phase === 'flush_failed') && (u.next_retry_at ?? 0) <= t),
          ).length;
          const rank = (u: UnitRow): number =>
            u.phase === 'flushing' || u.phase === 'flush_failed' ? 0 : u.phase === 'closing' ? 1 : u.phase === 'open' ? 2 : 3;
          const units = (unitId === undefined ? all : all.filter((u) => u.unit_id === unitId)).sort(
            (a, b) => rank(a) - rank(b) || a.opened_at - b.opened_at,
          );
          let yielded = false;
          for (const { unit_id: id } of units) {
            // Read here, not above the loop: an earlier unit's flush waits for the database, and this one may have got more time.
            let u: UnitRow | null = this.store.unit(id);
            if (u === null) continue;
            if (u.phase === 'open' && isExamUnit(u)) {
              await this.evaluateExam(u, t);
              u = this.store.unit(u.unit_id);
            } else if (u.phase === 'open') {
              const deadline = Math.min(u.ends_at ?? Number.POSITIVE_INFINITY, u.hard_close_at);
              if (t >= deadline) this.beginClose(u, u.ends_at !== null && u.ends_at <= u.hard_close_at ? 'timer' : 'hard_cap', deadline);
              u = this.store.unit(u.unit_id);
            }
            if (u?.phase === 'closing' && u.effective_end_at !== null && t >= u.effective_end_at + closeGrace(u)) {
              this.seal(u, dueCount);
              u = this.store.unit(u.unit_id);
            }
            // Fresh clock: a unit sealed just above with no jitter is due in this same evaluate, not the next alarm.
            if (u && (u.phase === 'flushing' || u.phase === 'flush_failed') && (u.next_retry_at ?? 0) <= clockNow()) {
              await this.flushTurn(u);
              u = this.store.unit(u.unit_id);
            }
            if (u?.phase === 'closed' && t >= purgeAt(u, Number.POSITIVE_INFINITY)) this.store.deleteUnit(u.unit_id);
            // Targeted work queued while this sweep ran: stop here; the alarm (next_retry_at is due) resumes
            // the rest, and the targeted turn runs next instead of behind every remaining unit.
            if (unitId === undefined && this.urgentQueued()) {
              yielded = true;
              break;
            }
          }
          this.pushDueStats(t, unitId);
          if (unitId === undefined) {
            this.evaluateFeedback(t);
            this.evaluatePulse(t);
            this.evaluateQa(t);
          }
          await this.processOutbox(clockNow(), unitId === undefined ? undefined : new Set([unitId]));
          if (!yielded) await this.applyPendingIntents(clockNow(), unitId);
          if (unitId === undefined) this.expireSockets(t);
          await this.scheduleAlarm();
        } finally {
          writeLiveMetric(this.env, 'evaluate', Date.now() - began, label, this.roundTrips);
        }
      },
      { priority: unitId === undefined ? 1 : 2, key: unitId === undefined ? 'eval:full' : `eval:${unitId}`, label },
    );
  }

  /**
   * Counts due on the alarm: the final ones, or after a reveal. Stored like any event, so nobody misses them. A run whose
   * counts go by the timer is only pushed here when this instance never did: it was restarted with a push waiting.
   */
  private pushDueStats(t: number, onlyUnitId?: string): void {
    for (const u of this.store.units()) {
      if (u.kind !== 'activity' || (onlyUnitId !== undefined && u.unit_id !== onlyUnitId)) continue;
      const due = this.store.meta(`stats_due:${u.unit_id}`);
      if (due === null || Number(due) > t) continue;
      const live = due === STATS_LIVE;
      if (live && (this.statsQueued.has(u.unit_id) || !takesAnswers(u))) continue;
      if (!live) this.store.deleteMeta(`stats_due:${u.unit_id}`);
      this.statsQueued.set(u.unit_id, false);
      this.pushStats(u, !live);
    }
  }

  /**
   * One student's answers to a unit as they are now, to a device that comes back (resume). To the App an answer once the discussion
   * began is the second vote, so the votes of round 1 are told apart (`firstRound`), before it learns of the discussion.
   */
  private sendOwnAnswers(ws: WebSocket, att: Attachment, u: UnitRow | null, firstRound = false): void {
    if (att.staff || u === null || u.kind !== 'activity') return;
    const c = actCfg(u);
    const who = respondentOf(c, att.uid);
    // Sets, exams and reviews say `submission.accepted` / `peer.reviewed`, which are stored.
    if (who === null || c.kind === 'set' || c.kind === 'exam' || c.kind === 'peer') return;
    const t = clockNow();
    for (const a of this.store.answersFor(u.unit_id, u.run_no, who.key)) {
      if (c.two_round !== undefined && (firstRound ? parseAnswer(a.answer_json).first === undefined : awaitsRevote(a.answer_json)))
        continue;
      const data = acceptedFrame(u.unit_id, a);
      if (this.canSee(att, `user:${att.uid}`, 'answer.accepted', data)) this.send(ws, this.frameFor(att, 'answer.accepted', 0, t, data));
    }
  }

  private pushStats(u: UnitRow, stored: boolean): void {
    const events = this.statsEvents(u);
    for (const e of events) this.push(e.type, e.data, e.audience, stored);
    const answered = (events[0]?.data as { answered_count?: number } | undefined)?.answered_count;
    if (tellsClass(actCfg(u)) && answered !== undefined) this.pushClassCount(u, answered);
  }

  /** A client that comes back to a run with answers: the counts as they are now, since those it missed were not stored; to a
   * student only how many have answered until the key shows. */
  private sendStats(ws: WebSocket, att: Attachment): void {
    const t = clockNow();
    for (const u of this.store.units()) {
      if (u.kind !== 'activity' || !takesAnswers(u) || this.store.meta(`stats_due:${u.unit_id}`) === null) continue;
      if (!att.staff && att.guestOf === undefined && tellsClass(actCfg(u))) {
        const e = this.classCountEvent(u, this.classCount(u));
        this.send(ws, this.frameFor(att, e.type, 0, t, e.data));
      }
      if (!att.staff && (!actCfg(u).revealed || this.keyLocked(u.unit_id, att.uid))) continue;
      for (const e of this.statsSeen(u, t))
        if (this.canSee(att, e.audience, e.type, e.data)) this.send(ws, this.frameFor(att, e.type, 0, t, e.data));
    }
  }

  /**
   * `statsEvents` for a class that comes back at once (a deploy): worked out once, not by reading every answer for each of them.
   * An answer or a change of the config drops it, and it is never older than a push may be.
   */
  private statsSeen(u: UnitRow, t: number): StatsEvent[] {
    const last = this.statsLast.get(u.unit_id);
    if (last?.run === u.run_no && last.config === u.config_json && t - last.at < POLICY.LIVE_STATS_THROTTLE_MS) return last.events;
    const events = this.statsEvents(u);
    this.statsLast.set(u.unit_id, { at: t, run: u.run_no, config: u.config_json, events });
    return events;
  }

  /** stats.update (SDD §10.7): staff always; students only after reveal. Peer units: `peer.progress` to staff. */
  private statsEvents(u: UnitRow): StatsEvent[] {
    if (isPeerUnit(u)) {
      // Counts only (never scores): staff screens re-read the results when this arrives.
      const reviews = this.peer.reviews(u.unit_id, u.run_no);
      const data = {
        activity_id: u.unit_id,
        run_no: u.run_no,
        reviewer_count: new Set(reviews.map((r) => r.reviewer_id)).size,
        review_count: new Set(reviews.map((r) => `${r.reviewer_id}|${r.target_key}`)).size,
      };
      return [{ type: 'peer.progress', data, audience: 'staff' }];
    }
    const c = actCfg(u);
    const head = { activity_id: u.unit_id, run_no: u.run_no };
    const stats = computeStats(c, this.store.answers(u.unit_id, u.run_no), { includeUsers: true });
    const staff = { type: 'stats.update', data: { ...head, ...stats }, audience: 'staff' as const };
    if (!c.revealed || reviewOf(c) !== 'full') return [staff];
    // The students' copy is the same computation without the respondent lists; strip them instead of
    // recomputing over every answer a second time in the same turn.
    const items = stats.items.map(({ answered_user_ids: _u, answered_group_ids: _g, ...item }) => item);
    const { answered_count, roster_count } = stats;
    return [staff, { type: 'stats.update', data: { ...head, items, answered_count, roster_count, audience: 'students' }, audience: 'all' }];
  }

  /**
   * The `flushing` status write, as the lead statement of the first flush batch instead of an outbox turn of
   * its own: same D1 observability (closing → flushing → closed), one round trip fewer. Only the first batch
   * carries it (first step, cursor 0); a retry of that batch re-carries it and writes 0 rows if it already
   * landed, and a unit resumed mid-flush already has the status in D1. Verify accepts `closing` too, so a
   * batch that somehow skipped it could still close the unit.
   */
  private flushingLead(a: UnitAdapter, u: UnitRow, db: Database, t: number): Stmt[] {
    return u.flush_step === a.steps[0] && u.flush_cursor === 0 ? [a.statusStmt(db, u.unit_id, 'flushing', ['open', 'closing'], {}, t)] : [];
  }

  /**
   * Every remaining flush row as chunk statements, when they fit the combined cap — then they and verify go
   * in one runBatch. That is safe because runBatch runs its statements in order in one transaction: verify's
   * count/rev-sum subqueries see the upserts ahead of it, the step order is the foreign-key order, and the
   * per-row rev guards are the same statements as the chunked path. Null when too much remains (the caller
   * flushes one bounded batch and loops). Row counts come from the rows themselves, not the sealed totals:
   * a peer unit's totals do not count its target rows.
   */
  private combinedFlush(a: UnitAdapter, u: UnitRow, db: Database, t: number): { stmts: Stmt[]; rows: number } | null {
    const start = a.steps.indexOf(u.flush_step ?? '');
    if (start < 0) return null;
    let budget = POLICY.LIVE_FLUSH_COMBINED_MAX_ROWS;
    const stmts: Stmt[] = [...this.flushingLead(a, u, db, t)];
    let rows = 0;
    let chunks = 0;
    for (let i = start; i < a.steps.length; i++) {
      const step = a.steps[i] as string;
      const stepRows = a.rows(this.store, u, step, i === start ? u.flush_cursor : 0, budget + 1);
      if (stepRows.length > budget) return null;
      budget -= stepRows.length;
      rows += stepRows.length;
      for (const chunk of chunkRows(stepRows)) {
        // Byte-heavy rows can split past the chunk budget even under the row cap; stay chunked then.
        if (++chunks > POLICY.LIVE_FLUSH_CHUNKS_PER_EVALUATE) return null;
        stmts.push(a.chunkStmt(db, u, step, chunk));
      }
    }
    return { stmts, rows };
  }

  /**
   * Verify, optionally behind the combined flush statements in the same batch. A verify that writes 0 rows
   * still commits those upserts (as the separate turns did) and lands in the same mismatch path: restart
   * from the first step and let the backoff retry re-run the idempotent flush. Live settings wait for it
   * (updateActivityLive): it writes those of `u`, which the caller has just read.
   */
  private async verifyFlush(a: UnitAdapter, u: UnitRow, lead: readonly Stmt[], leadRows: number): Promise<void> {
    let done!: () => void;
    this.verifying.set(u.unit_id, new Promise<void>((resolve) => (done = resolve)));
    try {
      await this.writeVerify(a, u, lead, leadRows);
    } finally {
      this.verifying.delete(u.unit_id);
      done();
    }
  }

  private async writeVerify(a: UnitAdapter, u: UnitRow, lead: readonly Stmt[], leadRows: number): Promise<void> {
    const t = clockNow();
    const db = this.db;
    const began = Date.now();
    const results = await this.batch(db, [...lead, ...a.verifyStmts(db, u, this.courseId(), t)]);
    if (leadRows > 0) writeLiveMetric(this.env, 'flush', Date.now() - began, u.kind, leadRows);
    if (writtenRows(results[lead.length]) === 1) {
      await this.markVerified(u.unit_id, t);
      return;
    }
    const row = await a.d1Status(db, u.unit_id);
    this.roundTrips++;
    if (row?.status === 'closed' && row.flushed_at !== null) {
      // verified earlier; the DO restarted before recording it
      await this.markVerified(u.unit_id, t);
      return;
    }
    log('error', { msg: 'live.flushMismatch', unit: u.unit_id, sealed_count: u.sealed_count, d1_status: row?.status ?? null });
    this.store.patchUnit(u.unit_id, { flush_step: a.steps[0] ?? 'verify', flush_cursor: 0 });
    throw new Error('flush verification mismatch');
  }

  /**
   * Flush one sealed unit as far as one evaluate may: bounded batches back to back — each its own runBatch
   * with the cursor persisted after it, so a crash resumes mid-flush exactly as before — until verify,
   * instead of one step per alarm turn. The time/chunk budgets bound how long a huge unit can hold the
   * evaluate chain; past them next_retry_at stays due and the alarm resumes the loop.
   */
  private async flushTurn(first: UnitRow): Promise<void> {
    const a = adapterOf(first);
    let u = first;
    const deadline = Date.now() + POLICY.LIVE_FLUSH_TURN_BUDGET_MS;
    let chunksUsed = 0;
    try {
      for (;;) {
        const step = u.flush_step ?? 'verify';
        if (step === 'verify') {
          await this.verifyFlush(a, u, [], 0);
          return;
        }
        const db = this.db;
        const combined = this.combinedFlush(a, u, db, clockNow());
        if (combined !== null) {
          await this.verifyFlush(a, u, combined.stmts, combined.rows);
          return;
        }
        const maxRows = POLICY.LIVE_FLUSH_CHUNK_ROWS * POLICY.LIVE_FLUSH_CHUNKS_PER_TURN;
        const rows = a.rows(this.store, u, step, u.flush_cursor, maxRows + 1);
        const chunks = chunkRows(rows.slice(0, maxRows)).slice(0, POLICY.LIVE_FLUSH_CHUNKS_PER_TURN);
        const processed = chunks.flat();
        const lead = this.flushingLead(a, u, db, clockNow());
        if (lead.length > 0 || processed.length > 0) {
          const began = Date.now();
          await this.batch(db, [...lead, ...chunks.map((c) => a.chunkStmt(db, u, step, c))]);
          if (processed.length > 0) writeLiveMetric(this.env, 'flush', Date.now() - began, u.kind, processed.length);
        }
        const last = processed.at(-1);
        const more = rows.length > processed.length;
        // Each step restarts its own cursor; lseq is shared and monotonic, so 0 is always safe.
        const nextStep = more ? step : (a.steps[a.steps.indexOf(step) + 1] ?? 'verify');
        this.store.patchUnit(u.unit_id, {
          flush_cursor: more ? (last?.lseq ?? u.flush_cursor) : 0,
          flush_step: nextStep,
          flush_attempts: 0,
          next_retry_at: clockNow(),
        });
        chunksUsed += chunks.length;
        const fresh = this.store.unit(u.unit_id);
        if (fresh === null) return;
        u = fresh;
        // Cursor persisted above and next_retry_at is due: yield to targeted work, the alarm resumes here.
        if (this.urgentQueued()) return;
        if (chunksUsed >= POLICY.LIVE_FLUSH_CHUNKS_PER_EVALUATE || Date.now() >= deadline) return;
      }
    } catch (e) {
      const t = clockNow();
      const attempts = u.flush_attempts + 1;
      this.store.patchUnit(u.unit_id, { flush_attempts: attempts, next_retry_at: t + backoffDelay(attempts) });
      log('warn', { msg: 'live.flush_retry', unit: u.unit_id, attempts, err: e instanceof Error ? e.message : String(e) });
      const cur = this.store.unit(u.unit_id);
      if (cur?.phase === 'flushing' && cur.sealed_at !== null && t - cur.sealed_at > POLICY.LIVE_FLUSH_FAILED_AFTER) {
        this.ctx.storage.transactionSync(() => {
          this.store.patchUnit(u.unit_id, { phase: 'flush_failed', phase_changed_at: t });
          this.store.enqueueOutbox(u.unit_id, u.kind, 'flush_failed', ['closing', 'flushing'], {}, t);
        });
        log('error', { msg: 'live.flush_failed', unit: u.unit_id, attempts });
        writeLiveMetric(this.env, 'flush_failed', attempts, u.kind);
        this.push(`${a.events}.settle_delayed`, { [`${a.events}_id`]: u.unit_id, attempts }, 'staff');
      }
    }
  }

  /** Read again: the row may have changed while the verify ran (its live settings have not, see updateActivityLive). */
  private async markVerified(unitId: string, t: number): Promise<void> {
    const u = this.store.unit(unitId);
    if (u !== null) await this.markClosed(u, t);
  }

  private async markClosed(u: UnitRow, t: number): Promise<void> {
    this.ctx.storage.transactionSync(() => {
      this.store.patchUnit(u.unit_id, {
        phase: 'closed',
        flush_step: null,
        next_retry_at: null,
        purge_after: t + POLICY.LIVE_PURGE_AFTER,
        phase_changed_at: t,
      });
      // `closed` was written by the verify statement; pending transitions are moot now.
      for (const o of this.store.outbox()) if (o.unit_id === u.unit_id) this.store.deleteOutbox(o.id);
    });
    // Attendance results are staff-only (SDD §9.4).
    if (u.kind === 'attendance') this.push(`${adapterOf(u).events}.settled`, adapterOf(u).settledData(u), 'staff');
    else this.pushTo(`${adapterOf(u).events}.settled`, { ...adapterOf(u).settledData(u), ...this.settledView(u) }, this.makeupUsers(u));
    const closeToSettledMs = u.effective_end_at === null ? null : t - u.effective_end_at;
    if (closeToSettledMs !== null) writeLiveMetric(this.env, 'close_settled', closeToSettledMs, u.kind, u.sealed_count ?? 0);
    log('info', {
      msg: 'live.settled',
      unit: u.unit_id,
      kind: u.kind,
      reason: u.close_reason,
      close_to_settled_ms: closeToSettledMs,
      seal_to_settled_ms: u.sealed_at === null ? null : t - u.sealed_at,
      sealed_count: u.sealed_count,
    });
    // A delete/reset asked for while settling applies now, behind the verify that just landed.
    const intent = this.intentOf(u.unit_id);
    if (intent !== null) await this.applyIntent(u.unit_id, intent, t);
  }

  /**
   * What a student's page shows once an activity settled, in the event itself: whether the key is out and, if it is,
   * the items with it and the class's final counts (one read of the run's answers, for the whole class). Students
   * keep the question they were looking at instead of every one of them re-reading it over REST at once.
   * Exams and peer reviews carry nothing more: a paper's results and a review's outcome stay on REST.
   */
  private settledView(u: UnitRow): Record<string, unknown> {
    const c = actCfg(u);
    if (c.kind === 'exam' || c.kind === 'peer') return {};
    if (!c.revealed) return { revealed: false };
    const { items, answered_count, roster_count } = computeStats(c, this.store.answers(u.unit_id, u.run_no), { includeUsers: false });
    return {
      revealed: true,
      items: publicItems(c, true),
      stats: { activity_id: u.unit_id, run_no: u.run_no, items, answered_count, roster_count, audience: 'students' },
    };
  }

  /**
   * Status write-back: every due row in ONE batched round trip (the statements are rank-guarded, so a row
   * D1 has already passed writes 0 and is dropped after one status read). A batch failure is all-or-nothing,
   * so it falls back to one row at a time — one bad row then defers alone instead of blocking the rest.
   * Safe to call outside the evaluate queue (closeUnit/teardown): the guards make a concurrent evaluate's
   * copy of the same row write 0 and drop, never move D1 backwards.
   */
  private async processOutbox(t: number, only?: ReadonlySet<string>): Promise<void> {
    const due = this.store.outbox().filter((o) => o.next_at <= t && (only === undefined || only.has(o.unit_id)));
    if (due.length === 0) return;
    const db = this.db;
    const stmtOf = (o: (typeof due)[number]) =>
      ADAPTERS[o.kind].statusStmt(
        db,
        o.unit_id,
        o.target,
        JSON.parse(o.allowed_from) as string[],
        JSON.parse(o.fields_json) as Record<string, unknown>,
        t,
      );
    let results: unknown[];
    try {
      results = await this.batch(db, due.map(stmtOf));
    } catch (e) {
      if (due.length === 1) {
        const o = due[0] as (typeof due)[number];
        this.deferOutbox(o, t, e);
        return;
      }
      for (const o of due) await this.processOutboxRow(o, t);
      return;
    }
    const zeros: typeof due = [];
    due.forEach((o, i) => {
      if (writtenRows(results[i]) === 1) this.store.deleteOutbox(o.id);
      else zeros.push(o);
    });
    if (zeros.length === 0) return;
    try {
      const [only] = zeros;
      const rows =
        zeros.length === 1 && only !== undefined
          ? [await ADAPTERS[only.kind].d1Status(db, only.unit_id)]
          : (
              await this.batch(
                db,
                zeros.map((o) =>
                  o.kind === 'activity'
                    ? db
                        .select({ status: activities.status, flushed_at: activities.flushedAt })
                        .from(activities)
                        .where(eq(activities.id, o.unit_id))
                        .limit(1)
                    : db
                        .select({ status: attendanceSessions.status, flushed_at: attendanceSessions.flushedAt })
                        .from(attendanceSessions)
                        .where(eq(attendanceSessions.id, o.unit_id))
                        .limit(1),
                ),
              )
            ).map((r) => (r as { status: string; flushed_at: number | null }[])[0] ?? null);
      this.roundTrips += 1;
      zeros.forEach((o, i) => {
        const row = rows[i] ?? null;
        if (row === null || statusRank(row.status) >= statusRank(o.target)) this.store.deleteOutbox(o.id);
        else this.deferOutbox(o, t, new Error(`d1 status ${row.status} not in ${o.allowed_from}`));
      });
    } catch (e) {
      for (const o of zeros) this.deferOutbox(o, t, e);
    }
  }

  /** One outbox row on its own (the batch-failure fallback). */
  private async processOutboxRow(o: ReturnType<Store['outbox']>[number], t: number): Promise<void> {
    const a = ADAPTERS[o.kind];
    try {
      const db = this.db;
      this.roundTrips++;
      const res = await a.statusStmt(
        db,
        o.unit_id,
        o.target,
        JSON.parse(o.allowed_from) as string[],
        JSON.parse(o.fields_json) as Record<string, unknown>,
        t,
      );
      if (writtenRows(res) === 1) {
        this.store.deleteOutbox(o.id);
        return;
      }
      const row = await a.d1Status(db, o.unit_id);
      this.roundTrips++;
      if (row === null || statusRank(row.status) >= statusRank(o.target)) {
        this.store.deleteOutbox(o.id);
        return;
      }
      throw new Error(`d1 status ${row.status} not in ${o.allowed_from}`);
    } catch (e) {
      this.deferOutbox(o, t, e);
    }
  }

  private deferOutbox(o: ReturnType<Store['outbox']>[number], t: number, e: unknown): void {
    const attempts = o.attempts + 1;
    this.store.deferOutbox(o.id, attempts, t + backoffDelay(attempts));
    log('warn', {
      msg: 'live.outbox_retry',
      unit: o.unit_id,
      target: o.target,
      attempts,
      err: e instanceof Error ? e.message : String(e),
    });
  }

  /** D1 says the unit is live but this DO has no local copy (storage loss): adopt it so it can converge. */
  private async adopt(unitId: string, kind: UnitKind): Promise<UnitRow | null> {
    const unit = kind === 'attendance' ? await this.adoptAttendance(unitId) : await this.adoptActivity(unitId);
    if (unit === null) return null;
    this.store.insertUnit(unit);
    log('error', { msg: 'live.orphanUnit', unit: unitId, kind });
    return unit;
  }

  private async adoptAttendance(unitId: string): Promise<UnitRow | null> {
    const [row] = await this.db
      .select({
        status: attendanceSessions.status,
        title: attendanceSessions.title,
        mode: attendanceSessions.mode,
        opened_at: attendanceSessions.openedAt,
        closes_at: attendanceSessions.closesAt,
        on_time_min: attendanceSessions.onTimeMin,
        record_late: attendanceSessions.recordLate,
        code_required: attendanceSessions.codeRequired,
        center_lat: attendanceSessions.centerLat,
        center_lng: attendanceSessions.centerLng,
        center_accuracy_m: attendanceSessions.centerAccuracyM,
        radius_m: attendanceSessions.radiusM,
        close_reason: attendanceSessions.closeReason,
      })
      .from(attendanceSessions)
      .where(and(eq(attendanceSessions.id, unitId), eq(attendanceSessions.courseId, this.courseId())))
      .limit(1);
    if (row === undefined || !LIVE_KINDS.includes(row.status) || row.opened_at === null) return null;
    const t = clockNow();
    const closesAt = row.closes_at ?? t;
    const config: AttendanceConfig = {
      course_id: this.courseId(),
      title: row.title,
      mode: row.mode as AttendanceConfig['mode'],
      on_time_until: onTimeEnd(row.opened_at + row.on_time_min * 60_000, closesAt, row.record_late),
      closes_at: closesAt,
      record_late: row.record_late,
      code_required: row.code_required,
      center:
        row.center_lat !== null && row.center_lng !== null
          ? { lat: row.center_lat, lng: row.center_lng, accuracy_m: row.center_accuracy_m ?? 0 }
          : null,
      radius_m: row.radius_m,
      roster_count: 0,
    };
    return {
      ...this.blankUnit(unitId, 'attendance', t),
      phase: row.status === 'open' ? 'open' : 'closing',
      opened_at: row.opened_at,
      ends_at: closesAt,
      hard_close_at: row.opened_at + POLICY.ATT_WINDOW_MAX_MIN * 60_000,
      effective_end_at: row.status === 'open' ? null : Math.min(t, closesAt),
      close_reason: row.status === 'open' ? null : (row.close_reason ?? 'hard_cap'),
      config_json: JSON.stringify(config),
    };
  }

  private async adoptActivity(unitId: string): Promise<UnitRow | null> {
    const db = this.db;
    const [a, items, options, snap] = await runBatch(db, [
      db
        .select({
          status: activities.status,
          title: activities.title,
          kind: activities.kind,
          settings_json: activities.settingsJson,
          answer_mode: activities.answerMode,
          anonymous: activities.anonymous,
          allow_revise: activities.allowRevise,
          revealed: activities.revealed,
          show_names: activities.showNames,
          duration_sec: activities.durationSec,
          class_session_id: activities.classSessionId,
          opened_at: activities.openedAt,
          ends_at: activities.endsAt,
          hard_close_at: activities.hardCloseAt,
          close_reason: activities.closeReason,
          run_no: activities.runNo,
          general_ended_at: activities.generalEndedAt,
          makeup_base_json: activities.makeupBaseJson,
        })
        .from(activities)
        .where(and(eq(activities.id, unitId), eq(activities.courseId, this.courseId()))),
      db
        .select({
          id: activityItems.id,
          type: itemType,
          spec_json: activityItems.specJson,
          prompt: activityItems.prompt,
          max_chars: activityItems.maxChars,
          require_image: activityItems.requireImage,
          allow_other: activityItems.allowOther,
          media_file_id: activityItems.mediaFileId,
          points: activityItems.points,
          correct_text: activityItems.correctText,
          draw_group: activityItems.drawGroup,
          section: activityItems.section,
        })
        .from(activityItems)
        .where(eq(activityItems.activityId, unitId))
        .orderBy(asc(activityItems.sort), asc(activityItems.id)),
      db
        .select({
          id: itemOptions.id,
          item_id: itemOptions.itemId,
          label: itemOptions.label,
          is_correct: itemOptions.isCorrect,
          media_file_id: itemOptions.mediaFileId,
        })
        .from(itemOptions)
        .innerJoin(activityItems, eq(activityItems.id, itemOptions.itemId))
        .where(eq(activityItems.activityId, unitId))
        .orderBy(asc(itemOptions.sort), asc(itemOptions.id)),
      // D-14 snapshot of the current run (empty for individual activities).
      db
        .select({
          group_id: activityGroupSnapshots.groupId,
          group_name: activityGroupSnapshots.groupName,
          user_id: activityGroupSnapshots.userId,
        })
        .from(activityGroupSnapshots)
        .innerJoin(
          activities,
          and(eq(activities.id, activityGroupSnapshots.activityId), eq(activities.runNo, activityGroupSnapshots.runNo)),
        )
        .where(eq(activityGroupSnapshots.activityId, unitId))
        .orderBy(asc(activityGroupSnapshots.groupId), asc(activityGroupSnapshots.userId)),
    ]);
    const [row] = a;
    if (row === undefined || !LIVE_KINDS.includes(row.status) || row.opened_at === null || row.hard_close_at === null) return null;
    const groups = new Map<string, LiveGroup>();
    for (const m of snap) {
      const g = groups.get(m.group_id) ?? { id: m.group_id, name: m.group_name, user_ids: [] };
      g.user_ids.push(m.user_id);
      groups.set(m.group_id, g);
    }
    const group = row.answer_mode === 'group';
    const peer = row.kind === 'peer';
    const config: ActivityConfig = {
      course_id: this.courseId(),
      title: row.title,
      kind: row.kind,
      ...(row.kind === 'exam' ? { exam: examSettingsOf(row.settings_json) } : {}),
      answer_mode: group ? 'group' : 'individual',
      ...(group || peer ? { groups: [...groups.values()] } : {}),
      ...(peer ? { peer: await loadPeerConfig(this.d1, unitId) } : {}),
      anonymous: row.anonymous,
      allow_revise: row.kind !== 'exam' && row.allow_revise,
      revealed: row.revealed,
      show_names: row.show_names,
      duration_sec: row.duration_sec,
      ...(addedSecOf(row.settings_json) > 0 ? { added_sec: addedSecOf(row.settings_json) } : {}),
      class_session_id: row.class_session_id,
      roster_count: group ? groups.size : 0,
      ...((await collectsConfidence(this.db, unitId)) ? { confidence: true } : {}),
      ...((await asksReason(this.db, unitId)) ? { reason: true } : {}),
      ...(row.kind === 'exam' && row.general_ended_at !== null
        ? { general_ended_at: row.general_ended_at, general_end_reason: 'timer', general_end_synced: true }
        : {}),
      ...(row.makeup_base_json !== null ? { makeup: JSON.parse(row.makeup_base_json) as { user_ids: string[] } } : {}),
      items: items.map(({ spec_json, ...i }) => ({
        ...i,
        ...specFields(i.type, spec_json),
        options: options
          .filter((o) => o.item_id === i.id)
          .map((o) => ({ id: o.id, label: o.label, is_correct: o.is_correct, media_file_id: o.media_file_id })),
      })),
    };
    if (row.kind === 'exam') this.store.replaceExamWindows(unitId, await this.readExamWindows(unitId, row.run_no));
    await this.loadSeb(unitId);
    const t = clockNow();
    return {
      ...this.blankUnit(unitId, 'activity', t),
      run_no: row.run_no,
      phase: row.status === 'open' ? 'open' : 'closing',
      opened_at: row.opened_at,
      ends_at: row.ends_at,
      hard_close_at: row.hard_close_at,
      effective_end_at: row.status === 'open' ? null : Math.min(t, row.ends_at ?? t),
      close_reason: row.status === 'open' ? null : (row.close_reason ?? 'hard_cap'),
      config_json: JSON.stringify(config),
    };
  }

  /** Arms the alarm for the earliest due work; `notBefore` is a failed alarm's backoff retry time, armed as-is. */
  private async scheduleAlarm(notBefore = 0): Promise<void> {
    const t = clockNow();
    const candidates: number[] = [];
    const units = this.store.units();
    const shared = sharedPurgeAt(units);
    for (const u of units) {
      if (u.phase === 'open' && isExamUnit(u)) {
        candidates.push(this.examDeadline(u, actCfg(u), t).at);
        const collect = this.store.meta(collectKey(u.unit_id));
        if (collect !== null) candidates.push(Number(collect));
      } else if (u.phase === 'open') {
        candidates.push(Math.min(u.ends_at ?? Number.POSITIVE_INFINITY, u.hard_close_at));
      } else if (u.phase === 'closing' && u.effective_end_at !== null) candidates.push(u.effective_end_at + closeGrace(u));
      else if ((u.phase === 'flushing' || u.phase === 'flush_failed') && u.next_retry_at !== null) candidates.push(u.next_retry_at);
      else if (u.phase === 'closed') candidates.push(purgeAt(u, shared));
      const due = this.store.meta(`stats_due:${u.unit_id}`);
      if (due !== null && due !== '') candidates.push(Number(due));
    }
    for (const o of this.store.outbox()) candidates.push(o.next_at);
    // An intent whose unit is still settling is applied at markClosed; its own next_at must not arm an
    // immediate alarm that re-evaluates, skips it, and re-arms — the unit's grace/flush candidates cover it.
    for (const { unitId, intent } of this.pendingIntents()) {
      const u = this.store.unit(unitId);
      if (u === null || u.phase === 'closed') candidates.push(intent.next_at);
    }
    const fb = this.feedback.state();
    if (fb !== null) {
      candidates.push(fb.touched_at + POLICY.LIVE_IDLE_CLOSE);
      if (fb.due_at !== null) candidates.push(fb.due_at);
      const expiry = this.feedback.nextExpiry();
      if (expiry !== null) candidates.push(expiry);
    }
    const pulse = this.pulse.running();
    if (pulse !== null) {
      candidates.push(pulse.ends_at + POLICY.LIVE_SUBMIT_GRACE_MS);
      if (pulse.due_at !== null) candidates.push(pulse.due_at);
    }
    const qa = this.qa.state();
    if (qa !== null) {
      candidates.push(qa.touched_at + POLICY.LIVE_IDLE_CLOSE);
      if (qa.due_at !== null) candidates.push(qa.due_at);
    }
    const sockExpiry = this.socketExpiry();
    if (sockExpiry !== null) candidates.push(sockExpiry);
    // A backoff retry is armed at `notBefore` whatever the candidates say: a later candidate (a closed
    // unit's purge) must not push the retry out to it, an earlier or past one must not pull it in and spin,
    // and no candidate at all must not drop it — the failed evaluate may have left work (the outbox,
    // intents) that only the retry re-runs, and the failure count only clears on a successful alarm.
    if (notBefore > 0) {
      const retryAt = Math.max(notBefore, t);
      this.alarmAt = retryAt;
      await this.ctx.storage.setAlarm(retryAt);
      return;
    }
    const next = Math.min(...candidates.filter((c) => Number.isFinite(c)));
    if (!Number.isFinite(next)) {
      // No work due: clear any alarm still armed, including one this instance did not set (`alarmAt` is
      // memory only and null after a wake, while storage may still hold an alarm from before it).
      this.alarmAt = null;
      if ((await this.ctx.storage.getAlarm()) !== null) await this.ctx.storage.deleteAlarm();
      return;
    }
    const desired = Math.max(next, t);
    // Only ever move the alarm earlier: an alarm already armed at or before `desired` fires first and its
    // evaluate re-derives the next one, so re-setting it later would be a wasted storage write on every
    // answer/open/close. After hibernation `alarmAt` is null in memory even when storage still holds an
    // earlier alarm (such as a backoff retry), so check storage whenever `alarmAt` is null OR `<= desired`.
    if (this.alarmAt === null || this.alarmAt <= desired) {
      const armed = await this.ctx.storage.getAlarm();
      if (armed !== null && armed <= desired) {
        this.alarmAt = armed;
        return;
      }
    }
    this.alarmAt = desired;
    await this.ctx.storage.setAlarm(desired);
  }

  // ── per-student draws and individual windows (T-EXAM-13/14; SDD §22.32) ──
  /** `startedAt`: when the student opened their paper (null = not yet); only the time from the start depends on it. */
  private examTiming(u: UnitRow, c: ActivityConfig, t: number, startedAt: number | null): ExamTiming {
    const timing: ExamTiming = {
      phase: u.phase,
      now: t,
      endsAt: u.ends_at,
      effectiveEndAt: u.effective_end_at,
      closeReason: u.close_reason,
      generalEndedAt: c.general_ended_at ?? null,
      generalEndReason: c.general_end_reason ?? null,
      makeup: c.makeup !== undefined,
    };
    if (!isPersonal(c)) return timing;
    const length = lengthSec(c);
    return {
      ...timing,
      // Closing: the exam ended for everybody at that moment.
      generalEndedAt: timing.generalEndedAt ?? (u.phase === 'open' ? null : u.effective_end_at),
      own: { started_at: startedAt, duration_ms: length === null ? null : length * 1000 },
    };
  }

  /** When the student opened their paper; read only where the time depends on it. */
  private startedAt(u: UnitRow, c: ActivityConfig, userId: string): number | null {
    return isPersonal(c) ? (this.store.submission(u.unit_id, u.run_no, `u:${userId}`)?.started_at ?? null) : null;
  }

  /** The student's own deadline, also once it has passed. */
  private deadlineOf(u: UnitRow, c: ActivityConfig, userId: string, t: number): number | null {
    return studentDeadline(this.examTiming(u, c, t, this.startedAt(u, c, userId)), this.personal(u, c, userId));
  }

  /** Every window of the run as the policy sees it, by student (one read instead of one per student). */
  private personalWindows(u: UnitRow, c: ActivityConfig): Map<string, PersonalWindow> {
    return new Map(
      this.store
        .examWindows(u.unit_id, u.run_no)
        .filter((w) => c.makeup === undefined || c.makeup.user_ids.includes(w.user_id))
        .map((w) => [
          w.user_id,
          { extra_ms: extraMsOf(w, c.duration_sec), makeup_starts_at: w.makeup_starts_at, makeup_ends_at: w.makeup_ends_at },
        ]),
    );
  }

  /** The class end with the largest extension on it, and the grace: before that no idle cap closes the exam (0 = no class end). */
  private classEndWithExtras(u: UnitRow, c: ActivityConfig): number {
    if (u.ends_at === null) return 0;
    const extras = [...this.personalWindows(u, c).values()].map((w) => w.extra_ms ?? 0);
    return u.ends_at + Math.max(0, ...extras) + POLICY.LIVE_SUBMIT_GRACE_MS;
  }

  /** The latest deadline still ahead of a student who is writing (papers in progress only); null = nobody has one. */
  private latestRunning(u: UnitRow, c: ActivityConfig, t: number): number | null {
    const windows = this.personalWindows(u, c);
    const ends = this.store
      .papersInProgress(u.unit_id, u.run_no)
      .map((p) => studentDeadline(this.examTiming(u, c, t, p.started_at), windows.get(p.user_id) ?? null))
      .filter((e): e is number => e !== null && e + POLICY.LIVE_SUBMIT_GRACE_MS > t);
    return ends.length === 0 ? null : Math.max(...ends);
  }

  /** The student's window in this run (a make-up reopen only counts the students whose rows it holds). */
  private personal(u: UnitRow, c: ActivityConfig, userId: string): PersonalWindow | null {
    if (c.makeup !== undefined && !c.makeup.user_ids.includes(userId)) return null;
    const w = this.ctx.storage.sql
      .exec<ExamWindowRow>(
        `SELECT * FROM live_exam_windows WHERE activity_id = ? AND run_no = ? AND user_id = ?`,
        u.unit_id,
        u.run_no,
        userId,
      )
      .toArray()[0];
    if (w === undefined) return null;
    return { extra_ms: extraMsOf(w, c.duration_sec), makeup_starts_at: w.makeup_starts_at, makeup_ends_at: w.makeup_ends_at };
  }

  /** openFor(X, t) — the one judgement (policies/exam.ts examAccess) with this unit's state. */
  private access(u: UnitRow, c: ActivityConfig, userId: string, t: number) {
    return examAccess(this.examTiming(u, c, t, this.startedAt(u, c, userId)), this.personal(u, c, userId));
  }

  private assignedOf(sub: SubmissionRow | null): string[] | null {
    return sub?.assigned_json != null ? (JSON.parse(sub.assigned_json) as string[]) : null;
  }

  /** The exam items live data may show a student: none before their paper of this run starts, then their own (null = all). */
  private paperItems(u: UnitRow, c: ActivityConfig, uid: string): Set<string> | null {
    const sub = this.store.submission(u.unit_id, u.run_no, `u:${uid}`);
    if (sub === null) return new Set();
    const assigned = this.assignedOf(sub);
    return assigned === null && (c.exam?.draw_groups.length ?? 0) === 0 ? null : new Set(assigned ?? []);
  }

  /** The student's drawn paper as JSON (null when the exam has no draw groups: every item). */
  private drawFor(u: UnitRow, c: ActivityConfig, userId: string): string | null {
    const groups = c.exam?.draw_groups ?? [];
    if (groups.length === 0) return null;
    return JSON.stringify(drawItems(c.items, groups, u.unit_id, u.run_no, userId));
  }

  /**
   * The latest individual deadline of students who may still write, if the class period ends (ended) at `classEnd`:
   * extensions run from it, make-ups that have started run to their end. Papers handed in do not count. Null = nobody.
   */
  private latestPersonalEnd(u: UnitRow, c: ActivityConfig, classEnd: number, t: number): number | null {
    let latest: number | null = null;
    for (const w of this.store.examWindows(u.unit_id, u.run_no)) {
      if (c.makeup !== undefined && !c.makeup.user_ids.includes(w.user_id)) continue;
      const sub = this.store.submission(u.unit_id, u.run_no, `u:${w.user_id}`);
      if (sub !== null && sub.status !== 'in_progress') continue;
      if (isPersonal(c)) {
        const own = { extra_ms: extraMsOf(w, c.duration_sec), makeup_starts_at: w.makeup_starts_at, makeup_ends_at: w.makeup_ends_at };
        const timing = { ...this.examTiming(u, c, t, sub?.started_at ?? null), generalEndedAt: c.makeup === undefined ? classEnd : null };
        const last = lastMoment(timing, own);
        if (last != null) latest = latest === null ? last : Math.max(latest, last);
        continue;
      }
      const extra = extraMsOf(w, c.duration_sec);
      const ends: number[] = [];
      if (c.makeup === undefined && extra !== null) ends.push(classEnd + extra);
      if (w.makeup_starts_at !== null && w.makeup_ends_at !== null && w.makeup_starts_at <= t) ends.push(w.makeup_ends_at);
      for (const e of ends) latest = latest === null ? e : Math.max(latest, e);
    }
    return latest;
  }

  /** When an open exam must act next: the class deadline, or (class over / make-up) the last individual deadline. */
  private examDeadline(u: UnitRow, c: ActivityConfig, t: number): { kind: 'class' | 'personal'; at: number } {
    if (c.makeup !== undefined) return { kind: 'personal', at: this.latestPersonalEnd(u, c, 0, t) ?? t };
    // SDD §22.94: a class end is never cut short by the idle cap.
    if (c.general_ended_at == null && isPersonal(c)) return { kind: 'class', at: u.ends_at ?? u.hard_close_at };
    if (c.general_ended_at == null) return { kind: 'class', at: Math.min(u.ends_at ?? Number.POSITIVE_INFINITY, u.hard_close_at) };
    return { kind: 'personal', at: this.latestPersonalEnd(u, c, c.general_ended_at, t) ?? t };
  }

  /**
   * Alarm work of an open exam (SDD §22.32.3): at the class deadline, students with a window keep writing (the class
   * period ends, the unit stays open); once the last individual deadline passes — or nobody can write any more —
   * the unit closes with the class period's reason.
   */
  private async evaluateExam(first: UnitRow, t: number): Promise<void> {
    // Read again after each wait: time added or a window changed meanwhile decides, not what the turn began with.
    const again = (): UnitRow | null => {
      const now = this.store.unit(first.unit_id);
      return now?.phase === 'open' && now.run_no === first.run_no ? now : null;
    };
    let u: UnitRow | null = first;
    let c = actCfg(u);
    if (c.general_ended_at != null && c.general_end_synced === false) {
      await this.syncGeneralEnd(u.unit_id);
      u = again();
      if (u === null) return;
      c = actCfg(u);
    }
    if (isPersonal(c)) {
      await this.collectDue(u, c, t);
      u = again();
      if (u === null) return;
      c = actCfg(u);
    }
    const d = this.examDeadline(u, c, t);
    if (t < d.at) return;
    if (d.kind === 'class') {
      if (isPersonal(c) && u.ends_at === null) {
        // The cap for a forgotten exam waits for whoever is still writing (the sweeper copies it to Postgres).
        const running = this.latestRunning(u, c, t);
        if (running !== null) {
          this.store.patchUnit(u.unit_id, { hard_close_at: running + POLICY.LIVE_SUBMIT_GRACE_MS });
          return;
        }
      }
      const reason = u.ends_at !== null && (isPersonal(c) || u.ends_at <= u.hard_close_at) ? 'timer' : 'hard_cap';
      const latest = this.latestPersonalEnd(u, c, d.at, t);
      if (latest !== null && latest > d.at && latest + POLICY.LIVE_SUBMIT_GRACE_MS > t)
        await this.endClassPeriod(u, c, d.at, reason, latest);
      else this.beginClose(u, reason, d.at);
      return;
    }
    const reason = (c.general_end_reason ?? 'timer') as CloseReason;
    this.beginClose(u, c.makeup !== undefined ? 'timer' : reason, Math.min(d.at, t));
  }

  /** The class period ends at `at`; students with a window go on until `latest` (SDD §22.32.3). */
  private async endClassPeriod(u: UnitRow, c: ActivityConfig, at: number, reason: string, latest: number): Promise<void> {
    const next: ActivityConfig = { ...c, general_ended_at: at, general_end_reason: reason, general_end_synced: false };
    const hard = Math.max(u.hard_close_at, latest + POLICY.LIVE_SUBMIT_GRACE_MS);
    this.store.patchUnit(u.unit_id, { config_json: JSON.stringify(next), hard_close_at: hard });
    this.armCollect(u, next);
    await this.syncGeneralEnd(u.unit_id);
    const fresh = this.store.unit(u.unit_id) ?? u;
    // Students get their own view (examFrame): `closed` for those whose time is over.
    this.push('activity.updated', { ...this.activityState(fresh), general_ended_at: at }, 'all');
    // Who still sees the exam depends on each student's own window: their Home re-reads.
    this.nudgeHome('activity', u.unit_id, 'refetch');
  }

  /** Copy the class end (and the raised idle deadline) to D1 for the Worker's student views; retried by the alarm. */
  private async syncGeneralEnd(unitId: string): Promise<void> {
    const u = this.store.unit(unitId);
    if (u === null) return;
    const c = actCfg(u);
    if (c.general_ended_at == null) return;
    try {
      await this.db
        .update(activities)
        .set({ generalEndedAt: c.general_ended_at, hardCloseAt: u.hard_close_at })
        .where(and(eq(activities.id, unitId), eq(activities.runNo, u.run_no), eq(activities.status, 'open')));
      // Only the flag, on the unit as it is now, and only for the class end that was just copied.
      const now = this.store.unit(unitId);
      if (now === null || now.run_no !== u.run_no) return;
      const cur = actCfg(now);
      if (cur.general_ended_at === c.general_ended_at)
        this.store.patchUnit(unitId, { config_json: JSON.stringify({ ...cur, general_end_synced: true }) });
    } catch (e) {
      log('warn', { msg: 'live.general_end_sync_failed', unit: unitId, err: String(e) });
    }
  }

  /**
   * One at a time per exam: what reads the run's windows from the database and puts them here. A read then starts only after the
   * one before it was applied, so the last one began after the last committed edit, whatever order the calls came in. Runs in
   * the caller's own database scope. Nothing inside a turn may wait for another turn of the same exam.
   */
  private async windowTurn<T>(activityId: string, run: () => Promise<T>): Promise<T> {
    const before = this.windowTurns.get(activityId);
    let done!: () => void;
    const mine = new Promise<void>((resolve) => (done = resolve));
    this.windowTurns.set(activityId, mine);
    try {
      await before;
      return await run();
    } finally {
      if (this.windowTurns.get(activityId) === mine) this.windowTurns.delete(activityId);
      done();
    }
  }

  /** The run's windows as the database has them now; `sent` (what the Worker read earlier) only if that read fails. */
  private async currentExamWindows(activityId: string, runNo: number, sent: ExamWindowRow[]): Promise<ExamWindowRow[]> {
    try {
      return await this.readExamWindows(activityId, runNo);
    } catch (e) {
      log('warn', { msg: 'live.exam_windows_read_failed', unit: activityId, err: String(e) });
      return sent;
    }
  }

  /** Puts `rows` in place if that run is still live here. */
  private applyExamWindows(activityId: string, runNo: number, rows: readonly ExamWindowRow[]): void {
    const u = this.store.unit(activityId);
    if (u !== null && u.run_no === runNo && LIVE_KINDS.includes(u.phase)) this.store.replaceExamWindows(activityId, rows);
  }

  /** The run's windows of active students, from the database. */
  private readExamWindows(activityId: string, runNo: number): Promise<ExamWindowRow[]> {
    return this.db
      .select({
        activity_id: examWindowsT.activityId,
        run_no: examWindowsT.runNo,
        user_id: examWindowsT.userId,
        extra_sec: examWindowsT.extraSec,
        multiplier_pct: examWindowsT.multiplierPct,
        makeup_starts_at: examWindowsT.makeupStartsAt,
        makeup_ends_at: examWindowsT.makeupEndsAt,
      })
      .from(examWindowsT)
      .innerJoin(
        courseMembers,
        and(
          eq(courseMembers.courseId, this.courseId()),
          eq(courseMembers.userId, examWindowsT.userId),
          eq(courseMembers.courseRole, 'student'),
          eq(courseMembers.status, 'active'),
        ),
      )
      .where(and(eq(examWindowsT.activityId, activityId), eq(examWindowsT.runNo, runNo)));
  }

  /**
   * T-EXAM-14 window edits (SDD §22.32.3): a live unit reads the run's windows again and re-arms its deadline. The set the
   * Worker sends (active students only) is as old as its own read, and two edits' calls may arrive in either order, so it only
   * stands in when the database cannot be read. `events` (`exam.window`) go to staff and each student.
   */
  async syncExamWindows(input: {
    courseId: string;
    activityId: string;
    runNo: number;
    windows: ExamWindowRow[];
    events: ExamWindowEvent[];
  }): Promise<RpcResult<{ live: boolean }>> {
    this.bindCourse(input.courseId);
    const liveUnit = (): UnitRow | null => {
      const u = this.store.unit(input.activityId);
      return u !== null && u.kind === 'activity' && u.run_no === input.runNo && LIVE_KINDS.includes(u.phase) ? u : null;
    };
    // Looked at inside the turn: a make-up that is just being opened has read its windows already.
    await this.windowTurn(input.activityId, async () => {
      if (liveUnit() !== null)
        this.applyExamWindows(input.activityId, input.runNo, await this.currentExamWindows(input.activityId, input.runNo, input.windows));
    });
    const u = liveUnit();
    const live = u !== null;
    if (live && u.phase === 'open') {
      const c = actCfg(u);
      if (isPersonal(c)) {
        this.armCollect(u, c);
        this.store.patchUnit(u.unit_id, { hard_close_at: Math.max(u.hard_close_at, this.classEndWithExtras(u, c)) });
      }
      // From the windows as they are here now: the Worker worked these out from its own, maybe older, read, and with the time
      // counting from the start only this object knows when each paper was started.
      const t = clockNow();
      for (const e of input.events) {
        const acc = this.access(u, c, e.user_id, t);
        e.state = acc.state;
        // As windowStateOf: where the class's time counts, no deadline once it is over.
        e.my_ends_at = acc.open || isPersonal(c) ? acc.ends_at : null;
      }
    }
    for (const e of input.events) {
      this.push('exam.window', e, 'staff');
      this.push('exam.window', e, `user:${e.user_id}`);
    }
    // The windows are already authoritative here; if they moved the deadline into the past the alarm is due
    // at once and evaluateExam closes the unit there, not on this response.
    if (live) await this.scheduleAlarm();
    return ok({ live });
  }

  /** One student's paper and window now (monitor events, window edits). `{gone: true}` = not live here. */
  examWindowFor(input: { courseId: string; activityId: string; userId: string }): RpcResult<ExamWindowFor> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    return ok(u === null || u.kind !== 'activity' ? { gone: true } : this.windowFor(u, input.userId));
  }

  private windowFor(u: UnitRow, userId: string): ExamWindowFor {
    const c = actCfg(u);
    const sub = this.store.submission(u.unit_id, u.run_no, `u:${userId}`);
    const timing = this.examTiming(u, c, clockNow(), sub?.started_at ?? null);
    const personal = this.personal(u, c, userId);
    const acc = examAccess(timing, personal);
    return {
      gone: false,
      phase: u.phase,
      run_no: u.run_no,
      status: sub?.status ?? null,
      submitted_at: sub?.submitted_at ?? null,
      allow_revise: c.allow_revise,
      open: acc.open,
      state: acc.state,
      ends_at: acc.ends_at,
      makeup: c.makeup !== undefined,
      general_ended_at: c.general_ended_at ?? null,
      unit_ends_at: u.ends_at,
      personal,
      started_at: sub?.started_at ?? null,
      duration_sec: lengthSec(c),
      last_moment: lastMoment(timing, personal) ?? null,
    };
  }

  /**
   * One student's time on several exams (lists, home; SDD §22.94): with the time counting from the start only this object
   * knows their deadline while the exam runs. Read-only; exams not live here are left out.
   */
  examTimesFor(input: { courseId: string; userId: string; activityIds: string[] }): RpcResult<Record<string, ExamTimeFor>> {
    this.bindCourse(input.courseId);
    const t = clockNow();
    const out: Record<string, ExamTimeFor> = {};
    for (const id of input.activityIds.slice(0, 100)) {
      const u = this.store.unit(id);
      if (u === null || u.phase === 'closed' || !isExamUnit(u)) continue;
      const acc = this.access(u, actCfg(u), input.userId, t);
      const sub = this.store.submission(id, u.run_no, `u:${input.userId}`);
      out[id] = { status: sub?.status ?? null, open: acc.open, state: acc.state, ends_at: acc.ends_at };
    }
    return ok(out);
  }

  /**
   * Restricted make-up reopen (SDD §22.32.3): a closed exam opens again for `userIds` only — their rows are loaded
   * from D1, nobody else can write, the class-period columns stay as they were, nothing goes to the class (no push,
   * no `activity.opened`). Run on a closed run never revealed. Called again while it runs, it adds students.
   */
  async openMakeup(input: OpenMakeupInput): Promise<RpcResult<{ opened: boolean; added: string[] }>> {
    this.bindCourse(input.courseId);
    if (this.tornDown()) return fail('common.errNotFound');
    if (input.userIds.length === 0) return ok({ opened: false, added: [] });
    return this.windowTurn(input.activityId, () => this.makeupTurn(input));
  }

  /** The unit if this run is open here now, else null. */
  private openRun(activityId: string, runNo: number): UnitRow | null {
    const u = this.store.unit(activityId);
    return u?.phase === 'open' && u.run_no === runNo ? u : null;
  }

  /** Students join a run that is open. Rows are taken only for those still not in it once they were read. */
  private async joinMakeup(input: OpenMakeupInput): Promise<RpcResult<{ opened: boolean; added: string[] }>> {
    const { activityId, runNo } = input;
    this.applyExamWindows(activityId, runNo, await this.currentExamWindows(activityId, runNo, input.windows));
    const joining = (u: UnitRow): string[] => {
      const inside = actCfg(u).makeup?.user_ids;
      return inside === undefined ? [] : input.userIds.filter((id) => !inside.includes(id));
    };
    const before = this.openRun(activityId, runNo);
    if (before === null) return fail('live.errSettling');
    let added = joining(before);
    if (added.length > 0) {
      // Another student's make-up starts while one runs: load their rows too (SDD §22.32.3).
      const more = await hydrateRows(this.db, activityId, runNo, added);
      const u = this.openRun(activityId, runNo);
      if (u === null) return fail('live.errSettling');
      added = joining(u);
      const c = actCfg(u);
      const mine = <T extends { user_id: string | null }>(rows: T[]) => rows.filter((r) => r.user_id !== null && added.includes(r.user_id));
      const users = [...(c.makeup?.user_ids ?? []), ...added];
      const hard = Math.max(
        u.hard_close_at,
        this.makeupEnd(this.store.examWindows(activityId, runNo), users) + POLICY.LIVE_SUBMIT_GRACE_MS,
      );
      if (added.length > 0) {
        this.ctx.storage.transactionSync(() => {
          for (const s of mine(more.subs)) this.store.upsertSubmission({ ...s, lseq: this.store.next('lseq') });
          for (const a of mine(more.answers)) this.store.upsertAnswer({ ...a, lseq: this.store.next('lseq') });
          this.store.patchUnit(activityId, { config_json: JSON.stringify({ ...c, makeup: { user_ids: users } }), hard_close_at: hard });
        });
        try {
          await this.db
            .update(activities)
            .set({ makeupBaseJson: JSON.stringify({ user_ids: users }), hardCloseAt: hard })
            .where(and(eq(activities.id, activityId), eq(activities.status, 'open')));
        } catch (e) {
          log('warn', { msg: 'live.makeup_marker_failed', unit: activityId, err: String(e) });
        }
        const now = this.store.unit(activityId) ?? u;
        for (const uid of added) this.push('activity.updated', { ...this.activityState(now), makeup: true }, `user:${uid}`);
        this.push('activity.updated', { ...this.activityState(now), makeup: true }, 'staff');
      }
    }
    await this.scheduleAlarm();
    return ok({ opened: false, added });
  }

  private async makeupTurn(input: OpenMakeupInput): Promise<RpcResult<{ opened: boolean; added: string[] }>> {
    if (this.tornDown()) return fail('common.errNotFound');
    if (this.openRun(input.activityId, input.runNo) !== null) return this.joinMakeup(input);
    const existing = this.store.unit(input.activityId);
    if (existing !== null && existing.phase !== 'closed') return fail('live.errSettling');
    if (await this.finishIntent(input.activityId, input.runNo)) return fail('live.errSettling');
    if (existing !== null) this.store.deleteUnit(input.activityId);
    const t = clockNow();
    const hydrated = await hydrateRows(this.db, input.activityId, input.runNo, input.userIds);
    await this.loadSeb(input.activityId);
    const windows = await this.currentExamWindows(input.activityId, input.runNo, input.windows);
    // Opened meanwhile by a teacher (openActivity takes no window turn before its unit is there).
    if (this.openRun(input.activityId, input.runNo) !== null) return this.joinMakeup(input);
    if (this.store.unit(input.activityId) !== null) return fail('live.errSettling');
    const hard = this.makeupEnd(windows, input.userIds) + POLICY.LIVE_SUBMIT_GRACE_MS;
    const config: ActivityConfig = {
      ...input.config,
      general_ended_at: input.generalEndedAt,
      general_end_reason: 'timer',
      general_end_synced: true,
      makeup: { user_ids: input.userIds },
    };
    this.ctx.storage.transactionSync(() => {
      this.store.insertUnit({
        ...this.blankUnit(input.activityId, 'activity', t),
        run_no: input.runNo,
        phase: 'open',
        opened_at: input.openedAt,
        ends_at: input.endsAt,
        hard_close_at: hard,
        config_json: JSON.stringify(config),
      });
      for (const s of hydrated.subs) this.store.upsertSubmission({ ...s, lseq: this.store.next('lseq') });
      for (const a of hydrated.answers) this.store.upsertAnswer({ ...a, lseq: this.store.next('lseq') });
      this.store.replaceExamWindows(input.activityId, windows);
    });
    try {
      const db = this.db;
      const [res] = await runBatch(db, [
        // The run leaves the course statistics, only if this applied (SDD §12.2).
        withStatsBump(
          db
            .update(activities)
            .set({
              status: 'open',
              flushedAt: null,
              statusChangedAt: t,
              hardCloseAt: hard,
              makeupBaseJson: JSON.stringify({ user_ids: input.userIds }),
              generalEndedAt: sql`COALESCE(${activities.generalEndedAt}, ${activities.closedAt}, ${input.generalEndedAt})`,
            })
            .where(
              and(
                eq(activities.id, input.activityId),
                eq(activities.runNo, input.runNo),
                eq(activities.status, 'closed'),
                isNull(activities.firstRevealedAt),
                isNull(activities.deletedAt),
              ),
            )
            .returning({ id: activities.id }),
          input.courseId,
        ),
      ]);
      if (writtenRows(res) !== 1) {
        this.store.deleteUnit(input.activityId);
        return fail('live.errNotOpenable');
      }
    } catch (e) {
      this.store.deleteUnit(input.activityId);
      log('error', { msg: 'live.makeup_open_d1_failed', unit: input.activityId, err: String(e) });
      return fail('common.errUnavailable');
    }
    const u = this.store.unit(input.activityId);
    if (u === null) return fail('common.errInternal');
    // Only the make-up students and staff hear of it — never the class (SDD §22.32.3, Q9).
    this.pushTo('activity.updated', { ...this.activityState(u), makeup: true }, input.userIds);
    await this.scheduleAlarm();
    return ok({ opened: true, added: input.userIds });
  }

  private makeupEnd(windows: readonly ExamWindowRow[], users: readonly string[]): number {
    const ends = windows.filter((w) => users.includes(w.user_id) && w.makeup_ends_at !== null).map((w) => w.makeup_ends_at as number);
    return ends.length === 0 ? clockNow() : Math.max(...ends);
  }

  // ── peer review (M5-B07: T-PEER-03, S-PEER-01/02) ─────
  private peerUnit(activityId: string): RpcResult<{ u: UnitRow; c: ActivityConfig }> {
    const u = this.store.unit(activityId);
    if (u === null || u.kind !== 'activity') return fail('live.errClosed');
    const c = actCfg(u);
    if (!isPeerConfig(c)) return fail('peer.errNotPeer');
    return ok({ u, c });
  }

  private peerSnapshot(u: UnitRow, c: ActivityConfig, userId: string, staff: boolean): SnapshotPeer {
    const base = { mode: peerOf(c).mode, criteria: publicCriteria(c), targets: targetViews(c, this.peer.openTargets(u.unit_id)) };
    if (staff) return { ...base, reviewer_count: new Set(this.peer.reviews(u.unit_id, u.run_no).map((r) => r.reviewer_id)).size };
    const g = peerGroupOf(c, userId);
    return {
      ...base,
      my_group: g === null ? null : { group_id: g.id, group_name: g.name, user_ids: g.user_ids },
      reviewed: this.peer.reviewedKeys(u.unit_id, u.run_no, userId),
    };
  }

  /**
   * T-PEER-03: replace the set of reviewable groups (naturally idempotent). Groups no longer listed are
   * closed first (switching groups requires deselecting the previous group first), new ones opened; everyone gets `peer.targets`. Only while `open`;
   * the switches are flushed to D1 peer_targets when the activity settles.
   */
  setPeerTargets(input: PeerTargetsInput): RpcResult<PeerTargetsState> {
    this.bindCourse(input.courseId);
    const found = this.peerUnit(input.activityId);
    if (!found.ok) return found;
    const { u, c } = found.value;
    if (u.phase !== 'open') return fail(LIVE_KINDS.includes(u.phase) ? 'live.errSettling' : 'live.errClosed');
    const known = new Set((c.groups ?? []).map((g) => g.id));
    const unknown = input.groupIds.findIndex((g) => !known.has(g));
    if (unknown >= 0) return fail('common.errValidation', { fields: { [`group_ids.${unknown}`]: 'peer.validation.unknownGroup' } });
    const t = clockNow();
    const want = new Set(input.groupIds);
    const current = this.peer.openTargets(u.unit_id);
    const toClose = current.filter((r) => !want.has(r.group_id));
    const have = new Set(current.map((r) => r.group_id));
    const toOpen = input.groupIds.filter((g) => !have.has(g));
    if (toClose.length > 0 || toOpen.length > 0) {
      this.ctx.storage.transactionSync(() => {
        for (const r of toClose) this.peer.upsertTarget({ ...r, closed_at: t, lseq: this.store.next('lseq') });
        for (const g of toOpen)
          this.peer.upsertTarget({
            activity_id: u.unit_id,
            run_no: u.run_no,
            group_id: g,
            opened_at: t,
            closed_at: null,
            lseq: this.store.next('lseq'),
          });
      });
      this.push(PEER_TARGETS_EVENT, targetsEvent(u, c, this.peer.openTargets(u.unit_id)), 'all');
    }
    this.touchActivity(input.activityId);
    return ok(targetsEvent(u, c, this.peer.openTargets(u.unit_id)));
  }

  /** S-PEER-01/02: one reviewer rates one target on every criterion; committed before replying. */
  submitPeerReview(input: SubmitPeerReviewInput): RpcResult<SubmitPeerReviewResult> {
    this.bindCourse(input.courseId);
    const t = clockNow();
    const prior = this.store.idem(input.actor.userId, input.idemKey);
    if (prior !== null) {
      if (prior.hash !== input.bodyHash || prior.unit_id !== input.activityId) return fail('common.errIdempotencyMismatch');
      return ok({ ...(JSON.parse(prior.response_json) as SubmitPeerReviewResult), replayed: true });
    }
    const found = this.peerUnit(input.activityId);
    if (!found.ok) return found;
    const { u, c } = found.value;
    const verdict = acceptPeerReview({
      phase: u.phase,
      now: t,
      endsAt: u.ends_at,
      effectiveEndAt: u.effective_end_at,
      closeReason: u.close_reason,
      config: c,
      reviewerId: input.actor.userId,
      targetGroupId: input.targetGroupId,
      targetUserId: input.targetUserId,
      scores: input.scores,
      openTargets: new Set(this.peer.openTargets(u.unit_id).map((r) => r.group_id)),
      alreadyReviewed: (key) => this.peer.reviewsFor(u.unit_id, u.run_no, input.actor.userId, key).length > 0,
    });
    if (!verdict.ok) return fail(verdict.code, verdict.fields ? { fields: verdict.fields } : undefined);
    const existing = new Map(
      this.peer.reviewsFor(u.unit_id, u.run_no, input.actor.userId, verdict.targetKey).map((r) => [r.criterion_id, r]),
    );
    const rev = Math.max(0, ...[...existing.values()].map((r) => r.rev)) + 1;
    const result: SubmitPeerReviewResult = {
      activity_id: u.unit_id,
      target_group_id: verdict.targetGroupId,
      target_user_id: verdict.targetUserId,
      rev,
      accepted_at: t,
      ends_at: u.ends_at,
      revise_allowed: c.allow_revise,
      replayed: false,
    };
    this.ctx.storage.transactionSync(() => {
      for (const r of verdict.rows) {
        const prev = existing.get(r.criterion_id);
        this.peer.upsertReview({
          activity_id: u.unit_id,
          run_no: u.run_no,
          reviewer_id: input.actor.userId,
          target_key: verdict.targetKey,
          criterion_id: r.criterion_id,
          id: prev?.id ?? uuidv7(),
          lseq: this.store.next('lseq'),
          target_group_id: verdict.targetGroupId,
          target_user_id: verdict.targetUserId,
          score: r.score,
          comment: r.comment,
          submitted_at: t,
          rev: (prev?.rev ?? 0) + 1,
        });
      }
      this.store.putIdem(input.actor.userId, input.idemKey, input.activityId, input.bodyHash, result, t + POLICY.IDEMPOTENCY_TTL);
      // Staff progress (`peer.progress`) rides the throttled stats push, like answers' `stats.update`.
      this.markStats(u.unit_id);
    });
    // The reviewer's other devices mark the target as rated (key only, never the scores).
    this.push(
      'peer.reviewed',
      {
        activity_id: u.unit_id,
        target_key: verdict.targetKey,
        target_group_id: verdict.targetGroupId,
        target_user_id: verdict.targetUserId,
        rev,
      },
      `user:${input.actor.userId}`,
    );
    this.touchActivity(input.activityId);
    this.queueStats(u.unit_id);
    return ok(result);
  }

  /** Staff results while the unit lives here (SDD §10.6); `{gone: true}` → read D1. */
  readPeer(input: { courseId: string; activityId: string }): RpcResult<ReadPeerResult> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity') return ok({ gone: true });
    const c = actCfg(u);
    if (!isPeerConfig(c)) return fail('peer.errNotPeer');
    return ok({
      gone: false,
      phase: u.phase,
      run_no: u.run_no,
      reviews: this.peer.reviews(u.unit_id, u.run_no).map(({ lseq: _l, target_key: _k, ...r }) => r),
      targets: u.phase === 'open' ? targetViews(c, this.peer.openTargets(u.unit_id)) : [],
      groups: c.groups ?? [],
    });
  }

  // ── random draw (T-INT-01, T-INT-02; SDD §10.10) ──────
  /**
   * Draw without replacement and push `draw.result` to everyone. scope `answered` with `answeredLive`
   * reads this unit's current-run respondents; `{gone: true}` means the unit is no longer here (settled
   * and purged) and the Worker should retry with the D1 respondents.
   */
  draw(input: DrawInput): RpcResult<{ gone: true } | { gone: false; result: DrawResult }> {
    this.bindCourse(input.courseId);
    if (this.tornDown()) return fail('common.errNotFound');
    let answered: Set<string> | null = null;
    if ((input.scope === 'answered' || input.scope === 'option') && input.answeredLive) {
      const u = input.activityId === null ? null : this.store.unit(input.activityId);
      if (u === null || u.kind !== 'activity') return ok({ gone: true });
      const optionId = input.scope === 'option' ? (input.optionId ?? null) : null;
      const otherItemId = input.scope === 'option' ? (input.otherItemId ?? null) : null;
      // A group answer counts for every snapshotted member of the group (S-LIVE-08, D-14).
      const groups = actCfg(u).groups ?? [];
      answered = new Set<string>();
      for (const a of this.store.answers(u.unit_id, u.run_no)) {
        if (optionId !== null && !pickedOption(a.answer_json, optionId)) continue;
        if (otherItemId !== null && (a.item_id !== otherItemId || !pickedOther(a.answer_json))) continue;
        const members = a.group_id === null ? undefined : groups.find((g) => g.id === a.group_id)?.user_ids;
        for (const uid of members ?? [a.user_id]) answered.add(uid);
      }
    }
    const result = runDraw(input, answered, clockNow());
    if (result === null) return fail('draw.errEmptyPool');
    this.push(DRAW_EVENT, result, 'all');
    return ok({ gone: false, result });
  }

  // ── class feedback (T-FBK-03, S-FBK-02; SDD §22.18) ──
  /**
   * Teacher switch. Opening starts a new round with no votes and an empty trend; closing deletes the
   * votes and trend (they are never flushed to D1). Idempotent: opening an open one keeps its votes.
   */
  async setFeedback(input: { courseId: string; open: boolean }): Promise<RpcResult<FeedbackStats>> {
    this.bindCourse(input.courseId);
    if (this.tornDown()) return fail('common.errNotFound');
    const cur = this.feedback.state();
    if (input.open && cur === null) {
      this.feedback.open(clockNow());
      this.pushFeedbackState();
      await this.scheduleAlarm();
    } else if (input.open && cur !== null) this.feedback.touch(clockNow());
    else if (!input.open) this.closeFeedback();
    return ok(this.feedback.stats());
  }

  /** New round: every student's choice is cleared; the trend keeps running. */
  async resetFeedback(input: { courseId: string }): Promise<RpcResult<FeedbackStats>> {
    this.bindCourse(input.courseId);
    const t = clockNow();
    if (this.feedback.reset(t) === null) return fail('feedback.errClosed');
    this.pushFeedbackState();
    this.pushFeedbackUpdate(t);
    await this.scheduleAlarm();
    return ok(this.feedback.stats());
  }

  /**
   * A student's choice (`null` withdraws it). The latest one wins, so a burst of taps leaves only the last;
   * the staff push is throttled to one per LIVE_STATS_THROTTLE_MS. Staff never learn who chose what.
   */
  async sendFeedback(input: { courseId: string; actor: Actor; choice: FeedbackChoice | null }): Promise<RpcResult<FeedbackMine>> {
    this.bindCourse(input.courseId);
    if (isStaffRole(input.actor.courseRole)) return fail('common.errForbidden');
    if (this.feedback.state() === null) return fail('feedback.errClosed');
    const t = clockNow();
    const dueArmed = this.ctx.storage.transactionSync(() => {
      this.feedback.vote(input.actor.userId, input.choice, t);
      this.feedback.touch(t);
      return this.feedback.markDue(t + POLICY.LIVE_STATS_THROTTLE_MS);
    });
    const view = this.feedback.view(input.actor.userId, t);
    // The student's other devices.
    this.push('feedback.mine', { round: view.round, mine: view.mine }, `user:${input.actor.userId}`);
    if (dueArmed) await this.scheduleAlarm();
    return ok(view);
  }

  private closeFeedback(): void {
    if (this.feedback.state() === null) return;
    this.feedback.close();
    this.pushFeedbackState();
  }

  /** Open / closed / new round, to everyone (students clear their choice when the round changes). */
  private pushFeedbackState(): void {
    const s = this.feedback.stats();
    this.push('feedback.state', { open: s.open, opened_at: s.opened_at, round: s.round }, 'all');
  }

  /** Current shares plus this minute's trend point (the full trend comes with the snapshot). */
  private pushFeedbackUpdate(t: number): void {
    this.feedback.clearDue();
    const s = this.feedback.stats();
    const minute = trendMinute(t);
    const point = s.trend.find((p) => p.at === minute) ?? { at: minute, counts: s.counts };
    this.push('feedback.update', { round: s.round, counts: s.counts, responders: s.responders, point }, 'staff');
  }

  /** Alarm work: expire old votes, idle close, and the throttled staff push. */
  private evaluateFeedback(t: number): void {
    const s = this.feedback.state();
    if (s === null) return;
    if (t >= s.touched_at + POLICY.LIVE_IDLE_CLOSE) {
      this.closeFeedback();
      return;
    }
    const expired = this.feedback.expire(t);
    if (expired || (s.due_at !== null && s.due_at <= t)) this.pushFeedbackUpdate(t);
  }

  // ── the 30-second pulse (SDD §22.57) ──
  /** Starts one; while one runs, asking again returns it. Students get the question in one broadcast. */
  async startPulse(input: { courseId: string }): Promise<RpcResult<PulseStats>> {
    this.bindCourse(input.courseId);
    if (this.tornDown()) return fail('common.errNotFound');
    const t = clockNow();
    this.evaluatePulse(t);
    if (this.pulse.running() === null) {
      const p = this.ctx.storage.transactionSync(() => this.pulse.start(t));
      this.push('pulse.state', { round: p.round, ends_at: p.ends_at }, 'all');
      await this.scheduleAlarm();
    }
    return ok(this.pulse.stats());
  }

  /** The class ended without a class session to close: the running pulse and the trend go. */
  resetPulse(input: { courseId: string }): void {
    this.bindCourse(input.courseId);
    this.clearPulse();
  }

  async endPulse(input: { courseId: string }): Promise<RpcResult<PulseStats>> {
    this.bindCourse(input.courseId);
    this.finishPulse(clockNow());
    await this.scheduleAlarm();
    return ok(this.pulse.stats());
  }

  /**
   * A student's one answer. Nothing that ties them to it is stored or sent (no event to their other devices either:
   * the event buffer would record who answered, in order).
   */
  async sendPulse(input: { courseId: string; actor: Actor; answer: PulseAnswer }): Promise<RpcResult<PulseMine>> {
    this.bindCourse(input.courseId);
    if (isStaffRole(input.actor.courseRole)) return fail('common.errForbidden');
    const t = clockNow();
    const p = this.pulse.running();
    if (p === null || t > p.ends_at + POLICY.LIVE_SUBMIT_GRACE_MS) return fail('feedback.errPulseOver');
    const fresh = this.ctx.storage.transactionSync(() => this.pulse.answer(p, input.actor.userId, input.answer));
    if (fresh && this.pulse.markDue(t + POLICY.PULSE_PUSH_THROTTLE_MS)) await this.scheduleAlarm();
    return ok(this.pulse.view(input.actor.userId));
  }

  private finishPulse(t: number): void {
    const p = this.pulse.running();
    if (p === null) return;
    this.ctx.storage.transactionSync(() => {
      this.pulse.finish(t);
    });
    this.push('pulse.state', { round: p.round, ends_at: null }, 'all');
    this.push('pulse.result', this.pulse.stats(), 'staff');
  }

  private clearPulse(): void {
    const p = this.pulse.running();
    this.pulse.clear();
    if (p !== null) this.push('pulse.state', { round: p.round, ends_at: null }, 'all');
  }

  /** Alarm work: the end of the 30 seconds, and the throttled count of answers to staff. */
  private evaluatePulse(t: number): void {
    const p = this.pulse.running();
    if (p === null) return;
    if (t >= p.ends_at + POLICY.LIVE_SUBMIT_GRACE_MS) this.finishPulse(t);
    else if (p.due_at !== null && p.due_at <= t) {
      this.pulse.clearDue();
      this.push('pulse.update', { round: p.round, responders: this.pulse.responders() }, 'staff');
    }
  }

  // ── anonymous Q&A wall (T-INT-05/06, S-INT-03/04; D-05, D-22; SDD §22.21) ──
  /** Teacher switch. Off stops new questions and votes but keeps the list; on carries an existing list on. */
  async setQa(input: { courseId: string; actor: Actor; open: boolean }): Promise<RpcResult<QaView>> {
    this.bindCourse(input.courseId);
    if (this.tornDown()) return fail('common.errNotFound');
    const was = this.qa.isOpen();
    if (input.open || this.qa.state() !== null) this.qa.setOpen(input.open, clockNow());
    if (was !== input.open) this.pushQaState();
    await this.scheduleAlarm();
    return ok(this.qa.view(input.actor.userId, true));
  }

  /** Deletes every question and vote (and switches the wall off). */
  async clearQaWall(input: { courseId: string }): Promise<RpcResult<QaView>> {
    this.bindCourse(input.courseId);
    this.clearQa();
    await this.scheduleAlarm();
    return ok(this.qa.view('', true));
  }

  /** A student's question. Limits: wall open, per-student cooldown and cap, wall cap (the text is checked by zod). */
  async askQa(input: { courseId: string; actor: Actor; text: string }): Promise<RpcResult<QaQuestion>> {
    this.bindCourse(input.courseId);
    const uid = input.actor.userId;
    if (isStaffRole(input.actor.courseRole)) return fail('common.errForbidden');
    if (!this.qa.isOpen()) return fail('qa.errClosed');
    const t = clockNow();
    const last = this.qa.lastAskedAt(uid);
    if (last !== null && t < last + POLICY.LIVE_QA_ASK_COOLDOWN)
      return fail('qa.errTooFast', { wait: Math.ceil((last + POLICY.LIVE_QA_ASK_COOLDOWN - t) / 1000) });
    if (this.qa.countMine(uid) >= POLICY.LIVE_QA_MAX_PER_USER || this.qa.count() >= POLICY.LIVE_QA_MAX_QUESTIONS) return fail('qa.errFull');
    const row = this.ctx.storage.transactionSync(() => {
      this.qa.touch(t);
      return this.qa.add(uuidv7(), uid, input.text, t);
    });
    this.push('qa.question', publicQuestion(row, false), 'all');
    this.push('qa.mine', { id: row.id, mine: true }, `user:${uid}`);
    await this.scheduleAlarm();
    return ok(this.qa.viewOne(row, uid, false));
  }

  /** A student withdraws their own question. */
  withdrawQa(input: { courseId: string; actor: Actor; questionId: string }): RpcResult<null> {
    this.bindCourse(input.courseId);
    const r = this.qa.question(input.questionId);
    if (r === null || r.user_id !== input.actor.userId) return fail('qa.errNotFound');
    this.qa.remove(r.id);
    this.push('qa.removed', { id: r.id }, 'all');
    return ok(null);
  }

  /**
   * Upvote (`up`) or take it back; idempotent per student and question. Counts reach everyone throttled to
   * one `qa.votes` per LIVE_STATS_THROTTLE_MS; the voter's other devices get `qa.voted` at once.
   */
  async voteQa(input: { courseId: string; actor: Actor; questionId: string; up: boolean }): Promise<RpcResult<QaQuestion>> {
    this.bindCourse(input.courseId);
    const uid = input.actor.userId;
    if (isStaffRole(input.actor.courseRole)) return fail('common.errForbidden');
    if (!this.qa.isOpen()) return fail('qa.errClosed');
    const r = this.qa.question(input.questionId);
    if (r === null || r.hidden === 1) return fail('qa.errNotFound');
    if (r.user_id === uid) return fail('qa.errOwnQuestion');
    const t = clockNow();
    const { changed, dueArmed } = this.ctx.storage.transactionSync(() => {
      const c = this.qa.vote(r.id, uid, input.up);
      this.qa.touch(t);
      return { changed: c, dueArmed: c && this.qa.markDue(t + POLICY.LIVE_STATS_THROTTLE_MS) };
    });
    if (changed) this.push('qa.voted', { id: r.id, voted: input.up }, `user:${uid}`);
    if (dueArmed) await this.scheduleAlarm();
    const now = this.qa.question(r.id);
    return now === null ? fail('qa.errNotFound') : ok(this.qa.viewOne(now, uid, false));
  }

  /** Staff: answered / pinned / hidden. Hiding removes the question for students; unhiding brings it back. */
  async moderateQa(input: { courseId: string; actor: Actor; questionId: string; patch: QaPatch }): Promise<RpcResult<QaQuestion>> {
    this.bindCourse(input.courseId);
    const before = this.qa.question(input.questionId);
    if (before === null) return fail('qa.errNotFound');
    const t = clockNow();
    const r = this.ctx.storage.transactionSync(() => {
      this.qa.touch(t);
      return this.qa.patch(before.id, input.patch);
    });
    if (r === null) return fail('qa.errNotFound');
    this.push('qa.question', publicQuestion(r, true), 'staff');
    if (r.hidden === 1) {
      if (before.hidden === 0) this.push('qa.removed', { id: r.id }, 'students');
    } else this.push('qa.question', publicQuestion(r, false), 'students');
    await this.scheduleAlarm();
    return ok(publicQuestion(r, true));
  }

  private clearQa(): void {
    if (this.qa.state() === null && this.qa.count() === 0) return;
    this.qa.clear();
    this.push('qa.state', { open: false, opened_at: null, cleared: true }, 'all');
  }

  /** On / off to everyone (`cleared`: the list is gone too). */
  private pushQaState(): void {
    const s = this.qa.state();
    this.push('qa.state', { open: s?.open === true, opened_at: s?.open === true ? s.opened_at : null, cleared: false }, 'all');
  }

  /** Alarm work: idle clear and the throttled vote counts. */
  private evaluateQa(t: number): void {
    const s = this.qa.state();
    if (s === null) return;
    if (t >= s.touched_at + POLICY.LIVE_IDLE_CLOSE) {
      this.clearQa();
      return;
    }
    if (s.due_at !== null && s.due_at <= t) {
      const votes = this.qa.takeDirty();
      if (votes.length > 0) this.push('qa.votes', { votes }, 'all');
    }
  }

  // ── content events (announcements, discussions, messages, assignments, course hints) ──
  /**
   * Frames held back in their window, by key (see windowOf): the trailing frame's targets per audience, empty until one is
   * held back. In memory only; a window is one setTimeout under waitUntil (no alarm, no storage).
   */
  private contentWindows = new Map<string, Map<HintAudience, ContentTarget>>();

  /**
   * The Worker calls this once per committed write: one call, one broadcast loop per audience, however many members.
   * Not stored (no replay buffer, no seq, no alarm): see ContentType in protocol.ts. Only `role:staff`, `role:student`
   * and `user:<id>` sockets are ever reached, so public-play guests hear nothing, and a socket the audience does not
   * name (another student's thread) is never touched. The only timer is the window below.
   *
   * Some frames can come from a whole class at once: replies to one topic, hand-ins of one assignment, `course.changed`
   * hints of one scope. The first goes out immediately; the ones that follow within their window are merged into ONE
   * trailing frame, so 1,000 of them in a second are ~2 broadcasts per audience. A reply delete or a grade flushes the held
   * frames first so order is kept.
   */
  contentEvent(input: { courseId: string; type: ContentType; targets: ContentTarget[]; home?: HomeHintSpec[] }): RpcResult<null> {
    if (this.tornDown()) return ok(null);
    this.bindCourse(input.courseId);
    this.queueHomeHints(input.home ?? []);
    const first = input.targets[0]?.data;
    const w = windowOf(input.type, first);
    if (w === null) {
      this.flushWindows(input.type, first);
      this.sendContent(input.type, input.targets);
      return ok(null);
    }
    // Targets with no window (a hint for one person) go out now; the others are held or open the window.
    const now: ContentTarget[] = [];
    const key = w.key;
    const held = this.contentWindows.get(key);
    const merge = w.merge;
    if (held !== undefined) {
      for (const t of input.targets) {
        if (t.to.startsWith('user:')) {
          now.push(t);
          continue;
        }
        const prev = held.get(t.to);
        held.set(t.to, prev === undefined ? t : merge(prev, t));
      }
      if (now.length > 0) this.sendContent(input.type, now);
      return ok(null);
    }
    this.sendContent(input.type, input.targets);
    this.contentWindows.set(key, new Map());
    this.ctx.waitUntil(
      new Promise<void>((resolve) =>
        setTimeout(() => {
          const rest = this.contentWindows.get(key);
          this.contentWindows.delete(key);
          if (rest !== undefined && rest.size > 0) this.sendContent(input.type, [...rest.values()]);
          resolve();
        }, w.ms),
      ),
    );
    return ok(null);
  }

  /** A reply delete, a grade: what is held back for the same topic / assignment goes out first. */
  private flushWindows(type: ContentType, first: Record<string, unknown> | undefined): void {
    const flush = flushKeyOf(type, first);
    if (flush === null) return;
    const held = this.contentWindows.get(flush.key);
    if (held === undefined || held.size === 0) return;
    this.sendContent(flush.type, [...held.values()]);
    held.clear();
  }

  private sendContent(type: ContentType, targets: ContentTarget[]): void {
    const ts = clockNow();
    // A socket hears each type once (a person's staff and own tags may both name it), but may hear two types of one call.
    const doneBy = new Map<ContentType, Set<WebSocket>>();
    for (const { to, data, type: own } of targets) {
      const kind = own ?? type;
      const done = doneBy.get(kind) ?? new Set<WebSocket>();
      doneBy.set(kind, done);
      const msg = JSON.stringify({ v: 1, type: kind, seq: 0, ts, data });
      const tag = to === 'staff' ? 'role:staff' : to === 'students' ? 'role:student' : to;
      for (const ws of this.tagged(tag)) {
        if (done.has(ws)) continue;
        done.add(ws);
        // A person's own tag also holds their public-play guest sockets; those never hear course content. A bad
        // attachment is closed and skipped the same way, without stopping the rest of the target list.
        if (to.startsWith('user:')) {
          const att = readAttachment(ws, parseAttachment);
          if (att === null || att.guestOf !== undefined) continue;
        }
        this.send(ws, msg);
      }
    }
  }

  // ── roster / admin ───────────────────────────────────
  /**
   * A roster write (one call per write, SDD 9.4.4). `batches`: `course.changed` targets, one batch per scope (each batch is one
   * contentEvent; a window is per scope, so scopes never share a batch). `kick`: sockets of members the write removed, closed
   * after their hint went out.
   */
  rosterChanged(input: { courseId: string; batches: ContentTarget[][]; kick?: { userIds: string[]; code: 4003 } }): RpcResult<null> {
    this.bindCourse(input.courseId);
    for (const targets of input.batches) {
      if (targets.length > 0) this.contentEvent({ courseId: input.courseId, type: 'course.changed', targets });
    }
    if (input.kick !== undefined && input.kick.userIds.length > 0) {
      const gone = new Set(input.kick.userIds);
      for (const { ws, att } of this.sockets()) if (gone.has(att.uid)) ws.close(input.kick.code, 'forbidden');
    }
    return ok(null);
  }

  /**
   * Exam proctoring (T-EXAM-09, SDD §22.28 / §22.30): the Worker stored the events in D1 and hands them here
   * only to reach staff — `monitor.event` (a stored leave / multi-device event) and `monitor.away` (off the
   * paper right now). `away` also updates who is off the paper right now (live_monitor_away), so a monitor
   * page opened later still shows them; it is only kept while the paper is open and not handed in, and a
   * `monitor.away {away: true}` for a student that is not (any more) answering is dropped.
   */
  monitorPush(input: {
    courseId: string;
    pushes: { type: string; data: unknown }[];
    away?: { activityId: string; runNo: number; userId: string; away: boolean; at: number };
  }): RpcResult<null> {
    this.bindCourse(input.courseId);
    let dropAway = false;
    const a = input.away;
    if (a !== undefined) {
      const u = this.store.unit(a.activityId);
      const sub = u === null ? null : this.store.submission(u.unit_id, u.run_no, `u:${a.userId}`);
      const answering = u !== null && u.phase === 'open' && u.run_no === a.runNo && (sub === null || sub.status === 'in_progress');
      if (a.away && answering)
        this.ctx.storage.sql.exec(
          `INSERT OR REPLACE INTO live_monitor_away (activity_id, user_id, run_no, at) VALUES (?, ?, ?, ?)`,
          a.activityId,
          a.userId,
          a.runNo,
          a.at,
        );
      else this.ctx.storage.sql.exec(`DELETE FROM live_monitor_away WHERE activity_id = ? AND user_id = ?`, a.activityId, a.userId);
      dropAway = a.away && !answering;
    }
    for (const p of input.pushes.slice(0, 100)) {
      if (p.type === 'monitor.away' && dropAway) continue;
      if (p.type === 'monitor.event' || p.type === 'monitor.away') this.push(p.type, p.data, 'staff');
    }
    return ok(null);
  }

  /**
   * T-EXAM-12 answering-monitor dashboard (SDD §22.30): every paper of the current run (not entered = no paper;
   * in_progress = opened; anything else = handed in) and who is off the paper right now (only while open,
   * never a student who handed in). `{gone: true}` = not live here (read D1 instead).
   */
  examMonitorState(input: { courseId: string; activityId: string }): RpcResult<ExamMonitorState> {
    this.bindCourse(input.courseId);
    const u = this.store.unit(input.activityId);
    if (u === null || u.kind !== 'activity') return ok({ gone: true });
    const papers = this.ctx.storage.sql
      .exec<{ user_id: string; status: string; started_at: number | null; submitted_at: number | null }>(
        `SELECT user_id, status, started_at, submitted_at FROM live_submissions WHERE activity_id = ? AND run_no = ?`,
        u.unit_id,
        u.run_no,
      )
      .toArray();
    const c = actCfg(u);
    const t = clockNow();
    const windows = this.personalWindows(u, c);
    const deadlines = papers.map((p) => ({
      user_id: p.user_id,
      ends_at: studentDeadline(this.examTiming(u, c, t, p.started_at), windows.get(p.user_id) ?? null),
    }));
    const over = new Set(isPersonal(c) ? deadlines.filter((d) => d.ends_at !== null && d.ends_at <= t).map((d) => d.user_id) : []);
    const away =
      u.phase !== 'open'
        ? []
        : this.ctx.storage.sql
            .exec<{ user_id: string; at: number }>(
              `SELECT a.user_id AS user_id, a.at AS at FROM live_monitor_away a
               LEFT JOIN live_submissions s ON s.activity_id = a.activity_id AND s.run_no = a.run_no AND s.respondent_key = 'u:' || a.user_id
               WHERE a.activity_id = ? AND a.run_no = ? AND (s.status IS NULL OR s.status = 'in_progress')`,
              u.unit_id,
              u.run_no,
            )
            .toArray()
            .filter((a) => !over.has(a.user_id));
    return ok({
      gone: false,
      phase: u.phase,
      run_no: u.run_no,
      papers,
      away,
      general_ended_at: c.general_ended_at ?? null,
      deadlines,
      unit_ends_at: u.ends_at,
      duration_sec: lengthSec(c),
    });
  }

  /**
   * C-FBK-01 / D-18: ids of users with an open WebSocket to this course right now. Read-only (no storage
   * writes, no course binding), so asking an idle course's DO is cheap. Used to skip push for live events.
   */
  onlineUsers(): RpcResult<string[]> {
    return ok([...this.connectedUserIds()]);
  }

  /** The open sockets that take their person's Home changes (Attachment.home), by user id. */
  private homeSockets(): Map<string, WebSocket> {
    const out = new Map<string, WebSocket>();
    for (const { ws, att } of this.sockets())
      if (att.home === true && ws.readyState === WebSocket.READY_STATE_OPEN && !this.waitingSockets().has(ws)) out.set(att.uid, ws);
    return out;
  }

  private connectedUserIds(): Set<string> {
    const ids = new Set<string>();
    for (const { ws, att } of this.sockets())
      if (ws.readyState === WebSocket.READY_STATE_OPEN && att.guestOf === undefined) ids.add(att.uid);
    return ids;
  }

  /** Public play switched off (or the activity deleted): close that activity's guest sockets (4003, no retry). */
  kickGuests(input: { activityId: string }): RpcResult<{ kicked: number }> {
    let kicked = 0;
    for (const { ws, att } of this.sockets()) {
      if (att.guestOf !== input.activityId) continue;
      try {
        ws.close(CLOSE.FORBIDDEN, 'public play off');
        kicked++;
      } catch {
        // already closing
      }
    }
    return ok({ kicked });
  }

  /**
   * GET /me/home (SDD §22.10): which of the given units the student has already done — checked in (or put
   * on leave), answered (their group's answer for group mode), handed in the exam paper, or rated at least
   * one peer target. Read-only and no course binding, like onlineUsers(). Units not live here are skipped.
   */
  doneUnits(input: { userId: string; unitIds: string[] }): RpcResult<string[]> {
    return ok(this.doneIn(input.userId, input.unitIds));
  }

  /** doneUnits() without the RPC wrapper (the Home nudge marks rows the same way). */
  private doneIn(userId: string, unitIds: readonly string[]): string[] {
    const done: string[] = [];
    for (const id of unitIds.slice(0, 100)) {
      const u = this.store.unit(id);
      if (u === null || u.phase === 'closed') continue;
      if (u.kind === 'attendance') {
        const r = this.store.checkin(id, userId);
        if (r !== null && r.status !== 'absent') done.push(id);
      } else {
        const c = actCfg(u);
        if (isPeerConfig(c)) {
          if (this.peer.reviewedKeys(id, u.run_no, userId).length > 0) done.push(id);
          continue;
        }
        const who = respondentOf(c, userId);
        const sub = who === null ? null : this.store.submission(id, u.run_no, who.key);
        if (sub !== null && (c.kind !== 'exam' || sub.status !== 'in_progress')) done.push(id);
      }
    }
    return done;
  }

  /** 4003 removed, 4010 course ended, 4001 role changed (the client reconnects at once with its new role). */
  kick(input: { userId: string; code: 4001 | 4003 | 4010 }): RpcResult<number> {
    let n = 0;
    for (const { ws, att } of this.sockets()) {
      if (att.uid !== input.userId) continue;
      try {
        ws.close(input.code, input.code === CLOSE.COURSE_ENDED ? 'course ended' : input.code === CLOSE.EXPIRED ? 'expired' : 'forbidden');
        n++;
      } catch {
        // already closing
      }
    }
    return ok(n);
  }

  // ── course deletion (T-CRS-05) and archive (SDD §22.11) ──
  /**
   * Course deleted: begin closing every open unit with reason `course_deleted` (sealing and the D1 flush
   * continue on alarms exactly as for any other close, so no accepted write is lost), refuse new opens,
   * then close every socket with 4010. `units` are D1's live units for this course, adopted if this
   * object does not know them. Idempotent.
   * Course archived: the same, but units close with reason `manual` and new opens stay possible (the
   * Worker refuses them while the course is archived; unarchive makes the course usable again).
   */
  async teardown(input: {
    courseId: string;
    reason: 'course_deleted' | 'course_archived';
    units?: { unitId: string; kind: UnitKind }[];
  }): Promise<RpcResult<{ closed: string[]; kicked: number }>> {
    this.bindCourse(input.courseId);
    await Promise.all((input.units ?? []).filter((r) => this.store.unit(r.unitId) === null).map((r) => this.adopt(r.unitId, r.kind)));
    const t = clockNow();
    const deleted = input.reason === 'course_deleted';
    if (deleted && this.store.meta('torn_down_at') === null) this.store.setMeta('torn_down_at', String(t));
    const closed: string[] = [];
    for (const u of this.store.units()) {
      if (u.phase !== 'open') continue;
      this.beginClose(u, deleted ? 'course_deleted' : 'manual', t);
      closed.push(u.unit_id);
    }
    this.closeFeedback();
    this.clearPulse();
    this.clearQa();
    const ended = deleted ? 'course.deleted' : 'course.archived';
    this.push(ended, { course_id: input.courseId }, 'all');
    // A socket still waiting for its hello is closed below and never gets the replay: told without a seq, because the close code
    // alone does not say whether the course was archived or deleted.
    const last = JSON.stringify({ v: 1, type: ended, seq: 0, ts: t, data: { course_id: input.courseId } });
    for (const ws of this.waitingSockets()) if (readAttachment(ws, parseAttachment)?.guestOf === undefined) this.send(ws, last);
    // Kick first: nobody stays connected while settlement runs. Seal/flush/verify continue on the alarm
    // exactly as for any other close, so no accepted write is lost; only the `closing` writes go out now.
    let kicked = 0;
    for (const { ws } of this.sockets()) {
      try {
        ws.close(CLOSE.COURSE_ENDED, 'course ended');
        kicked++;
      } catch {
        // already closing
      }
    }
    if (closed.length > 0) await this.processOutbox(clockNow(), new Set(closed));
    await this.scheduleAlarm();
    return ok({ closed, kicked });
  }

  private tornDown(): boolean {
    return this.store.meta('torn_down_at') !== null;
  }

  // ── WebSocket ────────────────────────────────────────
  /** Upgrade forwarded by the Worker after ticket + Origin + membership checks. Identity comes from the Worker. */
  override async fetch(request: Request): Promise<Response> {
    if (request.headers.get('Upgrade')?.toLowerCase() !== 'websocket') return new Response(null, { status: 426 });
    const actor = JSON.parse(request.headers.get('X-UniCou-Actor') ?? 'null') as Actor | null;
    const courseId = request.headers.get('X-UniCou-Course');
    if (actor === null || courseId === null) return new Response(null, { status: 400 });
    this.bindCourse(courseId);
    const guestOf = request.headers.get('X-UniCou-Guest-Activity') ?? undefined;
    const pair = new WebSocketPair();
    const [client, server] = [pair[0], pair[1]];
    const staff = guestOf === undefined && isStaffRole(actor.courseRole);
    const t = clockNow();
    makeRoomForSocket(
      this.ctx.getWebSockets(`user:${actor.userId}`),
      (ws) => readAttachment(ws, parseAttachment)?.connectedAt ?? Number.NEGATIVE_INFINITY,
      POLICY.LIVE_CONN_PER_USER,
    );
    this.ctx.acceptWebSocket(server, [
      guestOf !== undefined ? 'role:guest' : staff ? 'role:staff' : 'role:student',
      `user:${actor.userId}`,
    ]);
    const att: Attachment = {
      uid: actor.userId,
      staff,
      name: actor.displayName,
      locale: uiLocale(actor.locale),
      device: null,
      connectedAt: t,
      // Rounded down to the minute: sockets that expire together cost one alarm, not one each.
      expiresAt: Math.floor((t + POLICY.LIVE_CONN_MAX_AGE - Math.random() * POLICY.LIVE_CONN_AGE_JITTER) / 60_000) * 60_000,
      view: staff ? 'console' : 'student',
      rate: { start: t, count: 0 },
      waiting: true,
      ...(guestOf !== undefined ? { guestOf } : {}),
    };
    const waiting = this.waitingSockets();
    server.serializeAttachment(att);
    waiting.add(server);
    const kept = this.store.meta('sock_expiry');
    if (kept === null)
      this.refreshSocketExpiry(Number.NEGATIVE_INFINITY); // sockets from before the meta existed count too
    else if (att.expiresAt < Number(kept)) this.store.setMeta('sock_expiry', String(att.expiresAt));
    writeLiveMetric(this.env, 'connect', this.ctx.getWebSockets().length);
    await this.scheduleAlarm();
    return new Response(null, { status: 101, webSocket: client, headers: { 'Sec-WebSocket-Protocol': SUBPROTOCOL } });
  }

  override async webSocketMessage(ws: WebSocket, message: string | ArrayBuffer): Promise<void> {
    const t = clockNow();
    const att = readAttachment(ws, parseAttachment);
    if (att === null) return; // logged and closed as expired; the client redials with a current attachment
    if (t >= att.expiresAt) {
      ws.close(CLOSE.EXPIRED, 'expired');
      return;
    }
    // The window resumes from memory while the object is awake, else from the attachment's last persisted
    // state; it is written back only once wsRatePersist says so, or with another field's change below.
    const rate = wsAllow(this.rateMem.get(ws) ?? att.rate, t);
    att.rate = rate.state;
    this.rateMem.set(ws, rate.state);
    if (!rate.allowed) {
      ws.close(CLOSE.RATE, 'rate limited');
      return;
    }
    const persist = (force = false): void => {
      if (force || wsRatePersist(att.rate)) ws.serializeAttachment(att);
    };
    // No message of a client comes near this: it is not parsed at all.
    const size = typeof message === 'string' ? message.length : message.byteLength;
    let msg: { type?: unknown; data?: Record<string, unknown> };
    try {
      if (size > MAX_MESSAGE_SIZE) throw new Error('message too long');
      msg = JSON.parse(typeof message === 'string' ? message : new TextDecoder().decode(message)) as typeof msg;
    } catch {
      persist();
      this.send(ws, JSON.stringify({ v: 1, type: 'error', seq: 0, ts: t, data: { code: 'live.errBadMessage' } }));
      return;
    }
    const data = msg.data ?? {};
    switch (msg.type) {
      case 'hello': {
        const device = typeof data.device_id === 'string' ? data.device_id.slice(0, 64) : null;
        if (device !== null) {
          for (const other of this.tagged(`user:${att.uid}`)) {
            if (other === ws || readAttachment(other, parseAttachment)?.device !== device) continue;
            try {
              other.close(CLOSE.REPLACED, 'replaced');
            } catch {
              // already closing
            }
          }
        }
        att.device = device;
        this.setHome(att, data.home === true);
        persist(true);
        try {
          await this.ensureSeb();
          // Read again: a `view` sent right behind the hello may have been stored meanwhile.
          const now = readAttachment(ws, parseAttachment);
          if (now === null) return;
          // No await from here to the end of the replay: a push in between would reach the socket ahead of it.
          delete now.waiting;
          now.rate = this.rateMem.get(ws) ?? now.rate;
          ws.serializeAttachment(now);
          this.waitingSockets().delete(ws);
          this.resume(ws, now, typeof data.last_seq === 'number' ? data.last_seq : null);
        } catch (e) {
          // Left open it would look connected and never hear a stored event.
          log('warn', { msg: 'live.hello_failed', err: String(e) });
          ws.close(CLOSE.FAILED, 'hello failed');
        }
        return;
      }
      // The person opened or closed Home on another device: which way this copy hears of Home changes.
      case 'home': {
        this.setHome(att, data.alone === true);
        persist(true);
        return;
      }
      case 'view': {
        if (att.staff && (data.mode === 'console' || data.mode === 'projector')) {
          const moved = (att.view === 'projector') !== (data.mode === 'projector');
          att.view = data.mode;
          persist(true);
          if (moved) projectorSeen(this.store, this.sockets(), att.uid, t);
          await this.scheduleAlarm();
        } else persist();
        return;
      }
      default:
        persist();
        this.send(ws, JSON.stringify({ v: 1, type: 'error', seq: 0, ts: t, data: { code: 'live.errBadMessage' } }));
    }
  }

  /** Guests have no Home. */
  private setHome(att: Attachment, on: boolean): void {
    if (on && att.guestOf === undefined) att.home = true;
    else delete att.home;
  }

  /** Replay missed events if the buffer still covers last_seq, else send a snapshot (SDD §10.8). */
  private resume(ws: WebSocket, att: Attachment, lastSeq: number | null): void {
    // The newest stored event, not meta: seq is block-allocated, so meta is a ceiling ahead of it and a
    // snapshot stamped with the ceiling would swallow the next events' lower seqs on the client.
    const current = this.store.lastEventSeq();
    const oldest = this.store.oldestEventSeq();
    const t = clockNow();
    // Broadcasts are replayable from `oldest`; a student's own events only if none of theirs may have been dropped.
    const covered = (from: number) => oldest !== null && oldest <= from + 1 && (att.staff || this.store.userEvictedSeq() <= from);
    if (lastSeq !== null && lastSeq <= current && (lastSeq === current || covered(lastSeq))) {
      // The same per-frame lookups as a push, shared across the replayed events.
      this.frameCache = { units: new Map(), locked: new Map(), seb: new Map() };
      try {
        for (const e of this.store.eventsAfter(lastSeq)) {
          const data = JSON.parse(e.data_json) as unknown;
          // The student's own answers are not stored events: told where they matter to the App, before the question closes (it forgets
          // one that settled) and before a discussion begins; the rest after the replay.
          if (e.type === 'activity.closed' || e.type === 'activity.updated') {
            const { activity_id, discussion_started } = data as { activity_id: string; discussion_started?: boolean };
            if (e.type === 'activity.closed') this.sendOwnAnswers(ws, att, this.store.unit(activity_id));
            else if (discussion_started === true) this.sendOwnAnswers(ws, att, this.store.unit(activity_id), true);
          }
          if (this.canSee(att, e.audience, e.type, data)) this.send(ws, this.frameFor(att, e.type, e.seq, e.ts, data, true));
        }
        if (!att.staff) for (const u of this.store.units()) if (takesAnswers(u)) this.sendOwnAnswers(ws, att, u);
        this.sendStats(ws, att);
        this.sendAttendance(ws, att);
      } finally {
        this.frameCache = null;
      }
      return;
    }
    if (att.guestOf !== undefined) {
      // Guests re-read their own view; the snapshot only marks where the stream resumes.
      this.send(ws, JSON.stringify({ v: 1, type: 'snapshot', seq: current, ts: t, data: { activity_id: att.guestOf } }));
      return;
    }
    const snap = this.buildSnapshot({
      userId: att.uid,
      courseRole: att.staff ? 'ta' : 'student',
      displayName: att.name,
      locale: uiLocale(att.locale),
    });
    this.send(ws, JSON.stringify({ v: 1, type: 'snapshot', seq: current, ts: t, data: snap.ok ? snap.value : {} }));
  }

  /**
   * The earliest `expiresAt` of any socket, kept in meta so neither the alarm nor an answer has to read every
   * attachment. It may be too early (a socket left), never too late: expireSockets recomputes it when it passes.
   */
  private socketExpiry(): number | null {
    const kept = this.store.meta('sock_expiry');
    if (kept !== null) return Number(kept);
    // Sockets from before this meta existed: read them once.
    return this.refreshSocketExpiry(Number.NEGATIVE_INFINITY);
  }

  /** Recomputes the earliest expiry among sockets that are not yet expired at `t`; stores and returns it (null = none). */
  private refreshSocketExpiry(t: number): number | null {
    let min: number | null = null;
    for (const { att } of this.sockets()) if (att.expiresAt > t && (min === null || att.expiresAt < min)) min = att.expiresAt;
    if (min === null) this.store.deleteMeta('sock_expiry');
    else this.store.setMeta('sock_expiry', String(min));
    return min;
  }

  private expireSockets(t: number): void {
    const kept = this.store.meta('sock_expiry');
    if (kept !== null && t < Number(kept)) return;
    for (const { ws, att } of this.sockets()) {
      if (t < att.expiresAt) continue;
      try {
        ws.close(CLOSE.EXPIRED, 'expired');
      } catch {
        // already closing
      }
    }
    this.refreshSocketExpiry(t);
  }

  override webSocketClose(ws: WebSocket): void {
    // Hibernation API: attachments go away with the socket.
    this.waiting?.delete(ws);
  }
}

/**
 * Every entry point (RPC from the Worker, alarm, fetch, WebSocket message) runs in its own database scope: its clients are opened
 * for it and closed when it ends (a Worker I/O context may not reuse another's sockets; see withDb in src/db).
 */
const ENTRY_POINTS = [
  'syncSeb',
  'openAttendance',
  'closeAttendance',
  'openActivity',
  'closeActivity',
  'updateActivityLive',
  'submitAnswer',
  'startDiscussion',
  'holdForDecision',
  'submitSet',
  'resetActivity',
  'requestDeleteUnit',
  'submitExam',
  'putExamDraft',
  'endClassSession',
  'snapshot',
  'settle',
  'alarm',
  'syncExamWindows',
  'openMakeup',
  'submitPeerReview',
  'setFeedback',
  'resetFeedback',
  'sendFeedback',
  'startPulse',
  'endPulse',
  'sendPulse',
  'setQa',
  'clearQaWall',
  'askQa',
  'voteQa',
  'moderateQa',
  'teardown',
  'fetch',
  'webSocketMessage',
] as const;
for (const name of ENTRY_POINTS) {
  const proto = CourseLive.prototype as unknown as Record<string, (this: CourseLive, ...args: unknown[]) => Promise<unknown>>;
  const original = proto[name];
  if (original === undefined) throw new Error(`CourseLive.${name} is not a method`);
  proto[name] = function (this: CourseLive, ...args: unknown[]) {
    return withDb(this.ctx, () => original.apply(this, args));
  };
}

/**
 * The window a content frame belongs to, or null when it is sent at once. `merge` joins a held frame of one audience with the
 * next one. Keys: `reply:<topic>`, `sub:<assignment>`, `changed:<scope>`.
 */
function windowOf(
  type: ContentType,
  d: Record<string, unknown> | undefined,
): { key: string; ms: number; merge: (a: ContentTarget, b: ContentTarget) => ContentTarget } | null {
  if (d === undefined) return null;
  if (type === 'discussion.changed' && d.op === 'reply_add' && typeof d.id === 'string')
    return { key: `reply:${d.id}`, ms: POLICY.LIVE_HINT_COALESCE_MS, merge: (a, b) => mergeRows(a, b, 'replies') };
  if (type === 'submission.changed' && d.op === 'submit' && typeof d.id === 'string')
    return { key: `sub:${d.id}`, ms: POLICY.LIVE_CHANGED_COALESCE_MS, merge: (a, b) => mergeRows(a, b, 'rows') };
  if (type === 'course.changed' && typeof d.scope === 'string')
    return { key: `changed:${d.scope}`, ms: POLICY.LIVE_CHANGED_COALESCE_MS, merge: mergeChanged };
  return null;
}

/** The window whose held frames must go out before this (non-windowed) frame, and the type they are sent as. */
function flushKeyOf(type: ContentType, d: Record<string, unknown> | undefined): { key: string; type: ContentType } | null {
  if (d === undefined || typeof d.id !== 'string') return null;
  if (type === 'discussion.changed' && d.op === 'reply_delete') return { key: `reply:${d.id}`, type: 'discussion.changed' };
  if (type === 'submission.changed' && d.op === 'grade') return { key: `sub:${d.id}`, type: 'submission.changed' };
  return null;
}

/** Two held-back frames of one audience as one: their `field` arrays joined, or dropped (a hint) past the batch or byte cap. */
function mergeRows(a: ContentTarget, b: ContentTarget, field: 'replies' | 'rows'): ContentTarget {
  const ra = a.data[field];
  const rb = b.data[field];
  const joined = Array.isArray(ra) && Array.isArray(rb) ? [...(ra as unknown[]), ...(rb as unknown[])] : null;
  const { [field]: _dropped, ...base } = b.data;
  const ok =
    joined !== null && joined.length <= POLICY.LIVE_CONTENT_BATCH_MAX && JSON.stringify(joined).length <= POLICY.LIVE_CONTENT_MAX_BYTES;
  return { to: a.to, data: ok ? { ...base, [field]: joined } : base };
}

/** Two held-back `course.changed` hints of one scope as one: the newest `rev`; `id` only when both name the same one. */
function mergeChanged(a: ContentTarget, b: ContentTarget): ContentTarget {
  const { id: ia, rev: ra, ...rest } = a.data;
  const { id: ib, rev: rb } = b.data;
  const rev = typeof ra === 'number' && typeof rb === 'number' ? Math.max(ra, rb) : undefined;
  return { to: a.to, data: { ...rest, ...(ia !== undefined && ia === ib ? { id: ia } : {}), ...(rev === undefined ? {} : { rev }) } };
}

/** DO name for a course (SDD §10.1). */
export const liveObjectName = (courseId: string) => `course:${courseId}`;
