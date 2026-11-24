/**
 * Random draws (T-INT-01, T-INT-02; SDD §9.2 POST /courses/{cid}/draws, §10.10). The Worker builds the
 * eligible roster from D1 (active students only; removed or inactive members never qualify), the
 * CourseLive DO picks and pushes `draw.result`. scope `answered` follows the read routing of SDD §10.6:
 * respondents of the current run come from the DO while the activity is live, from D1 once settled.
 * Draws are not stored in D1; only an audit row is written.
 */
import type { Env } from '../../env';
import type { DrawGroup, DrawInput, DrawResult, DrawUser } from '../../durable-objects/live/units/draw';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import type { DrawBody } from '../../schemas/draws';
import { isLive } from '../activities/activities';
import { audit, type RequestMeta } from '../admin/audit';
import { liveStub, unwrap } from './liveClient';

const SEAT_ORDER = 'COALESCE(cm.seat_no, 1000000000), cm.user_id';

async function activeStudents(env: Env, cid: string): Promise<DrawUser[]> {
  const { results } = await env.DB.prepare(
    `SELECT cm.user_id, u.display_name, cm.seat_no FROM course_members cm JOIN users u ON u.id = cm.user_id
      WHERE cm.course_id = ? AND cm.course_role = 'student' AND cm.status = 'active' ORDER BY ${SEAT_ORDER}`,
  )
    .bind(cid)
    .all<DrawUser>();
  return results;
}

async function activeGroups(env: Env, cid: string): Promise<DrawGroup[]> {
  const [g, m] = await env.DB.batch([
    env.DB.prepare(`SELECT id, name FROM groups WHERE course_id = ? AND deleted_at IS NULL ORDER BY sort, created_at, id`).bind(cid),
    env.DB.prepare(
      `SELECT gm.group_id, cm.user_id, u.display_name, cm.seat_no
         FROM group_members gm
         JOIN groups g ON g.id = gm.group_id AND g.deleted_at IS NULL
         JOIN course_members cm ON cm.course_id = gm.course_id AND cm.user_id = gm.user_id AND cm.status = 'active' AND cm.course_role = 'student'
         JOIN users u ON u.id = gm.user_id
        WHERE gm.course_id = ? ORDER BY ${SEAT_ORDER}`,
    ).bind(cid),
  ]);
  const members = (m?.results ?? []) as (DrawUser & { group_id: string })[];
  return ((g?.results ?? []) as { id: string; name: string }[])
    .map((row) => ({
      group_id: row.id,
      name: row.name,
      members: members
        .filter((x) => x.group_id === row.id)
        .map(({ user_id, display_name, seat_no }) => ({ user_id, display_name, seat_no })),
    }))
    .filter((x) => x.members.length > 0);
}

async function d1Respondents(env: Env, activityId: string, runNo: number, optionId: string | null): Promise<Set<string>> {
  // A group answer counts for every member of the run's group snapshot (S-LIVE-08, D-14); individual answers for the answerer.
  const pick =
    optionId === null ? '' : `AND EXISTS (SELECT 1 FROM json_each(json_extract(r.answer_json, '$.options')) o WHERE o.value = ?3)`;
  const binds: (string | number)[] = optionId === null ? [activityId, runNo] : [activityId, runNo, optionId];
  const { results } = await env.DB.prepare(
    `SELECT r.user_id AS user_id FROM responses r WHERE r.activity_id = ?1 AND r.run_no = ?2 AND r.group_id IS NULL ${pick}
     UNION
     SELECT s.user_id FROM responses r JOIN activity_group_snapshots s ON s.activity_id = r.activity_id AND s.run_no = r.run_no AND s.group_id = r.group_id
      WHERE r.activity_id = ?1 AND r.run_no = ?2 AND r.group_id IS NOT NULL ${pick}`,
  )
    .bind(...binds)
    .all<{ user_id: string }>();
  return new Set(results.map((r) => r.user_id));
}

