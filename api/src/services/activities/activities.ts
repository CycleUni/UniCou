/**
 * Question bank (T-QST-01～06; SDD §11.1). draft/ready are edited freely; once an activity has been
 * played, content (prompt, options, correct answers, anonymity) is frozen — only title and folder move.
 * Statuses from `open` on belong to the CourseLive DO.
 */
import { imageRetentionJson } from './imageRetention';
import { notifyExamRow } from '../exams/liveExams';
import { isLive, keyHeld, LIVE } from '../../durable-objects/live/policies/keyLock';
import { drawValues, expectedAnswer, fillPrompt, itemSeed, valueSeed } from '../../durable-objects/live/policies/numeric';
import { shownCards } from '../../durable-objects/live/policies/ordering';
import { assertOrderingEnabled } from './ordering';
import { hasSpecKey, specFields, storedType, type ItemType } from '../../durable-objects/live/policies/questionTypes';
import { itemType } from '../../db/itemType';
import { and, asc, desc, eq, exists, gte, inArray, isNotNull, isNull, ne, or, sql, type AnyColumn, type SQL } from 'drizzle-orm';
import {
  activities,
  activityGroupSnapshots,
  activityItems,
  courses,
  createDb,
  examWindows,
  files,
  folders,
  groups,
  itemOptions,
  type Database,
  runBatch,
  writtenRows,
  type Statement,
} from '../../db';
import { read, readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import type { ExamTimeFor } from '../../durable-objects/live/CourseLive';
import { peerConfigOf, peerCriteriaStmt } from '../../durable-objects/live/units/peer';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { defaultTitleText, renderSnapshotGroupName, type DefaultTitleKind } from '../../lib/defaultNames';
import { type UiLocale } from '../../lib/localeText';
import { POLICY } from '../../lib/policy';
import { inIds, inList, jsonCol, jsonRows, outer, type Ids } from '../../lib/sql';
import { now } from '../../lib/time';
import {
  DEFAULT_EXAM_SETTINGS,
  examSettingsOf,
  paperShape,
  type DrawGroup,
  type ExamSettings,
} from '../../durable-objects/live/policies/exam';
import { liveStub, notifyCourseChanged, unwrap } from '../live/liveClient';
import {
  SINGLE_ITEM_KINDS,
  type CreateActivityInput,
  type ExamSettingsInput,
  type ItemInput,
  type MisconceptionsInput,
  type UpdateActivityInput,
} from '../../schemas/activities';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { promptCols, studentTitles, titleFromPrompt, viewerTitle } from './titles';
import { examStudentView } from '../exams/exams';
import { effectiveExamSettings, noLimitsRead } from '../exams/limits';
import {
  liveExamTimes,
  makeupToOpen,
  myWindowRead,
  myWindowsSelect,
  startMakeup,
  studentExamStatus,
  windowsOfRuns,
  type WindowRecord,
} from '../exams/windows';
import { bumpStatsRev } from '../roster/members';
import { firstApplied, writeCounted, writeTogether } from '../../lib/writeTogether';
import { nothing } from '../../db/read';
import { myPeerGroup, peerAsInput, peerCriteriaInsert, peerSettingsJson, replacePeer, type PeerConfig } from '../peer/peer';

export { isLive, LIVE };
/** What a student may see of an activity's life: from its opening on. */
const SHOWN = [...LIVE, 'closed'] as const;
export const SETTLING = ['closing', 'flushing', 'flush_failed'] as const;

import { localeOf } from '../accounts/users';
import { isStaffOf, restorable } from '../courses/membership';
/** A user's stored locale: reuses the authenticated request context when possible, avoiding a repeat DB read. */
export { localeOf };

/**
 * T-EXAM-14: the students of a running restricted make-up reopen (null = none running). The DO then holds only their rows;
 * everybody else's paper is the frozen D1 base, so reads for them (and whole-run reads) go to D1 (SDD §22.32.3).
 */
export function makeupUsers(r: Pick<ActivityRow, 'makeup_base_json'>): string[] | null {
  if (r.makeup_base_json == null) return null;
  try {
    const v = JSON.parse(r.makeup_base_json) as { user_ids?: unknown };
    return Array.isArray(v.user_ids) ? v.user_ids.filter((x): x is string => typeof x === 'string') : [];
  } catch {
    return [];
  }
}

/** Whether a read for `userId` (undefined = the whole run) is served by the DO: live, and not outside a running make-up. */
export function readsLive(r: Pick<ActivityRow, 'status' | 'makeup_base_json'>, userId?: string): boolean {
  if (!isLive(r.status)) return false;
  const m = makeupUsers(r);
  return m === null || (userId !== undefined && m.includes(userId));
}
export const isSettling = (s: string) => (SETTLING as readonly string[]).includes(s);

export interface ActivityRow {
  id: string;
  course_id: string;
  folder_id: string | null;
  kind: 'question' | 'quick' | 'set' | 'exam' | 'peer';
  title: string;
  /** System default title marker (0012); null/absent = a chosen title. */
  title_kind?: string | null;
  title_arg?: string | null;
  status: 'draft' | 'ready' | 'scheduled' | 'open' | 'closing' | 'flushing' | 'flush_failed' | 'closed';
  answer_mode: 'individual' | 'group';
  anonymous: number;
  allow_revise: number;
  revealed: number;
  show_names: number;
  duration_sec: number | null;
  /** T-LIVE-14: set while `scheduled`. */
  scheduled_open_at?: number | null;
  scheduled_close_at?: number | null;
  /** Public play (0002). */
  public_enabled?: number;
  public_code?: string | null;
  opened_at: number | null;
  ends_at: number | null;
  closed_at: number | null;
  hard_close_at: number | null;
  close_reason: string | null;
  status_changed_at: number;
  flushed_at: number | null;
  response_count: number | null;
  submission_count: number | null;
  class_session_id: string | null;
  run_no: number;
  rev: number;
  created_at: number;
  updated_at: number;
  /** quick: idempotency key; exam: ExamSettings (M5-B06). */
  settings_json?: string | null;
  /** 0004: JSON array of tags (SDD §22.27). */
  tags_json?: string | null;
  /** 0009 (T-EXAM-14, SDD §22.32.3): when the class period ended; set while extended students still write. */
  general_ended_at?: number | null;
  /** 0009: first reveal of this run (never cleared by un-revealing; a reset clears it). */
  first_revealed_at?: number | null;
  /** 0009: `{user_ids}` while a restricted make-up reopen runs. */
  makeup_base_json?: string | null;
}

export interface ItemRow {
  id: string;
  activity_id: string;
  sort: number;
  type: ItemType;
  /** SDD §22.53: the definition of a newer type, answer key included. */
  spec_json: string | null;
  prompt: string;
  max_chars: number;
  require_image: number;
  media_file_id: string | null;
  /** M5-B06 (exam). */
  points: number | null;
  explanation_file_id: string | null;
  /** T-QST-13. */
  allow_other: number;
  /** T-EXAM-07: accepted answers of an exam text item, one per line (null = graded by hand). */
  correct_text: string | null;
  /** SDD §22.58: the run in which this item is given full credit (null = none). */
  full_credit_run: number | null;
  /** SDD §22.96: heading of the item's part (null = outside any part). */
  section: string | null;
  /** T-EXAM-13: the item's draw group key (null = every student gets it). */
  draw_group: string | null;
  /** SDD §22.56.1: the marking reference. Staff only, whatever has been revealed. */
  teacher_note: string | null;
}

export interface OptionRow {
  id: string;
  item_id: string;
  sort: number;
  label: string;
  is_correct: number;
  media_file_id: string | null;
  misconception: string | null;
}

export interface FullActivity {
  row: ActivityRow;
  items: (ItemRow & { options: OptionRow[] })[];
  /** M5-B07: mode and criteria of a `peer` activity. */
  peer?: PeerConfig;
}

/** A boolean-mode column read back as its stored 0/1 (ActivityRow / ItemRow / OptionRow keep the D1 shape). */
const flag = (c: AnyColumn) => sql<number>`${c}`;

/** Every activities column (`SELECT *`) in the snake_case, 0/1 shape of ActivityRow. */
export const activityRowCols = {
  id: activities.id,
  course_id: activities.courseId,
  folder_id: activities.folderId,
  kind: activities.kind,
  title: activities.title,
  status: activities.status,
  answer_mode: activities.answerMode,
  anonymous: flag(activities.anonymous),
  // An exam's hand-in is final (SDD §22.94), also one stored with revising on.
  allow_revise: sql<number>`CASE WHEN ${activities.kind} = 'exam' THEN 0 ELSE ${activities.allowRevise} END`,
  revealed: flag(activities.revealed),
  show_names: flag(activities.showNames),
  duration_sec: activities.durationSec,
  scheduled_open_at: activities.scheduledOpenAt,
  scheduled_close_at: activities.scheduledCloseAt,
  opened_at: activities.openedAt,
  ends_at: activities.endsAt,
  closed_at: activities.closedAt,
  hard_close_at: activities.hardCloseAt,
  close_reason: activities.closeReason,
  status_changed_at: activities.statusChangedAt,
  flushed_at: activities.flushedAt,
  response_count: activities.responseCount,
  submission_count: activities.submissionCount,
  class_session_id: activities.classSessionId,
  run_no: activities.runNo,
  settings_json: activities.settingsJson,
  rev: activities.rev,
  created_by: activities.createdBy,
  created_at: activities.createdAt,
  updated_at: activities.updatedAt,
  deleted_at: activities.deletedAt,
  public_enabled: flag(activities.publicEnabled),
  public_code: activities.publicCode,
  tags_json: activities.tagsJson,
  general_ended_at: activities.generalEndedAt,
  first_revealed_at: activities.firstRevealedAt,
  makeup_base_json: activities.makeupBaseJson,
  title_kind: activities.titleKind,
  title_arg: activities.titleArg,
};

const itemRowCols = {
  id: activityItems.id,
  activity_id: activityItems.activityId,
  sort: activityItems.sort,
  type: itemType,
  spec_json: activityItems.specJson,
  prompt: activityItems.prompt,
  max_chars: activityItems.maxChars,
  require_image: flag(activityItems.requireImage),
  media_file_id: activityItems.mediaFileId,
  points: activityItems.points,
  explanation_file_id: activityItems.explanationFileId,
  allow_other: flag(activityItems.allowOther),
  correct_text: activityItems.correctText,
  draw_group: activityItems.drawGroup,
  full_credit_run: activityItems.fullCreditRun,
  section: activityItems.section,
  teacher_note: activityItems.teacherNote,
};

const optionRowCols = {
  id: itemOptions.id,
  item_id: itemOptions.itemId,
  sort: itemOptions.sort,
  label: itemOptions.label,
  is_correct: flag(itemOptions.isCorrect),
  media_file_id: itemOptions.mediaFileId,
  misconception: itemOptions.misconception,
};

const liveActivity = (id: string | SQL) => and(eq(activities.id, id), isNull(activities.deletedAt));

/** The activity's own row (null: gone or never there), for routes that need no items; rides the sign-in check like `activityRead`. */
export const activityRowRead = (db: Database, id: string): Read<ActivityRow | null> =>
  read([db.select(activityRowCols).from(activities).where(liveActivity(id)).limit(1)], ([rows]) => rows[0] ?? null);

export async function getActivityRow(env: Env, id: string): Promise<ActivityRow | null> {
  const db = createDb(env.UNICOU_DB);
  return runRead(db, activityRowRead(db, id));
}

const peerModeOf = (settingsJson: string | null): unknown =>
  settingsJson === null ? null : (JSON.parse(settingsJson) as { peer_mode?: unknown }).peer_mode;

/** The activity with its items, options and peer criteria, all in one statement; null: gone or never there. */
export function activityRead(db: Database, id: string | SQL): Read<FullActivity | null> {
  return read(
    [
      db.select(activityRowCols).from(activities).where(liveActivity(id)),
      db
        .select(itemRowCols)
        .from(activityItems)
        .where(eq(activityItems.activityId, id))
        .orderBy(asc(activityItems.sort), asc(activityItems.id)),
      db
        .select(optionRowCols)
        .from(itemOptions)
        .innerJoin(activityItems, eq(activityItems.id, itemOptions.itemId))
        .where(eq(activityItems.activityId, id))
        .orderBy(asc(itemOptions.sort), asc(itemOptions.id)),
      peerCriteriaStmt(db, id),
    ],
    ([[row], items, options, criteria]) =>
      row === undefined
        ? null
        : {
            row,
            items: items.map((i) => ({ ...i, options: options.filter((o) => o.item_id === i.id) })),
            ...(row.kind === 'peer' ? { peer: peerConfigOf(peerModeOf(row.settings_json), criteria) } : {}),
          },
  );
}

/** An activity a read found, or 404. */
export function found<T>(a: T | null): T {
  if (a === null) throw new AppError('common.errNotFound');
  return a;
}

export async function loadActivity(env: Env, id: string): Promise<FullActivity> {
  const db = createDb(env.UNICOU_DB);
  return found(await runRead(db, activityRead(db, id)));
}

/** Items back in input form (duplicate, readiness). */
export function itemsAsInput(a: FullActivity): ItemInput[] {
  return a.items.map((i) => ({
    type: i.type,
    prompt: i.prompt,
    max_chars: i.max_chars,
    require_image: i.require_image === 1,
    allow_other: i.allow_other === 1,
    media_file_id: i.media_file_id,
    points: i.points,
    explanation_file_id: i.explanation_file_id,
    correct_text: i.correct_text,
    draw_group: i.draw_group,
    section: i.section,
    teacher_note: i.teacher_note,
    ...specFields(i.type, i.spec_json),
    options: i.options.map((o) => ({
      label: o.label,
      is_correct: o.is_correct === 1,
      media_file_id: o.media_file_id,
      misconception: o.misconception,
    })),
  }));
}

/** M5-B06: exam settings of an exam activity (null for other kinds). */
function omitDrawGroups(s: ExamSettings): Omit<ExamSettings, 'draw_groups'> {
  const { draw_groups: _groups, ...rest } = s;
  return rest;
}

/**
 * Exam settings to store: what was sent, and for the keys an older App does not send, what is stored (SDD §22.94).
 * `latest_end_at` goes only with `personal`.
 */
function mergedExamSettings(input: ExamSettingsInput | undefined, stored: ExamSettings | null): ExamSettings {
  const base = stored ?? DEFAULT_EXAM_SETTINGS;
  const timing = input?.timing ?? base.timing;
  if (timing === 'class' && input?.latest_end_at != null)
    throw new AppError('common.errValidation', { extra: { fields: { 'exam.latest_end_at': 'exam.validation.latestEndAt' } } });
  return examSettingsOf(
    JSON.stringify({
      ...input,
      review: input?.review ?? base.review,
      timing,
      latest_end_at: timing === 'class' ? null : input?.latest_end_at === undefined ? base.latest_end_at : input.latest_end_at,
      score_on_submit: input?.score_on_submit ?? base.score_on_submit,
      cover_on_blur: input?.cover_on_blur ?? base.cover_on_blur,
      watermark: input?.watermark ?? base.watermark,
    }),
  );
}

export function examSettingsOfRow(r: ActivityRow): ExamSettings | null {
  return r.kind === 'exam' ? examSettingsOf(r.settings_json) : null;
}

/**
 * What of a newer type's definition a viewer gets. Staff: all of it. Students: hotspot regions with the other keys;
 * of a numeric item never the ranges or the formula — their own prompt, and their own answer once keys show.
 */
function specView(i: ItemRow, view: 'staff' | 'student', showCorrect: boolean, seed: string | null) {
  const spec = specFields(i.type, i.spec_json);
  // P1-31: everyone gets the shuffled cards; the correct order is the key.
  if (spec.ordering !== undefined) return { cards: shownCards(spec.ordering), ...(view === 'staff' || showCorrect ? spec : {}) };
  if (view === 'staff') return spec;
  if (i.type !== 'numeric') return showCorrect ? spec : {};
  if (spec.numeric === undefined || seed === null) return { pending_values: true as const };
  const values = drawValues(spec.numeric, itemSeed(seed, i.id));
  return {
    prompt: fillPrompt(i.prompt, spec.numeric, values),
    ...(showCorrect ? { expected: expectedAnswer(spec.numeric, values) } : {}),
  };
}

/** Staff see everything; students never see correct answers before `revealed`, nor before it settled (S-LIVE, T-LIVE-07). */
export function toActivityJson(
  a: FullActivity,
  view: 'staff' | 'student',
  extra: {
    myGroup?: MyGroup | null;
    peerGroup?: Awaited<ReturnType<typeof myPeerGroup>>;
    answered?: boolean;
    /** The student reading: a numeric item shows their values. */
    userId?: string;
    /** The viewer's locale, for a marked default title and the neutral exam title. */
    locale?: UiLocale;
    /** The exam page's limits are lifted for the student reading. */
    noLimits?: boolean;
  } = {},
) {
  const r = a.row;
  // Who answers: the student, or in a group activity their group (none = no values yet).
  const respondent =
    extra.userId === undefined
      ? null
      : r.answer_mode === 'group'
        ? extra.myGroup
          ? `g:${extra.myGroup.group_id}`
          : null
        : `u:${extra.userId}`;
  const seed = respondent === null ? null : valueSeed(r.id, r.run_no, respondent);
  // Not settled: a student sees the key only once they have answered (as CourseLive.keyLocked does live).
  const settings = examSettingsOfRow(r);
  // SDD §22.94: only `full` ever shows an exam's key and explanations.
  const showCorrect =
    view === 'staff' ||
    (r.revealed === 1 && !keyHeld(r.kind, r.status, extra.answered === true) && (settings === null || settings.review === 'full'));
  // Draw groups (titles, picks) are staff only (SDD §22.32.12): a student sees items_per_student and their own items.
  // And the page's limits as they apply to them.
  const exam =
    settings !== null && view === 'student' ? omitDrawGroups(effectiveExamSettings(settings, extra.noLimits === true)) : settings;
  return {
    id: r.id,
    course_id: r.course_id,
    folder_id: r.folder_id,
    kind: r.kind,
    title: viewerTitle(
      view,
      r,
      a.items.map((i) => i.prompt),
      extra.locale ?? 'zh-TW',
    ),
    status: r.status,
    answer_mode: r.answer_mode,
    ...(extra.myGroup !== undefined ? { my_group: extra.myGroup } : {}),
    ...(exam !== null ? { exam, total_points: totalPoints(a), items_per_student: itemsPerStudent(a) } : {}),
    anonymous: r.anonymous === 1,
    allow_revise: r.allow_revise === 1,
    revealed: r.revealed === 1,
    ...(view === 'staff'
      ? {
          show_names: r.show_names === 1,
          rev: r.rev,
          response_count: r.response_count,
          submission_count: r.submission_count,
          close_reason: r.close_reason,
          scheduled_open_at: r.scheduled_open_at ?? null,
          scheduled_close_at: r.scheduled_close_at ?? null,
          public_enabled: r.public_enabled === 1,
          public_code: r.public_code ?? null,
          tags: tagsOf(r.tags_json),
        }
      : {}),
    duration_sec: r.duration_sec,
    opened_at: r.opened_at,
    ends_at: r.ends_at,
    closed_at: r.closed_at,
    run_no: r.run_no,
    created_at: r.created_at,
    items: a.items.map((i) => ({
      id: i.id,
      type: i.type,
      prompt: i.prompt,
      max_chars: i.max_chars,
      require_image: i.type === 'image' || i.require_image === 1,
      allow_other: i.allow_other === 1,
      media_file_id: i.media_file_id,
      // SDD §22.96: with the item itself, so whoever may not see the item sees no heading either.
      ...(i.section !== null ? { section: i.section } : {}),
      // Not `showCorrect`: that is true for students once the answers are out.
      ...(view === 'staff' && i.teacher_note !== null ? { teacher_note: i.teacher_note } : {}),
      // P1-5 / P1-6: the definition holds the answer key.
      ...specView(i, view, showCorrect, seed),
      ...(exam !== null
        ? // S-EXAM-02: the explanation file is visible to students only after reveal.
          // T-EXAM-07: a text item's key follows the same rule as choice keys.
          {
            points: i.points,
            // T-EXAM-13: staff see each item's draw group; students never see the pool.
            ...(view === 'staff' ? { draw_group: i.draw_group } : {}),
            explanation_file_id: showCorrect ? i.explanation_file_id : null,
            ...(i.type === 'text' ? { correct_text: showCorrect ? i.correct_text : null } : {}),
          }
        : {}),
      options: i.options.map((o) => ({
        id: o.id,
        label: o.label,
        media_file_id: o.media_file_id,
        ...(showCorrect ? { is_correct: o.is_correct === 1 } : {}),
        // SDD §22.41.1: staff only, whatever has been revealed.
        ...(view === 'staff' ? { misconception: o.misconception } : {}),
      })),
    })),
    // M5-B07 (T-PEER-01/02): criteria are public (students need them to rate); students also get their group.
    ...(a.peer !== undefined
      ? { peer: { mode: a.peer.mode, criteria: a.peer.criteria, ...(extra.peerGroup !== undefined ? { my_group: extra.peerGroup } : {}) } }
      : {}),
  };
}

/** Tags out of activities.tags_json (missing or malformed → []). */
export function tagsOf(json: string | null | undefined): string[] {
  if (!json) return [];
  try {
    const v = JSON.parse(json) as unknown;
    return Array.isArray(v) ? v.filter((t): t is string => typeof t === 'string') : [];
  } catch {
    return [];
  }
}

/** Tags for activities.tags_json: null when there are none. */
export const tagsJsonOf = (tags: readonly string[] | undefined): string | null =>
  tags === undefined || tags.length === 0 ? null : JSON.stringify(tags);

/** Each student's total of an exam (T-EXAM-01): Σ fixed items + Σ pick × group points (T-EXAM-13, SDD §22.32.2). */
export function totalPoints(a: FullActivity): number {
  return paperShape(a.items, examSettingsOf(a.row.settings_json).draw_groups).total_points;
}

/** Items each student answers: fixed items + Σ pick (T-EXAM-13); every item for other kinds. */
export function itemsPerStudent(a: FullActivity): number {
  return a.row.kind === 'exam' ? paperShape(a.items, examSettingsOf(a.row.settings_json).draw_groups).items_per_student : a.items.length;
}

/**
 * T-EXAM-13 edit rules (SDD §22.32.2): items name existing groups only, a group has 1 ≤ pick ≤ its items, and its
 * items carry the same points (every student's total is the same). Other kinds take no draw group.
 */
export function assertDrawGroups(
  kind: ActivityRow['kind'],
  items: readonly Pick<ItemInput, 'draw_group' | 'points'>[] | undefined,
  groups: readonly DrawGroup[],
): void {
  if (items === undefined) return;
  const fields: Record<string, string> = {};
  const keys = new Set(kind === 'exam' ? groups.map((g) => g.key) : []);
  items.forEach((it, i) => {
    if (it.draw_group != null && !keys.has(it.draw_group)) fields[`items.${i}.draw_group`] = 'exam.validation.drawGroupUnknown';
  });
  if (kind === 'exam')
    groups.forEach((g, gi) => {
      const members = items.filter((it) => it.draw_group === g.key);
      if (members.length === 0 || g.pick > members.length) fields[`exam.draw_groups.${gi}.pick`] = 'exam.validation.drawPick';
      else if (new Set(members.map((it) => it.points ?? null)).size > 1) fields[`exam.draw_groups.${gi}`] = 'exam.validation.drawPoints';
    });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });
}

