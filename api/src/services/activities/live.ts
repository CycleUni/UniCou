/**
 * Playing activities (T-LIVE-01～08, S-LIVE-01～06; SDD §10.3, §10.6). Writes go to the CourseLive DO;
 * reads route by D1 status: live → DO, `closed` → D1, draft/ready → empty. D1 is never consulted to
 * decide whether an answer is accepted.
 */
import { notifyExamReveal } from '../exams/liveExams';
import { assertOrderingEnabled } from './ordering';
import { keyHeld } from '../../durable-objects/live/policies/keyLock';
import { specFields } from '../../durable-objects/live/policies/questionTypes';
import { and, asc, eq, gt, inArray, isNull, or, sql, type SQL } from 'drizzle-orm';
import {
  activities,
  activityGroupSnapshots,
  classSessions,
  courseMembers,
  courses,
  createDb,
  files,
  folders,
  groupMembers,
  groups as groupsT,
  itemOptions,
  responses,
  users,
  type Database,
  raw,
  rowsOf,
  runBatch,
} from '../../db';
import { read, readTogether, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import type { ActivityLiveState, LiveAnswer, SubmitResult } from '../../durable-objects/live/CourseLive';
import { computeStats, type ActivityStats } from '../../durable-objects/live/policies/stats';
import { addedSecOf, earlyScoreOf, type EarlyScore, type ExamSettings } from '../../durable-objects/live/policies/exam';
import type { Actor } from '../../durable-objects/live/protocol';
import { choiceCorrectness, type Answer } from '../../durable-objects/live/policies/acceptAnswer';
import { playedSettingsSql, type ActivityConfig, type LiveGroup } from '../../durable-objects/live/units/activity';
import { withStatsBump } from '../../durable-objects/live/units/adapter';
import { sha256Hex } from '../../lib/crypto';
import { encodeCursor, type Cursor } from '../../lib/cursor';
import { renderDisplayName } from '../../lib/defaultNames';
import { AppError } from '../../lib/errors';
import type { UiLocale } from '../../lib/localeText';
import { uuidv7 } from '../../lib/ids';
import { inList, jsonCol, jsonRows, outer } from '../../lib/sql';
import { now } from '../../lib/time';
import { parseAnswer, withoutLearning, type Confidence } from '../../durable-objects/live/units/learning';
import { reasonStmt } from '../learning/explainSetting';
import { confidenceStmt } from '../learning/settings';
import { downloadUrlFor } from '../files/uploads';
import { imagesExpired } from './imageRetention';
import { itemActivityOf } from '../exams/itemActivity';
import { liveStub, notifyCourseChanged, refusedWith, unwrap } from '../live/liveClient';
import { enqueuePush } from '../notify/push';
import { notifyCourseStudents } from '../notify/inbox';
import { myAssigned, myPaperUnopened, settledPaperRead, type MySubmission } from '../exams/exams';
import { assertNoPendingWindows } from '../exams/windows';
import { oneWrite, oneWriteRow, wrote } from '../courses/oneWrite';
import { activeStudentCountStmt, bumpStatsRev } from '../roster/members';
import {
  activityRowCols,
  examSettingsOfRow,
  isLive,
  isSettling,
  itemsAsInput,
  readsLive,
  getActivityRow,
  loadActivity,
  localeOf,
  readinessErrors,
  activityRead,
  found,
  myGroupRead,
  snapshotGroupsRead,
  type ActivityRow,
  type FullActivity,
} from './activities';
import { writeTogether } from '../../lib/writeTogether';
import { nothing } from '../../db/read';

function taipeiDate(ms: number): string {
  return new Date(ms + 8 * 3_600_000).toISOString().slice(0, 10);
}

/** Today's auto-dated folder (SDD §11.1: an activity played without a folder lands there), if it exists. */
const dateFolderFind = (db: Database, courseId: string | SQL, date: string) =>
  db
    .select({ id: folders.id })
    .from(folders)
    .where(and(eq(folders.courseId, courseId), eq(folders.autoDate, date), isNull(folders.deletedAt)))
    .limit(1);

const dateFolderInsert = (db: Database, courseId: string, date: string) =>
  db
    .insert(folders)
    .values({
      id: uuidv7(),
      courseId,
      name: date,
      sort: sql`(SELECT COALESCE(MAX(${folders.sort}), -1) + 1 FROM ${folders} WHERE ${folders.courseId} = ${courseId} AND ${folders.deletedAt} IS NULL)`,
      autoDate: date,
      createdAt: now(),
    })
    .onConflictDoNothing()
    .returning({ id: folders.id });

/** The course's current class session (one open per course; SDD §8.3 class_sessions). */
const classSessionFind = (db: Database, courseId: string | SQL) =>
  db
    .select({ id: classSessions.id })
    .from(classSessions)
    .where(and(eq(classSessions.courseId, courseId), isNull(classSessions.endedAt)))
    .limit(1);

const classSessionInsert = (db: Database, courseId: string, t: number) =>
  db
    .insert(classSessions)
    .values({ id: uuidv7(), courseId, date: taipeiDate(t), startedAt: t })
    .onConflictDoNothing()
    .returning({ id: classSessions.id });

/** What an opening needs besides the activity. */
export interface Opening {
  date: string;
  session: string | undefined;
  /** The folder of `date`. */
  folder: string | undefined;
  roster: number;
  confidence: boolean;
  reason: boolean;
}

/** Rides the sign-in check of the routes that open one. `activityId`: none for a question not made yet, which has no learning switches. */
export function openingRead(db: Database, courseId: string | SQL, activityId?: string): Read<Opening> {
  const date = taipeiDate(now());
  const roster = db
    .select({ n: sql<number>`COUNT(*)` })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, courseId), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active')));
  return readTogether({
    date: nothing(date),
    session: read([classSessionFind(db, courseId)], ([rows]) => rows[0]?.id),
    folder: read([dateFolderFind(db, courseId, date)], ([rows]) => rows[0]?.id),
    roster: read([roster], ([rows]) => rows[0]?.n ?? 0),
    confidence:
      activityId === undefined ? nothing(false) : read([confidenceStmt(db, activityId)], ([rows]) => rows[0]?.confidence === true),
    reason: activityId === undefined ? nothing(false) : read([reasonStmt(db, activityId)], ([rows]) => rows.length > 0),
  });
}

