/**
 * Retroactive corrections of a closed exam (P1-24 minimal version, SDD §22.58): set the key again, accept another
 * answer, or give everyone the item's points. One planner computes what would happen; the preview returns it and
 * writes nothing, and applying writes exactly it in one D1 batch together with who did it, why, and every paper's
 * score before and after. Only the current run, only once the exam is closed (the DO rebuilds the paper from D1 at
 * the next open, so make-ups later use the corrected key).
 *
 * A hand-given score is never replaced unless the request names that answer. `responses.rev` is never touched
 * (it belongs to the DO flush / verify).
 */
import { and, asc, desc, eq, isNotNull, isNull, ne, sql } from 'drizzle-orm';
import {
  activities,
  activityItems,
  courseMembers,
  courses,
  createDb,
  itemOptions,
  responses,
  rosterFreezes,
  submissions,
  users,
  raw,
  runBatch,
  type Statement,
} from '../../db';
import { scoreCorrectionChanges, scoreCorrections } from '../../db/regrade';
import type { Env } from '../../env';
import { choiceCorrectness } from '../../durable-objects/live/policies/choice';
import {
  examSettingsOf,
  isKeyedText,
  matchTextKey,
  normalizeTextKey,
  roundScore,
  scoreAnswerJson,
} from '../../durable-objects/live/policies/exam';
import { hasSpecKey, isNewItemType, markSpecAnswer, specFields, type HotspotSpec } from '../../durable-objects/live/policies/questionTypes';
import type { NumericSpec } from '../../durable-objects/live/policies/numeric';
import { examScoresForSubmissions } from '../../durable-objects/live/units/examScores';
import { sha256Hex } from '../../lib/crypto';
import { capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { log } from '../../lib/log';
import { POLICY } from '../../lib/policy';
import { inList, jsonCol, jsonRows } from '../../lib/sql';
import { now } from '../../lib/time';
import { myQuestions } from './appeals';
import { listVersions, versionStmt } from './versions';
import type { CorrectionApplyInput, CorrectionChange, CorrectionPreviewInput } from '../../schemas/corrections';
import { numericInput } from '../../schemas/questionTypes';
import { parseNotifyPrefs } from '../accounts/users';
import { isSettling, loadActivity, type FullActivity } from '../activities/activities';
import { withStudentTitles } from '../activities/titles';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { enqueueDeliveries } from '../notify/push';
import { bumpStatsRev } from '../roster/members';
import { notifyContent } from '../live/liveClient';
import { staffGradingTarget, studentScoreTargets } from './liveExams';
import { activeWindows, isPending } from './windows';

type Item = FullActivity['items'][number];

/** An item's answer key as stored in the history: only the field of its type, plus whether it is a free-points item. */
export interface ItemKey {
  option_ids?: string[];
  correct_text?: string | null;
  hotspot?: HotspotSpec;
  numeric?: NumericSpec;
  full_credit: boolean;
}

const isChoice = (type: string) => type === 'single' || type === 'multi';

function keyOf(item: Item, runNo: number): ItemKey {
  const full_credit = item.full_credit_run === runNo;
  if (isChoice(item.type)) return { option_ids: item.options.filter((o) => o.is_correct === 1).map((o) => o.id), full_credit };
  if (isNewItemType(item.type)) return { ...specFields(item.type, item.spec_json), full_credit };
  if (item.type === 'text' && item.require_image !== 1) return { correct_text: item.correct_text, full_credit };
  return { full_credit };
}

const badKey = (field: string, message = 'exam.validation.correctionKey') =>
  new AppError('common.errValidation', { extra: { fields: { [`change.${field}`]: message } } });

/** The key after the change. Giving a key again (either way) ends an earlier free-points award. */
function nextKey(item: Item, before: ItemKey, change: CorrectionChange): ItemKey {
  // P1-31: ordering is never scored (no exam can hold one), so there is nothing to correct, free-points awards included.
  if (item.type === 'ordering') throw new AppError('exam.errCorrectionUnsupported');
  if (change.op === 'full_credit') return { ...before, full_credit: true };
  const add = change.op === 'add_accepted';
  if (isChoice(item.type)) {
    const ids = change.option_ids;
    if (ids === undefined) throw badKey('option_ids');
    // "Also accept" on multiple choice would need a second whole answer set, which the key cannot hold.
    if (add && item.type !== 'single') throw new AppError('exam.errCorrectionUnsupported');
    if (ids.some((id) => !item.options.some((o) => o.id === id))) throw badKey('option_ids');
    if (!add && item.type === 'single' && new Set(ids).size > 1) throw badKey('option_ids', 'activities.validation.singleOneCorrect');
    const wanted = new Set([...(add ? (before.option_ids ?? []) : []), ...ids]);
    return { option_ids: item.options.filter((o) => wanted.has(o.id)).map((o) => o.id), full_credit: false };
  }
  if (item.type === 'hotspot') {
    const h = change.hotspot;
    const old = before.hotspot;
    if (h === undefined || old === undefined) throw badKey('hotspot');
    const regions = add ? [...old.regions, ...h.regions] : h.regions;
    if (regions.length > POLICY.HOTSPOT_REGIONS_MAX) throw badKey('hotspot', 'activities.validation.hotspotTooManyRegions');
    return { hotspot: { aspect: old.aspect, tolerance: h.tolerance ?? old.tolerance, regions }, full_credit: false };
  }
  if (item.type === 'numeric') {
    if (add) throw new AppError('exam.errCorrectionUnsupported');
    const n = change.numeric;
    const old = before.numeric;
    if (n === undefined || old === undefined) throw badKey('numeric');
    const parsed = numericInput.safeParse({ variables: old.variables, formula: n.formula, tolerance: n.tolerance });
    if (!parsed.success) throw badKey('numeric', parsed.error.issues[0]?.message ?? 'activities.validation.numericFormula');
    return { numeric: parsed.data, full_credit: false };
  }
  if (item.type !== 'text' || item.require_image === 1) throw new AppError('exam.errCorrectionUnsupported');
  if (change.correct_text === undefined) throw badKey('correct_text');
  // "Also accept" on an item graded by hand has no key to extend.
  if (add && before.correct_text == null) throw new AppError('exam.errCorrectionUnsupported');
  const added = normalizeTextKey(change.correct_text);
  if (added === null) throw badKey('correct_text');
  const lines = add ? [...new Set(`${before.correct_text}\n${added}`.split('\n'))] : added.split('\n');
  if (lines.length > POLICY.TEXT_KEY_ANSWERS_MAX) throw badKey('correct_text', 'exam.validation.keyTooManyAnswers');
  const correct_text = lines.join('\n');
  if (correct_text.length > POLICY.TEXT_KEY_MAX_CHARS) throw badKey('correct_text', 'exam.validation.keyTooLong');
  return { correct_text, full_credit: false };
}

/** The item as the scoring functions see it under a key. */
function scoringItem(item: Item, key: ItemKey) {
  const correct = new Set(key.option_ids ?? []);
  return {
    type: item.type,
    points: item.points,
    require_image: item.require_image === 1,
    correct_text: key.correct_text ?? null,
    hotspot: key.hotspot ?? null,
    numeric: key.numeric ?? null,
    full_credit: key.full_credit,
    options: item.options.map((o) => ({ id: o.id, is_correct: correct.has(o.id) })),
  };
}

/** Right (1) / wrong (0) / no key (null) of a stored answer, whatever the free-points award says about its score. */
function mark(item: ReturnType<typeof scoringItem>, answerJson: string): number | null {
  if (isNewItemType(item.type)) return hasSpecKey(item) ? Number(markSpecAnswer(item, answerJson)) : null;
  const a = JSON.parse(answerJson) as { options?: string[]; other?: string; text?: string };
  if (item.type === 'text') return isKeyedText(item) ? Number(matchTextKey(item.correct_text, a.text ?? '') === true) : null;
  if (!isChoice(item.type)) return null;
  const key = item.options.filter((o) => o.is_correct).map((o) => o.id);
  if (typeof a.other === 'string') return key.length > 0 ? 0 : null;
  return choiceCorrectness(a.options ?? [], key, item.type === 'single');
}

function assertCorrectable(a: FullActivity): void {
  const r = a.row;
  if (r.kind !== 'exam') throw new AppError('exam.errNotExam');
  if (r.makeup_base_json != null) throw new AppError('exam.errMakeupOpen');
  if (isSettling(r.status)) throw new AppError('live.errSettling');
  if (r.status === 'open') throw new AppError('exam.errKeyWhileOpen');
  if (r.status !== 'closed') throw new AppError('live.errNotClosed');
}

/** Everything that decides scores in this run: how many answers, and how often they were revised or graded. */
const answerFingerprint = (activityId: string, runNo: number) =>
  sql<string>`(SELECT COUNT(*) || ':' || COALESCE(SUM(rev), 0) || ':' || COALESCE(SUM(grade_rev), 0)
    FROM responses WHERE activity_id = ${activityId} AND run_no = ${runNo})`;

interface Entry {
  submission_id: string;
  user_id: string;
  response_id: string | null;
  item_before: number | null;
  item_after: number | null;
  correct_after: number | null;
  total_before: number | null;
  total_after: number | null;
  /** A hand grade this change replaces. */
  replaced_manual: number | null;
  replaced_graded_by: string | null;
}

async function plan(env: Env, activityId: string, itemId: string, input: CorrectionPreviewInput) {
  const a = await loadActivity(env, activityId);
  assertCorrectable(a);
  const item = a.items.find((i) => i.id === itemId);
  if (item === undefined) throw new AppError('common.errNotFound');
  const r = a.row;
  const before = keyOf(item, r.run_no);
  const after = nextKey(item, before, input.change);
  const rule = examSettingsOf(r.settings_json).multi_scoring;
  const scoring = scoringItem(item, after);
  const db = createDb(env.UNICOU_DB);
  const [[fp], papers, answers, freeze, windows] = await runBatch(db, [
    db
      .select({ v: answerFingerprint(activityId, r.run_no) })
      .from(activities)
      .where(eq(activities.id, activityId)),
    db
      .select({
        id: submissions.id,
        user_id: submissions.userId,
        total: submissions.totalScore,
        assigned_json: submissions.assignedJson,
        display_name: users.displayName,
        student_no: courseMembers.studentNo,
        seat_no: courseMembers.seatNo,
        auditing: courseMembers.auditing,
      })
      .from(submissions)
      .leftJoin(users, eq(users.id, submissions.userId))
      .leftJoin(courseMembers, and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.userId, submissions.userId)))
      .where(and(eq(submissions.activityId, activityId), eq(submissions.runNo, r.run_no), ne(submissions.status, 'in_progress')))
      .orderBy(sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, asc(submissions.userId)),
    db
      .select({
        id: responses.id,
        submission_id: responses.submissionId,
        answer_json: responses.answerJson,
        score: responses.score,
        is_correct: sql<number | null>`${responses.isCorrect}`,
        graded_by: responses.gradedBy,
        graded_at: responses.gradedAt,
      })
      .from(responses)
      .where(and(eq(responses.activityId, activityId), eq(responses.itemId, itemId), eq(responses.runNo, r.run_no))),
    db
      .select({ id: rosterFreezes.id })
      .from(rosterFreezes)
      .where(and(eq(rosterFreezes.courseId, r.course_id), isNull(rosterFreezes.unfrozenAt)))
      .limit(1),
    activeWindows(db, { id: activityId, course_id: r.course_id, run_no: r.run_no }),
  ]);

  const override = new Set(input.override_manual);
  const bySubmission = new Map(answers.map((x) => [x.submission_id, x]));
  const entries: Entry[] = [];
  const students = [];
  const counts = { papers: 0, answered: 0, blank: 0, changed: 0, up: 0, down: 0, marks_changed: 0, manual_kept: 0, manual_replaced: 0 };
  const replaceable = new Set<string>();
  for (const p of papers) {
    const x = bySubmission.get(p.id);
    const drawn = p.assigned_json === null ? item.draw_group === null : (JSON.parse(p.assigned_json) as string[]).includes(itemId);
    if (x === undefined && !drawn && item.draw_group !== null) continue;
    counts.papers++;
    let itemBefore: number | null;
    let itemAfter: number | null;
    let correctBefore: number | null = null;
    let correctAfter: number | null = null;
    let manual: { score: number | null; auto: number | null } | null = null;
    let replaced = false;
    if (x === undefined) {
      counts.blank++;
      itemBefore = before.full_credit ? item.points : null;
      itemAfter = after.full_credit ? item.points : null;
    } else {
      counts.answered++;
      itemBefore = x.score;
      correctBefore = x.is_correct;
      const auto = scoreAnswerJson(scoring, x.answer_json, rule);
      // The free-points award changes the score only: whether the answer was right stays what it was.
      const autoMark = input.change.op === 'full_credit' ? x.is_correct : mark(scoring, x.answer_json);
      if (x.graded_at !== null && auto !== null && auto !== x.score) {
        manual = { score: x.score, auto };
        replaceable.add(x.id);
        replaced = override.has(x.id);
        if (replaced) counts.manual_replaced++;
        else counts.manual_kept++;
      }
      const keep = x.graded_at !== null && !replaced;
      itemAfter = keep ? x.score : auto;
      correctAfter = keep ? x.is_correct : autoMark;
    }
    const delta = roundScore((itemAfter ?? 0) - (itemBefore ?? 0));
    const totalAfter = roundScore((p.total ?? 0) + delta);
    const touched = itemBefore !== itemAfter || correctBefore !== correctAfter || replaced;
    if (correctBefore !== correctAfter) counts.marks_changed++;
    if (delta !== 0) {
      counts.changed++;
      if (delta > 0) counts.up++;
      else counts.down++;
    }
    if (touched)
      entries.push({
        submission_id: p.id,
        user_id: p.user_id,
        response_id: x?.id ?? null,
        item_before: itemBefore,
        item_after: itemAfter,
        correct_after: correctAfter,
        total_before: p.total,
        total_after: totalAfter,
        replaced_manual: replaced ? (x?.score ?? null) : null,
        replaced_graded_by: replaced ? (x?.graded_by ?? null) : null,
      });
    if (delta !== 0 || manual !== null)
      students.push({
        user_id: p.user_id,
        display_name: p.display_name ?? '',
        student_no: p.student_no,
        seat_no: p.seat_no,
        auditing: p.auditing === true,
        answered: x !== undefined,
        item_before: itemBefore,
        item_after: itemAfter,
        total_before: p.total,
        total_after: totalAfter,
        ...(manual !== null
          ? { manual: { response_id: x?.id ?? '', score: manual.score, corrected: manual.auto, replace: replaced } }
          : {}),
      });
  }
  const rosterFrozen = freeze.length > 0;
  const t = now();
  const digest = await sha256Hex(
    JSON.stringify([r.rev, r.run_no, itemId, input.change, fp?.v ?? '', rosterFrozen, papers.map((p) => [p.id, p.total])]),
  );
  return {
    a,
    item,
    before,
    after,
    entries,
    students,
    counts,
    replaceable,
    rosterFrozen,
    pendingWindows: windows.filter((w) => isPending(r, w, t)).length,
    fingerprint: fp?.v ?? '',
    digest,
    noChange: entries.length === 0 && JSON.stringify(before) === JSON.stringify(after),
  };
}

