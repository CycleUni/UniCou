/**
 * Activity unit ↔ D1 (SDD §10.3.4–§10.3.7). Steps: submissions → responses (FK order) → verify.
 * Reopening a closed run hydrates D1 rows back into the DO with their ids and revs, so unchanged
 * answers flush as no-ops and keep their manual grades; changed answers carry a higher rev and clear them.
 */
import type { NumericSpec } from '../policies/numeric';
import type { OrderingSpec } from '../policies/ordering';
import { and, asc, eq, exists, gt, inArray, isNull, sql } from 'drizzle-orm';
import { activities, activityGroupSnapshots, activityItems, examItemAssignments, responses, submissions, type Database } from '../../../db';
import { inList, jsonCol, jsonColumnRows, jsonRows, jsonValue } from '../../../lib/sql';
import type { AnswerRow, Store, SubmissionRow, UnitRow } from '../store';
import { withStatsBump, type FlushRow, type RunStmt, type Stmt, type UnitAdapter } from './adapter';
import type { PeerConfig } from './peer';
import { playedSettingsJson, type ExamSettings } from '../policies/exam';
import type { HotspotSpec, ItemType } from '../policies/questionTypes';
import type { TwoRound } from './learning';
import { versionStmt } from '../../../services/exams/versions';
import { examScores, examScoresForKeys } from './examScores';

/** One snapshotted default group (D-14): who may answer for `g:<id>`. */
export interface LiveGroup {
  id: string;
  name: string;
  user_ids: string[];
}

export interface ActivityConfig {
  course_id: string;
  title: string;
  kind: 'question' | 'quick' | 'set' | 'peer' | 'exam';
  /** M5-B07: mode and criteria of a `peer` activity (its `groups` are the run's snapshot, D-14). */
  peer?: PeerConfig;
  /** M5-B06: scored exams (T-EXAM-02/04); absent for other kinds. */
  exam?: ExamSettings;
  /** T-QST-09. Optional so configs stored before M5-B04 still parse (absent = individual). */
  answer_mode?: 'individual' | 'group';
  /** Group snapshot of this run (answer_mode = group, and every `peer` activity). */
  groups?: LiveGroup[];
  anonymous: boolean;
  allow_revise: boolean;
  revealed: boolean;
  show_names: boolean;
  duration_sec: number | null;
  /** SDD §22.94: time the teacher added in this run of a `personal` exam (seconds); never part of the exam's own length. */
  added_sec?: number;
  class_session_id: string | null;
  roster_count: number;
  /** SDD §22.49: answers may carry a confidence level. */
  confidence?: boolean;
  /** SDD §22.54.3: answers may carry a one-line reason. */
  reason?: boolean;
  /** SDD §22.49: peer instruction — set once the discussion started. */
  two_round?: TwoRound;
  /** SDD §22.57.2: the teacher stopped taking answers to read the decision card; the question is still up. */
  held_at?: number;
  /**
   * T-EXAM-14 (SDD §22.32.3): the class period ended at this time but students with a window go on (extension
   * phase); in a make-up reopen it is the run's class end. Absent / null = the class period is running.
   */
  general_ended_at?: number | null;
  /** Why the class period ended (timer / hard_cap / manual): the close reason once the last window ends. */
  general_end_reason?: string | null;
  /** D1 has general_ended_at (the write may be retried by the alarm). */
  general_end_synced?: boolean;
  /** Restricted make-up reopen (SDD §22.32.3): the students whose rows this object holds; nobody else may write. */
  makeup?: { user_ids: string[] };
  items: {
    id: string;
    type: ItemType;
    /** P1-5 (SDD §22.53.2): correct regions — the key, so students get it only with the key. */
    hotspot?: HotspotSpec;
    numeric?: NumericSpec;
    /** P1-31 (SDD §22.59): the steps in their correct order — the key. */
    ordering?: OrderingSpec;
    prompt: string;
    max_chars: number;
    /** T-QST-08 (implied by type `image`). */
    require_image?: boolean;
    /** T-QST-13: single choice with "Other" + free answer (absent in configs stored before 0004). */
    allow_other?: boolean;
    /** T-QST-10. */
    media_file_id?: string | null;
    /** M5-B06: exam points (decimals allowed); null/absent outside exams. */
    points?: number | null;
    /** T-EXAM-07: accepted answers of an exam text item, one per line (absent / null = graded by hand). */
    correct_text?: string | null;
    /** SDD §22.58, full points for the whole item: every answer to this exam item earns its full points in this run. */
    full_credit?: boolean;
    /** T-EXAM-13: draw group key (absent / null = fixed item). */
    draw_group?: string | null;
    /** SDD §22.96: heading of the item's part (absent / null = outside any part). */
    section?: string | null;
    options: { id: string; label: string; is_correct: boolean; media_file_id?: string | null }[];
  }[];
}