export interface MyGroup {
  group_id: string;
  group_name: string;
}

/** The student's group in the D-14 snapshot of the activity's current run (null: in none, cannot answer), to be named for the viewer. */
export function myGroupRead(db: Database, activityId: string, userId: string): Read<(locale: UiLocale) => MyGroup | null> {
  const s = activityGroupSnapshots;
  return read(
    [
      db
        .select({ group_id: s.groupId, group_name: s.groupName, default_number: groups.defaultNumber, current_name: groups.name })
        .from(s)
        .innerJoin(activities, and(eq(activities.id, s.activityId), eq(activities.runNo, s.runNo)))
        .leftJoin(groups, eq(groups.id, s.groupId))
        .where(and(eq(s.activityId, activityId), eq(s.userId, userId)))
        .limit(1),
    ],
    ([[row]]) =>
      (locale) =>
        row === undefined
          ? null
          : { group_id: row.group_id, group_name: renderSnapshotGroupName(row.group_name, row.default_number, row.current_name, locale) },
  );
}

type SnapshotGroup = { id: string; name: string; user_ids: string[] };

/** Snapshotted groups of a run with their members (D-14), to be named for the viewer. */
export function snapshotGroupsRead(db: Database, activityId: string, runNo: number, locale: UiLocale = 'zh-TW'): Read<SnapshotGroup[]> {
  const s = activityGroupSnapshots;
  return read(
    [
      db
        .select({
          group_id: s.groupId,
          group_name: s.groupName,
          user_id: s.userId,
          default_number: groups.defaultNumber,
          current_name: groups.name,
        })
        .from(s)
        .leftJoin(groups, eq(groups.id, s.groupId))
        .where(and(eq(s.activityId, activityId), eq(s.runNo, runNo)))
        .orderBy(asc(s.groupId), asc(s.userId)),
    ],
    ([rows]) => {
      const byId = new Map<string, SnapshotGroup>();
      for (const m of rows) {
        const g = byId.get(m.group_id) ?? {
          id: m.group_id,
          name: renderSnapshotGroupName(m.group_name, m.default_number, m.current_name, locale),
          user_ids: [],
        };
        g.user_ids.push(m.user_id);
        byId.set(m.group_id, g);
      }
      return [...byId.values()];
    },
  );
}