/** POST …/corrections:preview — reads only. */
export async function previewCorrection(env: Env, activityId: string, itemId: string, input: CorrectionPreviewInput) {
  const p = await plan(env, activityId, itemId, input);
  return {
    item_id: itemId,
    op: input.change.op,
    run_no: p.a.row.run_no,
    points: p.item.points,
    key_before: p.before,
    key_after: p.after,
    revealed: p.a.row.revealed === 1,
    roster_frozen: p.rosterFrozen,
    /** Students whose make-up is still ahead: they will be scored with the corrected key, outside this record. */
    pending_windows: p.pendingWindows,
    no_change: p.noChange,
    counts: p.counts,
    students: p.students,
    digest: p.digest,
  };
}

type CorrectionRow = typeof scoreCorrections.$inferSelect;

/** The history of one exam, newest first, with every paper's before and after (staff). */
async function history(env: Env, a: FullActivity, only?: string) {
  const db = createDb(env.UNICOU_DB);
  const rows: CorrectionRow[] = await db
    .select()
    .from(scoreCorrections)
    .where(and(eq(scoreCorrections.activityId, a.row.id), only === undefined ? undefined : eq(scoreCorrections.id, only)))
    .orderBy(desc(scoreCorrections.createdAt), desc(scoreCorrections.id));
  if (rows.length === 0) return [];
  const c = scoreCorrectionChanges;
  const changes = await db
    .select({
      correction_id: c.correctionId,
      user_id: c.userId,
      display_name: users.displayName,
      student_no: courseMembers.studentNo,
      item_before: c.itemBefore,
      item_after: c.itemAfter,
      total_before: c.totalBefore,
      total_after: c.totalAfter,
      replaced_manual: c.replacedManual,
    })
    .from(c)
    .leftJoin(users, eq(users.id, c.userId))
    .leftJoin(courseMembers, and(eq(courseMembers.courseId, a.row.course_id), eq(courseMembers.userId, c.userId)))
    .where(
      inList(
        c.correctionId,
        rows.map((x) => x.id),
      ),
    )
    .orderBy(sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, asc(c.userId));
  const actors = await db
    .select({ id: users.id, name: users.displayName })
    .from(users)
    .where(inList(users.id, [...new Set(rows.map((x) => x.actorId))]));
  const nameOf = new Map(actors.map((u) => [u.id, u.name]));
  return rows.map((x) => ({
    id: x.id,
    item_id: x.itemId,
    item_no: a.items.findIndex((i) => i.id === x.itemId) + 1,
    run_no: x.runNo,
    op: x.op,
    reason: x.reason,
    key_before: JSON.parse(x.keyBeforeJson) as ItemKey,
    key_after: JSON.parse(x.keyAfterJson) as ItemKey,
    roster_frozen: x.rosterFrozen,
    actor_id: x.actorId,
    actor_name: nameOf.get(x.actorId) ?? '',
    created_at: x.createdAt,
    changes: changes.filter((ch) => ch.correction_id === x.id).map(({ correction_id: _, ...ch }) => ch),
  }));
}

