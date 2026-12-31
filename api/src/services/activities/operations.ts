/**
 * Activity operations beyond CRUD and live answering (added in v1.1, M5-B05): quick questions (T-QST-07, S-LIVE-10), whole-set submission (T-QST-11,
 * D-20), review data (T-LIVE-11), single-activity export (T-LIVE-12), reset (T-LIVE-13).
 * Kept apart from activities.ts / live.ts so group answering and image answers can extend those freely.
 */
import { hasSpecKey, specFields } from '../../durable-objects/live/policies/questionTypes';
import { and, asc, eq, isNull, sql } from 'drizzle-orm';
import { activities, courseMembers, createDb, groupMembers, groups, responses, users, type Database } from '../../db';
import { read, readTogether, runRead } from '../../db/read';
import type { Env } from '../../env';
import type { SubmitSetResult } from '../../durable-objects/live/CourseLive';
import { examSettingsOf } from '../../durable-objects/live/policies/exam';
import { computeStats } from '../../durable-objects/live/policies/stats';
import type { Actor } from '../../durable-objects/live/protocol';
import { runInBackgroundWithDb } from '../../lib/background';
import { sha256Hex } from '../../lib/crypto';
import { limitReached } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { renderDisplayName } from '../../lib/defaultNames';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { titleFromPrompt } from './titles';
import { QUICK_LABELS, type QuickInput, type SubmissionInput } from '../../schemas/activities';
import { noteHandIn } from '../exams/monitorData';
import { assertNoPendingWindows } from '../exams/windows';
import { audit, type RequestMeta } from '../admin/audit';
import { requestExport } from '../exports/exports';
import { liveStub, unwrap } from '../live/liveClient';
import { isUniqueViolation } from '../roster/members';
import { countedResponse, countedStudents, GUESTS_SHOWN } from '../roster/counted';
import {
  insertActivity,
  isSettling,
  loadActivity,
  localeOf,
  snapshotGroupsRead,
  toActivityJson,
  type ActivityRow,
  type FullActivity,
} from './activities';
import { nothing } from '../../db/read';
import { openActivity, openingRead, usableAnswerFiles } from './live';
import { jsonField } from '../../lib/sql';

// ── quick question (T-QST-07) ───────────────────────────
/** The HH:MM stamp of a default quick title (0012: marked 'quick', rendered per viewer locale). */
function quickStamp(): string {
  return new Date(now() + 8 * 3_600_000).toISOString().slice(11, 16);
}

interface QuickIdem {
  id: string;
  course_id: string;
  status: ActivityRow['status'];
  deleted_at: number | null;
  idem_hash: string | null;
}

const quickFind = (db: Database, actorId: string, key: string) =>
  db
    .select({
      id: activities.id,
      course_id: activities.courseId,
      status: activities.status,
      deleted_at: activities.deletedAt,
      idem_hash: sql<string | null>`${jsonField(activities.settingsJson, 'idem_hash')}`,
    })
    .from(activities)
    .where(
      and(eq(activities.createdBy, actorId), eq(activities.kind, 'quick'), sql`${jsonField(activities.settingsJson, 'idem_key')} = ${key}`),
    )
    .limit(1);

/** What a quick question needs first: the one already made with the key (null: none), and what opening it takes. Rides the sign-in check. */
export const quickRead = (db: Database, courseId: string, actorId: string, key: string | undefined) =>
  readTogether({
    hit: key === undefined ? nothing(null) : read([quickFind(db, actorId, key)], ([[row]]): QuickIdem | null => row ?? null),
    opening: openingRead(db, courseId),
  });

/**
 * One tap: create a `quick` activity (fixed A–D options, or a text answer) and open it immediately
 * (SDD §11.1: quick skips draft/ready). With an Idempotency-Key a retry returns the same activity —
 * and finishes opening it if the first attempt created it but failed to open.
 */
