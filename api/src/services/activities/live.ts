/**
 * Playing activities (T-LIVE-01～08, S-LIVE-01～06; SDD §10.3, §10.6). Writes go to the CourseLive DO;
 * reads route by D1 status: live → DO, `closed` → D1, draft/ready → empty. D1 is never consulted to
 * decide whether an answer is accepted.
 */
import type { Env } from '../../env';
import type { ActivityLiveState, LiveAnswer, SubmitResult } from '../../durable-objects/live/CourseLive';
import { computeStats, type ActivityStats, type StatAnswer } from '../../durable-objects/live/policies/stats';
import type { Actor } from '../../durable-objects/live/protocol';
import { choiceCorrectness, type Answer } from '../../durable-objects/live/policies/acceptAnswer';
import type { ActivityConfig, LiveGroup } from '../../durable-objects/live/units/activity';
import { sha256Hex } from '../../lib/crypto';
import { encodeCursor, type Cursor } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { ensureClassSession } from '../attendance/attendance';
import { downloadUrlFor } from '../files/uploads';
import { liveStub, unwrap } from '../live/liveClient';
import { enqueuePush } from '../notify/push';
import { examMine } from '../exams/exams';
import {
  examSettingsOfRow,
  isLive,
  isSettling,
  itemsAsInput,
  loadActivity,
  readinessErrors,
  snapshotGroupOf,
  snapshotGroups,
  type FullActivity,
} from './activities';

function taipeiDate(ms: number): string {
  return new Date(ms + 8 * 3_600_000).toISOString().slice(0, 10);
}

/** SDD §11.1: an activity played without a folder lands in today's auto-dated folder. */
async function ensureDateFolder(env: Env, courseId: string): Promise<string> {
  const date = taipeiDate(now());
  const find = () =>
    env.DB.prepare(`SELECT id FROM folders WHERE course_id = ? AND auto_date = ? AND deleted_at IS NULL`)
      .bind(courseId, date)
      .first<{ id: string }>();
  const hit = await find();
  if (hit) return hit.id;
  await env.DB.prepare(
    `INSERT INTO folders (id, course_id, name, sort, auto_date, created_at)
     VALUES (?1, ?2, ?3, (SELECT COALESCE(MAX(sort), -1) + 1 FROM folders WHERE course_id = ?2 AND deleted_at IS NULL), ?3, ?4) ON CONFLICT DO NOTHING`,
  )
    .bind(uuidv7(), courseId, date, now())
    .run();
  const created = await find();
  if (!created) throw new AppError('common.errInternal');
  return created.id;
}

async function rosterCount(env: Env, courseId: string): Promise<number> {
  const r = await env.DB.prepare(
    `SELECT COUNT(*) AS n FROM course_members WHERE course_id = ? AND course_role = 'student' AND status = 'active'`,
  )
    .bind(courseId)
    .first<{ n: number }>();
  return r?.n ?? 0;
}

/**
 * Groups a group activity is played with (D-14): a first play of a run snapshots the course's current
 * default groups (non-empty, active students only); a re-open of the same run reuses the stored snapshot.
 */
async function groupsForPlay(env: Env, a: FullActivity): Promise<LiveGroup[]> {
  const r = a.row;
  if (r.status === 'closed') return snapshotGroups(env, r.id, r.run_no);
  const { results } = await env.DB.prepare(
    `SELECT g.id AS group_id, g.name AS group_name, gm.user_id FROM groups g
       JOIN group_members gm ON gm.group_id = g.id
       JOIN course_members cm ON cm.course_id = g.course_id AND cm.user_id = gm.user_id AND cm.course_role = 'student' AND cm.status = 'active'
      WHERE g.course_id = ? AND g.deleted_at IS NULL ORDER BY g.sort, g.id, gm.user_id`,
  )
    .bind(r.course_id)
    .all<{ group_id: string; group_name: string; user_id: string }>();
  const groups = new Map<string, LiveGroup>();
  for (const m of results) {
    const g = groups.get(m.group_id) ?? { id: m.group_id, name: m.group_name, user_ids: [] };
    g.user_ids.push(m.user_id);
    groups.set(m.group_id, g);
  }
  return [...groups.values()];
}