/** An activity with what opening it needs, in one read. */
export const activityToOpenRead = (db: Database, id: string) =>
  readTogether({
    activity: activityRead(db, id),
    opening: openingRead(db, sql`(SELECT ${activities.courseId} FROM ${activities} WHERE ${activities.id} = ${id})`, id),
  });

/** The class session and folder an activity is played in. The first question of the class (and of the day) makes them. */
async function placeOf(db: Database, courseId: string, o: Opening, own: string | null): Promise<{ session: string; folder: string }> {
  let { session } = o;
  let folder = own ?? o.folder;
  if (session === undefined && folder === undefined) {
    const [made] = await rowsOf<{ session: string | null; folder: string | null }>(
      db,
      sql`WITH s AS ${classSessionInsert(db, courseId, now())}, f AS ${dateFolderInsert(db, courseId, o.date)}
          SELECT (SELECT id FROM s) AS session, (SELECT id FROM f) AS folder`,
    );
    session = made?.session ?? undefined;
    folder = made?.folder ?? undefined;
  }
  // Nothing inserted: another request has just made it.
  session ??= (await classSessionInsert(db, courseId, now()))[0]?.id ?? (await classSessionFind(db, courseId))[0]?.id;
  folder ??= (await dateFolderInsert(db, courseId, o.date))[0]?.id ?? (await dateFolderFind(db, courseId, o.date))[0]?.id;
  if (session === undefined || folder === undefined) throw new AppError('common.errInternal');
  return { session, folder };
}

/**
 * Groups a group activity is played with (D-14): a first play of a run snapshots the course's current
 * default groups (non-empty, active students only); a re-open of the same run reuses the stored snapshot.
 */
function groupsForPlay(db: Database, a: FullActivity): Read<LiveGroup[]> {
  const r = a.row;
  if (r.status === 'closed') return snapshotGroupsRead(db, r.id, r.run_no);
  const g = groupsT;
  const gm = groupMembers;
  const cm = courseMembers;
  return read(
    [
      db
        .select({ group_id: g.id, group_name: g.name, user_id: gm.userId })
        .from(g)
        .innerJoin(gm, eq(gm.groupId, g.id))
        .innerJoin(cm, and(eq(cm.courseId, g.courseId), eq(cm.userId, gm.userId), eq(cm.courseRole, 'student'), eq(cm.status, 'active')))
        .where(and(eq(g.courseId, r.course_id), isNull(g.deletedAt)))
        .orderBy(asc(g.sort), asc(g.id), asc(gm.userId)),
    ],
    ([rows]) => {
      const groups = new Map<string, LiveGroup>();
      for (const m of rows) {
        const group = groups.get(m.group_id) ?? { id: m.group_id, name: m.group_name, user_ids: [] };
        group.user_ids.push(m.user_id);
        groups.set(m.group_id, group);
      }
      return [...groups.values()];
    },
  );
}

/**
 * The class end a `personal` exam opens with (SDD §22.94): the caller's, or the stored one (a reopen keeps it only while it
 * lies ahead), and no later than a scheduled close. It must lie in the future.
 */
function classEndOf(
  r: ActivityRow,
  exam: ExamSettings,
  input: { latest_end_at?: number | null | undefined; close_at?: number | null | undefined },
): number | null {
  const t = now();
  const stored = r.status === 'closed' ? (r.ends_at !== null && r.ends_at > t ? r.ends_at : null) : exam.latest_end_at;
  const end = input.latest_end_at === undefined ? stored : input.latest_end_at;
  if (end !== null && end <= t)
    throw new AppError('common.errValidation', { extra: { fields: { latest_end_at: 'exam.validation.latestEndAt' } } });
  return input.close_at == null ? end : Math.min(input.close_at, end ?? input.close_at);
}

export function configOf(
  a: FullActivity,
  over: { duration_sec?: number | null | undefined; allow_revise?: boolean | undefined },
  classSessionId: string,
  roster: number,
  groups: LiveGroup[] = [],
): ActivityConfig {
  const r = a.row;
  const group = r.answer_mode === 'group';
  return {
    course_id: r.course_id,
    title: r.title,
    kind: r.kind === 'quick' || r.kind === 'set' || r.kind === 'peer' || r.kind === 'exam' ? r.kind : 'question',
    ...(r.kind === 'exam' ? { exam: examSettingsOfRow(r) ?? undefined } : {}),
    answer_mode: group ? 'group' : 'individual',
    // Peer reviews (M5-B07) rate groups / teammates from the same D-14 snapshot.
    ...(group || r.kind === 'peer' ? { groups } : {}),
    ...(r.kind === 'peer' && a.peer ? { peer: a.peer } : {}),
    anonymous: r.anonymous === 1,
    allow_revise: r.kind !== 'exam' && (over.allow_revise ?? r.allow_revise === 1),
    revealed: r.revealed === 1,
    show_names: r.show_names === 1,
    duration_sec: over.duration_sec !== undefined ? over.duration_sec : r.duration_sec,
    ...(addedSecOf(r.settings_json) > 0 ? { added_sec: addedSecOf(r.settings_json) } : {}),
    class_session_id: classSessionId,
    // Group activities count groups, not students (T-QST-09).
    roster_count: group ? groups.length : roster,
    items: a.items.map((i) => ({
      id: i.id,
      type: i.type,
      prompt: i.prompt,
      max_chars: i.max_chars,
      require_image: i.type === 'image' || i.require_image === 1,
      allow_other: i.allow_other === 1,
      media_file_id: i.media_file_id,
      ...specFields(i.type, i.spec_json),
      ...(r.kind === 'exam' ? { points: i.points, correct_text: i.correct_text, draw_group: i.draw_group } : {}),
      ...(i.section !== null ? { section: i.section } : {}),
      ...(r.kind === 'exam' && i.full_credit_run === r.run_no ? { full_credit: true } : {}),
      options: i.options.map((o) => ({ id: o.id, label: o.label, is_correct: o.is_correct === 1, media_file_id: o.media_file_id })),
    })),
  };
}