export function activityOpenStmts(
  db: Database,
  f: {
    id: string;
    runNo: number;
    t: number;
    endsAt: number | null;
    hardCloseAt: number;
    classSessionId: string | null;
    folderId: string | null;
    allowRevise: boolean;
    durationSec: number | null;
    /** The exam settings this run is played with (undefined = as stored). */
    settingsJson?: string;
    reopen: boolean;
    courseId: string;
    /** Group snapshot to persist on a first play of this run (D-14); a re-open keeps the stored one. */
    groups?: readonly LiveGroup[] | undefined;
  },
): Stmt[] {
  const snapshot = (f.groups ?? []).flatMap((g) => g.user_ids.map((u) => ({ g: g.id, n: g.name, u })));
  const open = db
    .update(activities)
    .set({
      status: 'open',
      openedAt: f.t,
      endsAt: f.endsAt,
      hardCloseAt: f.hardCloseAt,
      closedAt: null,
      flushedAt: null,
      closeReason: null,
      responseCount: null,
      submissionCount: null,
      classSessionId: sql`COALESCE(${f.classSessionId}, ${activities.classSessionId})`,
      folderId: sql`COALESCE(${activities.folderId}, ${f.folderId})`,
      allowRevise: f.allowRevise,
      durationSec: f.durationSec,
      settingsJson: f.settingsJson,
      // A (re)open starts a new class period for everyone (SDD §22.32.1).
      generalEndedAt: null,
      makeupBaseJson: null,
      statusChangedAt: f.t,
      updatedAt: f.t,
    })
    .where(
      and(
        eq(activities.id, f.id),
        eq(activities.runNo, f.runNo),
        isNull(activities.deletedAt),
        eq(activities.status, f.reopen ? 'closed' : 'ready'),
      ),
    );
  // Re-opening changes what the course statistics may include (SDD §10.3.7).
  if (f.reopen) return [withStatsBump(open.returning({ id: activities.id }), f.courseId)];
  return [
    open,
    // D-14: the group snapshot lands in the same transaction as the open, and only if the open applied.
    ...(snapshot.length > 0
      ? [
          db
            .insert(activityGroupSnapshots)
            .select(
              sql`SELECT ${f.id}, ${f.runNo}, ${jsonCol('j', 'g')}, ${jsonCol('j', 'n')}, ${jsonCol('j', 'u')}
                    FROM ${jsonRows(JSON.stringify(snapshot), 'j', ['ans', 'asg', 'at', 'g', 'gid', 'id', 'item', 'n', 'ok', 'rev', 'rk', 'sc', 'seed', 'sid', 'st', 'start', 'u', 'uid'])}
                   WHERE EXISTS (SELECT 1 FROM ${activities} WHERE ${activities.id} = ${f.id} AND ${activities.runNo} = ${f.runNo}
                                    AND ${activities.status} = 'open' AND ${activities.statusChangedAt} = ${f.t})`,
            )
            .onConflictDoNothing(),
        ]
      : []),
  ];
}

type ActStatus = typeof activities.$inferSelect.status;
type ActCloseReason = typeof activities.$inferSelect.closeReason;