export async function createQuick(
  env: Env,
  courseId: string,
  actorId: string,
  input: QuickInput,
  idemKey: string | undefined,
  meta: RequestMeta,
  /** `quickRead` when the caller has just read it. */
  known?: ReturnType<ReturnType<typeof quickRead>['of']>,
  /** What must be there before anyone sees the question (the slide page it was asked on); safe to run twice. */
  beforeOpen?: (activityId: string) => Promise<void>,
): Promise<{ activity: ReturnType<typeof toActivityJson>; replayed: boolean }> {
  const db = createDb(env.UNICOU_DB);
  const hash = idemKey === undefined ? null : await sha256Hex(JSON.stringify({ courseId, input }));
  const replay = async (hit: QuickIdem) => {
    if (hit.course_id !== courseId || hit.idem_hash !== hash) throw new AppError('common.errIdempotencyMismatch');
    if (hit.deleted_at !== null) throw new AppError('common.errNotFound');
    await beforeOpen?.(hit.id);
    if (hit.status === 'ready') await openActivity(env, hit.id, {});
    return {
      activity: toActivityJson(await loadActivity(env, hit.id), 'staff', { locale: await localeOf(env, actorId) }),
      replayed: true,
    };
  };
  const { hit, opening } = known ?? (await runRead(db, quickRead(db, courseId, actorId, idemKey)));
  if (hit) return replay(hit);
  // A group quick question needs at least one non-empty group; refuse before creating anything.
  if (input.answer_mode === 'group') {
    const [g] = await db
      .select({ x: sql`1` })
      .from(groups)
      .innerJoin(groupMembers, eq(groupMembers.groupId, groups.id))
      .where(and(eq(groups.courseId, courseId), isNull(groups.deletedAt)))
      .limit(1);
    if (g === undefined)
      throw new AppError('common.errValidation', { extra: { fields: { answer_mode: 'activities.validation.noGroups' } } });
  }
  let created: FullActivity;
  try {
    created = await insertActivity(
      env,
      courseId,
      actorId,
      {
        kind: 'quick',
        // No title and no prompt: the marked default below, rendered per viewer locale (0012).
        title: input.title ?? (input.prompt.trim() === '' ? undefined : titleFromPrompt(input.prompt)),
        folder_id: input.folder_id,
        status: 'ready',
        answer_mode: input.answer_mode,
        anonymous: input.anonymous,
        allow_revise: input.allow_revise,
        show_names: input.show_names,
        duration_sec: input.duration_sec ?? null,
        items: [
          {
            type: input.type,
            prompt: input.prompt,
            max_chars: input.max_chars,
            options: input.type === 'text' ? [] : QUICK_LABELS.map((label) => ({ label, is_correct: input.correct.includes(label) })),
          },
        ],
      },
      meta,
      {
        ...(idemKey === undefined ? {} : { settingsJson: JSON.stringify({ idem_key: idemKey, idem_hash: hash }) }),
        ...(input.title === undefined && input.prompt.trim() === '' ? { titleKind: 'quick' as const, titleArg: quickStamp() } : {}),
      },
    );
  } catch (e) {
    // Lost a race with a concurrent request carrying the same key (ux_act_quick_idem).
    if (idemKey !== undefined && isUniqueViolation(e)) {
      const [first] = await quickFind(db, actorId, idemKey);
      if (first) return replay(first);
    }
    throw e;
  }
  const { id } = created.row;
  await beforeOpen?.(id);
  await openActivity(env, id, {}, created, opening);
  return {
    activity: toActivityJson(await loadActivity(env, id), 'staff', { locale: await localeOf(env, actorId) }),
    replayed: false,
  };
}

// ── question set submission (T-QST-11) ──────────────────
/** What a hand-in needs of the activity; rides the sign-in check (middleware/sebGate.ts). */
export const handInRead = (db: Database, id: string) =>
  read(
    [
      db
        .select({
          course_id: activities.courseId,
          kind: activities.kind,
          run_no: activities.runNo,
          settings_json: activities.settingsJson,
        })
        .from(activities)
        .where(and(eq(activities.id, id), isNull(activities.deletedAt)))
        .limit(1),
    ],
    ([[row]]) => row,
  );

export async function submitSet(
  env: Env,
  id: string,
  act: ReturnType<ReturnType<typeof handInRead>['of']>,
  actor: Actor,
  input: SubmissionInput,
  idemKey: string,
  /** Epoch ms the Worker received the request; a set's deadline check never counts time before it. */
  receivedAt: number = now(),
): Promise<SubmitSetResult> {
  if (act === undefined) throw new AppError('common.errNotFound');
  const courseId = act.course_id;
  // M5-B06: an exam is handed in whole here too (S-EXAM-01) and may be blank; a set needs ≥ 1 answer.
  const exam = act.kind === 'exam';
  if (!exam && input.answers.length === 0)
    throw new AppError('common.errValidation', { extra: { fields: { answers: 'live.validation.answersRequired' } } });
  const fromDraft = exam && input.from_draft === true;
  const hashed = JSON.stringify(input.answers.map((a) => ({ item_id: a.item_id, answer: a.answer })));
  const changed = exam ? input.changed : undefined;
  const bodyHash = await sha256Hex(
    fromDraft ? `from_draft:${hashed}` : changed !== undefined ? `changed:${JSON.stringify(changed)}:${hashed}` : hashed,
  );
  const stub = liveStub(env, courseId);
  const result = unwrap(
    await stub[exam ? 'submitExam' : 'submitSet']({
      courseId,
      activityId: id,
      actor,
      answers: input.answers.map((a) => ({ itemId: a.item_id, answer: a.answer })),
      idemKey,
      bodyHash,
      ...(fromDraft ? { fromDraft } : {}),
      ...(changed !== undefined ? { changed } : {}),
      usableFileIds: await usableAnswerFiles(
        env,
        courseId,
        actor.userId,
        input.answers.map((a) => a.answer),
      ),
      ...(exam ? {} : { receivedAt }),
    }),
  );
  if (exam && examSettingsOf(act.settings_json).monitor)
    void runInBackgroundWithDb(() => noteHandIn(env, id, act.run_no, actor.userId, result.accepted_at), 'exam.note_hand_in');
  return result;
}