// ── play / stop (T-LIVE-01～03) ─────────────────────────
export async function openActivity(
  env: Env,
  id: string,
  input: {
    duration_sec?: number | null | undefined;
    allow_revise?: boolean | undefined;
    latest_end_at?: number | null | undefined;
    /** The scheduled close (jobs/scheduledActivities.ts): what is left becomes the length, or it is the class end. */
    close_at?: number | null | undefined;
  },
  /** The activity when the caller has just read it. */
  known?: FullActivity,
  /** And what opening it needs, when read with it. */
  opening?: Opening,
): Promise<ActivityLiveState> {
  const db = createDb(env.UNICOU_DB);
  const own = known === undefined ? await runRead(db, activityToOpenRead(db, id)) : undefined;
  const a = known ?? found(own?.activity ?? null);
  const r = a.row;
  if (isSettling(r.status)) throw new AppError('live.errSettling');
  if (r.makeup_base_json != null) throw new AppError('exam.errMakeupOpen');
  if (r.status === 'open') {
    // Already playing → 200 with the DO's view.
    const live = unwrap(await liveStub(env, r.course_id).readActivity({ courseId: r.course_id, activityId: id, view: 'stats' }));
    if (!live.gone)
      return {
        activity_id: id,
        run_no: r.run_no,
        phase: live.phase,
        opened_at: r.opened_at ?? 0,
        ends_at: r.ends_at,
        allow_revise: r.allow_revise === 1,
        revealed: r.revealed === 1,
        show_names: r.show_names === 1,
      };
  }
  if (r.status !== 'ready' && r.status !== 'closed' && r.status !== 'open') throw new AppError('live.errNotOpenable');
  const errs = readinessErrors(itemsAsInput(a), {
    promptOptional: r.kind === 'quick',
    exam: r.kind === 'exam',
    anonymous: r.anonymous === 1,
    stored: true,
  });
  if (errs) throw new AppError('common.errValidation', { extra: { fields: errs } });
  assertOrderingEnabled(env, a.items);
  const exam = examSettingsOfRow(r);
  const personal = exam?.timing === 'personal';
  if (!personal && input.latest_end_at != null)
    throw new AppError('common.errValidation', { extra: { fields: { latest_end_at: 'exam.validation.latestEndAt' } } });
  const classEnd = personal ? classEndOf(r, exam, input) : null;
  const over =
    !personal && input.close_at != null ? { ...input, duration_sec: Math.max(1, Math.floor((input.close_at - now()) / 1000)) } : input;
  const ready = opening ?? own?.opening;
  const { groups, pre } = await runRead(
    db,
    readTogether({
      groups: r.answer_mode === 'group' || r.kind === 'peer' ? groupsForPlay(db, a) : nothing<LiveGroup[]>([]),
      pre: ready === undefined ? openingRead(db, r.course_id, id) : nothing(ready),
    }),
  );
  const { roster, confidence, reason } = pre;
  // A group activity without any (non-empty) group could never be answered.
  if (r.answer_mode === 'group' && groups.length === 0)
    throw new AppError('common.errValidation', { extra: { fields: { answer_mode: 'activities.validation.noGroups' } } });
  // M5-B07: peer reviews rate groups (inter) or teammates (intra) — both need groups.
  if (r.kind === 'peer' && groups.length === 0)
    throw new AppError('common.errValidation', { extra: { fields: { peer: 'peer.validation.noGroups' } } });
  const place = await placeOf(db, r.course_id, pre, r.folder_id);
  const state = unwrap(
    await liveStub(env, r.course_id).openActivity({
      courseId: r.course_id,
      activityId: id,
      runNo: r.run_no,
      reopen: r.status === 'closed',
      config: {
        ...configOf(a, over, place.session, roster, groups),
        ...(personal ? { exam: { ...exam, latest_end_at: classEnd } } : {}),
        ...(confidence ? { confidence: true } : {}),
        ...(reason ? { reason: true } : {}),
      },
      folderId: place.folder,
    }),
  );
  await enqueuePush(env, { event: 'activity', course_id: r.course_id, ref_id: id, run: state.run_no }); // D-18
  // Notification center: an exam opening lands in students' inboxes; the activity fan-out above is the push.
  if (r.kind === 'exam')
    await notifyCourseStudents(env, r.course_id, {
      kind: 'exam_open',
      refId: id,
      text: { template: 'exam_open', name: r.title },
      dedupeKey: `exam_open:${id}:${state.run_no}`,
      push: false,
    });
  return state;
}

/**
 * T-LIVE-02. On an exam with students still inside an extension or a running make-up (T-EXAM-14, SDD §22.32.3) this ends
 * the class period only (`status: 'open'`, `general_ended_at`); `force` ends everyone's time.
 */
export async function closeActivity(
  env: Env,
  id: string,
  input: { force?: boolean | undefined } = {},
  /** The activity's row when the caller has just read it. Closing needs status and course only; the DO decides. */
  known?: ActivityRow,
): Promise<{ status: string; closed_at: number | null; general_ended_at?: number | null }> {
  const r = known ?? found(await getActivityRow(env, id));
  if (r.status === 'closed') return { status: 'closed', closed_at: r.closed_at };
  if (!isLive(r.status)) throw new AppError('live.errClosed');
  return unwrap(
    await liveStub(env, r.course_id).closeActivity({
      courseId: r.course_id,
      activityId: id,
      reason: 'manual',
      ...(input.force === true ? { force: true } : {}),
    }),
  );
}