/**
 * What a write refers to, in one read: the folder must be one of this course, and item / option images (T-QST-10) committed
 * uploads of this course with the matching purpose (item_media / option_media). Throws a field-level validation error otherwise,
 * the folder's first.
 */
async function assertRefs(env: Env, courseId: string, folderId: string | null | undefined, items: readonly ItemInput[]): Promise<void> {
  const refs: { field: string; id: string; purpose: 'item_media' | 'option_media' | 'explanation' }[] = [];
  items.forEach((it, i) => {
    if (it.media_file_id) refs.push({ field: `items.${i}.media_file_id`, id: it.media_file_id, purpose: 'item_media' });
    if (it.explanation_file_id) refs.push({ field: `items.${i}.explanation_file_id`, id: it.explanation_file_id, purpose: 'explanation' });
    it.options.forEach((o, j) => {
      if (o.media_file_id) refs.push({ field: `items.${i}.options.${j}.media_file_id`, id: o.media_file_id, purpose: 'option_media' });
    });
  });
  const db = createDb(env.UNICOU_DB);
  const folder = db
    .select({ x: sql<number>`1` })
    .from(folders)
    .where(and(eq(folders.id, folderId ?? ''), eq(folders.courseId, courseId), isNull(folders.deletedAt)))
    .limit(1);
  const media = db
    .select({ id: files.id, purpose: files.purpose })
    .from(files)
    .where(and(inList(files.id, [...new Set(refs.map((r) => r.id))]), eq(files.courseId, courseId), eq(files.status, 'committed')));
  const inFolder = folderId !== null && folderId !== undefined;
  const reads = readTogether({
    folderOk: inFolder ? read([folder], ([rows]) => rows.length > 0) : nothing(true),
    usable: refs.length > 0 ? read([media], ([rows]) => new Map<string, string>(rows.map((f) => [f.id, f.purpose]))) : nothing(new Map()),
  });
  const { folderOk, usable } = await runRead(db, reads);
  if (!folderOk) throw new AppError('common.errValidation', { extra: { fields: { folder_id: 'activities.validation.folderNotFound' } } });
  const fields: Record<string, string> = {};
  for (const r of refs) if (usable.get(r.id) !== r.purpose) fields[r.field] = 'activities.validation.mediaNotUsable';
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });
}

