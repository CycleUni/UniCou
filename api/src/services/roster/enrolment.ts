/**
 * Add/drop (SDD §22.43, P1-17): the auditing-student flag, freezing the official roster, and the difference reports of roster
 * imports and school syncs.
 *
 * Freezing makes the grade denominator fixed by refusing every change to who counts: while a freeze is open nobody can
 * be added as a counted student, no counted student can be removed or leave, and the auditing flag cannot change.
 * People who join anyway (join code, or staff adding an auditing student) come in as auditing students. Unfreezing is allowed and recorded.
 */
import { and, desc, eq, isNull, sql } from 'drizzle-orm';
import { alias } from 'drizzle-orm/pg-core';
import { courseMembers, createDb, rosterDiffs, rosterFreezes, users, runBatch, type Database } from '../../db';
import { read, runRead, type Read } from '../../db/read';
import type { Env } from '../../env';
import { capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { inList } from '../../lib/sql';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { notifyRosterChanged } from '../live/liveClient';
import { courseNs } from '../courses/courses';
import { oneWrite } from '../courses/oneWrite';
import { bumpStatsRev, membershipStmt, openFreezeStmt } from './members';

export interface Freeze {
  id: string;
  frozen_at: number;
  frozen_by: string;
  frozen_by_name: string | null;
  student_count: number;
  unfrozen_at: number | null;
  unfrozen_by: string | null;
  unfrozen_by_name: string | null;
}

const FREEZES_SHOWN = 50;

/** The open freeze first (if any), then the earlier ones, newest first; `truncated` = older freezes than the newest 50 exist. */
export function freezeStateRead(db: Database, cid: string): Read<{ frozen: Freeze | null; history: Freeze[]; truncated: boolean }> {
  const by = alias(users, 'frozen_by_user');
  const lifter = alias(users, 'unfrozen_by_user');
  // student_ids_json (the whole class) stays in the database.
  const freezes = db
    .select({
      id: rosterFreezes.id,
      frozenAt: rosterFreezes.frozenAt,
      frozenBy: rosterFreezes.frozenBy,
      frozenByName: by.displayName,
      studentCount: rosterFreezes.studentCount,
      unfrozenAt: rosterFreezes.unfrozenAt,
      unfrozenBy: rosterFreezes.unfrozenBy,
      unfrozenByName: lifter.displayName,
    })
    .from(rosterFreezes)
    .leftJoin(by, eq(by.id, rosterFreezes.frozenBy))
    .leftJoin(lifter, eq(lifter.id, rosterFreezes.unfrozenBy))
    .where(eq(rosterFreezes.courseId, cid))
    .orderBy(desc(rosterFreezes.frozenAt))
    .limit(FREEZES_SHOWN + 1);
  return read([freezes], ([fetched]) => {
    const rows = fetched.slice(0, FREEZES_SHOWN);
    const history = rows.map((r): Freeze => ({
      id: r.id,
      frozen_at: r.frozenAt,
      frozen_by: r.frozenBy,
      frozen_by_name: r.frozenByName,
      student_count: r.studentCount,
      unfrozen_at: r.unfrozenAt,
      unfrozen_by: r.unfrozenBy,
      unfrozen_by_name: r.unfrozenByName,
    }));
    return { frozen: history.find((f) => f.unfrozen_at === null) ?? null, history, truncated: fetched.length > FREEZES_SHOWN };
  });
}

export async function isRosterFrozen(env: Env, cid: string): Promise<boolean> {
  const [open] = await openFreezeStmt(createDb(env.UNICOU_DB), cid);
  return open !== undefined;
}

/** Idempotent: freezing a frozen roster changes nothing and returns the open freeze. */
export async function freezeRoster(env: Env, cid: string, actorId: string, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const id = uuidv7();
  const counted = sql`FROM course_members m WHERE m.course_id = ${cid} AND m.course_role = 'student' AND m.status = 'active' AND m.auditing = 0`;
  const [written] = await db
    .insert(rosterFreezes)
    .values({
      id,
      courseId: cid,
      frozenAt: capped('roster_freezes', now(), cid),
      frozenBy: actorId,
      studentCount: sql`(SELECT COUNT(*) ${counted})`,
      studentIdsJson: sql`(SELECT COALESCE(jsonb_agg(m.user_id), '[]'::jsonb)::text ${counted})`,
    })
    .onConflictDoNothing()
    .returning({ students: rosterFreezes.studentCount });
  if (written) {
    await auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'roster.freeze',
      targetType: 'course',
      targetId: cid,
      details: { freeze_id: id, students: written.students },
      ...meta,
    });
    await notifyRosterChanged(env, cid);
  }
  return runRead(db, freezeStateRead(db, cid));
}

/** Idempotent. The freeze row stays, with when and by whom it was lifted. */
export async function unfreezeRoster(env: Env, cid: string, actorId: string, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const [lifted] = await db
    .update(rosterFreezes)
    .set({ unfrozenAt: now(), unfrozenBy: actorId })
    .where(and(eq(rosterFreezes.courseId, cid), isNull(rosterFreezes.unfrozenAt)))
    .returning({ id: rosterFreezes.id });
  if (lifted) {
    await auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'roster.unfreeze',
      targetType: 'course',
      targetId: cid,
      details: { freeze_id: lifted.id },
      ...meta,
    });
    await notifyRosterChanged(env, cid);
  }
  return runRead(db, freezeStateRead(db, cid));
}