export function statusStmt(
  db: Database,
  id: string,
  target: string,
  allowedFrom: string[],
  fields: Record<string, unknown>,
  now: number,
): RunStmt {
  const has = (k: string) => Object.keys(fields).includes(k);
  return db
    .update(activities)
    .set({
      status: target as ActStatus,
      statusChangedAt: now,
      ...(has('close_reason') ? { closeReason: (fields.close_reason ?? null) as ActCloseReason } : {}),
      ...(has('closed_at') ? { closedAt: (fields.closed_at ?? null) as number | null } : {}),
    })
    .where(and(eq(activities.id, id), inList(activities.status, allowedFrom)));
}

export async function d1Status(db: Database, id: string): Promise<{ status: string; flushed_at: number | null } | null> {
  const [row] = await db
    .select({ status: activities.status, flushed_at: activities.flushedAt })
    .from(activities)
    .where(eq(activities.id, id))
    .limit(1);
  return row ?? null;
}

// insert().select(sql) lists every column in table order. `WHERE true` keeps SQLite from reading ON CONFLICT as a join.
function submissionsStmt(db: Database, unit: UnitRow, rows: readonly SubmissionRow[]): Stmt {
  const json = JSON.stringify(
    rows.map((r) => ({
      id: r.id,
      rk: r.respondent_key,
      uid: r.user_id,
      gid: r.group_id,
      st: r.status,
      start: r.started_at,
      at: r.submitted_at,
      rev: r.rev,
      seed: r.order_seed ?? null,
      asg: r.assigned_json ?? null,
    })),
  );
  // Columns: id, activity_id, run_no, respondent_key, user_id, group_id, status, started_at, submitted_at,
  // auto_score, manual_score, total_score (NULL on insert, as before), order_seed, rev, assigned_json.
  return db
    .insert(submissions)
    .select(
      sql`SELECT ${jsonCol('j', 'id')}, ${unit.unit_id}, ${unit.run_no}, ${jsonCol('j', 'rk')}, ${jsonCol('j', 'uid')},
                 ${jsonCol('j', 'gid')}, ${jsonCol('j', 'st')}, ${jsonCol('j', 'start')}, ${jsonCol('j', 'at')},
                 NULL, NULL, NULL, ${jsonCol('j', 'seed')}, ${jsonCol('j', 'rev')}, ${jsonCol('j', 'asg')}
            FROM ${jsonRows(json, 'j', ['ans', 'asg', 'at', 'g', 'gid', 'id', 'item', 'n', 'ok', 'rev', 'rk', 'sc', 'seed', 'sid', 'st', 'start', 'u', 'uid'])} WHERE true`,
    )
    .onConflictDoUpdate({
      target: [submissions.activityId, submissions.runNo, submissions.respondentKey],
      set: {
        userId: sql`excluded.user_id`,
        groupId: sql`excluded.group_id`,
        status: sql`excluded.status`,
        submittedAt: sql`excluded.submitted_at`,
        rev: sql`excluded.rev`,
        orderSeed: sql`COALESCE(${submissions.orderSeed}, excluded.order_seed)`,
        // T-EXAM-13: the first stored paper wins, like order_seed (SDD §22.32.2).
        assignedJson: sql`COALESCE(${submissions.assignedJson}, excluded.assigned_json)`,
      },
      setWhere: sql`excluded.rev > ${submissions.rev}`,
    });
}