/**
 * `ready` requires a playable question (SDD §11.1 draft → ready: validation passed). Returns field errors or null.
 * A quick question (T-QST-07) may have no prompt: the teacher asks it out loud.
 */
export function readinessErrors(
  items: readonly (Pick<ItemInput, 'type' | 'prompt' | 'options' | 'allow_other' | 'media_file_id' | 'hotspot' | 'numeric' | 'ordering'> & {
    points?: number | null | undefined;
  })[],
  /** `stored`: the items come from the database, where a correction may have given a single-choice item two keys (SDD §22.58). */
  opts: { promptOptional?: boolean; exam?: boolean; anonymous?: boolean; stored?: boolean } = {},
): Record<string, string> | null {
  const fields: Record<string, string> = {};
  items.forEach((it, i) => {
    if (it.prompt.trim() === '' && opts.promptOptional !== true) fields[`items.${i}.prompt`] = 'activities.validation.promptRequired';
    // M5-B06: every exam item has points; choice items need a key to be scored automatically (T-EXAM-03).
    if (opts.exam === true && (it.points === null || it.points === undefined))
      fields[`items.${i}.points`] = 'exam.validation.pointsRequired';
    if (opts.exam === true && (it.type === 'single' || it.type === 'multi') && !it.options.some((o) => o.is_correct))
      fields[`items.${i}.options`] = 'exam.validation.keyRequired';
    if (it.type === 'ordering') {
      if (it.ordering == null) fields[`items.${i}.ordering`] = 'activities.validation.orderingRequired';
      if (opts.exam === true) fields[`items.${i}.type`] = 'exam.validation.orderingNotInExam';
      return;
    }
    if (it.type === 'numeric') {
      if (it.numeric == null) fields[`items.${i}.numeric`] = 'activities.validation.numericRequired';
      // The values in an answer would tell whose it is.
      else if (opts.anonymous === true) fields[`items.${i}.type`] = 'activities.validation.numericNotAnonymous';
      return;
    }
    if (it.type === 'hotspot') {
      if (!it.media_file_id) fields[`items.${i}.media_file_id`] = 'activities.validation.hotspotImageRequired';
      if (opts.exam === true && !hasSpecKey(it)) fields[`items.${i}.hotspot`] = 'exam.validation.hotspotKeyRequired';
      return;
    }
    if (it.type === 'text' || it.type === 'image') {
      if (it.options.length > 0) fields[`items.${i}.options`] = 'activities.validation.textHasNoOptions';
      return;
    }
    if (it.options.length < 2) fields[`items.${i}.options`] = 'activities.validation.needTwoOptions';
    if (it.type === 'single' && it.options.filter((o) => o.is_correct).length > 1 && !(opts.stored === true && opts.exam === true))
      fields[`items.${i}.options`] = 'activities.validation.singleOneCorrect';
    if (it.allow_other === true && it.type !== 'single') fields[`items.${i}.allow_other`] = 'activities.validation.allowOtherType';
  });
  return Object.keys(fields).length > 0 ? fields : null;
}

/** P1-31: ordering is a formative diagnosis with no score, so a scored paper cannot hold one, even as a draft. */
function assertNoExamOrdering(kind: string, items: readonly { type: string }[] | undefined): void {
  if (kind !== 'exam') return;
  const i = items?.findIndex((it) => it.type === 'ordering') ?? -1;
  if (i >= 0)
    throw new AppError('common.errValidation', { extra: { fields: { [`items.${i}.type`]: 'exam.validation.orderingNotInExam' } } });
}

/**
 * The items and their options: one insert each, however many there are, and only [when] it holds. insert().select(sql) lists every column in table order.
 */
function itemStmts(db: Database, activityId: string, items: readonly ItemInput[], when: SQL = sql`TRUE`): Statement[] {
  if (items.length === 0) return [];
  const ids = items.map(() => uuidv7());
  const rows = items.map((it, i) => {
    const stored = storedType(it);
    return {
      id: ids[i],
      sort: i,
      type: stored.type,
      ext: stored.extType,
      kind: stored.extKind,
      spec: stored.specJson,
      prompt: it.prompt,
      media: it.media_file_id ?? null,
      points: it.points ?? null,
      correct: it.correct_text ?? null,
      image: it.type === 'image' || it.require_image === true,
      max: it.max_chars ?? POLICY.TEXT_ANSWER_MAX_CHARS,
      explanation: it.explanation_file_id ?? null,
      other: it.type === 'single' && it.allow_other === true,
      draw: it.draw_group ?? null,
      section: it.section ?? null,
      note: it.teacher_note ?? null,
    };
  });
  const options = items.flatMap((it, i) =>
    it.options.map((o, sort) => ({
      id: uuidv7(),
      item: ids[i],
      sort,
      label: o.label,
      media: o.media_file_id ?? null,
      correct: o.is_correct,
      idea: o.misconception ?? null,
    })),
  );
  const c = (key: string) => jsonCol('j', key);
  const stmts: Statement[] = [
    db.insert(activityItems).select(
      sql`SELECT ${c('id')}, ${activityId}, ${c('sort')}, ${c('type')}, ${c('prompt')}, ${c('media')}, ${c('points')}, ${c('correct')},
                 ${c('image')}, ${c('max')}, ${c('explanation')}, ${c('other')}, ${c('draw')}, ${c('ext')}, ${c('spec')}, NULL, ${c('kind')}, ${c('section')}, ${c('note')}
            FROM ${jsonRows(JSON.stringify(rows), 'j', ['media:text', 'points:double precision', 'correct:text', 'explanation:text', 'draw:text', 'ext:text', 'spec:text', 'kind:text', 'section:text', 'note:text'])}
           WHERE ${when}`,
    ),
  ];
  if (options.length > 0)
    stmts.push(
      db.insert(itemOptions).select(
        sql`SELECT ${c('id')}, ${c('item')}, ${c('sort')}, ${c('label')}, ${c('media')}, ${c('correct')}, ${c('idea')}
              FROM ${jsonRows(JSON.stringify(options), 'j', ['media:text', 'idea:text'])}
             WHERE ${when}`,
      ),
    );
  return stmts;
}

/** `question` / `quick` hold exactly one item; `set` holds 1…ITEMS_PER_ACTIVITY_MAX (schema-checked). */
export function assertItemCount(kind: ActivityRow['kind'], items: readonly ItemInput[] | undefined): void {
  if (items !== undefined && (SINGLE_ITEM_KINDS as readonly string[]).includes(kind) && items.length !== 1)
    throw new AppError('common.errValidation', { extra: { fields: { items: 'activities.validation.questionNeedsOneItem' } } });
}

/**
 * SDD §22.27: an exam never offers "Other" (a free answer cannot be scored and would always count as wrong).
 * Checked on every write that sends items, whatever the status; items stored before this rule are left as is.
 */
export function assertNoExamOther(kind: ActivityRow['kind'], items: readonly Pick<ItemInput, 'allow_other'>[] | undefined): void {
  if (kind !== 'exam' || items === undefined) return;
  const fields: Record<string, string> = {};
  items.forEach((it, i) => {
    if (it.allow_other === true) fields[`items.${i}.allow_other`] = 'exam.validation.noOther';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });
}

/** T-EXAM-07: only scored exams take a text key (a question set's text items stay unscored, SDD §22.31). */
export function assertTextKeys(kind: ActivityRow['kind'], items: readonly ItemInput[] | undefined): void {
  if (kind === 'exam' || items === undefined) return;
  const fields: Record<string, string> = {};
  items.forEach((it, i) => {
    if (it.correct_text !== undefined && it.correct_text !== null) fields[`items.${i}.correct_text`] = 'exam.validation.keyExamOnly';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });
}