/** T-LIVE-03/07/08/09. Live → DO first (authoritative), then mirror the flags into D1; closed → D1 only. */
export async function patchLive(
  env: Env,
  id: string,
  input: {
    revealed?: boolean | undefined;
    show_names?: boolean | undefined;
    allow_revise?: boolean | undefined;
    extend_sec?: number | undefined;
    correct?: readonly string[] | undefined;
  },
  /** The activity when the caller has just read it. */
  known?: FullActivity,
) {
  const a = known ?? (await loadActivity(env, id));
  const r = a.row;
  const key = input.correct === undefined ? undefined : quickKey(a, input.correct);
  if (r.kind === 'exam') {
    // T-EXAM-14 (SDD §22.32.3): a running make-up holds only its students' rows — nothing may change the others'.
    if (r.makeup_base_json != null) throw new AppError('exam.errMakeupOpen');
    if (input.revealed === true) await assertNoPendingWindows(env, r);
  }
  const firstReveal = input.revealed === true ? { firstRevealedAt: sql`COALESCE(${activities.firstRevealedAt}, ${now()})` } : {};
  if (r.status === 'closed') {
    if ((input.allow_revise !== undefined && r.kind !== 'exam') || input.extend_sec !== undefined) throw new AppError('live.errClosed');
    if (key !== undefined) await setClosedKey(env, a, key);
    // An undefined flag is not SET (= the former COALESCE(NULL, col)). RETURNING is the response row; the
    // full loadActivity re-read it used to do is gone (a 0-row write falls back to one fresh row read).
    const db = createDb(env.UNICOU_DB);
    const flags = db
      .update(activities)
      .set({ revealed: input.revealed, showNames: input.show_names, ...firstReveal, updatedAt: now() })
      .where(and(eq(activities.id, id), eq(activities.status, 'closed'), isNull(activities.makeupBaseJson)))
      .returning(activityRowCols);
    // Whether an exam's marks are in the students' own statistics follows `revealed` (SDD §22.94), and those are cached per stats_rev.
    const [[updated]] = await runBatch(
      db,
      r.kind === 'exam' && input.revealed !== undefined ? [flags, bumpStatsRev(db, r.course_id)] : [flags],
    );
    const fresh = updated ?? (await getActivityRow(env, id)) ?? r;
    // Notification center: revealing a settled exam publishes its grades.
    if (r.kind === 'exam' && input.revealed === true && r.revealed !== 1 && fresh.revealed === 1)
      await notifyCourseStudents(env, r.course_id, {
        kind: 'grade_published',
        refId: id,
        text: { template: 'grade_published', name: r.title },
        dedupeKey: `grade_published:exam:${id}:${fresh.run_no}`,
      });
    await notifyExamReveal(env, r, fresh);
    // Any other question is on the class's screens as it closed: a key shown (or hidden) afterwards is read again.
    // Names are on staff screens only (the projector).
    const keyMoved = r.kind !== 'exam' && r.revealed !== fresh.revealed;
    if (r.revealed !== fresh.revealed || r.show_names !== fresh.show_names)
      await notifyCourseChanged(env, r.course_id, { scope: 'activities', audience: keyMoved ? 'both' : 'staff', id });
    return {
      activity_id: id,
      run_no: fresh.run_no,
      phase: 'closed',
      opened_at: fresh.opened_at,
      ends_at: fresh.ends_at,
      allow_revise: fresh.allow_revise === 1,
      revealed: fresh.revealed === 1,
      show_names: fresh.show_names === 1,
    };
  }
  if (!isLive(r.status)) throw new AppError('live.errClosed');
  const result = await liveStub(env, r.course_id).updateActivityLive({
    courseId: r.course_id,
    activityId: id,
    ...(input.revealed !== undefined ? { revealed: input.revealed } : {}),
    ...(input.show_names !== undefined ? { showNames: input.show_names } : {}),
    ...(input.allow_revise !== undefined ? { allowRevise: input.allow_revise } : {}),
    ...(input.extend_sec !== undefined ? { extendSec: input.extend_sec } : {}),
    ...(key !== undefined ? { correctOptionIds: key.optionIds } : {}),
  });
  // It settled since the activity was read: a closed one is changed in the database, as above.
  if (refusedWith(result, 'live.errClosed')) {
    const settled = await loadActivity(env, id);
    if (settled.row.status === 'closed') return patchLive(env, id, input, settled);
  }
  const state = unwrap(result);
  // Mirror for D1 readers; the verify statement writes the final values again at `closed`. The answers' marks
  // reach D1 with the flush (the DO re-marked them). It may be written late, so: only what was asked for, only to this run, and
  // publishing an exam not once it is closed. The settle wrote that already, and staff may have taken the results back since.
  const published = r.kind === 'exam' ? sql`CASE WHEN ${activities.status} = 'closed' THEN ${activities.revealed} ELSE 1 END` : true;
  const db = createDb(env.UNICOU_DB);
  const mirror = db
    .update(activities)
    .set({
      ...(input.revealed !== undefined ? { revealed: state.revealed ? published : false } : {}),
      ...(input.show_names !== undefined ? { showNames: state.show_names } : {}),
      ...(input.allow_revise !== undefined ? { allowRevise: state.allow_revise } : {}),
      ...(input.extend_sec !== undefined ? { endsAt: state.ends_at } : {}),
      ...(input.extend_sec !== undefined && state.timing === 'personal'
        ? { settingsJson: playedSettingsSql(state.ends_at, state.added_sec ?? 0) }
        : {}),
      ...(input.revealed === true ? { firstRevealedAt: sql`COALESCE(${activities.firstRevealedAt}, ${now()})` } : {}),
      updatedAt: now(),
    })
    .where(and(eq(activities.id, id), eq(activities.runNo, state.run_no)));
  if (key !== undefined) await writeTogether(db, [mirror, optionKey(db, key)]);
  // A settle whose answer was lost closed the exam as it was before: then a take-back here moves the marks out of the statistics.
  else if (r.kind === 'exam' && input.revealed !== undefined)
    await runBatch(db, [withStatsBump(mirror.returning({ id: activities.id }), r.course_id)]);
  else await mirror;
  // Notification center: a revealed exam's grades, and a moved exam end time (push held for students in the exam).
  if (r.kind === 'exam' && state.revealed && r.revealed !== 1)
    await notifyCourseStudents(env, r.course_id, {
      kind: 'grade_published',
      refId: id,
      text: { template: 'grade_published', name: r.title },
      dedupeKey: `grade_published:exam:${id}:${state.run_no}`,
    });
  if (r.kind === 'exam' && input.extend_sec !== undefined && input.extend_sec !== 0)
    await notifyCourseStudents(env, r.course_id, {
      kind: 'exam_time_changed',
      refId: id,
      text: { template: 'exam_time_changed', name: r.title },
      dedupeKey: `exam_time_changed:${id}:${state.run_no}:${state.ends_at ?? 'none'}${state.timing === 'personal' ? `:${state.added_sec ?? 0}` : ''}`,
    });
  return state;
}

interface QuickKey {
  itemId: string;
  optionIds: string[];
}

/** A quick choice question's key from A–D labels (validated like POST /courses/{cid}/quick). */
function quickKey(a: Awaited<ReturnType<typeof loadActivity>>, labels: readonly string[]): QuickKey {
  const item = a.items[0];
  if (a.row.kind !== 'quick' || item === undefined || (item.type !== 'single' && item.type !== 'multi'))
    throw new AppError('live.errKindMismatch');
  if (item.type === 'single' && labels.length > 1)
    throw new AppError('common.errValidation', { extra: { fields: { correct: 'activities.validation.singleOneCorrect' } } });
  const optionIds = item.options.filter((o) => labels.includes(o.label)).map((o) => o.id);
  if (optionIds.length !== labels.length)
    throw new AppError('common.errValidation', { extra: { fields: { correct: 'activities.validation.quickLabel' } } });
  return { itemId: item.id, optionIds };
}