function responsesStmt(db: Database, unit: UnitRow, rows: readonly AnswerRow[]): Stmt {
  const json = JSON.stringify(
    rows.map((r) => ({
      id: r.id,
      sid: r.submission_id,
      item: r.item_id,
      rk: r.respondent_key,
      uid: r.user_id,
      gid: r.group_id,
      ans: r.answer_json,
      ok: r.is_correct,
      at: r.submitted_at,
      rev: r.rev,
      sc: r.score ?? null,
    })),
  );
  // Columns: id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, group_id, answer_json, is_correct,
  // score, graded_by, graded_at (NULL on insert), submitted_at, rev, grade_rev (its default 0), from_guest (the sender is a
  // public-play guest: a claim later moves the answer but keeps the mark).
  return db
    .insert(responses)
    .select(
      sql`SELECT ${jsonCol('j', 'id')}, ${jsonCol('j', 'sid')}, ${unit.unit_id}, ${jsonCol('j', 'item')}, ${unit.run_no},
                 ${jsonCol('j', 'rk')}, ${jsonCol('j', 'uid')}, ${jsonCol('j', 'gid')}, ${jsonCol('j', 'ans')},
                 ${jsonCol('j', 'ok')}, ${jsonCol('j', 'sc')}, NULL, NULL, ${jsonCol('j', 'at')}, ${jsonCol('j', 'rev')}, 0,
                 CASE WHEN EXISTS (SELECT 1 FROM guests gu WHERE gu.id = ${jsonCol('j', 'uid')}) THEN 1 ELSE 0 END
            FROM ${jsonRows(json, 'j', ['ans', 'asg', 'at', 'g', 'gid', 'id', 'item', 'n', 'ok', 'rev', 'rk', 'sc', 'seed', 'sid', 'st', 'start', 'u', 'uid'])} WHERE true`,
    )
    .onConflictDoUpdate({
      target: [responses.itemId, responses.runNo, responses.respondentKey],
      // A changed answer voids the manual grade; exam choice items carry their new automatic score (M5-B06).
      set: {
        answerJson: sql`excluded.answer_json`,
        isCorrect: sql`excluded.is_correct`,
        submittedAt: sql`excluded.submitted_at`,
        rev: sql`excluded.rev`,
        userId: sql`excluded.user_id`,
        groupId: sql`excluded.group_id`,
        score: sql`excluded.score`,
        gradedBy: null,
        gradedAt: null,
        // Sticky: after a claim the sender is no guest any more, but reopening the question (a second vote marks every answer
        // anew) must not make the answer count. A new run starts without the mark.
        fromGuest: sql`GREATEST(${responses.fromGuest}, excluded.from_guest)`,
      },
      setWhere: sql`excluded.rev > ${responses.rev}`,
    });
}

/** Respondent keys of individual students. */
export const keysOf = (userIds: readonly string[]) => userIds.map((u) => `u:${u}`);

/** The verify statement just closed this run (same transaction). */
const verifiedNow = (db: Database, unit: UnitRow, now: number) =>
  exists(
    db
      .select({ one: sql`1` })
      .from(activities)
      .where(and(eq(activities.id, unit.unit_id), eq(activities.status, 'closed'), eq(activities.flushedAt, now))),
  );

/**
 * T-EXAM-13: the run's drawn items per student, from submissions.assigned_json (an index; only if the verify applied).
 * Fixed items are not listed.
 */
function assignmentsStmt(db: Database, unit: UnitRow, now: number): Stmt {
  return db
    .insert(examItemAssignments)
    .select(
      sql`SELECT s.activity_id, s.run_no, s.user_id, ${jsonValue('j')}, i.draw_group
            FROM ${submissions} s, ${jsonColumnRows(sql.raw('s.assigned_json'), 'j')} JOIN ${activityItems} i ON i.id = ${jsonValue('j')}
           WHERE s.activity_id = ${unit.unit_id} AND s.run_no = ${unit.run_no} AND s.assigned_json IS NOT NULL
             AND i.draw_group IS NOT NULL AND ${verifiedNow(db, unit, now)}`,
    )
    .onConflictDoNothing();
}