/** SDD §22.96: only exams and question sets have parts. */
export function assertSections(kind: ActivityRow['kind'], items: readonly Pick<ItemInput, 'section'>[] | undefined): void {
  if (kind === 'exam' || kind === 'set' || items === undefined) return;
  const fields: Record<string, string> = {};
  items.forEach((it, i) => {
    if (it.section != null) fields[`items.${i}.section`] = 'activities.validation.sectionKind';
  });
  if (Object.keys(fields).length > 0) throw new AppError('common.errValidation', { extra: { fields } });
}

/**
 * The items to store over `stored`. A client that knows parts sends `section` on its items (null = none). One that does not
 * leaves it out of all of them, and must not wipe the parts (SDD §22.96): items carry no id, so each takes the heading of the
 * stored item with the same type and prompt, else of the one in its place when the number is the same, else of the item before.
 */
export function keptSections(items: ItemInput[], stored: readonly Pick<ItemRow, 'type' | 'prompt' | 'section'>[]): ItemInput[] {
  if (items.some((it) => it.section !== undefined) || stored.every((s) => s.section === null)) return items;
  const left = new Set(stored.keys());
  const same = (it: ItemInput, k: number) => {
    const s = left.has(k) ? stored[k] : undefined;
    return s !== undefined && s.type === it.type && s.prompt === it.prompt;
  };
  const from = new Map<number, number>();
  const pair = (find: (it: ItemInput, i: number) => number | undefined) => {
    items.forEach((it, i) => {
      const k = from.has(i) ? undefined : find(it, i);
      if (k === undefined) return;
      from.set(i, k);
      left.delete(k);
    });
  };
  // Its own place first: two items may ask the same.
  pair((it, i) => (same(it, i) ? i : undefined));
  pair((it) => [...left].find((k) => same(it, k)));
  if (items.length === stored.length) pair((_it, i) => (left.has(i) ? i : undefined));
  let before: string | null = null;
  return items.map((it, i) => {
    const k = from.get(i);
    if (k !== undefined) before = stored[k]?.section ?? null;
    return { ...it, section: before };
  });
}

/** The title an activity saved without one gets, and its default marker (0012) when it is the system's. */
function defaultTitle(kind: string, items: readonly ItemInput[]): { title: string; titleKind: DefaultTitleKind | null } {
  if (kind === 'peer') return { title: defaultTitleText('untitled_peer', null, 'zh-TW'), titleKind: 'untitled_peer' };
  const p = items[0]?.prompt.trim() ?? '';
  return p === ''
    ? { title: defaultTitleText('untitled', null, 'zh-TW'), titleKind: 'untitled' }
    : { title: titleFromPrompt(p), titleKind: null };
}

// ── create (T-QST-01～05) ───────────────────────────────
export async function createActivity(env: Env, courseId: string, actorId: string, input: CreateActivityInput, meta: RequestMeta) {
  return toActivityJson(await insertActivity(env, courseId, actorId, input, meta), 'staff', { locale: await localeOf(env, actorId) });
}

/** Checks and stores a new activity; the answer is the stored one, for a caller that goes on with it. */
export async function insertActivity(
  env: Env,
  courseId: string,
  actorId: string,
  input: CreateActivityInput,
  meta: RequestMeta,
  /**
   * `titleKind`/`titleArg`: a caller-made default title (quick, duplicate), marked as the system's (0012).
   * `stored`: the items are another activity's, not a teacher's input (readinessErrors).
   */
  extra: { settingsJson?: string; titleKind?: DefaultTitleKind | null; titleArg?: string | null; stored?: boolean } = {},
): Promise<FullActivity> {
  assertItemCount(input.kind, input.items);
  assertNoExamOther(input.kind, input.items);
  assertNoExamOrdering(input.kind, input.items);
  assertOrderingEnabled(env, input.items);
  assertTextKeys(input.kind, input.items);
  assertSections(input.kind, input.items);
  assertDrawGroups(input.kind, input.items, input.exam?.draw_groups ?? []);
  if (input.kind === 'peer' && input.peer === undefined)
    throw new AppError('common.errValidation', { extra: { fields: { peer: 'peer.validation.settingsRequired' } } });
  if (input.status === 'ready') {
    const errs = readinessErrors(input.items, {
      promptOptional: input.kind === 'quick',
      exam: input.kind === 'exam',
      anonymous: input.anonymous,
      stored: extra.stored === true,
    });
    if (errs) throw new AppError('common.errValidation', { extra: { fields: errs } });
  }
  await assertRefs(env, courseId, input.folder_id, input.items);
  // A system default title is marked (0012) and stored as the Chinese canonical text; it renders in
  // each viewer's locale. A title the teacher typed is never marked, even if it matches a default.
  const fallback = input.title === undefined && extra.titleKind === undefined ? defaultTitle(input.kind, input.items) : null;
  const titleKind = extra.titleKind ?? fallback?.titleKind ?? null;
  const title =
    extra.titleKind != null && input.title === undefined
      ? defaultTitleText(extra.titleKind, extra.titleArg, 'zh-TW')
      : (input.title ?? fallback?.title ?? defaultTitleText('untitled', null, 'zh-TW'));
  const id = uuidv7();
  const t = now();
  const db = createDb(env.UNICOU_DB);
  await writeTogether(db, [
    db.insert(activities).values({
      id,
      courseId,
      folderId: input.folder_id ?? null,
      kind: input.kind,
      title,
      titleKind,
      titleArg: titleKind === 'quick' ? (extra.titleArg ?? null) : null,
      status: input.status,
      answerMode: input.answer_mode ?? 'individual',
      anonymous: input.anonymous,
      allowRevise: input.kind !== 'exam' && input.allow_revise,
      showNames: input.show_names,
      durationSec: input.duration_sec ?? null,
      tagsJson: tagsJsonOf(input.tags),
      statusChangedAt: t,
      createdBy: actorId,
      createdAt: capped('activities', t, courseId),
      updatedAt: t,
      settingsJson:
        input.kind === 'exam'
          ? JSON.stringify(mergedExamSettings(input.exam, null))
          : (extra.settingsJson ?? (input.kind === 'peer' && input.peer ? peerSettingsJson(input.peer.mode) : null)),
    }),
    ...itemStmts(db, id, input.items),
    ...(input.kind === 'peer' && input.peer ? [peerCriteriaInsert(db, id, input.peer)] : []),
    auditInsert(db, { actorId, courseId, action: 'activity.create', targetType: 'activity', targetId: id, ...meta }),
  ]);
  await notifyExamRow(env, { course_id: courseId, id, kind: input.kind, status: input.status });
  // Co-staff with the activity list or the question bank open re-read (exams are the exam screens' own scope).
  if (input.kind !== 'exam') await notifyCourseChanged(env, courseId, { scope: 'activities', audience: 'staff', id });
  return loadActivity(env, id);
}

// ── read ────────────────────────────────────────────────
/**
 * What an AI tool may show a student (docs/11-mcp-server.md §4.2): closed, the answers released, and nobody's make-up still to
 * come. Judged on the row, never on the student's own status, which reads `closed` while the class is still writing.
 */
function releasedToAi(): SQL | undefined {
  const a = activities;
  const w = examWindows;
  const stillToCome = sql`EXISTS (SELECT 1 FROM ${w} WHERE ${w.activityId} = ${outer(a.id)} AND ${w.runNo} = ${outer(a.runNo)}
    AND ${w.makeupEndsAt} >= ${now() - POLICY.LIVE_SUBMIT_GRACE_MS})`;
  return and(eq(a.status, 'closed'), eq(a.revealed, true), ne(a.kind, 'peer'), isNull(a.makeupBaseJson), sql`NOT ${stillToCome}`);
}

/** 404 unless `releasedToAi`, before anything reads the paper (which can start one) or the answers. */
export async function assertReleasedToAi(env: Env, id: string, studentHistory: boolean): Promise<void> {
  const [row] = studentHistory
    ? await createDb(env.UNICOU_DB)
        .select({ id: activities.id })
        .from(activities)
        .where(and(eq(activities.id, id), isNull(activities.deletedAt), releasedToAi()))
        .limit(1)
    : [];
  if (row === undefined) throw new AppError('common.errNotFound');
}

/** `released`: the list is for an AI tool, so a student gets only what `releasedToAi` allows. */
type ListView = { staff: boolean; studentHistory: boolean; userId?: string; released?: boolean };

/** An activity list's rows, newest first. */
function listSelect(db: Database, where: SQL | undefined, limit: number) {
  const a = activities;
  const i = activityItems;
  return db
    .select({
      ...activityRowCols,
      item_type: sql<
        string | null
      >`(SELECT coalesce(${i.extKind}, ${i.extType}, ${i.type}) FROM ${i} WHERE ${i.activityId} = ${outer(a.id)} ORDER BY ${i.sort} LIMIT 1)`.as(
        'item_type',
      ),
      item_count: sql<number>`(SELECT COUNT(*) FROM ${i} WHERE ${i.activityId} = ${outer(a.id)})`.as('item_count'),
    })
    .from(a)
    .where(where)
    .orderBy(desc(a.createdAt), desc(a.id))
    .limit(limit);
}
type ListRow = Awaited<ReturnType<typeof listSelect>>[number];