function optionKey(db: Database, key: QuickKey) {
  return db
    .update(itemOptions)
    .set({ isCorrect: sql`CASE WHEN ${inList(itemOptions.id, key.optionIds)} THEN 1 ELSE 0 END` })
    .where(eq(itemOptions.itemId, key.itemId));
}

/** Closed: D1 holds the answers, so the key and every mark (all runs) change there, and course stats move on. */
async function setClosedKey(env: Env, a: Awaited<ReturnType<typeof loadActivity>>, key: QuickKey): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const rows = await db
    .select({ id: responses.id, answer_json: responses.answerJson })
    .from(responses)
    .where(eq(responses.itemId, key.itemId));
  const marks = rows.map((r) => ({
    id: r.id,
    ok: choiceCorrectness((JSON.parse(r.answer_json) as { options?: string[] }).options ?? [], key.optionIds),
  }));
  await oneWrite(
    db,
    [
      optionKey(db, key),
      db
        .update(responses)
        .set({
          isCorrect: sql`(SELECT ${jsonCol('j', 'ok')} FROM ${jsonRows(JSON.stringify(marks), 'j', ['id', 'ok'])} WHERE ${jsonCol('j', 'id')} = ${outer(responses.id)})`,
        })
        .where(eq(responses.itemId, key.itemId)),
      bumpStatsRev(db, a.row.course_id),
    ],
    // One statement takes its rows in no order one can rely on. The answers first and by id, the course after them, as every write
    // that touches scores (SDD §22.58.2): no deadlock with an account merge.
    { first: raw(sql`SELECT COUNT(*) FROM (SELECT id FROM responses WHERE item_id = ${key.itemId} ORDER BY id FOR NO KEY UPDATE) l`) },
  );
}

export async function endCurrentClassSession(env: Env, courseId: string): Promise<{ class_session_id: string | null; closed: string[] }> {
  const db = createDb(env.UNICOU_DB);
  // One UPDATE … RETURNING instead of select-then-update: the row it ends is the current session, and no
  // row means there was none to end (the same branch the select used to take).
  // The class session list and report are cached per stats_rev and show when it ended (SDD §12.2).
  const cur = await oneWriteRow<{ id: string }>(
    db,
    [
      db
        .update(classSessions)
        .set({ endedAt: now() })
        .where(and(eq(classSessions.courseId, courseId), isNull(classSessions.endedAt))),
      db
        .update(courses)
        .set({ statsRev: sql`${courses.statsRev} + 1` })
        .where(and(eq(courses.id, courseId), wrote(0))),
    ],
    sql`id`,
  );
  if (cur === undefined) {
    // No question played this class, but class feedback, the pulse and the Q&A wall still end with it (SDD §22.18, §22.57, §22.21).
    unwrap(await liveStub(env, courseId).setFeedback({ courseId, open: false }));
    await liveStub(env, courseId).resetPulse({ courseId });
    unwrap(await liveStub(env, courseId).clearQaWall({ courseId }));
    return { class_session_id: null, closed: [] }; // already ended → 200
  }
  const res = unwrap(await liveStub(env, courseId).endClassSession({ courseId, classSessionId: cur.id }));
  return { class_session_id: cur.id, closed: res.closed };
}

// ── answers (S-LIVE-02～08) ─────────────────────────────
/**
 * Image answers (S-LIVE-07, SDD §13.1): of the referenced file ids, those that are the actor's own
 * committed `answer_image` uploads in this course. The DO rejects any other id (acceptAnswer rule 6).
 */
export async function usableAnswerFiles(env: Env, courseId: string, userId: string, answers: readonly Answer[]): Promise<string[]> {
  const ids = [...new Set(answers.flatMap((a) => ('file_id' in a ? [a.file_id] : [])))];
  if (ids.length === 0) return [];
  const results = await createDb(env.UNICOU_DB)
    .select({ id: files.id })
    .from(files)
    .where(
      and(
        inList(files.id, ids),
        eq(files.ownerId, userId),
        eq(files.courseId, courseId),
        eq(files.purpose, 'answer_image'),
        eq(files.status, 'committed'),
      ),
    );
  return results.map((r) => r.id);
}

export async function submitAnswer(
  env: Env,
  id: string,
  actor: Actor,
  input: { item_id: string; answer: Answer; confidence?: Confidence | undefined; reason?: string | undefined },
  idemKey: string,
  /** The activity's course when the route already resolved it (requireCourseRole did): skips the lookup. */
  knownCourseId?: string,
  /** Epoch ms the Worker received the request; the DO's deadline check never counts time before it. */
  receivedAt: number = now(),
): Promise<SubmitResult> {
  const courseId =
    knownCourseId ??
    (
      await createDb(env.UNICOU_DB)
        .select({ course_id: activities.courseId })
        .from(activities)
        .where(and(eq(activities.id, id), isNull(activities.deletedAt)))
        .limit(1)
    )[0]?.course_id;
  if (courseId === undefined) throw new AppError('common.errNotFound');
  // `confidence` and `reason` are left out of the JSON when absent, so hashes of requests without them are unchanged.
  const bodyHash = await sha256Hex(
    JSON.stringify({ item_id: input.item_id, answer: input.answer, confidence: input.confidence, reason: input.reason }),
  );
  return unwrap(
    await liveStub(env, courseId).submitAnswer({
      courseId,
      activityId: id,
      actor,
      itemId: input.item_id,
      answer: input.answer,
      ...(input.confidence !== undefined ? { confidence: input.confidence } : {}),
      ...(input.reason ? { reason: input.reason } : {}),
      idemKey,
      bodyHash,
      usableFileIds: await usableAnswerFiles(env, courseId, actor.userId, [input.answer]),
      receivedAt,
    }),
  );
}

/**
 * Answer JSON for API output; image answers carry a 5-minute `file_url` for the viewer (SDD §13.3), or
 * `file_expired: true` once the activity's pictures are past their retention (SDD §12.6).
 */