export async function listCorrections(env: Env, activityId: string) {
  const a = await loadActivity(env, activityId);
  return { results: await history(env, a), versions: await listVersions(env, activityId) };
}

/**
 * A student's own changes in the current run — scores only (no keys, no question text, nobody else), and only while
 * they may see their score at all (revealed, and the paper not being written).
 */
export async function myCorrections(env: Env, activityId: string, userId: string) {
  const a = await loadActivity(env, activityId);
  return { ...(await correctionsOfMine(env, a, userId)), ...(await myQuestions(env, a, userId)) };
}

async function correctionsOfMine(env: Env, a: FullActivity, userId: string) {
  const r = a.row;
  const activityId = r.id;
  if (r.kind !== 'exam' || r.revealed !== 1 || r.status !== 'closed') return { results: [] };
  // SDD §22.94: such an exam shows its total only, and this is a list by question.
  if (examSettingsOf(r.settings_json).review === 'score') return { results: [] };
  const c = scoreCorrectionChanges;
  const h = scoreCorrections;
  const rows = await createDb(env.UNICOU_DB)
    .select({
      id: h.id,
      item_id: h.itemId,
      op: h.op,
      reason: h.reason,
      created_at: h.createdAt,
      item_before: c.itemBefore,
      item_after: c.itemAfter,
      total_before: c.totalBefore,
      total_after: c.totalAfter,
    })
    .from(c)
    .innerJoin(h, eq(h.id, c.correctionId))
    .where(and(eq(c.userId, userId), eq(h.activityId, activityId), eq(h.runNo, r.run_no)))
    .orderBy(desc(h.createdAt), desc(h.id));
  return { results: rows.map((x) => ({ ...x, item_no: a.items.findIndex((i) => i.id === x.item_id) + 1 })) };
}