/**
 * The JSON of a list row; students see each exam as it is for them (T-EXAM-14, SDD §22.32.3): `windows` theirs, `own` what
 * liveExamTimes says of their time.
 */
const listJson =
  (view: ListView, windows: ReadonlyMap<string, WindowRecord>, own: ReadonlyMap<string, ExamTimeFor> | undefined, t: number) =>
  (r: ListRow) => ({
    id: r.id,
    kind: r.kind,
    title: r.title,
    status: r.status,
    ...(view.staff ? {} : (studentExamStatus(r, windows.get(r.id) ?? null, t, own?.get(r.id)) ?? {})),
    answer_mode: r.answer_mode,
    folder_id: r.folder_id,
    item_type: r.item_type,
    item_count: r.item_count,
    anonymous: r.anonymous === 1,
    opened_at: r.opened_at,
    closed_at: r.closed_at,
    run_no: r.run_no,
    created_at: r.created_at,
    ...(view.staff
      ? {
          response_count: r.response_count,
          submission_count: r.submission_count,
          rev: r.rev,
          scheduled_open_at: r.scheduled_open_at,
          scheduled_close_at: r.scheduled_close_at,
          tags: tagsOf(r.tags_json),
          // T-EXAM-11: the bank shows the proctoring log of a settled exam only when proctoring was on.
          ...(r.kind === 'exam' ? { exam: examSettingsOf(r.settings_json) } : {}),
        }
      : {}),
  });

/**
 * The rows of an activity list, and for a student's exams on that page their own windows and the questions their titles must not
 * give away. Rides the sign-in check, before the role is known, so the statement itself decides what the user may see: a student
 * gets no draft, and closed activities only where the course shows its history. The route still checks the role first.
 */
export function activityListRead(db: Database, courseId: string, userId: string, q: ActivityListQuery, released = false) {
  const a = activities;
  const staff = isStaffOf(courseId, userId);
  const history = sql`EXISTS (SELECT 1 FROM courses hc WHERE hc.id = ${courseId} AND hc.student_history_enabled = 1)`;
  // T-EXAM-14: a closed exam where the student has a window of this run stays listed (their make-up card).
  const ownWindow = exists(
    db
      .select({ x: sql`1` })
      .from(examWindows)
      .where(and(eq(examWindows.activityId, a.id), eq(examWindows.runNo, a.runNo), eq(examWindows.userId, userId))),
  );
  const toStudent = and(
    or(inArray(a.status, [...LIVE]), and(eq(a.status, 'closed'), history), and(eq(a.kind, 'exam'), eq(a.status, 'closed'), ownWindow)),
    released ? and(history, releasedToAi()) : undefined,
  );
  const where = and(
    eq(a.courseId, courseId),
    isNull(a.deletedAt),
    or(staff, toStudent),
    q.folder ? eq(a.folderId, q.folder) : undefined,
    q.status ? sql`${a.status} = ${q.status}` : undefined,
    q.kind ? sql`${a.kind} = ${q.kind}` : undefined,
    q.opened_since !== undefined ? gte(a.openedAt, q.opened_since) : undefined,
    // The cursor key is bound as decoded (string or number), as before.
    q.cursor ? sql`(${a.createdAt} < ${q.cursor.k} OR (${a.createdAt} = ${q.cursor.k} AND ${a.id} < ${q.cursor.id}))` : undefined,
  );
  const page = db
    .select({ id: a.id, kind: a.kind })
    .from(a)
    .where(where)
    .orderBy(desc(a.createdAt), desc(a.id))
    .limit(q.limit + 1)
    .as('page');
  const exams = db
    .select({ id: page.id })
    .from(page)
    .where(and(eq(page.kind, 'exam'), sql`NOT ${staff}`));
  return read(
    [
      listSelect(db, where, q.limit + 1),
      myWindowsSelect(db, userId, exams),
      db.select(promptCols).from(activityItems).where(inArray(activityItems.activityId, exams)),
    ],
    ([rows, windows, prompts]) => ({ rows, windows, prompts }),
  );
}

interface ActivityListQuery {
  folder?: string | undefined;
  status?: string | undefined;
  kind?: string | undefined;
  opened_since?: number | undefined;
  cursor?: Cursor | undefined;
  limit: number;
}

export async function listActivities(
  env: Env,
  courseId: string,
  view: ListView & { userId: string },
  q: ActivityListQuery,
  /** `activityListRead`, sent with the sign-in check. It does not know about AI tools: their list is read here. */
  own: ReturnType<ReturnType<typeof activityListRead>['of']>,
): Promise<Page<Record<string, unknown>>> {
  const db = createDb(env.UNICOU_DB);
  const {
    rows,
    windows: found,
    prompts,
  } = view.released === true && !view.staff ? await runRead(db, activityListRead(db, courseId, view.userId, q, true)) : own;
  const windows = windowsOfRuns(rows, found);
  const times = view.staff ? undefined : await liveExamTimes(env, rows, view.userId);
  const viewerLocale = await localeOf(env, view.userId);
  return toPage(
    view.staff ? rows.map((r) => ({ ...r, title: viewerTitle('staff', r, [], viewerLocale) })) : studentTitles(rows, prompts, viewerLocale),
    q.limit,
    (r) => r.created_at,
    listJson(view, windows, times, now()),
  );
}

/**
 * The student's exams opened since a time, as `listActivities` with `kind=exam&opened_since=` gives them on its first page, for a read
 * that goes out before the course role and settings are known (the course page opening): the answer is made for a student whose
 * course shows its history or not.
 */
export function studentExamsRead(
  db: Database,
  courseId: string,
  userId: string,
  since: number,
): Read<(env: Env, studentHistory: boolean, locale: UiLocale) => Promise<Record<string, unknown>[]>> {
  const a = activities;
  const exams = and(
    eq(a.courseId, courseId),
    isNull(a.deletedAt),
    eq(a.kind, 'exam'),
    inArray(a.status, [...SHOWN]),
    gte(a.openedAt, since),
  );
  const ids = db.select({ id: a.id }).from(a).where(exams);
  return read(
    [
      listSelect(db, exams, POLICY.PAGE_LIMIT_DEFAULT),
      myWindowsSelect(db, userId, ids),
      db.select(promptCols).from(activityItems).where(inArray(activityItems.activityId, ids)),
    ],
    ([rows, found, prompts]) =>
      async (env, studentHistory, locale) => {
        const windows = windowsOfRuns(rows, found);
        const seen = rows.filter((r) => studentHistory || r.status !== 'closed' || windows.has(r.id));
        // Asks the course's object only while an exam whose time counts from the student's start is live.
        const own = await liveExamTimes(env, seen, userId);
        return studentTitles(seen, prompts, locale).map(listJson({ staff: false, studentHistory, userId }, windows, own, now()));
      },
  );
}

/**
 * GET /me/home (SDD §22.10): activities open for answers in the given courses, newest first. `open` is
 * within what listActivities shows students, so every row is visible to every member.
 */
export function openActivities(db: Database, courseIds: Ids, limit: number) {
  return db
    .select({
      id: activities.id,
      course_id: activities.courseId,
      kind: activities.kind,
      title: activities.title,
      status: activities.status,
      opened_at: activities.openedAt,
      ends_at: activities.endsAt,
      // T-EXAM-14: what the student view of an exam needs (home hides it once the student's time is over).
      run_no: activities.runNo,
      revealed: flag(activities.revealed),
      duration_sec: activities.durationSec,
      settings_json: activities.settingsJson,
      general_ended_at: activities.generalEndedAt,
      makeup_base_json: activities.makeupBaseJson,
    })
    .from(activities)
    .where(and(inIds(activities.courseId, courseIds), eq(activities.status, 'open'), isNull(activities.deletedAt)))
    .orderBy(desc(activities.openedAt), desc(activities.id))
    .limit(limit);
}

/** An activity with what a student's view of it may need besides (their group in the run, their exam window and rule), in one statement. */
export const viewedRead = (db: Database, id: string, userId: string) =>
  readTogether({
    activity: activityRead(db, id),
    group: myGroupRead(db, id, userId),
    window: myWindowRead(db, id, userId),
    noLimits: noLimitsRead(db, id, userId),
  });
type Viewed = ReturnType<ReturnType<typeof viewedRead>['of']>;