function configOf(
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
    allow_revise: over.allow_revise ?? r.allow_revise === 1,
    revealed: r.revealed === 1,
    show_names: r.show_names === 1,
    duration_sec: over.duration_sec !== undefined ? over.duration_sec : r.duration_sec,
    class_session_id: classSessionId,
    // Group activities count groups, not students (T-QST-09).
    roster_count: group ? groups.length : roster,
    items: a.items.map((i) => ({
      id: i.id,
      type: i.type,
      prompt: i.prompt,
      max_chars: i.max_chars,
      require_image: i.type === 'image' || i.require_image === 1,
      media_file_id: i.media_file_id,
      ...(r.kind === 'exam' ? { points: i.points } : {}),
      options: i.options.map((o) => ({ id: o.id, label: o.label, is_correct: o.is_correct === 1, media_file_id: o.media_file_id })),
    })),
  };
}

// ── play / stop (T-LIVE-01～03) ─────────────────────────
export async function openActivity(
  env: Env,
  id: string,
  input: { duration_sec?: number | null | undefined; allow_revise?: boolean | undefined },
): Promise<ActivityLiveState> {
  const a = await loadActivity(env, id);
  const r = a.row;
  if (isSettling(r.status)) throw new AppError('live.errSettling');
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
  const errs = readinessErrors(itemsAsInput(a), { promptOptional: r.kind === 'quick', exam: r.kind === 'exam' });
  if (errs) throw new AppError('common.errValidation', { extra: { fields: errs } });
  const groups = r.answer_mode === 'group' || r.kind === 'peer' ? await groupsForPlay(env, a) : [];
  // A group activity without any (non-empty) group could never be answered.
  if (r.answer_mode === 'group' && groups.length === 0)
    throw new AppError('common.errValidation', { extra: { fields: { answer_mode: 'activities.validation.noGroups' } } });
  // M5-B07: peer reviews rate groups (inter) or teammates (intra) — both need groups.
  if (r.kind === 'peer' && groups.length === 0)
    throw new AppError('common.errValidation', { extra: { fields: { peer: 'peer.validation.noGroups' } } });
  const [classSessionId, folderId, roster] = await Promise.all([
    ensureClassSession(env, r.course_id),
    r.folder_id ? Promise.resolve(r.folder_id) : ensureDateFolder(env, r.course_id),
    rosterCount(env, r.course_id),
  ]);
  const state = unwrap(
    await liveStub(env, r.course_id).openActivity({
      courseId: r.course_id,
      activityId: id,
      runNo: r.run_no,
      reopen: r.status === 'closed',
      config: configOf(a, input, classSessionId, roster, groups),
      folderId,
    }),
  );
  await enqueuePush(env, { event: 'activity', course_id: r.course_id, ref_id: id, run: state.run_no }); // D-18
  return state;
}