export function verifyStmts(db: Database, unit: UnitRow, courseId: string, now: number): Stmt[] {
  const c = JSON.parse(unit.config_json) as ActivityConfig;
  if (c.makeup !== undefined) return makeupVerifyStmts(db, unit, c, courseId, now);
  const run = (t: typeof responses | typeof submissions) => and(eq(t.activityId, unit.unit_id), eq(t.runNo, unit.run_no));
  const exam = c.kind === 'exam';
  return [
    withStatsBump(
      db
        .update(activities)
        .set({
          status: 'closed',
          closedAt: unit.effective_end_at,
          flushedAt: now,
          statusChangedAt: now,
          responseCount: unit.sealed_count,
          submissionCount: unit.sealed_sub_count,
          closeReason: sql`COALESCE(${activities.closeReason}, ${unit.close_reason})`,
          revealed: c.revealed,
          allowRevise: c.allow_revise,
          showNames: c.show_names,
          endsAt: unit.ends_at,
          ...(c.exam?.timing === 'personal' ? { settingsJson: playedSettingsJson(c.exam, unit.ends_at, c.added_sec ?? 0) } : {}),
          // SDD §22.32: the class period ended no later than the close; a reveal while open counts as the first reveal.
          ...(exam
            ? {
                generalEndedAt: sql`COALESCE(${activities.generalEndedAt}, ${c.general_ended_at ?? unit.effective_end_at})`,
                ...(c.revealed ? { firstRevealedAt: sql`COALESCE(${activities.firstRevealedAt}, ${now})` } : {}),
                makeupBaseJson: null,
              }
            : {}),
        })
        .where(
          and(
            eq(activities.id, unit.unit_id),
            eq(activities.runNo, unit.run_no),
            inArray(activities.status, ['closing', 'flushing', 'flush_failed']),
            sql`(SELECT COUNT(*) FROM ${responses} WHERE ${run(responses)}) = ${unit.sealed_count}`,
            sql`(SELECT COALESCE(SUM(${responses.rev}), 0) FROM ${responses} WHERE ${run(responses)}) = ${unit.sealed_rev_sum}`,
            sql`(SELECT COUNT(*) FROM ${submissions} WHERE ${run(submissions)}) = ${unit.sealed_sub_count}`,
          ),
        )
        .returning({ id: activities.id }),
      courseId,
    ),
    // M5-B06: exam submission scores, in the same transaction and only if the verify applied.
    ...(exam
      ? [
          examScores(db, { activityId: unit.unit_id, runNo: unit.run_no, verifiedAt: now }),
          assignmentsStmt(db, unit, now),
          // An exam whose results were revealed while it was open is published by this close.
          versionStmt({ activityId: unit.unit_id, reason: 'published', actorId: null, at: now, guard: sql`a.flushed_at = ${now}` }),
        ]
      : []),
  ];
}

/**
 * Restricted make-up reopen (SDD §22.32.3): the DO held only the make-up students' rows, so the integrity check
 * compares the sealed totals with D1's rows of those students (everyone else's rows could not change: they could not
 * write, and grading was refused). The class-period columns (closed_at, ends_at, close_reason, revealed, allow_revise,
 * show_names) are left as they were; the counts are recomputed over the whole run. Scores: the make-up students only.
 */
function makeupVerifyStmts(db: Database, unit: UnitRow, c: ActivityConfig, courseId: string, now: number): Stmt[] {
  const keys = keysOf(c.makeup?.user_ids ?? []);
  const mine = (t: typeof responses | typeof submissions) =>
    and(eq(t.activityId, unit.unit_id), eq(t.runNo, unit.run_no), inList(t.respondentKey, keys));
  const run = (t: typeof responses | typeof submissions) => and(eq(t.activityId, unit.unit_id), eq(t.runNo, unit.run_no));
  return [
    withStatsBump(
      db
        .update(activities)
        .set({
          status: 'closed',
          flushedAt: now,
          statusChangedAt: now,
          responseCount: sql`(SELECT COUNT(*) FROM ${responses} WHERE ${run(responses)})`,
          submissionCount: sql`(SELECT COUNT(*) FROM ${submissions} WHERE ${run(submissions)})`,
          makeupBaseJson: null,
        })
        .where(
          and(
            eq(activities.id, unit.unit_id),
            eq(activities.runNo, unit.run_no),
            inArray(activities.status, ['closing', 'flushing', 'flush_failed']),
            sql`(SELECT COUNT(*) FROM ${responses} WHERE ${mine(responses)}) = ${unit.sealed_count}`,
            sql`(SELECT COALESCE(SUM(${responses.rev}), 0) FROM ${responses} WHERE ${mine(responses)}) = ${unit.sealed_rev_sum}`,
            sql`(SELECT COUNT(*) FROM ${submissions} WHERE ${mine(submissions)}) = ${unit.sealed_sub_count}`,
          ),
        )
        .returning({ id: activities.id }),
      courseId,
    ),
    examScoresForKeys(db, { activityId: unit.unit_id, runNo: unit.run_no, verifiedAt: now, keys: keysOf(c.makeup?.user_ids ?? []) }),
    assignmentsStmt(db, unit, now),
    versionStmt({ activityId: unit.unit_id, reason: 'published', actorId: null, at: now, guard: sql`a.flushed_at = ${now}` }),
  ];
}