export async function getActivityFor(
  env: Env,
  id: string,
  view: {
    staff: boolean;
    studentHistory: boolean;
    userId?: string;
    /** The viewer's language when the caller knows it (a guest's); otherwise it is looked up. */
    locale?: UiLocale;
  },
  /** `viewedRead`, or the activity alone when it is one played alone and no exam: there is no group or window to read. */
  own: Pick<Viewed, 'activity'> & Partial<Viewed>,
) {
  let a = found(own.activity);
  if (!view.staff) {
    // T-EXAM-14: a student with a window on this run still sees a closed exam when history is off (their make-up card).
    const window = a.row.kind === 'exam' ? (own.window ?? null) : null;
    const visible = isLive(a.row.status) || (a.row.status === 'closed' && (view.studentHistory || window !== null));
    if (!visible) throw new AppError('common.errNotFound');
    const locale = view.locale ?? (view.userId === undefined ? 'zh-TW' : await localeOf(env, view.userId));
    if (a.row.kind === 'exam' && view.userId !== undefined) {
      const due = window !== null && makeupToOpen(a.row, window);
      // SDD §22.32.3: the student opening the paper inside their make-up period opens it at once (idempotent with the cron).
      if (due) {
        try {
          await startMakeup(env, id);
        } catch (e) {
          console.warn(JSON.stringify({ level: 'warn', msg: 'exam.makeup_open_on_read_failed', activity_id: id, err: String(e) }));
        }
        a = await loadActivity(env, id);
      }
    }
    // Revealed before it settled: whether this student (or their group) has answered decides if the key shows.
    if (a.row.revealed === 1 && isLive(a.row.status) && view.userId !== undefined && a.row.kind !== 'exam' && a.row.kind !== 'peer') {
      const mine = unwrap(
        await liveStub(env, a.row.course_id).readActivity({ courseId: a.row.course_id, activityId: id, view: 'mine', userId: view.userId }),
      );
      const answered = !mine.gone && mine.view === 'mine' && mine.answers.length > 0;
      if (a.row.answer_mode === 'group')
        return toActivityJson(a, 'student', {
          userId: view.userId,
          answered,
          locale,
          myGroup: own.group?.(locale) ?? null,
        });
      return toActivityJson(a, 'student', { userId: view.userId, answered, locale });
    }
    // S-LIVE-08: a student of a group activity sees which group they answer for (D-14 snapshot).
    // T-EXAM-02 / S-EXAM-01: the student's own order; opening an open exam starts the paper.
    if (a.row.kind === 'exam' && view.userId !== undefined)
      return examStudentView(
        env,
        a,
        toActivityJson(a, 'student', { userId: view.userId, locale, noLimits: own.noLimits === true }),
        view.userId,
        // Opening the make-up above does not change the window itself.
        window,
      );
    if (a.row.answer_mode === 'group' && view.userId !== undefined)
      return toActivityJson(a, 'student', {
        userId: view.userId,
        locale,
        myGroup: own.group?.(locale) ?? null,
      });
    // M5-B07: a peer reviewer sees their snapshotted group and teammates (whom to rate in intra mode).
    if (a.row.kind === 'peer' && view.userId !== undefined)
      return toActivityJson(a, 'student', { locale, peerGroup: await myPeerGroup(env, id, a.row.run_no, view.userId, locale) });
  }
  const json = toActivityJson(
    a,
    view.staff ? 'staff' : 'student',
    view.userId === undefined ? {} : { userId: view.userId, locale: view.locale ?? (await localeOf(env, view.userId)) },
  );
  return view.staff ? { ...json, ...(await imageRetentionJson(env, a.row, a.items)) } : json;
}

// ── edit (T-QST-06) ─────────────────────────────────────
export async function updateActivity(env: Env, a: FullActivity, input: UpdateActivityInput, viewerId?: string) {
  const { id } = a.row;
  const r = a.row;
  if (isSettling(r.status)) throw new AppError('live.errSettling');
  const editable = r.status === 'draft' || r.status === 'ready';
  const contentChange =
    input.items !== undefined ||
    input.status !== undefined ||
    input.answer_mode !== undefined ||
    input.anonymous !== undefined ||
    input.allow_revise !== undefined ||
    input.show_names !== undefined ||
    input.duration_sec !== undefined ||
    input.peer !== undefined ||
    input.exam !== undefined;
  // T-EXAM-14: a running make-up holds its students' rows in the DO; nothing that changes the paper may happen meanwhile.
  if (r.kind === 'exam' && r.makeup_base_json != null && contentChange) throw new AppError('exam.errMakeupOpen');
  if (!editable && contentChange) throw new AppError('live.errNotEditable');
  // M5-B07: peer settings only on peer activities; never items or group answering there; frozen once played.
  if (input.peer !== undefined && r.kind !== 'peer')
    throw new AppError('common.errValidation', { extra: { fields: { peer: 'peer.validation.notPeer' } } });
  if (r.kind === 'peer' && input.items !== undefined)
    throw new AppError('common.errValidation', { extra: { fields: { items: 'peer.validation.noItems' } } });
  if (r.kind === 'peer' && input.answer_mode === 'group')
    throw new AppError('common.errValidation', { extra: { fields: { answer_mode: 'peer.validation.individualOnly' } } });
  if (r.kind === 'peer' && input.peer !== undefined && (r.opened_at !== null || r.run_no > 1)) throw new AppError('live.errNotEditable');
  // T-EXAM-01: an exam stays named and individual.
  if (r.kind === 'exam' && input.anonymous === true)
    throw new AppError('common.errValidation', { extra: { fields: { anonymous: 'exam.validation.notAnonymous' } } });
  if (r.kind === 'exam' && input.answer_mode === 'group')
    throw new AppError('common.errValidation', { extra: { fields: { answer_mode: 'exam.validation.individualOnly' } } });
  assertItemCount(r.kind, input.items);
  assertNoExamOther(r.kind, input.items);
  assertNoExamOrdering(r.kind, input.items);
  assertOrderingEnabled(env, input.items);
  assertTextKeys(r.kind, input.items);
  assertSections(r.kind, input.items);
  if (input.items !== undefined || input.exam !== undefined)
    assertDrawGroups(r.kind, input.items ?? itemsAsInput(a), input.exam?.draw_groups ?? examSettingsOf(r.settings_json).draw_groups);
  // A reset activity (T-LIVE-13, run_no > 1) keeps earlier runs' responses in D1: its items stay frozen
  // (those responses reference them) and it counts as played for D-05.
  const played = r.opened_at !== null || r.run_no > 1;
  if (r.run_no > 1 && input.items !== undefined) throw new AppError('live.errNotEditable');
  // D-05: once played anonymously, an activity can never become named.
  if (played && r.anonymous === 1 && input.anonymous === false) throw new AppError('live.errNotEditable');
  await assertRefs(env, r.course_id, input.folder_id, input.items ?? []);

  const status = input.status ?? (r.status === 'draft' || r.status === 'ready' ? r.status : undefined);
  const items = input.items === undefined ? undefined : keptSections(input.items, a.items);
  if (editable && status === 'ready') {
    const errs = readinessErrors(items ?? itemsAsInput(a), {
      promptOptional: r.kind === 'quick',
      exam: r.kind === 'exam',
      anonymous: input.anonymous ?? r.anonymous === 1,
      stored: items === undefined,
    });
    if (errs) throw new AppError('common.errValidation', { extra: { fields: errs } });
  }
  const settingsJson =
    r.kind === 'exam' && input.exam !== undefined && editable
      ? JSON.stringify(mergedExamSettings(input.exam, examSettingsOf(r.settings_json)))
      : null;
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const guard = { updatedAt: t, rev: input.rev + 1 };
  // An outdated copy can never apply (`rev` only grows): refused without sending the write.
  if (input.rev < r.rev) throw new AppError('common.errConflict', { extra: { current_rev: r.rev } });
  // A field left undefined is not SET (= the former COALESCE(NULL, col) / CASE WHEN 0 … ELSE col).
  // The cached statistics and reports group by folder and show titles and tags (SDD §12.2): same statement, so nothing in between.
  const inStats = r.status === 'closed' && (input.title !== undefined || input.folder_id !== undefined || input.tags !== undefined);
  const update = (inStats ? db.with(db.$with('stats_moved').as(bumpStatsRev(db, r.course_id).returning({ id: courses.id }))) : db)
    .update(activities)
    .set({
      title: input.title ?? undefined,
      // A typed title is the teacher's own, even when it matches a default: the marker goes (0012).
      ...(input.title !== undefined ? { titleKind: null, titleArg: null } : {}),
      ...(input.folder_id !== undefined ? { folderId: input.folder_id ?? null } : {}),
      status: editable ? (status ?? undefined) : undefined,
      answerMode: input.answer_mode ?? undefined,
      anonymous: input.anonymous,
      allowRevise: r.kind === 'exam' ? false : input.allow_revise,
      showNames: input.show_names,
      ...(input.duration_sec !== undefined ? { durationSec: input.duration_sec ?? null } : {}),
      // Tags are bank metadata: editable in any state, like the title and folder.
      ...(input.tags !== undefined ? { tagsJson: tagsJsonOf(input.tags) } : {}),
      settingsJson: settingsJson ?? undefined,
      rev: sql`${activities.rev} + 1`,
      updatedAt: t,
    })
    .where(and(eq(activities.id, id), eq(activities.rev, input.rev), isNull(activities.deletedAt), eq(activities.status, r.status)));
  let fresh: FullActivity | undefined;
  if (editable && items) {
    // One statement: the items are replaced only if its own UPDATE applied, whoever else is saving at the same moment.
    const replaced = await writeCounted(db, update.returning({ id: activities.id }), [
      db.delete(activityItems).where(and(eq(activityItems.activityId, id), firstApplied)),
      ...itemStmts(db, id, items, firstApplied),
    ]);
    if (replaced > 0) fresh = await loadActivity(env, id);
  } else {
    const [written] = await runBatch(db, [
      update.returning(activityRowCols),
      ...(editable && input.peer ? replacePeer(db, id, input.peer, guard) : []),
    ]);
    const [row] = written as ActivityRow[];
    // The row as written, with the items it kept (nobody else changed those: the UPDATE matched this very `rev`). Peer settings
    // are written after the row, so they are read again.
    if (row !== undefined) fresh = editable && input.peer ? await loadActivity(env, id) : { ...a, row };
  }
  if (fresh === undefined) {
    const cur = await getActivityRow(env, id);
    if (cur === null) throw new AppError('common.errNotFound');
    if (cur.status !== r.status) throw new AppError(isSettling(cur.status) ? 'live.errSettling' : 'live.errNotEditable');
    throw new AppError('common.errConflict', { extra: { current_rev: cur.rev } });
  }
  await notifyExamRow(env, fresh.row, r.status);
  if (r.kind !== 'exam') await notifyCourseChanged(env, r.course_id, { scope: 'activities', audience: 'staff', id });
  return toActivityJson(fresh, 'staff', {
    locale: viewerId === undefined ? 'zh-TW' : await localeOf(env, viewerId),
  });
}