/** Push to the students whose score changed, once per correction; only when they can see the score. Best effort. */
async function notify(env: Env, a: FullActivity, correctionId: string, userIds: readonly string[]): Promise<void> {
  const r = a.row;
  if (r.revealed !== 1 || userIds.length === 0 || !env.FCM_SERVICE_ACCOUNT) return;
  try {
    const db = createDb(env.UNICOU_DB);
    const [course] = await db
      .select({ title: courses.title })
      .from(courses)
      .where(and(eq(courses.id, r.course_id), isNull(courses.deletedAt), eq(courses.visibleToStudents, true)));
    if (course === undefined) return;
    const people = await db
      .select({ id: users.id, locale: users.locale, prefs: users.notifyPrefsJson })
      .from(users)
      .innerJoin(
        courseMembers,
        and(
          eq(courseMembers.userId, users.id),
          eq(courseMembers.courseId, r.course_id),
          eq(courseMembers.courseRole, 'student'),
          eq(courseMembers.status, 'active'),
        ),
      )
      .where(and(inList(users.id, userIds), isNull(users.deletedAt)));
    const title = (await withStudentTitles(db, [r]))[0]?.title ?? r.title;
    await enqueueDeliveries(
      env,
      people
        .filter((p) => parseNotifyPrefs(p.prefs).score_change)
        .map((p) => ({
          dedupe_key: `push:regrade:${correctionId}:${p.id}`,
          event: 'regrade' as const,
          user_id: p.id,
          course_id: r.course_id,
          ref_id: r.id,
          locale: p.locale === 'en' ? ('en' as const) : ('zh-TW' as const),
          course_title: course.title,
          ref_title: title,
        })),
    );
  } catch (e) {
    log('warn', { msg: 'exam.correction_push_failed', activity_id: r.id, err: String(e) });
  }
}

