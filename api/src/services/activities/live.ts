/**
 * Playing activities (T-LIVE-01～08, S-LIVE-01～06; SDD §10.3, §10.6). Writes go to the CourseLive DO;
 * reads route by D1 status: live → DO, `closed` → D1, draft/ready → empty. D1 is never consulted to
 * decide whether an answer is accepted.
 */
import type { Env } from '../../env';
import type { ActivityLiveState, LiveAnswer, SubmitResult } from '../../durable-objects/live/CourseLive';
import { computeStats, type ActivityStats, type StatAnswer } from '../../durable-objects/live/policies/stats';
import type { Actor } from '../../durable-objects/live/protocol';
import type { ActivityConfig } from '../../durable-objects/live/units/activity';
import { sha256Hex } from '../../lib/crypto';
import { encodeCursor, type Cursor } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { ensureClassSession } from '../attendance/attendance';
import { liveStub, unwrap } from '../live/liveClient';
import { enqueuePush } from '../notify/push';
import { isLive, isSettling, loadActivity, readinessErrors, type FullActivity } from './activities';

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

function configOf(
  a: FullActivity,
  over: { duration_sec?: number | null | undefined; allow_revise?: boolean | undefined },
  classSessionId: string,
  roster: number,
): ActivityConfig {
  const r = a.row;
  return {
    course_id: r.course_id,
    title: r.title,
    kind: r.kind === 'quick' || r.kind === 'set' ? r.kind : 'question',
    anonymous: r.anonymous === 1,
    allow_revise: over.allow_revise ?? r.allow_revise === 1,
    revealed: r.revealed === 1,
    show_names: r.show_names === 1,
    duration_sec: over.duration_sec !== undefined ? over.duration_sec : r.duration_sec,
    class_session_id: classSessionId,
    roster_count: roster,
    items: a.items.map((i) => ({
      id: i.id,
      type: i.type as 'single' | 'multi' | 'text',
      prompt: i.prompt,
      max_chars: i.max_chars,
      options: i.options.map((o) => ({ id: o.id, label: o.label, is_correct: o.is_correct === 1 })),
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
  const errs = readinessErrors(
    a.items.map((i) => ({
      type: i.type as 'single' | 'multi' | 'text',
      prompt: i.prompt,
      max_chars: i.max_chars,
      options: i.options.map((o) => ({ label: o.label, is_correct: o.is_correct === 1 })),
    })),
    { promptOptional: r.kind === 'quick' },
  );
  if (errs) throw new AppError('common.errValidation', { extra: { fields: errs } });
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
      config: configOf(a, input, classSessionId, roster),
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
  },
) {
  const a = await loadActivity(env, id);
  const r = a.row;
  if (r.status === 'closed') {
    if (input.allow_revise !== undefined || input.extend_sec !== undefined) throw new AppError('live.errClosed');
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
    }),
  );
  // Mirror for D1 readers; the verify statement writes the final values again at `closed`.
  await env.DB.prepare(`UPDATE activities SET revealed = ?, show_names = ?, allow_revise = ?, ends_at = ?, updated_at = ? WHERE id = ?`)
    .bind(Number(state.revealed), Number(state.show_names), Number(state.allow_revise), state.ends_at, now(), id)
    .run();
  return state;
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

// ── answers (S-LIVE-02～05) ─────────────────────────────
export async function submitAnswer(
  env: Env,
  id: string,
  actor: Actor,
  input: { item_id: string; answer: { options: string[] } | { text: string } },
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
    }),
  );
}

// ── reads (SDD §10.6) ───────────────────────────────────
type Source = 'live' | 'd1' | 'none';

async function d1Answers(env: Env, id: string, runNo: number): Promise<(StatAnswer & LiveAnswer)[]> {
  const { results } = await env.DB.prepare(
    `SELECT item_id, run_no, respondent_key, activity_id, id, submission_id, user_id, group_id, answer_json, is_correct, submitted_at, rev FROM responses WHERE activity_id = ? AND run_no = ? ORDER BY submitted_at, id`,
  )
    .bind(id, runNo)
    .all<StatAnswer & LiveAnswer>();
  return results;
}

function statsConfig(a: FullActivity, roster: number) {
  return { anonymous: a.row.anonymous === 1, roster_count: roster, items: configOf(a, {}, '', roster).items };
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
  const roster = await rosterCount(env, r.course_id);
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
  q: { item?: string | undefined; cursor?: Cursor | undefined; limit: number; view: 'console' | 'projector' },
) {
  const a = await loadActivity(env, id);
  const r = a.row;
  let rows: LiveAnswer[] = [];
  let source: Source = 'none';
  const after = q.cursor ? { at: Number(q.cursor.k), id: q.cursor.id } : undefined;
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
      rows = live.answers;
      source = 'live';
    }
  }
  if (source === 'none' && r.status !== 'draft' && r.status !== 'ready') {
    const { results } = await env.DB.prepare(
      `SELECT item_id, run_no, respondent_key, activity_id, id, submission_id, user_id, group_id, answer_json, is_correct, submitted_at, rev FROM responses
        WHERE activity_id = ?1 AND run_no = ?2 AND (?3 IS NULL OR item_id = ?3) AND (?4 IS NULL OR submitted_at > ?4 OR (submitted_at = ?4 AND id > ?5))
        ORDER BY submitted_at, id LIMIT ?6`,
    )
      .bind(id, r.run_no, q.item ?? null, after?.at ?? null, after?.id ?? null, q.limit + 1)
      .all<LiveAnswer>();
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
  const last = page.at(-1);
  return {
    source,
    phase: r.status,
    anonymous,
    results: page.map((p) => ({
      response_id: p.id,
      item_id: p.item_id,
      answer: JSON.parse(p.answer_json) as unknown,
      is_correct: p.is_correct === null ? null : p.is_correct === 1,
      submitted_at: p.submitted_at,
      rev: p.rev,
      // Serialisation-layer de-identification (SDD §7 #37): no user id or name for anonymous items.
      ...(anonymous ? {} : { user_id: p.user_id }),
      ...(hideNames ? {} : { display_name: names.get(p.user_id) ?? null }),
    })),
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
  if (source === 'none' && r.status === 'closed') {
    const { results } = await env.DB.prepare(
      `SELECT item_id, run_no, respondent_key, activity_id, id, submission_id, user_id, group_id, answer_json, is_correct, submitted_at, rev FROM responses WHERE activity_id = ? AND run_no = ? AND user_id = ?`,
    )
      .bind(id, r.run_no, userId)
      .all<LiveAnswer>();
    rows = results;
    source = 'd1';
  }
  const revealed = r.revealed === 1;
  return {
    source,
    phase: r.status,
    run_no: r.run_no,
    results: rows.map((p) => ({
      response_id: p.id,
      item_id: p.item_id,
      answer: JSON.parse(p.answer_json) as unknown,
      rev: p.rev,
      submitted_at: p.submitted_at,
      ...(revealed ? { is_correct: p.is_correct === null ? null : p.is_correct === 1 } : {}),
    })),
  };
}