export const activityAdapter: UnitAdapter = {
  steps: ['submissions', 'responses'],
  events: 'activity',
  rows: (store: Store, unit: UnitRow, step: string, cursor: number, limit: number) =>
    step === 'submissions' ? store.submissionsAfter(unit.unit_id, cursor, limit) : store.answersAfter(unit.unit_id, cursor, limit),
  chunkStmt: (db, unit, step, rows: readonly FlushRow[]) =>
    step === 'submissions'
      ? submissionsStmt(db, unit, rows as readonly SubmissionRow[])
      : responsesStmt(db, unit, rows as readonly AnswerRow[]),
  totals: (store, unit) => store.activityTotals(unit.unit_id),
  verifyStmts,
  statusStmt,
  d1Status,
  settledData: (unit) => ({ activity_id: unit.unit_id, run_no: unit.run_no, response_count: unit.sealed_count ?? 0 }),
};

/**
 * Hydration source for a re-open: the run's D1 rows, paged by id. Scores stay in D1: an unchanged answer
 * flushes as a no-op (keeping its score and manual grade), a changed one carries the DO's new score.
 */
export async function hydrateRows(
  db: Database,
  activityId: string,
  runNo: number,
  /** Restricted make-up reopen (SDD §22.32.3): only these students' rows. */
  userIds?: readonly string[],
): Promise<{ subs: Omit<SubmissionRow, 'lseq'>[]; answers: Omit<AnswerRow, 'lseq'>[] }> {
  const subs: Omit<SubmissionRow, 'lseq'>[] = [];
  const answers: Omit<AnswerRow, 'lseq'>[] = [];
  for (let after = ''; ;) {
    const results = await db
      .select({
        id: submissions.id,
        activity_id: submissions.activityId,
        run_no: submissions.runNo,
        respondent_key: submissions.respondentKey,
        user_id: submissions.userId,
        group_id: submissions.groupId,
        status: submissions.status,
        started_at: submissions.startedAt,
        submitted_at: submissions.submittedAt,
        rev: submissions.rev,
        order_seed: submissions.orderSeed,
        assigned_json: submissions.assignedJson,
      })
      .from(submissions)
      .where(
        and(
          eq(submissions.activityId, activityId),
          eq(submissions.runNo, runNo),
          gt(submissions.id, after),
          userIds === undefined ? undefined : inList(submissions.respondentKey, keysOf(userIds)),
        ),
      )
      .orderBy(asc(submissions.id))
      .limit(500);
    subs.push(...results);
    if (results.length < 500) break;
    after = results.at(-1)?.id ?? '';
  }
  for (let after = ''; ;) {
    const results = await db
      .select({
        item_id: responses.itemId,
        run_no: responses.runNo,
        respondent_key: responses.respondentKey,
        activity_id: responses.activityId,
        id: responses.id,
        submission_id: responses.submissionId,
        user_id: responses.userId,
        group_id: responses.groupId,
        answer_json: responses.answerJson,
        // Raw 0/1/NULL, as the DO store keeps it (drizzle would map the boolean column to true/false).
        is_correct: sql<number | null>`${responses.isCorrect}`,
        submitted_at: responses.submittedAt,
        rev: responses.rev,
      })
      .from(responses)
      .where(
        and(
          eq(responses.activityId, activityId),
          eq(responses.runNo, runNo),
          gt(responses.id, after),
          userIds === undefined ? undefined : inList(responses.respondentKey, keysOf(userIds)),
        ),
      )
      .orderBy(asc(responses.id))
      .limit(500);
    answers.push(...results);
    if (results.length < 500) break;
    after = results.at(-1)?.id ?? '';
  }
  return { subs, answers };
}