export async function closeActivity(env: Env, id: string): Promise<{ status: string; closed_at: number | null }> {
  const a = await loadActivity(env, id);
  const r = a.row;
  if (r.status === 'closed') return { status: 'closed', closed_at: r.closed_at };
  if (!isLive(r.status)) throw new AppError('live.errClosed');
  return unwrap(await liveStub(env, r.course_id).closeActivity({ courseId: r.course_id, activityId: id, reason: 'manual' }));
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
) {
  const a = await loadActivity(env, id);
  const r = a.row;
  const key = input.correct === undefined ? undefined : quickKey(a, input.correct);
  if (r.status === 'closed') {
    if (input.allow_revise !== undefined || input.extend_sec !== undefined) throw new AppError('live.errClosed');
    if (key !== undefined) await setClosedKey(env, a, key);
    await env.DB.prepare(
      `UPDATE activities SET revealed = COALESCE(?, revealed), show_names = COALESCE(?, show_names), updated_at = ? WHERE id = ? AND status = 'closed'`,
    )
      .bind(
        input.revealed === undefined ? null : Number(input.revealed),
        input.show_names === undefined ? null : Number(input.show_names),
        now(),
        id,
      )
      .run();
    const fresh = await loadActivity(env, id);
    return {
      activity_id: id,
      run_no: fresh.row.run_no,
      phase: 'closed',
      opened_at: fresh.row.opened_at,
      ends_at: fresh.row.ends_at,
      allow_revise: fresh.row.allow_revise === 1,
      revealed: fresh.row.revealed === 1,
      show_names: fresh.row.show_names === 1,
    };
  }
  if (!isLive(r.status)) throw new AppError('live.errClosed');
  const state = unwrap(
    await liveStub(env, r.course_id).updateActivityLive({
      courseId: r.course_id,
      activityId: id,
      ...(input.revealed !== undefined ? { revealed: input.revealed } : {}),
      ...(input.show_names !== undefined ? { showNames: input.show_names } : {}),
      ...(input.allow_revise !== undefined ? { allowRevise: input.allow_revise } : {}),
      ...(input.extend_sec !== undefined ? { extendSec: input.extend_sec } : {}),
      ...(key !== undefined ? { correctOptionIds: key.optionIds } : {}),
    }),
  );
  // Mirror for D1 readers; the verify statement writes the final values again at `closed`. The answers' marks
  // reach D1 with the flush (the DO re-marked them).
  await env.DB.batch([
    env.DB.prepare(`UPDATE activities SET revealed = ?, show_names = ?, allow_revise = ?, ends_at = ?, updated_at = ? WHERE id = ?`).bind(
      Number(state.revealed),
      Number(state.show_names),
      Number(state.allow_revise),
      state.ends_at,
      now(),
      id,
    ),
    ...(key !== undefined ? [optionKeyStmt(env, key)] : []),
  ]);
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

function optionKeyStmt(env: Env, key: QuickKey): D1PreparedStatement {
  return env.DB.prepare(
    `UPDATE item_options SET is_correct = CASE WHEN id IN (SELECT value FROM json_each(?1)) THEN 1 ELSE 0 END WHERE item_id = ?2`,
  ).bind(JSON.stringify(key.optionIds), key.itemId);
}

/** Closed: D1 holds the answers, so the key and every mark (all runs) change there, and course stats move on. */
async function setClosedKey(env: Env, a: Awaited<ReturnType<typeof loadActivity>>, key: QuickKey): Promise<void> {
  const rows = await env.DB.prepare(`SELECT id, answer_json FROM responses WHERE item_id = ?`)
    .bind(key.itemId)
    .all<{ id: string; answer_json: string }>();
  const marks = rows.results.map((r) => ({
    id: r.id,
    ok: choiceCorrectness((JSON.parse(r.answer_json) as { options?: string[] }).options ?? [], key.optionIds),
  }));
  await env.DB.batch([
    optionKeyStmt(env, key),
    env.DB.prepare(
      `UPDATE responses SET is_correct = (SELECT json_extract(j.value, '$.ok') FROM json_each(?1) AS j WHERE json_extract(j.value, '$.id') = responses.id)
        WHERE item_id = ?2`,
    ).bind(JSON.stringify(marks), key.itemId),
    env.DB.prepare(`UPDATE courses SET stats_rev = stats_rev + 1 WHERE id = ?`).bind(a.row.course_id),
  ]);
}

export async function endCurrentClassSession(env: Env, courseId: string): Promise<{ class_session_id: string | null; closed: string[] }> {
  const cur = await env.DB.prepare(`SELECT id FROM class_sessions WHERE course_id = ? AND ended_at IS NULL`)
    .bind(courseId)
    .first<{ id: string }>();
  if (cur === null) return { class_session_id: null, closed: [] }; // already ended → 200
  await env.DB.prepare(`UPDATE class_sessions SET ended_at = ? WHERE id = ? AND ended_at IS NULL`).bind(now(), cur.id).run();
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
  const { results } = await env.DB.prepare(
    `SELECT id FROM files WHERE id IN (SELECT value FROM json_each(?)) AND owner_id = ? AND course_id = ? AND purpose = 'answer_image' AND status = 'committed'`,
  )
    .bind(JSON.stringify(ids), userId, courseId)
    .all<{ id: string }>();
  return results.map((r) => r.id);
}

export async function submitAnswer(
  env: Env,
  id: string,
  actor: Actor,
  input: { item_id: string; answer: Answer },
  idemKey: string,
): Promise<SubmitResult> {
  const courseId = (
    await env.DB.prepare(`SELECT course_id FROM activities WHERE id = ? AND deleted_at IS NULL`).bind(id).first<{ course_id: string }>()
  )?.course_id;
  if (courseId === undefined) throw new AppError('common.errNotFound');
  const bodyHash = await sha256Hex(JSON.stringify({ item_id: input.item_id, answer: input.answer }));
  return unwrap(
    await liveStub(env, courseId).submitAnswer({
      courseId,
      activityId: id,
      actor,
      itemId: input.item_id,
      answer: input.answer,
      idemKey,
      bodyHash,
      usableFileIds: await usableAnswerFiles(env, courseId, actor.userId, [input.answer]),
    }),
  );
}

/** Answer JSON for API output; image answers carry a 5-minute `file_url` for the viewer (SDD §13.3). */
async function answerOut(env: Env, viewerId: string, answerJson: string): Promise<unknown> {
  const a = JSON.parse(answerJson) as { file_id?: string };
  if (typeof a.file_id !== 'string') return a;
  return { ...a, file_url: (await downloadUrlFor(env, viewerId, a.file_id)).url };
}

// ── reads (SDD §10.6) ───────────────────────────────────
type Source = 'live' | 'd1' | 'none';
type GradeCols = { graded_by: string | null; graded_at: number | null; grade_rev: number };

async function d1Answers(env: Env, id: string, runNo: number): Promise<(StatAnswer & LiveAnswer)[]> {
  // respondent_key is selected so groups count once (T-QST-09).
  const { results } = await env.DB.prepare(
    `SELECT item_id, run_no, respondent_key, activity_id, id, submission_id, user_id, group_id, answer_json, is_correct, submitted_at, rev FROM responses WHERE activity_id = ? AND run_no = ? ORDER BY submitted_at, id`,
  )
    .bind(id, runNo)
    .all<StatAnswer & LiveAnswer>();
  return results;
}

function statsConfig(a: FullActivity, roster: number) {
  return {
    anonymous: a.row.anonymous === 1,
    answer_mode: a.row.answer_mode,
    roster_count: roster,
    items: configOf(a, {}, '', roster).items,
  };
}

/** Denominator of the D1 stats: active students, or the run's snapshotted groups. */
async function respondentPool(env: Env, a: FullActivity): Promise<number> {
  if (a.row.answer_mode !== 'group') return rosterCount(env, a.row.course_id);
  const r = await env.DB.prepare(`SELECT COUNT(DISTINCT group_id) AS n FROM activity_group_snapshots WHERE activity_id = ? AND run_no = ?`)
    .bind(a.row.id, a.row.run_no)
    .first<{ n: number }>();
  return r?.n ?? 0;
}

export async function activityStats(
  env: Env,
  id: string,
  viewer: { staff: boolean },
): Promise<{ source: Source; phase: string; stats: ActivityStats | null }> {
  const a = await loadActivity(env, id);
  const r = a.row;
  if (!viewer.staff && r.revealed !== 1) throw new AppError('live.errNotRevealed');
  if (isLive(r.status)) {
    const live = unwrap(
      await liveStub(env, r.course_id).readActivity({ courseId: r.course_id, activityId: id, view: 'stats', includeUsers: viewer.staff }),
    );
    if (!live.gone && live.view === 'stats') return { source: 'live', phase: live.phase, stats: live.stats };
    console.error(JSON.stringify({ level: 'error', msg: 'live.statusLag', activity_id: id, d1_status: r.status }));
  }
  if (r.status === 'draft' || r.status === 'ready') return { source: 'none', phase: r.status, stats: null };
  const roster = await respondentPool(env, a);
  return {
    source: 'd1',
    phase: r.status,
    stats: computeStats(statsConfig(a, roster), await d1Answers(env, id, r.run_no), { includeUsers: viewer.staff }),
  };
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
) {
  const a = await loadActivity(env, id);
  const r = a.row;
  let rows: (LiveAnswer & Partial<GradeCols>)[] = [];
  let source: Source = 'none';
  const after = q.cursor ? { at: Number(q.cursor.k), id: q.cursor.id } : undefined;
  const userFilter = r.anonymous === 1 ? null : (q.user ?? null);
  const exam = r.kind === 'exam';
  if (isLive(r.status)) {
    const live = unwrap(
      await liveStub(env, r.course_id).readActivity({
        courseId: r.course_id,
        activityId: id,
        view: 'responses',
        ...(q.item ? { itemId: q.item } : {}),
        ...(after ? { after } : {}),
        limit: q.limit + 1,
      }),
    );
    if (!live.gone && live.view === 'responses') {
      // M5-B06 逐生: while live the user filter applies to the page (grading happens on settled D1 data).
      rows = userFilter === null ? live.answers : live.answers.filter((x) => x.user_id === userFilter);
      source = 'live';
    }
  }
  if (source === 'none' && r.status !== 'draft' && r.status !== 'ready') {
    const { results } = await env.DB.prepare(
      `SELECT item_id, run_no, respondent_key, activity_id, id, submission_id, user_id, group_id, answer_json, is_correct, submitted_at, rev,
              score, graded_by, graded_at, grade_rev FROM responses
        WHERE activity_id = ?1 AND run_no = ?2 AND (?3 IS NULL OR item_id = ?3) AND (?4 IS NULL OR submitted_at > ?4 OR (submitted_at = ?4 AND id > ?5))
          AND (?7 IS NULL OR user_id = ?7)
        ORDER BY submitted_at, id LIMIT ?6`,
    )
      .bind(id, r.run_no, q.item ?? null, after?.at ?? null, after?.id ?? null, q.limit + 1, userFilter)
      .all<LiveAnswer & GradeCols>();
    rows = results;
    source = 'd1';
  }
  const more = rows.length > q.limit;
  const page = rows.slice(0, q.limit);
  const anonymous = r.anonymous === 1;
  const hideNames = anonymous || (q.view === 'projector' && r.show_names !== 1);
  const names = new Map<string, string>();
  if (!hideNames && page.length > 0) {
    const { results } = await env.DB.prepare(`SELECT id, display_name FROM users WHERE id IN (SELECT value FROM json_each(?))`)
      .bind(JSON.stringify([...new Set(page.map((p) => p.user_id))]))
      .all<{ id: string; display_name: string }>();
    for (const u of results) names.set(u.id, u.display_name);
  }
  // Group activities (T-QST-09): which group answered — never for anonymous ones (D-05).
  const group = r.answer_mode === 'group';
  const groupNames = new Map<string, string>();
  if (group && !anonymous && page.length > 0) for (const g of await snapshotGroups(env, id, r.run_no)) groupNames.set(g.id, g.name);
  const last = page.at(-1);
  return {
    source,
    phase: r.status,
    anonymous,
    answer_mode: r.answer_mode,
    results: await Promise.all(
      page.map(async (p) => ({
        response_id: p.id,
        item_id: p.item_id,
        answer: await answerOut(env, viewerId, p.answer_json),
        is_correct: p.is_correct === null ? null : p.is_correct === 1,
        submitted_at: p.submitted_at,
        rev: p.rev,
        // Serialisation-layer de-identification (SDD §7 #37): no user id or name for anonymous items.
        ...(anonymous ? {} : { user_id: p.user_id }),
        ...(hideNames ? {} : { display_name: names.get(p.user_id) ?? null }),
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

export async function myResponse(env: Env, id: string, userId: string) {
  const a = await loadActivity(env, id);
  const r = a.row;
  let rows: LiveAnswer[] = [];
  let source: Source = 'none';
  if (isLive(r.status)) {
    const live = unwrap(await liveStub(env, r.course_id).readActivity({ courseId: r.course_id, activityId: id, view: 'mine', userId }));
    if (!live.gone && live.view === 'mine') {
      rows = live.answers;
      source = 'live';
    }
  }
  // Group activities: the group's answer, whoever sent it (S-LIVE-08); no group in the snapshot → nothing.
  const group =
    r.answer_mode === 'group' && r.status !== 'draft' && r.status !== 'ready' ? await snapshotGroupOf(env, id, r.run_no, userId) : null;
  if (source === 'none' && r.status === 'closed') {
    const rk = r.answer_mode === 'group' ? (group === null ? null : `g:${group.group_id}`) : `u:${userId}`;
    const { results } = await env.DB.prepare(
      `SELECT item_id, run_no, respondent_key, activity_id, id, submission_id, user_id, group_id, answer_json, is_correct, submitted_at, rev, score FROM responses WHERE activity_id = ? AND run_no = ? AND respondent_key = ?`,
    )
      .bind(id, r.run_no, rk)
      .all<LiveAnswer>();
    rows = results;
    source = 'd1';
  }
  const revealed = r.revealed === 1;
  // M5-B06 (S-EXAM-01/02): the paper's state; scores once revealed.
  const exam = r.kind === 'exam' ? await examMine(env, a, userId, rows, source) : null;
  return {
    source,
    phase: r.status,
    run_no: r.run_no,
    answer_mode: r.answer_mode,
    ...(r.answer_mode === 'group' ? { group } : {}),
    ...(exam !== null ? { submission: exam.submission } : {}),
    results: await Promise.all(
      rows.map(async (p) => ({
        response_id: p.id,
        item_id: p.item_id,
        answer: await answerOut(env, userId, p.answer_json),
        rev: p.rev,
        submitted_at: p.submitted_at,
        // Only whether *this* student sent it — never who else did (D-05 holds for anonymous groups).
        submitted_by_me: p.user_id === userId,
        ...(revealed ? { is_correct: p.is_correct === null ? null : p.is_correct === 1 } : {}),
        ...(exam !== null && revealed ? { score: exam.scoreOf(p) } : {}),
      })),
    ),
  };
}