/**
 * SDD §22.48.2: misconception tags are notes for the analysis, not part of the paper, so unlike the rest of a question
 * they can still be written once it has been played. Only `item_options.misconception` changes.
 */
export async function setMisconceptions(env: Env, a: FullActivity, input: MisconceptionsInput) {
  const r = a.row;
  const { id } = r;
  if (isSettling(r.status)) throw new AppError('live.errSettling');
  const own = new Set(a.items.flatMap((i) => i.options.map((o) => o.id)));
  if (input.options.some((o) => !own.has(o.option_id))) throw new AppError('common.errNotFound');
  const db = createDb(env.UNICOU_DB);
  const json = JSON.stringify(input.options.map((o) => ({ id: o.option_id, m: o.misconception })));
  const unchanged = and(eq(activities.id, id), eq(activities.rev, input.rev), isNull(activities.deletedAt));
  // One transaction: the tags are written only while `rev` is still the caller's, and then it moves on.
  const res = await runBatch(db, [
    db
      .update(itemOptions)
      .set({
        misconception: sql`(SELECT ${jsonCol('j', 'm')} FROM ${jsonRows(json, 'j', ['c', 'id', 'label', 'm', 'ok'])} WHERE ${jsonCol('j', 'id')} = ${itemOptions.id})`,
      })
      .where(
        and(
          inList(
            itemOptions.id,
            input.options.map((o) => o.option_id),
          ),
          exists(
            db
              .select({ x: sql`1` })
              .from(activities)
              .where(unchanged),
          ),
        ),
      ),
    db
      .update(activities)
      .set({ rev: sql`${activities.rev} + 1`, updatedAt: now() })
      .where(unchanged),
    // Item analysis is cached per stats_rev and shows the tags.
    bumpStatsRev(db, r.course_id),
  ]);
  if (writtenRows(res[1]) === 0) {
    const cur = await getActivityRow(env, id);
    if (cur === null) throw new AppError('common.errNotFound');
    throw new AppError('common.errConflict', { extra: { current_rev: cur.rev } });
  }
  return toActivityJson(await loadActivity(env, id), 'staff');
}

export async function deleteActivity(env: Env, r: ActivityRow, actorId: string, meta: RequestMeta): Promise<void> {
  const { id } = r;
  if (isLive(r.status)) {
    // Live in D1: the DO decides. Settling records a delete intent applied behind the verify; still `open`
    // there is refused with the same errStillOpen as before.
    const res = unwrap(await liveStub(env, r.course_id).requestDeleteUnit({ courseId: r.course_id, unitId: id, kind: 'activity' }));
    await auditInsert(createDb(env.UNICOU_DB), {
      actorId,
      courseId: r.course_id,
      action: 'activity.delete',
      targetType: 'activity',
      targetId: id,
      ...(res.pending ? { details: { pending_settle: true } } : {}),
      ...meta,
    });
    return;
  }
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const del = db
    .update(activities)
    .set({ deletedAt: t, updatedAt: t })
    .where(and(eq(activities.id, id), eq(activities.status, r.status), isNull(activities.deletedAt)));
  const log = auditInsert(db, { actorId, courseId: r.course_id, action: 'activity.delete', targetType: 'activity', targetId: id, ...meta });
  await writeTogether(db, r.status === 'closed' ? [del, bumpStatsRev(db, r.course_id), log] : [del, log]);
  await notifyExamRow(env, r);
  if (r.kind !== 'exam') await notifyCourseChanged(env, r.course_id, { scope: 'activities', audience: 'staff', id });
  if (r.status === 'closed') await notifyCourseChanged(env, r.course_id, { scope: 'stats', audience: 'staff' });
}

/** What a deleted activity was called; ask only after the role check through courseOfDeleted. */
export async function deletedActivity(env: Env, id: string, locale: UiLocale): Promise<{ title: string }> {
  const a = activities;
  const [row] = await createDb(env.UNICOU_DB)
    .select({ title: a.title, kind: a.titleKind, arg: a.titleArg })
    .from(a)
    .where(and(eq(a.id, id), restorable(a.deletedAt)))
    .limit(1);
  if (row === undefined) throw new AppError('common.errNotFound');
  return { title: viewerTitle('staff', { kind: '', title: row.title, title_kind: row.kind, title_arg: row.arg }, [], locale) };
}

/**
 * Puts a deleted activity back with its answers and scores. What the hourly cleanup has removed since (exam monitoring, guests and their
 * answers, old answer pictures) stays gone. A scheduled one comes back unscheduled, so that it never opens by surprise.
 */
export async function restoreActivity(env: Env, id: string, courseId: string, actorId: string, meta: RequestMeta) {
  const a = activities;
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const [row] = await db
    .update(a)
    .set({
      deletedAt: null,
      status: sql`CASE WHEN ${a.status} = 'scheduled' THEN 'ready' ELSE ${a.status} END`,
      scheduledOpenAt: null,
      scheduledCloseAt: null,
      rev: sql`${a.rev} + 1`,
      updatedAt: capped('activities', t, courseId),
    })
    .where(and(eq(a.id, id), isNotNull(a.deletedAt)))
    .returning(activityRowCols);
  if (row === undefined) throw new AppError('common.errNotFound');
  const log = auditInsert(db, { actorId, courseId, action: 'activity.restore', targetType: 'activity', targetId: id, ...meta });
  await writeTogether(db, row.status === 'closed' ? [bumpStatsRev(db, courseId), log] : [log]);
  await notifyExamRow(env, row);
  if (row.kind !== 'exam') await notifyCourseChanged(env, courseId, { scope: 'activities', audience: 'staff', id });
  if (row.status === 'closed') await notifyCourseChanged(env, courseId, { scope: 'stats', audience: 'staff' });
  return toActivityJson(await loadActivity(env, id), 'staff', { locale: await localeOf(env, actorId) });
}

export async function duplicateActivity(env: Env, a: FullActivity, actorId: string, meta: RequestMeta) {
  const exam = examSettingsOfRow(a.row);
  const copy = await insertActivity(
    env,
    a.row.course_id,
    actorId,
    {
      kind: a.row.kind === 'set' || a.row.kind === 'quick' || a.row.kind === 'peer' || a.row.kind === 'exam' ? a.row.kind : 'question',
      // The class end is a moment of the original's own run (SDD §22.94).
      exam: exam === null ? undefined : { ...exam, latest_end_at: null },
      title: a.row.title,
      folder_id: a.row.folder_id,
      status: a.row.status === 'draft' ? 'draft' : 'ready',
      answer_mode: a.row.answer_mode,
      anonymous: a.row.anonymous === 1,
      allow_revise: a.row.allow_revise === 1,
      show_names: a.row.show_names === 1,
      duration_sec: a.row.duration_sec,
      tags: tagsOf(a.row.tags_json),
      items: itemsAsInput(a),
      ...(a.peer !== undefined ? { peer: peerAsInput(a.peer) } : {}),
    },
    meta,
    // A copied default title stays a default (0012); the stored canonical text rides in `title` above.
    {
      titleKind:
        a.row.title_kind === 'untitled' || a.row.title_kind === 'untitled_peer' || a.row.title_kind === 'quick' ? a.row.title_kind : null,
      titleArg: a.row.title_arg ?? null,
      stored: true,
    },
  );
  return toActivityJson(copy, 'staff', { locale: await localeOf(env, actorId) });
}