async function answerOut(env: Env, viewerId: string, answerJson: string, expired: boolean): Promise<unknown> {
  const a = withoutLearning(JSON.parse(answerJson) as { file_id?: string });
  if (typeof a.file_id !== 'string') return a;
  if (expired) return { ...a, file_expired: true };
  return { ...a, file_url: (await downloadUrlFor(env, viewerId, a.file_id)).url };
}

// ── reads (SDD §10.6) ───────────────────────────────────
type Source = 'live' | 'd1' | 'none';
type GradeCols = { graded_by: string | null; graded_at: number | null; grade_rev: number };

/** Response columns in the D1 / DO answer shape (is_correct stays 0/1/null). */
const answerCols = {
  item_id: responses.itemId,
  run_no: responses.runNo,
  respondent_key: responses.respondentKey,
  activity_id: responses.activityId,
  id: responses.id,
  submission_id: responses.submissionId,
  user_id: responses.userId,
  group_id: responses.groupId,
  answer_json: responses.answerJson,
  is_correct: sql<number | null>`${responses.isCorrect}`,
  submitted_at: responses.submittedAt,
  rev: responses.rev,
};

const d1AnswersStmt = (db: Database, id: string, runNo: number) =>
  // respondent_key is selected so groups count once (T-QST-09).
  db
    .select(answerCols)
    .from(responses)
    .where(and(eq(responses.activityId, id), eq(responses.runNo, runNo)))
    .orderBy(asc(responses.submittedAt), asc(responses.id));

function statsConfig(a: FullActivity, roster: number) {
  return {
    anonymous: a.row.anonymous === 1,
    answer_mode: a.row.answer_mode,
    roster_count: roster,
    items: configOf(a, {}, '', roster).items,
  };
}

/** Denominator of the D1 stats: active students, or the run's snapshotted groups. */
function respondentPoolStmt(db: Database, a: FullActivity) {
  const s = activityGroupSnapshots;
  return a.row.answer_mode !== 'group'
    ? activeStudentCountStmt(db, a.row.course_id)
    : db
        .select({ n: sql<number>`COUNT(DISTINCT ${s.groupId})` })
        .from(s)
        .where(and(eq(s.activityId, a.row.id), eq(s.runNo, a.row.run_no)));
}

/** What a student gets of an exam's statistics where the key stays hidden (SDD §22.94): how many answered, not what or how well. */
const statsWithoutKey = (stats: ActivityStats): ActivityStats => ({
  ...stats,
  items: stats.items.map(({ item_id, type, answered_count }) => ({
    item_id,
    type,
    answered_count,
    option_counts: {},
    correct_count: null,
  })),
});

export async function activityStats(
  env: Env,
  id: string,
  viewer: { staff: boolean; userId?: string },
  /** The activity when the caller has just read it. */
  known?: FullActivity,
): Promise<{ source: Source; phase: string; stats: ActivityStats | null }> {
  const a = known ?? (await loadActivity(env, id));
  const r = a.row;
  if (!viewer.staff && r.revealed !== 1) throw new AppError('live.errNotRevealed');
  const review = viewer.staff ? 'full' : (examSettingsOfRow(r)?.review ?? 'full');
  if (review === 'score') return { source: 'none', phase: r.status, stats: null };
  const shown = (stats: ActivityStats) => (review === 'full' ? stats : statsWithoutKey(stats));
  // Revealed before it settled: only students who have answered see the class's answers (CourseLive.keyLocked).
  if (!viewer.staff && isLive(r.status)) {
    // Exams: nothing of the class's results while the paper is still being written (CourseLive.keyLocked).
    if (r.kind === 'exam') throw new AppError('live.errNotRevealed');
    const mine = unwrap(
      await liveStub(env, r.course_id).readActivity({ courseId: r.course_id, activityId: id, view: 'mine', userId: viewer.userId ?? '' }),
    );
    if (mine.gone || mine.view !== 'mine' || mine.answers.length === 0) throw new AppError('live.errNotRevealed');
  }
  // A running make-up holds only its students' rows: the run's statistics stay those of D1 until it settles (T-EXAM-14).
  if (readsLive(r)) {
    const live = unwrap(
      await liveStub(env, r.course_id).readActivity({ courseId: r.course_id, activityId: id, view: 'stats', includeUsers: viewer.staff }),
    );
    if (!live.gone && live.view === 'stats') return { source: 'live', phase: live.phase, stats: shown(live.stats) };
    console.error(JSON.stringify({ level: 'error', msg: 'live.statusLag', activity_id: id, d1_status: r.status }));
  }
  if (r.status === 'draft' || r.status === 'ready' || r.status === 'scheduled') return { source: 'none', phase: r.status, stats: null };
  const db = createDb(env.UNICOU_DB);
  const [pool, answers] = await runBatch(db, [respondentPoolStmt(db, a), d1AnswersStmt(db, id, r.run_no)]);
  const stats = shown(
    computeStats(statsConfig(a, pool[0]?.n ?? 0), answers, {
      includeUsers: viewer.staff,
      diagnose: r.status === 'closed',
    }),
  );
  // T-EXAM-13: a student never sees the items (options, keys) of the pool that were not drawn for them.
  if (!viewer.staff && viewer.userId !== undefined) {
    const mine = await myAssigned(env, a, viewer.userId);
    if (mine !== null) {
      const set = new Set(mine);
      return { source: 'd1', phase: r.status, stats: { ...stats, items: stats.items.filter((i) => set.has(i.item_id)) } };
    }
  }
  return { source: 'd1', phase: r.status, stats };
}

/**
 * Staff answer list (T-LIVE-06/10). Anonymous activities never expose who answered (D-05); in projector
 * view names are hidden unless show_names (D-21).
 */
