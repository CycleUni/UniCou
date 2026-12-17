/**
 * Random draws (T-INT-01, T-INT-02; SDD §9.2 POST /courses/{cid}/draws, §10.10). The Worker builds the
 * eligible roster from D1 (active students only; removed or inactive members never qualify), the
 * CourseLive DO picks and pushes `draw.result`. scope `answered` follows the read routing of SDD §10.6:
 * respondents of the current run come from the DO while the activity is live, from D1 once settled.
 * Draws are not stored in D1; only an audit row is written.
 */
import { and, asc, eq, isNotNull, isNull, sql } from 'drizzle-orm';
import {
  activities,
  activityGroupSnapshots,
  activityItems,
  courseMembers,
  createDb,
  groupMembers,
  groups,
  itemOptions,
  responses,
  users,
  runBatch,
} from '../../db';
import type { Env } from '../../env';
import type { DrawGroup, DrawInput, DrawResult, DrawUser } from '../../durable-objects/live/units/draw';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import type { DrawBody } from '../../schemas/draws';
import { isLive } from '../activities/activities';
import { audit, type RequestMeta } from '../admin/audit';
import { liveStub, unwrap } from './liveClient';
import { jsonArrayHas, jsonIsText } from '../../lib/sql';

const seatOrder = [asc(sql`COALESCE(${courseMembers.seatNo}, 1000000000)`), asc(courseMembers.userId)];

async function activeStudents(env: Env, cid: string): Promise<DrawUser[]> {
  return createDb(env.UNICOU_DB)
    .select({ user_id: courseMembers.userId, display_name: users.displayName, seat_no: courseMembers.seatNo })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.courseRole, 'student'), eq(courseMembers.status, 'active')))
    .orderBy(...seatOrder);
}

async function activeGroups(env: Env, cid: string): Promise<DrawGroup[]> {
  const db = createDb(env.UNICOU_DB);
  const [g, members] = await runBatch(db, [
    db
      .select({ id: groups.id, name: groups.name })
      .from(groups)
      .where(and(eq(groups.courseId, cid), isNull(groups.deletedAt)))
      .orderBy(asc(groups.sort), asc(groups.createdAt), asc(groups.id)),
    db
      .select({
        group_id: groupMembers.groupId,
        user_id: courseMembers.userId,
        display_name: users.displayName,
        seat_no: courseMembers.seatNo,
      })
      .from(groupMembers)
      .innerJoin(groups, and(eq(groups.id, groupMembers.groupId), isNull(groups.deletedAt)))
      .innerJoin(
        courseMembers,
        and(
          eq(courseMembers.courseId, groupMembers.courseId),
          eq(courseMembers.userId, groupMembers.userId),
          eq(courseMembers.status, 'active'),
          eq(courseMembers.courseRole, 'student'),
        ),
      )
      .innerJoin(users, eq(users.id, groupMembers.userId))
      .where(eq(groupMembers.courseId, cid))
      .orderBy(...seatOrder),
  ]);
  return g
    .map((row) => ({
      group_id: row.id,
      name: row.name,
      members: members
        .filter((x) => x.group_id === row.id)
        .map(({ user_id, display_name, seat_no }) => ({ user_id, display_name, seat_no })),
    }))
    .filter((x) => x.members.length > 0);
}

async function d1Respondents(
  env: Env,
  activityId: string,
  runNo: number,
  optionId: string | null,
  otherItemId: string | null,
): Promise<Set<string>> {
  // A group answer counts for every member of the run's group snapshot (S-LIVE-08, D-14); individual answers for the answerer.
  const db = createDb(env.UNICOU_DB);
  const r = responses;
  const s = activityGroupSnapshots;
  const pick =
    optionId !== null
      ? jsonArrayHas(r.answerJson, 'options', optionId)
      : otherItemId !== null
        ? and(eq(r.itemId, otherItemId), jsonIsText(r.answerJson, 'other'))
        : undefined;
  const results = await db
    .select({ user_id: r.userId })
    .from(r)
    .where(and(eq(r.activityId, activityId), eq(r.runNo, runNo), isNull(r.groupId), pick))
    .union(
      db
        .select({ user_id: s.userId })
        .from(r)
        .innerJoin(s, and(eq(s.activityId, r.activityId), eq(s.runNo, r.runNo), eq(s.groupId, r.groupId)))
        .where(and(eq(r.activityId, activityId), eq(r.runNo, runNo), isNotNull(r.groupId), pick)),
    );
  return new Set(results.map((x) => x.user_id));
}

/** T-QST-13: the item must be a single choice of the activity that offers "Other". */
async function otherItemInActivity(env: Env, aid: string, itemId: string): Promise<boolean> {
  const [hit] = await createDb(env.UNICOU_DB)
    .select({ ok: sql`1` })
    .from(activityItems)
    .where(
      and(
        eq(activityItems.id, itemId),
        eq(activityItems.activityId, aid),
        eq(activityItems.type, 'single'),
        eq(activityItems.allowOther, true),
      ),
    )
    .limit(1);
  return hit !== undefined;
}

/** T-INT-03: the option must belong to one of the activity's items. */
async function optionInActivity(env: Env, aid: string, optionId: string): Promise<boolean> {
  const [hit] = await createDb(env.UNICOU_DB)
    .select({ ok: sql`1` })
    .from(itemOptions)
    .innerJoin(activityItems, eq(activityItems.id, itemOptions.itemId))
    .where(and(eq(itemOptions.id, optionId), eq(activityItems.activityId, aid)))
    .limit(1);
  return hit !== undefined;
}

interface ActivityRef {
  status: string;
  run_no: number;
  anonymous: boolean;
}

async function activityInCourse(env: Env, cid: string, aid: string): Promise<ActivityRef> {
  const [a] = await createDb(env.UNICOU_DB)
    .select({ status: activities.status, run_no: activities.runNo, anonymous: activities.anonymous })
    .from(activities)
    .where(and(eq(activities.id, aid), eq(activities.courseId, cid), isNull(activities.deletedAt)))
    .limit(1);
  if (!a) throw new AppError('common.errNotFound');
  return a;
}

export async function createDraw(env: Env, cid: string, actorId: string, body: DrawBody, meta: RequestMeta): Promise<DrawResult> {
  const fromActivity = body.scope === 'answered' || body.scope === 'option';
  const activityId = fromActivity ? (body.activity_id ?? null) : null;
  const optionId = body.scope === 'option' ? (body.option_id ?? null) : null;
  const otherItemId = body.scope === 'option' ? (body.other_item_id ?? null) : null;
  const base: Omit<DrawInput, 'students' | 'groups' | 'answeredLive'> = {
    courseId: cid,
    drawId: uuidv7(),
    scope: body.scope,
    activityId,
    optionId,
    otherItemId,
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
    if (a.anonymous) throw new AppError('draw.errAnonymous');
    if (optionId !== null && !(await optionInActivity(env, aid, optionId)))
      throw new AppError('common.errValidation', { extra: { fields: { option_id: 'draw.validation.optionUnknown' } } });
    if (otherItemId !== null && !(await otherItemInActivity(env, aid, otherItemId)))
      throw new AppError('common.errValidation', { extra: { fields: { other_item_id: 'draw.validation.optionUnknown' } } });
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
          : await d1Respondents(env, aid, a.run_no, optionId, otherItemId);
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
      ...(result.other_item_id === null ? {} : { other_item_id: result.other_item_id }),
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