// ── reset (T-LIVE-13) ───────────────────────────────────
function assertSettled(r: ActivityRow): void {
  if (r.status === 'open') throw new AppError('live.errStillOpen');
  if (isSettling(r.status)) throw new AppError('live.errSettling');
  if (r.status !== 'closed') throw new AppError('live.errNotClosed');
}

export async function resetActivity(
  env: Env,
  r: ActivityRow,
  actorId: string,
  meta: RequestMeta,
  input: { confirm_windows?: boolean | undefined } = {},
) {
  const { id } = r;
  // T-EXAM-14 (SDD §22.32.3 #17): never while a make-up runs; pending windows (not carried to the new run) need a confirm.
  if (r.kind === 'exam' && r.makeup_base_json != null) throw new AppError('exam.errMakeupOpen');
  // Settling is no longer refused: the DO records a reset intent and applies it behind the verify
  // (pending_settle in the audit; the response still shows the settling run until it lands). `open` is
  // refused by the DO (errStillOpen) — D1 may lag a close the DO already took — and draft/ready never ran.
  if (r.status !== 'open' && r.status !== 'closed' && !isSettling(r.status)) throw new AppError('live.errNotClosed');
  if (r.run_no >= POLICY.ACTIVITY_RUNS_MAX) throw limitReached('activity_runs', POLICY.ACTIVITY_RUNS_MAX);
  if (r.kind === 'exam' && input.confirm_windows !== true) await assertNoPendingWindows(env, r);
  const res = unwrap(await liveStub(env, r.course_id).resetActivity({ courseId: r.course_id, activityId: id, runNo: r.run_no }));
  await audit(env, {
    actorId,
    courseId: r.course_id,
    action: 'activity.reset',
    targetType: 'activity',
    targetId: id,
    details: { from_run_no: r.run_no, run_no: res.run_no, ...(res.pending === true ? { pending_settle: true } : {}) },
    ...meta,
  });
  return toActivityJson(await loadActivity(env, id), 'staff', { locale: await localeOf(env, actorId) });
}

// ── single-activity export (T-LIVE-12) ──────────────────
export async function exportActivity(env: Env, courseId: string, id: string, actorId: string, format: 'csv' | 'xlsx', meta: RequestMeta) {
  return requestExport(env, courseId, actorId, { kind: 'activity_result', format, params: { activity_id: id } }, meta);
}

// ── review page (T-LIVE-11) ─────────────────────────────
/**
 * Settled results from D1 only (SDD §10.6: `closed` → D1): per-item distribution and correct counts, the
 * correct-count distribution over respondents, and — for named activities — who answered what share.
 * Full per-item answers page through GET /activities/{aid}/responses. Earlier runs (before a reset) are
 * readable with `run_no`. Anonymous activities never list students (D-05).
 */