export async function activityResponses(
  env: Env,
  id: string,
  q: { item?: string | undefined; cursor?: Cursor | undefined; limit: number; view: 'console' | 'projector'; user?: string | undefined },
  viewerId = '',
  /** The activity when the caller has just read it. */
  given?: FullActivity,
) {
  const a = given ?? (await loadActivity(env, id));
  const r = a.row;
  let rows: (LiveAnswer & Partial<GradeCols>)[] = [];
  let source: Source = 'none';
  const after = q.cursor ? { at: Number(q.cursor.k), id: q.cursor.id } : undefined;
  const userFilter = r.anonymous === 1 ? null : (q.user ?? null);
  const exam = r.kind === 'exam';
  const anonymous = r.anonymous === 1;
  const hideNames = anonymous || (q.view === 'projector' && r.show_names !== 1);
  const locale: UiLocale = viewerId === '' ? 'zh-TW' : await localeOf(env, viewerId);
  // Group activities (T-QST-09): which group answered — never for anonymous ones (D-05).
  const group = r.answer_mode === 'group';
  const db = createDb(env.UNICOU_DB);
  const groupsNeeded = () => (group && !anonymous ? snapshotGroupsRead(db, id, r.run_no, locale) : nothing([]));
  const nameCols = { id: users.id, display_name: users.displayName, display_name_kind: users.displayNameKind };
  let people: { id: string; display_name: string; display_name_kind: string | null }[] = [];
  let groupList: { id: string; name: string }[] = [];
  // Read next to the live answers instead of after them: the class's names, as nobody knows yet who answered.
  const classNames = db
    .select(nameCols)
    .from(users)
    .innerJoin(courseMembers, eq(courseMembers.userId, users.id))
    .where(and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.courseRole, 'student')));
  // During a make-up the run's answer list is D1's (the make-up students' answers land at its settle, T-EXAM-14).
  if (readsLive(r)) {
    const [answered, known] = await Promise.all([
      liveStub(env, r.course_id).readActivity({
        courseId: r.course_id,
        activityId: id,
        view: 'responses',
        ...(q.item ? { itemId: q.item } : {}),
        ...(after ? { after } : {}),
        limit: q.limit + 1,
      }),
      runRead(db, readTogether({ people: hideNames ? nothing([]) : read([classNames], ([list]) => list), groups: groupsNeeded() })),
    ]);
    const live = unwrap(answered);
    ({ people, groups: groupList } = known);
    if (!live.gone && live.view === 'responses') {
      // M5-B06 per student: while live the user filter applies to the page (grading happens on settled D1 data).
      rows = userFilter === null ? live.answers : live.answers.filter((x) => x.user_id === userFilter);
      source = 'live';
    }
  }
  if (source === 'none' && r.status !== 'draft' && r.status !== 'ready') {
    const which = and(
      eq(responses.activityId, id),
      eq(responses.runNo, r.run_no),
      q.item === undefined ? undefined : eq(responses.itemId, q.item),
      after === undefined
        ? undefined
        : or(gt(responses.submittedAt, after.at), and(eq(responses.submittedAt, after.at), gt(responses.id, after.id))),
      userFilter === null ? undefined : eq(responses.userId, userFilter),
    );
    const inOrder = [asc(responses.submittedAt), asc(responses.id)] as const;
    const answersStmt = db
      .select({
        ...answerCols,
        score: responses.score,
        graded_by: responses.gradedBy,
        graded_at: responses.gradedAt,
        grade_rev: responses.gradeRev,
      })
      .from(responses)
      .where(which)
      .orderBy(...inOrder)
      .limit(q.limit + 1);
    // The names of that page's authors only.
    const ids = db
      .select({ user_id: responses.userId })
      .from(responses)
      .where(which)
      .orderBy(...inOrder)
      .limit(q.limit + 1);
    const authors = db.select(nameCols).from(users).where(inArray(users.id, ids));
    const settled = await runRead(
      db,
      readTogether({
        answers: read([answersStmt], ([list]) => list),
        people: hideNames ? nothing([]) : read([authors], ([list]) => list),
        groups: groupsNeeded(),
      }),
    );
    rows = settled.answers;
    people = settled.people;
    groupList = settled.groups;
    source = 'd1';
  } else if (!hideNames) {
    // Someone whose membership row is gone, or who joined since.
    const seen = new Set(people.map((p) => p.id));
    const missing = [...new Set(rows.map((p) => p.user_id))].filter((u) => !seen.has(u));
    if (missing.length > 0) people = [...people, ...(await db.select(nameCols).from(users).where(inList(users.id, missing)))];
  }
  const more = rows.length > q.limit;
  const page = rows.slice(0, q.limit);
  const names = new Map(people.map((u) => [u.id, renderDisplayName(u.display_name, u.display_name_kind, locale)]));
  const groupNames = new Map(groupList.map((g) => [g.id, g.name]));
  const last = page.at(-1);
  const expired = await imagesExpired(env, r);
  // Per-question activity: recorded for exams only, and like the names never shown for an anonymous activity.
  const authorIds = [...new Set(page.map((p) => p.user_id))];
  const activity = exam && !anonymous && page.length > 0 ? await itemActivityOf(db, id, r.run_no, authorIds) : null;
  return {
    source,
    phase: r.status,
    anonymous,
    answer_mode: r.answer_mode,
    results: await Promise.all(
      page.map(async (p) => ({
        response_id: p.id,
        item_id: p.item_id,
        answer: await answerOut(env, viewerId, p.answer_json, expired),
        is_correct: p.is_correct === null ? null : p.is_correct === 1,
        submitted_at: p.submitted_at,
        rev: p.rev,
        // Serialisation-layer de-identification (SDD §7 #37): no user id or name for anonymous items.
        ...(anonymous ? {} : { user_id: p.user_id }),
        ...(hideNames ? {} : { display_name: names.get(p.user_id) ?? null }),
        active_ms: activity?.get(`${p.user_id}:${p.item_id}`)?.active_ms ?? null,
        changes: activity?.get(`${p.user_id}:${p.item_id}`)?.changes ?? null,
        ...(group && !anonymous
          ? { group_id: p.group_id, group_name: p.group_id === null ? null : (groupNames.get(p.group_id) ?? null) }
          : {}),
        // M5-B06 grading (T-EXAM-05): `grade_rev` is the lock for PATCH /responses/{rid}/grade.
        ...(exam
          ? { score: p.score ?? null, graded_by: p.graded_by ?? null, graded_at: p.graded_at ?? null, grade_rev: p.grade_rev ?? 0 }
          : {}),
      })),
    ),
    next_cursor: more && last ? encodeCursor({ k: last.submitted_at, id: last.id }) : null,
  };
}

/**
 * What the student (or their group) answered in the activity's current run, as Postgres has it, found through their one submission:
 * `responses` is indexed by activity, and reading it that way goes through the whole class's answers.
 */