/** T-INT-03: the option must belong to one of the activity's items. */
async function optionInActivity(env: Env, aid: string, optionId: string): Promise<boolean> {
  const hit = await env.DB.prepare(
    `SELECT 1 AS ok FROM item_options o JOIN activity_items i ON i.id = o.item_id WHERE o.id = ? AND i.activity_id = ?`,
  )
    .bind(optionId, aid)
    .first();
  return hit !== null;
}

interface ActivityRef {
  status: string;
  run_no: number;
  anonymous: number;
}

async function activityInCourse(env: Env, cid: string, aid: string): Promise<ActivityRef> {
  const a = await env.DB.prepare(`SELECT status, run_no, anonymous FROM activities WHERE id = ? AND course_id = ? AND deleted_at IS NULL`)
    .bind(aid, cid)
    .first<ActivityRef>();
  if (a === null) throw new AppError('common.errNotFound');
  return a;
}

export async function createDraw(env: Env, cid: string, actorId: string, body: DrawBody, meta: RequestMeta): Promise<DrawResult> {
  const fromActivity = body.scope === 'answered' || body.scope === 'option';
  const activityId = fromActivity ? (body.activity_id ?? null) : null;
  const optionId = body.scope === 'option' ? (body.option_id ?? null) : null;
  const base: Omit<DrawInput, 'students' | 'groups' | 'answeredLive'> = {
    courseId: cid,
    drawId: uuidv7(),
    scope: body.scope,
    activityId,
    optionId,
    count: body.count,
  };
  const stub = liveStub(env, cid);
  let result: DrawResult | null = null;

  if (body.scope === 'group') {
    result = drawn(unwrap(await stub.draw({ ...base, students: [], groups: await activeGroups(env, cid), answeredLive: false })));
  } else if (body.scope === 'all') {
    result = drawn(unwrap(await stub.draw({ ...base, students: await activeStudents(env, cid), groups: [], answeredLive: false })));
  } else {
    const aid = activityId ?? '';
    let a = await activityInCourse(env, cid, aid);
    if (a.anonymous === 1) throw new AppError('draw.errAnonymous');
    if (optionId !== null && !(await optionInActivity(env, aid, optionId)))
      throw new AppError('common.errValidation', { extra: { fields: { option_id: 'draw.validation.optionUnknown' } } });
    const students = await activeStudents(env, cid);
    if (isLive(a.status)) {
      result = drawn(unwrap(await stub.draw({ ...base, students, groups: [], answeredLive: true })));
      // The DO already settled and purged the unit: D1 now holds the run (SDD §10.6 fallback).
      if (result === null) a = await activityInCourse(env, cid, aid);
    }
    if (result === null) {
      const answered =
        a.status === 'draft' || a.status === 'ready' || a.status === 'scheduled'
          ? new Set<string>()
          : await d1Respondents(env, aid, a.run_no, optionId);
      const pool = students.filter((s) => answered.has(s.user_id));
      // An empty pool is reported by the DO with the same code; skip the round trip.
      if (pool.length === 0) throw new AppError('draw.errEmptyPool');
      result = drawn(unwrap(await stub.draw({ ...base, students: pool, groups: [], answeredLive: false })));
    }
  }
  if (result === null) throw new AppError('common.errInternal');

  await audit(env, {
    actorId,
    courseId: cid,
    action: 'draw.create',
    targetType: 'draw',
    targetId: result.draw_id,
    details: {
      scope: result.scope,
      activity_id: result.activity_id,
      option_id: result.option_id,
      requested: result.requested,
      pool_size: result.pool_size,
      ...(result.scope === 'group'
        ? { group_ids: result.groups.map((g) => g.group_id) }
        : { user_ids: result.users.map((u) => u.user_id) }),
    },
    ...meta,
  });
  return result;
}

function drawn(r: { gone: true } | { gone: false; result: DrawResult }): DrawResult | null {
  return r.gone ? null : r.result;
}