/** The correction an earlier send of this request made, if any (409 when the key was used for something else). */
async function replayOf(env: Env, activityId: string, idemKey: string, requestHash: string) {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ id: scoreCorrections.id, hash: scoreCorrections.requestHash })
    .from(scoreCorrections)
    .where(and(eq(scoreCorrections.activityId, activityId), eq(scoreCorrections.idemKey, idemKey)));
  if (row === undefined) return null;
  if (row.hash !== requestHash) throw new AppError('common.errIdempotencyMismatch');
  const [correction] = await history(env, await loadActivity(env, activityId), row.id);
  if (correction === undefined) throw new AppError('common.errNotFound');
  return { correction, replayed: true };
}

/** POST …/corrections — one D1 batch; the same Idempotency-Key applies once. */
export async function applyCorrection(
  env: Env,
  activityId: string,
  itemId: string,
  input: CorrectionApplyInput,
  idemKey: string,
  actorId: string,
  meta: RequestMeta,
) {
  const requestHash = await sha256Hex(JSON.stringify([itemId, input.change, [...input.override_manual].sort(), input.reason]));
  const earlier = await replayOf(env, activityId, idemKey, requestHash);
  if (earlier !== null) return earlier;
  try {
    return await write(env, activityId, itemId, input, idemKey, requestHash, actorId, meta);
  } catch (err) {
    // Two sends at once: the other one got there first (stale preview, or the unique key rolled this batch back).
    const replay = await replayOf(env, activityId, idemKey, requestHash);
    if (replay !== null) return replay;
    throw err;
  }
}