export async function setAuditing(env: Env, cid: string, actorId: string, userId: string, auditing: boolean, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  const [[member], [freeze]] = await runBatch(db, [membershipStmt(db, cid, userId), openFreezeStmt(db, cid)]);
  if (member?.status !== 'active' || member.course_role !== 'student') throw new AppError('common.errNotFound');
  if (freeze !== undefined) throw new AppError('roster.errFrozen');
  const writes = [
    db
      .update(courseMembers)
      .set({ auditing })
      .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.userId, userId))),
    bumpStatsRev(db, cid),
    auditInsert(db, {
      actorId,
      courseId: cid,
      action: 'roster.auditing',
      targetType: 'user',
      targetId: userId,
      details: { auditing },
      ...meta,
    }),
  ];
  await oneWrite(db, writes, { bump: [courseNs(cid)] });
  await notifyRosterChanged(env, cid, { users: [userId] });
  return { user_id: userId, auditing };
}

// ── difference reports ──────────────────────────────────

/** An account by id, or — for a student a frozen roster did not take in — the school's e-mail and number. */
export type DiffEntry = { user_id: string } | { email: string; student_no: string | null };

export interface RosterDiffInput {
  source: 'import' | 'sync';
  applied: boolean;
  added: DiffEntry[];
  removed: DiffEntry[];
  /** In the course but not in the file, and left there. */
  missing: DiffEntry[];
}

/** Adds a report and drops the course's oldest beyond ROSTER_DIFFS_KEEP, in one statement. */
export function insertRosterDiff(env: Env, cid: string, actorId: string, d: RosterDiffInput) {
  return createDb(env.UNICOU_DB).execute(sql`
    WITH old AS (
      DELETE FROM roster_diffs WHERE id IN (
        SELECT id FROM roster_diffs WHERE course_id = ${cid} ORDER BY created_at DESC, id DESC OFFSET ${POLICY.ROSTER_DIFFS_KEEP - 1}))
    INSERT INTO roster_diffs (id, course_id, source, applied, added_json, removed_json, missing_json, created_by, created_at)
    VALUES (${uuidv7()}, ${cid}, ${d.source}, ${d.applied ? 1 : 0}, ${JSON.stringify(d.added)}, ${JSON.stringify(d.removed)},
            ${JSON.stringify(d.missing)}, ${actorId}, ${now()})`);
}

/** The latest reports as stored, newest first (`listRosterDiffs` adds who is meant). */
export const rosterDiffsRead = (db: Database, cid: string) =>
  read(
    [
      db
        .select()
        .from(rosterDiffs)
        .where(eq(rosterDiffs.courseId, cid))
        .orderBy(desc(rosterDiffs.createdAt), desc(rosterDiffs.id))
        .limit(POLICY.ROSTER_DIFFS_KEEP),
    ],
    ([rows]) => rows,
  );

/** The reports, each entry with the account's current name, e-mail and student number. */
export async function listRosterDiffs(env: Env, cid: string, rows: ReturnType<ReturnType<typeof rosterDiffsRead>['of']>) {
  const db = createDb(env.UNICOU_DB);
  const parsed = rows.map((r) => ({
    r,
    added: JSON.parse(r.addedJson) as DiffEntry[],
    removed: JSON.parse(r.removedJson) as DiffEntry[],
    missing: JSON.parse(r.missingJson) as DiffEntry[],
  }));
  if (rows.length === 0) return { results: [] };
  const ids = parsed.flatMap((p) => [...p.added, ...p.removed, ...p.missing].flatMap((e) => ('user_id' in e ? [e.user_id] : [])));
  const [people, members] = await runBatch(db, [
    db
      .select({ id: users.id, display_name: users.displayName, email: users.email })
      .from(users)
      .where(inList(users.id, [...new Set([...ids, ...rows.map((r) => r.createdBy)])])),
    db
      .select({
        user_id: courseMembers.userId,
        student_no: courseMembers.studentNo,
        status: courseMembers.status,
        auditing: courseMembers.auditing,
      })
      .from(courseMembers)
      .where(eq(courseMembers.courseId, cid)),
  ]);
  const names = new Map(people.map((p) => [p.id, p]));
  const memberOf = new Map(members.map((m) => [m.user_id, m]));
  const person = (e: DiffEntry) => {
    if (!('user_id' in e)) return { user_id: null, display_name: null, email: e.email, student_no: e.student_no, active: false };
    const u = names.get(e.user_id);
    const m = memberOf.get(e.user_id);
    return {
      user_id: e.user_id,
      display_name: u?.display_name ?? null,
      email: u?.email ?? null,
      student_no: m?.student_no ?? null,
      active: m?.status === 'active',
    };
  };
  return {
    results: parsed.map(({ r, added, removed, missing }) => ({
      id: r.id,
      source: r.source,
      applied: r.applied,
      created_by_name: names.get(r.createdBy)?.display_name ?? null,
      created_at: r.createdAt,
      added: added.map(person),
      removed: removed.map(person),
      missing: missing.map(person),
    })),
  };
}