export async function reviewActivity(env: Env, a: FullActivity, q: { run_no?: number | undefined }, viewerId?: string) {
  const locale = viewerId === undefined ? 'zh-TW' : await localeOf(env, viewerId);
  const r = a.row;
  const { id } = r;
  const runNo = q.run_no ?? r.run_no;
  if (runNo > r.run_no) throw new AppError('common.errNotFound');
  if (runNo === r.run_no) assertSettled(r);
  const anonymous = r.anonymous === 1;
  const db = createDb(env.UNICOU_DB);
  const cm = courseMembers;
  // Group activities (T-QST-09): respondents are the run's snapshotted groups (D-14).
  const group = r.answer_mode === 'group';
  const answersStmt = db
    .select({
      item_id: responses.itemId,
      user_id: responses.userId,
      respondent_key: responses.respondentKey,
      answer_json: responses.answerJson,
      is_correct: sql<number | null>`${responses.isCorrect}`,
    })
    .from(responses)
    .where(
      and(
        eq(responses.activityId, id),
        eq(responses.runNo, runNo),
        countedResponse(r.course_id, responses.groupId, responses.userId, GUESTS_SHOWN),
      ),
    );
  const rosterStmt = db
    .select({
      user_id: cm.userId,
      seat_no: cm.seatNo,
      student_no: cm.studentNo,
      display_name: users.displayName,
      display_name_kind: users.displayNameKind,
    })
    .from(cm)
    .innerJoin(users, eq(users.id, cm.userId))
    .where(countedStudents(r.course_id))
    .orderBy(sql`COALESCE(${cm.seatNo}, 1000000000)`, asc(cm.userId));
  const { answers, roster, groups } = await runRead(
    db,
    readTogether({
      answers: read([answersStmt], ([rows]) => rows),
      roster: read([rosterStmt], ([rows]) => rows),
      groups: group ? snapshotGroupsRead(db, id, runNo, locale) : nothing<{ id: string; name: string; user_ids: string[] }[]>([]),
    }),
  );
  const items = a.items.map((i) => ({
    id: i.id,
    type: i.type,
    prompt: i.prompt,
    max_chars: i.max_chars,
    allow_other: i.allow_other === 1,
    correct_text: r.kind === 'exam' && i.type === 'text' && i.require_image !== 1 ? i.correct_text : null,
    ...specFields(i.type, i.spec_json),
    options: i.options.map((o) => ({ id: o.id, label: o.label, is_correct: o.is_correct === 1 })),
  }));
  const groupOfUser = new Map(groups.flatMap((g) => g.user_ids.map((u) => [u, g.id] as const)));
  const stats = computeStats(
    { anonymous, answer_mode: r.answer_mode, roster_count: group ? groups.length : roster.length, items },
    answers,
    { includeUsers: false, diagnose: true },
  );
  const keyed = new Set(
    items.filter((i) => i.options.some((o) => o.is_correct) || i.correct_text !== null || hasSpecKey(i)).map((i) => i.id),
  );

  const perRespondent = new Map<string, { answered: number; correct: number }>();
  for (const ans of answers) {
    const p = perRespondent.get(ans.respondent_key) ?? { answered: 0, correct: 0 };
    p.answered++;
    if (keyed.has(ans.item_id) && ans.is_correct === 1) p.correct++;
    perRespondent.set(ans.respondent_key, p);
  }
  const distribution = keyed.size === 0 ? [] : Array.from({ length: keyed.size + 1 }, (_, k) => ({ correct: k, count: 0 }));
  for (const p of perRespondent.values()) {
    const bucket = distribution[p.correct];
    if (bucket) bucket.count++;
  }
  const keyOfUser = (uid: string) => (group ? (groupOfUser.has(uid) ? `g:${groupOfUser.get(uid) ?? ''}` : null) : `u:${uid}`);
  const students = anonymous
    ? null
    : roster.map((m) => {
        const k = keyOfUser(m.user_id);
        const p = k === null ? undefined : perRespondent.get(k);
        return {
          user_id: m.user_id,
          display_name: renderDisplayName(m.display_name, m.display_name_kind, locale),
          seat_no: m.seat_no,
          student_no: m.student_no,
          ...(group ? { group_id: groupOfUser.get(m.user_id) ?? null } : {}),
          answered: p !== undefined,
          answered_items: p?.answered ?? 0,
          correct_items: keyed.size === 0 ? null : (p?.correct ?? 0),
        };
      });
  const groupRows =
    group && !anonymous
      ? groups.map((g) => {
          const p = perRespondent.get(`g:${g.id}`);
          return {
            group_id: g.id,
            group_name: g.name,
            member_ids: g.user_ids,
            answered: p !== undefined,
            answered_items: p?.answered ?? 0,
            correct_items: keyed.size === 0 ? null : (p?.correct ?? 0),
          };
        })
      : null;
  return {
    activity: toActivityJson(a, 'staff', { locale }),
    run_no: runNo,
    current_run_no: r.run_no,
    source: 'd1' as const,
    answer_mode: r.answer_mode,
    item_count: items.length,
    keyed_item_count: keyed.size,
    respondent_count: perRespondent.size,
    roster_count: roster.length,
    ...(group ? { group_count: groups.length, groups: groupRows } : {}),
    stats,
    score_distribution: distribution,
    students,
  };
}