async function write(
  env: Env,
  activityId: string,
  itemId: string,
  input: CorrectionApplyInput,
  idemKey: string,
  requestHash: string,
  actorId: string,
  meta: RequestMeta,
) {
  const p = await plan(env, activityId, itemId, input);
  if (p.digest !== input.digest) throw new AppError('exam.errCorrectionStale');
  if (input.override_manual.some((id) => !p.replaceable.has(id)))
    throw new AppError('common.errValidation', { extra: { fields: { override_manual: 'exam.validation.correctionOverride' } } });
  if (p.noChange) throw new AppError('exam.errCorrectionNoChange');
  if (p.rosterFrozen && input.acknowledge_frozen !== true) throw new AppError('exam.errCorrectionRosterFrozen');

  const r = p.a.row;
  const db = createDb(env.UNICOU_DB);
  const id = uuidv7();
  const t = now();
  const mine = sql`EXISTS (SELECT 1 FROM score_corrections sc WHERE sc.id = ${id})`;
  const entries = JSON.stringify(p.entries);
  const e = (col: string) => jsonCol('j', col);
  const marked = p.entries.filter((x) => x.response_id !== null);
  const pick = (col: string) =>
    sql`(SELECT ${e(col)} FROM ${jsonRows(JSON.stringify(marked), 'j', ['correct_after', 'item_after', 'item_before', 'replaced_graded_by', 'replaced_manual', 'response_id', 'submission_id'])} WHERE ${e('response_id')} = ${responses.id})`;
  const unlessReplaced = (col: typeof responses.gradedBy | typeof responses.gradedAt) =>
    sql`CASE WHEN ${pick('replaced_manual')} IS NULL AND ${pick('replaced_graded_by')} IS NULL THEN ${col} END`;

  const stmts: [Statement, ...Statement[]] = [
    // Statements of their own, so that the guard reads after whatever they waited for: a grade under way has been committed, and none
    // can start before this batch ends. The exam first (as answerKey.ts), then its answers by id (as grading.ts): no deadlock.
    raw(sql`SELECT 1 FROM activities WHERE id = ${activityId} FOR NO KEY UPDATE`),
    raw(
      sql`SELECT COUNT(*) FROM (SELECT id FROM responses WHERE activity_id = ${activityId} AND run_no = ${r.run_no} ORDER BY id FOR UPDATE) l`,
    ),
    // The guard of the rest: nothing that was previewed has moved. Column order of the table.
    db.insert(scoreCorrections).select(
      sql`SELECT ${id}, ${r.course_id}, ${activityId}, ${itemId}, ${r.run_no}, ${input.change.op}, ${JSON.stringify(p.before)},
                 ${JSON.stringify(p.after)}, ${input.reason}, ${p.rosterFrozen ? 1 : 0}, ${actorId}, ${idemKey}, ${requestHash}, ${capped('score_corrections', t, activityId)}
          FROM activities a
          WHERE a.id = ${activityId} AND a.rev = ${r.rev} AND a.run_no = ${r.run_no} AND a.status = 'closed'
            AND a.deleted_at IS NULL AND a.makeup_base_json IS NULL
            AND ${answerFingerprint(activityId, r.run_no)} = ${p.fingerprint}
            AND (CASE WHEN EXISTS (SELECT 1 FROM roster_freezes rf WHERE rf.course_id = ${r.course_id} AND rf.unfrozen_at IS NULL) THEN 1 ELSE 0 END) = ${p.rosterFrozen ? 1 : 0}`,
    ),
    // The totals are read here, inside the transaction, so the record is exactly what the papers said.
    db.insert(scoreCorrectionChanges).select(
      sql`SELECT ${id}, s.id, s.user_id, ${e('response_id')}, ${e('item_before')}, ${e('item_after')}, s.total_score,
                 s.total_score, ${e('replaced_manual')}, ${e('replaced_graded_by')}
          FROM ${jsonRows(entries, 'j', ['correct_after', 'item_after', 'item_before', 'replaced_graded_by', 'replaced_manual', 'response_id', 'submission_id'])} JOIN submissions s ON s.id = ${e('submission_id')}
          WHERE ${mine}`,
    ),
    db
      .update(responses)
      .set({
        score: pick('item_after'),
        isCorrect: pick('correct_after'),
        gradedBy: unlessReplaced(responses.gradedBy),
        gradedAt: unlessReplaced(responses.gradedAt),
        gradeRev: sql`${responses.gradeRev} + 1`,
      })
      .where(
        and(
          inList(
            responses.id,
            marked.map((x) => x.response_id as string),
          ),
          mine,
        ),
      ),
    // The grades by hand that stay: clearing one falls back to the key and the free points, so whoever read the old ones has to read again.
    db
      .update(responses)
      .set({ gradeRev: sql`${responses.gradeRev} + 1` })
      .where(and(eq(responses.itemId, itemId), eq(responses.runNo, r.run_no), isNotNull(responses.gradedAt), mine)),
    db
      .update(activityItems)
      .set({
        fullCreditRun: p.after.full_credit ? r.run_no : null,
        ...(p.after.correct_text !== undefined ? { correctText: p.after.correct_text } : {}),
        ...(p.after.hotspot !== undefined ? { specJson: JSON.stringify(p.after.hotspot) } : {}),
        ...(p.after.numeric !== undefined ? { specJson: JSON.stringify(p.after.numeric) } : {}),
      })
      .where(and(eq(activityItems.id, itemId), mine)),
    ...(p.after.option_ids !== undefined
      ? [
          db
            .update(itemOptions)
            .set({ isCorrect: sql`CASE WHEN ${inList(itemOptions.id, p.after.option_ids)} THEN 1 ELSE 0 END` })
            .where(and(eq(itemOptions.itemId, itemId), mine)),
        ]
      : []),
    ...examScoresForSubmissions(
      db,
      activityId,
      p.entries.map((x) => x.submission_id),
    ),
    db
      .update(scoreCorrectionChanges)
      .set({ totalAfter: sql`(SELECT s.total_score FROM submissions s WHERE s.id = ${scoreCorrectionChanges.submissionId})` })
      .where(eq(scoreCorrectionChanges.correctionId, id)),
    versionStmt({ activityId, reason: 'corrected', correctionId: id, actorId, at: t, guard: mine }),
    db
      .update(activities)
      .set({ rev: sql`${activities.rev} + 1`, updatedAt: t })
      .where(and(eq(activities.id, activityId), mine)),
    bumpStatsRev(db, r.course_id),
  ];
  await runBatch(db, stmts);
  const [correction] = await history(env, await loadActivity(env, activityId), id);
  if (correction === undefined) throw new AppError('exam.errCorrectionStale');
  await auditInsert(db, {
    actorId,
    courseId: r.course_id,
    action: 'exam.score_correction',
    targetType: 'activity',
    targetId: activityId,
    details: {
      correction_id: id,
      item_id: itemId,
      run_no: r.run_no,
      op: input.change.op,
      changed: p.counts.changed,
      manual_replaced: p.counts.manual_replaced,
      roster_frozen: p.rosterFrozen,
    },
    ...meta,
  });
  await notify(
    env,
    p.a,
    id,
    correction.changes.filter((c) => c.total_before !== c.total_after).map((c) => c.user_id),
  );
  // Staff read the rows, statistics and history again; every student the correction touched is told (their own corrections
  // card changes even when the total does not), once the exam shows scores.
  await notifyContent(env, r.course_id, 'course.changed', [
    ...staffGradingTarget(r.course_id, activityId),
    ...studentScoreTargets(
      r.course_id,
      activityId,
      r.revealed === 1,
      correction.changes.map((c) => c.user_id),
    ),
  ]);
  return { correction, replayed: false };
}