function settledAnswersRead(db: Database, id: string, userId: string) {
  const mine = sql`(SELECT s.id FROM activities a JOIN submissions s ON s.activity_id = a.id AND s.run_no = a.run_no
    WHERE a.id = ${id} AND s.respondent_key = CASE WHEN a.answer_mode = 'group'
      THEN 'g:' || (SELECT g.group_id FROM activity_group_snapshots g WHERE g.activity_id = a.id AND g.run_no = a.run_no AND g.user_id = ${userId})
      ELSE ${`u:${userId}`} END)`;
  return read(
    [
      db
        .select({ ...answerCols, score: responses.score })
        .from(responses)
        .where(eq(responses.submissionId, mine)),
    ],
    ([rows]) => rows,
  );
}

/** `exam.score_on_submit`: the total of what is marked so far; no question by itself (SDD §22.94). */
async function earlyScore(
  env: Env,
  a: FullActivity,
  userId: string,
  assigned: string[] | null,
  rows: readonly LiveAnswer[],
): Promise<EarlyScore> {
  const r = a.row;
  let answers = rows.map((x) => ({ item_id: x.item_id, score: x.score ?? null }));
  if (isLive(r.status) && answers.some((x) => x.score === null)) {
    // Answers of before a reopening keep their marks in Postgres; the DO loads them without.
    const db = createDb(env.UNICOU_DB);
    const kept = await runRead(db, settledAnswersRead(db, r.id, userId));
    const scores = new Map(kept.map((k) => [k.item_id, k.score]));
    answers = answers.map((x) => ({ ...x, score: x.score ?? scores.get(x.item_id) ?? null }));
  }
  const items = assigned === null ? a.items : a.items.filter((i) => assigned.includes(i.id));
  return earlyScoreOf(
    items.map((i) => ({ id: i.id, points: i.points, full_credit: i.full_credit_run === r.run_no })),
    answers,
  );
}

const settledRead = (db: Database, id: string, userId: string) =>
  readTogether({ rows: settledAnswersRead(db, id, userId), paper: settledPaperRead(db, id, userId) });

/** What `myResponse` answers from; rides the sign-in check (middleware/sebGate.ts). */
export const myResponseRead = (db: Database, id: string, userId: string) =>
  readTogether({ activity: activityRead(db, id), group: myGroupRead(db, id, userId), settled: settledRead(db, id, userId) });
type OwnResponse = ReturnType<ReturnType<typeof myResponseRead>['of']>;

export async function myResponse(
  env: Env,
  id: string,
  userId: string,
  /** `myResponseRead`, or the activity alone when it is one answered alone: there is no group to read. */
  own: Pick<OwnResponse, 'activity'> & Partial<OwnResponse>,
) {
  const a = found(own.activity);
  const r = a.row;
  let rows: LiveAnswer[] = [];
  let source: Source = 'none';
  const live_ = readsLive(r, userId);
  if (live_) {
    const live = unwrap(await liveStub(env, r.course_id).readActivity({ courseId: r.course_id, activityId: id, view: 'mine', userId }));
    if (!live.gone && live.view === 'mine') {
      rows = live.answers;
      source = 'live';
    }
  }
  // Group activities: the group's answer, whoever sent it (S-LIVE-08); no group in the snapshot → nothing.
  const group =
    r.answer_mode === 'group' && r.status !== 'draft' && r.status !== 'ready' ? (own.group?.(await localeOf(env, userId)) ?? null) : null;
  // M5-B06 (S-EXAM-01/02): the paper's state; scores once revealed.
  let submission: MySubmission | null = null;
  let assigned: string[] | null = null;
  let replaceableMs = 0;
  if (source === 'none' && (r.status === 'closed' || (isLive(r.status) && !live_))) {
    const db = createDb(env.UNICOU_DB);
    const settled = own.settled ?? (await runRead(db, settledRead(db, id, userId)));
    rows = settled.rows;
    const paper = r.kind === 'exam' ? settled.paper(r) : null;
    submission = paper?.submission ?? null;
    assigned = paper?.assigned ?? null;
    source = 'd1';
  } else if (r.kind === 'exam') ({ submission, assigned, replaceable_ms: replaceableMs = 0 } = await myPaperUnopened(env, a, userId, null));
  // Exams: no marks before the run settled, even revealed (SDD §22.25, CourseLive.keyLocked). In any other kind a
  // row is an answer given.
  const revealed = r.revealed === 1 && !keyHeld(r.kind, r.status, true);
  const exam = r.kind === 'exam';
  const settings = examSettingsOfRow(r);
  // SDD §22.94: until the results are out, what is marked so far; then the published score takes its place.
  const showsEarly =
    settings?.score_on_submit === true &&
    submission !== null &&
    submission.status !== 'in_progress' &&
    !(r.revealed === 1 && r.status === 'closed');
  const early = showsEarly && replaceableMs === 0 ? await earlyScore(env, a, userId, assigned, rows) : null;
  if (settings?.review === 'score') rows = [];
  const expired = await imagesExpired(env, r);
  return {
    source,
    phase: r.status,
    run_no: r.run_no,
    answer_mode: r.answer_mode,
    ...(r.answer_mode === 'group' ? { group } : {}),
    ...(exam ? { submission } : {}),
    ...(settings !== null ? { review: settings.review } : {}),
    ...(early !== null ? { early_score: early } : {}),
    // The score comes once the paper is final: when to ask again.
    ...(showsEarly && replaceableMs > 0 ? { early_score_wait_ms: replaceableMs } : {}),
    results: await Promise.all(
      rows.map(async (p) => ({
        response_id: p.id,
        item_id: p.item_id,
        answer: await answerOut(env, userId, p.answer_json, expired),
        // SDD §22.49: the student's own confidence (staff only ever see class totals).
        ...(parseAnswer(p.answer_json).confidence !== undefined ? { confidence: parseAnswer(p.answer_json).confidence } : {}),
        // SDD §22.54.3: and their own reason.
        ...(parseAnswer(p.answer_json).reason !== undefined ? { reason: parseAnswer(p.answer_json).reason } : {}),
        rev: p.rev,
        submitted_at: p.submitted_at,
        // Only whether *this* student sent it — never who else did (D-05 holds for anonymous groups).
        submitted_by_me: p.user_id === userId,
        ...(revealed && (settings === null || settings.review === 'full')
          ? { is_correct: p.is_correct === null ? null : p.is_correct === 1 }
          : {}),
        // Scores are final only once settled (manual grades live in D1).
        ...(exam && revealed ? { score: r.status === 'closed' ? (p.score ?? null) : null } : {}),
      })),
    ),
  };
}
