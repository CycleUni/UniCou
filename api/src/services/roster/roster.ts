/**
 * Roster (T-ROS-01～04, D-13): list with cursors, single add, CSV import preview/commit, removal.
 * Unknown e-mails become unactivated accounts (password NULL) and receive an activation link by mail.
 * Commit runs under JobLock `roster-import:<cid>` and as ONE db.batch, so a conflicting concurrent
 * write rolls the whole import back instead of leaving it half-applied.
 */
import { z } from 'zod';
import type { Env } from '../../env';
import { bumpVersion } from '../../lib/cache';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { runAlone } from '../../lib/jobLock';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { findUserByEmail, normaliseEmail } from '../accounts/users';
import { activeGroupCount, importGroups, importGroupStmts } from './groups';
import { type ImportSource, parseImportSource } from './importParse';
import { courseNs, userCoursesNs } from '../courses/courses';
import { notifyRosterChanged } from '../live/liveClient';
import { enqueueEmail, enqueueEmails } from '../notify/enqueue';
import { activeStudentCount, bumpStatsRevStmt, isUniqueViolation, membershipOf, upsertStudentStmt } from './members';

// ── list (T-ROS-03) ─────────────────────────────────────
interface MemberRow {
  id: string;
  user_id: string;
  display_name: string;
  email: string;
  student_no: string | null;
  seat_no: number | null;
  course_role: string;
  joined_via: string;
  activated_at: number | null;
  created_at: number;
}

const toMemberJson = (r: MemberRow) => ({
  user_id: r.user_id,
  display_name: r.display_name,
  email: r.email,
  student_no: r.student_no,
  seat_no: r.seat_no,
  course_role: r.course_role,
  joined_via: r.joined_via,
  activated: r.activated_at !== null,
  joined_at: r.created_at,
});

export async function listMembers(
  env: Env,
  cid: string,
  q: { role: 'student' | 'staff'; cursor?: Cursor | undefined; limit: number },
): Promise<Page<ReturnType<typeof toMemberJson>>> {
  // Students order by seat number; staff by join time. `id` (= user id) breaks ties.
  const isStudent = q.role === 'student';
  const key = isStudent ? 'cm.seat_no' : 'cm.created_at';
  const after = q.cursor ? `AND (${key} > ?3 OR (${key} = ?3 AND cm.user_id > ?4))` : '';
  const { results } = await env.DB.prepare(
    `SELECT cm.user_id AS id, cm.user_id, u.display_name, u.email, cm.student_no, cm.seat_no, cm.course_role, cm.joined_via, u.activated_at, cm.created_at
       FROM course_members cm JOIN users u ON u.id = cm.user_id
      WHERE cm.course_id = ?1 AND cm.status = 'active' AND ${isStudent ? "cm.course_role = 'student'" : "cm.course_role IN ('owner', 'ta')"} ${after}
      ORDER BY ${key}, cm.user_id LIMIT ?2`,
  )
    .bind(cid, q.limit + 1, ...(q.cursor ? [q.cursor.k, q.cursor.id] : []))
    .all<MemberRow>();
  return toPage(results, q.limit, (r) => (isStudent ? (r.seat_no ?? 0) : r.created_at), toMemberJson);
}

// ── shared account creation ─────────────────────────────
function placeholderName(email: string): string {
  return (email.split('@')[0] ?? email).slice(0, 50) || email.slice(0, 50);
}

function createPendingUserStmt(env: Env, id: string, email: string, displayName: string, studentNo: string | null): D1PreparedStatement {
  const t = now();
  return env.DB.prepare(
    `INSERT INTO users (id, email, display_name, default_student_no, role, created_at, updated_at) VALUES (?, ?, ?, ?, 'student', ?, ?) ON CONFLICT DO NOTHING`,
  ).bind(id, email, displayName, studentNo, t, t);
}

export async function invalidateCourse(env: Env, cid: string, userIds: readonly string[]): Promise<void> {
  await Promise.all([
    bumpVersion(env, courseNs(cid)),
    ...userIds.map((u) => bumpVersion(env, userCoursesNs(u))),
    notifyRosterChanged(env, cid),
  ]);
}

// ── single add (T-ROS-01) ───────────────────────────────
export async function addMember(
  env: Env,
  cid: string,
  actorId: string,
  input: { email: string; display_name?: string | undefined; student_no?: string | undefined },
  meta: RequestMeta,
): Promise<{ user_id: string; created_account: boolean; already_member: boolean }> {
  const email = normaliseEmail(input.email);
  let user = await findUserByEmail(env, email);
  let created = false;
  if (user === null) {
    const id = uuidv7();
    await createPendingUserStmt(env, id, email, input.display_name ?? placeholderName(email), input.student_no ?? null).run();
    user = await findUserByEmail(env, email);
    created = user?.id === id;
  }
  if (user === null) throw new AppError('common.errInternal');
  if (user.role !== 'student') throw new AppError('roster.errNotStudentAccount');

  const existing = await membershipOf(env, cid, user.id);
  if (existing?.status === 'active') {
    if (existing.course_role !== 'student') throw new AppError('roster.errNotStudentAccount');
    return { user_id: user.id, created_account: false, already_member: true };
  }
  if ((await activeStudentCount(env, cid)) >= POLICY.ROSTER_MAX) throw new AppError('courses.errRosterFull');
  try {
    await env.DB.batch([
      upsertStudentStmt(env, cid, user.id, input.student_no ?? null, 'manual'),
      bumpStatsRevStmt(env, cid),
      auditStmt(env, {
        actorId,
        courseId: cid,
        action: 'roster.add',
        targetType: 'user',
        targetId: user.id,
        details: { created_account: created },
        ...meta,
      }),
    ]);
  } catch (e) {
    if (isUniqueViolation(e, 'student_no'))
      throw new AppError('common.errValidation', { extra: { fields: { student_no: 'roster.validation.studentNoTaken' } } });
    throw e;
  }
  if (user.activated_at === null) await enqueueEmail(env, 'activate', user.id);
  await invalidateCourse(env, cid, [user.id]);
  return { user_id: user.id, created_account: created, already_member: false };
}

// ── removal (T-ROS-04) ──────────────────────────────────
export async function removeMember(env: Env, cid: string, actorId: string, userId: string, meta: RequestMeta): Promise<void> {
  const existing = await membershipOf(env, cid, userId);
  if (existing === null || existing.status === 'removed') return; // idempotent
  if (existing.course_role !== 'student') throw new AppError('roster.errCannotRemoveStaff');
  await markRemoved(env, cid, actorId, userId, 'roster.remove', meta);
}

/**
 * A student leaves the course on their own (22.12): the same soft removal as T-ROS-04 (history kept,
 * groups left, the join code re-activates them). Allowed on archived courses too. Staff never get here
 * (the route only admits students).
 */
export async function leaveCourse(env: Env, cid: string, userId: string, meta: RequestMeta): Promise<void> {
  await markRemoved(env, cid, userId, userId, 'roster.leave', meta);
}

async function markRemoved(
  env: Env,
  cid: string,
  actorId: string,
  userId: string,
  action: 'roster.remove' | 'roster.leave',
  meta: RequestMeta,
): Promise<void> {
  const t = now();
  await env.DB.batch([
    env.DB.prepare(
      `UPDATE course_members SET status = 'removed', removed_at = ? WHERE course_id = ? AND user_id = ? AND status = 'active'`,
    ).bind(t, cid, userId),
    env.DB.prepare(`DELETE FROM group_members WHERE course_id = ? AND user_id = ?`).bind(cid, userId),
    bumpStatsRevStmt(env, cid),
    auditStmt(env, { actorId, courseId: cid, action, targetType: 'user', targetId: userId, ...meta }),
  ]);
  await invalidateCourse(env, cid, [userId]);
}

// ── import (T-ROS-02, T-ROS-05, T-ROS-06, T-ROS-10) ─────
export type RowStatus = 'new_account' | 'existing_account' | 'already_member' | 'error';

export interface PreviewRow {
  line: number;
  email: string;
  name: string;
  student_no: string | null;
  /** Default group from the file (T-ROS-10); null = no group. */
  group: string | null;
  status: RowStatus;
  error?: string;
}

export interface ImportGroup {
  name: string;
  rows: number;
  /** False when commit will create the group. */
  exists: boolean;
}

export interface ImportSummary {
  total: number;
  new_accounts: number;
  existing_accounts: number;
  already_members: number;
  errors: number;
}

const emailCheck = z.email();

export async function previewImport(env: Env, cid: string, actorId: string, source: string | ImportSource) {
  const src: ImportSource = typeof source === 'string' ? { csv: source } : source;
  const field = src.paste !== undefined ? 'paste' : 'csv';
  const parsed = parseImportSource(src);
  if (parsed.length === 0) throw new AppError('common.errValidation', { extra: { fields: { [field]: 'roster.validation.csvEmpty' } } });
  if (parsed.length > POLICY.ROSTER_MAX)
    throw new AppError('common.errValidation', {
      extra: { fields: { [field]: 'roster.validation.csvTooManyRows' }, max_rows: POLICY.ROSTER_MAX },
    });

  // Current course state, fetched once.
  const { results: members } = await env.DB.prepare(
    `SELECT u.email, cm.student_no, cm.course_role FROM course_members cm JOIN users u ON u.id = cm.user_id WHERE cm.course_id = ? AND cm.status = 'active'`,
  )
    .bind(cid)
    .all<{ email: string; student_no: string | null; course_role: string }>();
  const memberEmails = new Map(members.map((m) => [m.email, m.course_role]));
  const takenNos = new Set(members.filter((m) => m.student_no !== null).map((m) => m.student_no));

  const emails = [...new Set(parsed.map((p) => p.email).filter((e) => e !== ''))];
  const { results: accounts } = await env.DB.prepare(
    `SELECT email, role FROM users WHERE deleted_at IS NULL AND email IN (SELECT value FROM json_each(?))`,
  )
    .bind(JSON.stringify(emails))
    .all<{ email: string; role: string }>();
  const accountRole = new Map(accounts.map((a) => [a.email, a.role]));

  const seenEmails = new Set<string>();
  const seenNos = new Set<string>();
  const out: PreviewRow[] = parsed.map((p) => {
    const row: PreviewRow = { ...p, status: 'error' };
    const fail = (error: string): PreviewRow => ({ ...row, error });
    if (!emailCheck.safeParse(p.email).success || p.email.length > 254) return fail('roster.validation.invalidEmail');
    if (p.name.length > 50) return fail('roster.validation.nameTooLong');
    if (p.student_no !== null && p.student_no.length > 20) return fail('roster.validation.studentNoInvalid');
    if (p.group !== null && p.group.length > 30) return fail('roster.validation.groupNameTooLong');
    if (seenEmails.has(p.email)) return fail('roster.validation.duplicateEmail');
    seenEmails.add(p.email);
    const role = memberEmails.get(p.email);
    if (role !== undefined) return role === 'student' ? { ...row, status: 'already_member' } : fail('roster.validation.isStaff');
    if (p.student_no !== null) {
      if (seenNos.has(p.student_no) || takenNos.has(p.student_no)) return fail('roster.validation.duplicateStudentNo');
      seenNos.add(p.student_no);
    }
    const existing = accountRole.get(p.email);
    if (existing !== undefined && existing !== 'student') return fail('roster.validation.notStudentAccount');
    return { ...row, status: existing === undefined ? 'new_account' : 'existing_account' };
  });

  const summary: ImportSummary = {
    total: out.length,
    new_accounts: out.filter((r) => r.status === 'new_account').length,
    existing_accounts: out.filter((r) => r.status === 'existing_account').length,
    already_members: out.filter((r) => r.status === 'already_member').length,
    errors: out.filter((r) => r.status === 'error').length,
  };
  const groups = await importGroups(env, cid, out);
  if (groups.filter((g) => !g.exists).length + (await activeGroupCount(env, cid)) > POLICY.GROUPS_MAX)
    throw new AppError('common.errValidation', {
      extra: { fields: { [field]: 'group.validation.tooMany' }, max_groups: POLICY.GROUPS_MAX },
    });
  const id = uuidv7();
  const t = now();
  await env.DB.prepare(
    `INSERT INTO roster_imports (id, course_id, created_by, rows_json, summary_json, status, expires_at, created_at) VALUES (?, ?, ?, ?, ?, 'preview', ?, ?)`,
  )
    .bind(id, cid, actorId, JSON.stringify(out), JSON.stringify(summary), t + POLICY.ROSTER_IMPORT_PREVIEW_TTL, t)
    .run();
  return { import_id: id, expires_at: t + POLICY.ROSTER_IMPORT_PREVIEW_TTL, summary, groups, rows: out };
}

export async function commitImport(env: Env, importId: string, actorId: string, meta: RequestMeta) {
  const imp = await env.DB.prepare(`SELECT * FROM roster_imports WHERE id = ?`)
    .bind(importId)
    .first<{ course_id: string; rows_json: string; status: string; expires_at: number }>();
  if (imp === null) throw new AppError('common.errNotFound');
  const cid = imp.course_id;

  const res = await runAlone(env, `roster-import:${cid}`, async () => {
    const t = now();
    if (imp.status !== 'preview' || imp.expires_at <= t) throw new AppError('roster.errImportNotPending');
    const all = JSON.parse(imp.rows_json) as PreviewRow[];
    const rows = all.filter((r) => r.status === 'new_account' || r.status === 'existing_account');
    if ((await activeStudentCount(env, cid)) + rows.length > POLICY.ROSTER_MAX) throw new AppError('courses.errRosterFull');
    // T-ROS-10: every valid row with a group (new or already a member) is (re)assigned to it.
    const assign = all.filter((r) => r.status !== 'error' && r.group !== null).map((r) => ({ email: r.email, group: r.group }));
    const groupNames = [...new Set(assign.map((a) => a.group))];
    const newGroups = (await importGroups(env, cid, all)).filter((g) => !g.exists);
    if (newGroups.length + (await activeGroupCount(env, cid)) > POLICY.GROUPS_MAX) throw new AppError('group.errTooMany');

    const payload = JSON.stringify(
      rows.map((r) => ({ id: uuidv7(), email: r.email, name: r.name || placeholderName(r.email), student_no: r.student_no })),
    );
    const stmts = [
      // Only one commit can flip preview → committed; the rest of the batch is a no-op otherwise.
      env.DB.prepare(`UPDATE roster_imports SET status = 'committed' WHERE id = ? AND status = 'preview' AND expires_at > ?`).bind(
        importId,
        t,
      ),
      env.DB.prepare(
        `INSERT INTO users (id, email, display_name, default_student_no, role, created_at, updated_at)
         SELECT json_extract(value, '$.id'), json_extract(value, '$.email'), json_extract(value, '$.name'), json_extract(value, '$.student_no'), 'student', ?2, ?2
           FROM json_each(?1) WHERE (SELECT status FROM roster_imports WHERE id = ?3) = 'committed'
         ON CONFLICT DO NOTHING`,
      ).bind(payload, t, importId),
      env.DB.prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, student_no, joined_via, status, created_at)
         SELECT ?2, u.id, 'student', (SELECT COALESCE(MAX(seat_no), 0) FROM course_members WHERE course_id = ?2) + j.key + 1,
                json_extract(j.value, '$.student_no'), 'import', 'active', ?3
           FROM json_each(?1) j JOIN users u ON u.email = json_extract(j.value, '$.email') AND u.deleted_at IS NULL
          WHERE (SELECT status FROM roster_imports WHERE id = ?4) = 'committed'
         ON CONFLICT (course_id, user_id) DO UPDATE SET status = 'active', removed_at = NULL, seat_no = excluded.seat_no,
           joined_via = 'import', student_no = COALESCE(excluded.student_no, course_members.student_no)
         WHERE course_members.status = 'removed' AND course_members.course_role = 'student'`,
      ).bind(payload, cid, t, importId),
      ...(assign.length > 0 ? importGroupStmts(env, cid, importId, groupNames, JSON.stringify(assign), t) : []),
      bumpStatsRevStmt(env, cid),
      auditStmt(env, {
        actorId,
        courseId: cid,
        action: 'roster.import',
        targetType: 'roster_import',
        targetId: importId,
        details: { rows: rows.length, grouped: assign.length },
        ...meta,
      }),
    ];
    let results: D1Result[];
    try {
      results = await env.DB.batch(stmts);
    } catch (e) {
      if (isUniqueViolation(e)) throw new AppError('roster.errImportConflict');
      throw e;
    }
    if ((results[0]?.meta.changes ?? 0) === 0) throw new AppError('roster.errImportNotPending');

    const { results: affected } = await env.DB.prepare(
      `SELECT u.id, u.activated_at FROM users u WHERE u.deleted_at IS NULL AND u.email IN (SELECT json_extract(value, '$.email') FROM json_each(?))`,
    )
      .bind(payload)
      .all<{ id: string; activated_at: number | null }>();
    return {
      created_accounts: results[1]?.meta.changes ?? 0,
      added: results[2]?.meta.changes ?? 0,
      grouped: assign.length > 0 ? (results[results.length - 3]?.meta.changes ?? 0) : 0,
      userIds: affected.map((a) => a.id),
      pendingActivation: affected.filter((a) => a.activated_at === null).map((a) => a.id),
    };
  });
  if (!res.ran) throw new AppError('roster.errImportInProgress');
  await enqueueEmails(env, 'activate', res.result.pendingActivation);
  await invalidateCourse(env, cid, res.result.userIds);
  return {
    created_accounts: res.result.created_accounts,
    added: res.result.added,
    activation_emails: res.result.pendingActivation.length,
    grouped: res.result.grouped,
  };
}

// ── seat order (T-ROS-07) ───────────────────────────────
export type ReorderInput = { user_ids: string[] } | { user_id: string; after_user_id: string | null };

/**
 * Renumbers active students 1…n. Either the full order (`user_ids`, must list every active student exactly
 * once) or a move (`user_id` placed right after `after_user_id`; null = first). Two statements in one batch:
 * shift every seat out of the way (ux_cm_course_seat), then assign. Students who joined between the read and
 * the write keep their relative order after the listed ones, so seats stay unique.
 */
export async function reorderMembers(env: Env, cid: string, actorId: string, input: ReorderInput, meta: RequestMeta) {
  const { results } = await env.DB.prepare(
    `SELECT user_id FROM course_members WHERE course_id = ? AND course_role = 'student' AND status = 'active' ORDER BY COALESCE(seat_no, 1000000000), created_at, user_id`,
  )
    .bind(cid)
    .all<{ user_id: string }>();
  const current = results.map((r) => r.user_id);
  const known = new Set(current);
  let order: string[];
  if ('user_ids' in input) {
    if (input.user_ids.length !== current.length || !input.user_ids.every((u) => known.has(u)))
      throw new AppError('common.errValidation', { extra: { fields: { user_ids: 'roster.validation.reorderMismatch' } } });
    order = input.user_ids;
  } else {
    if (!known.has(input.user_id))
      throw new AppError('common.errValidation', { extra: { fields: { user_id: 'roster.validation.notMember' } } });
    if (input.after_user_id !== null && (!known.has(input.after_user_id) || input.after_user_id === input.user_id))
      throw new AppError('common.errValidation', { extra: { fields: { after_user_id: 'roster.validation.notMember' } } });
    order = current.filter((u) => u !== input.user_id);
    order.splice(input.after_user_id === null ? 0 : order.indexOf(input.after_user_id) + 1, 0, input.user_id);
  }
  const SHIFT = 1_000_000;
  await env.DB.batch([
    env.DB.prepare(
      `UPDATE course_members SET seat_no = seat_no + ?2 WHERE course_id = ?1 AND course_role = 'student' AND status = 'active' AND seat_no IS NOT NULL`,
    ).bind(cid, SHIFT),
    env.DB.prepare(
      `UPDATE course_members
          SET seat_no = COALESCE((SELECT j.key + 1 FROM json_each(?2) j WHERE j.value = course_members.user_id),
                                 json_array_length(?2) + COALESCE(seat_no - ?3, 0) + 1)
        WHERE course_id = ?1 AND course_role = 'student' AND status = 'active'`,
    ).bind(cid, JSON.stringify(order), SHIFT),
    bumpStatsRevStmt(env, cid),
    auditStmt(env, {
      actorId,
      courseId: cid,
      action: 'roster.reorder',
      targetType: 'course',
      targetId: cid,
      details: { students: order.length },
      ...meta,
    }),
  ]);
  await invalidateCourse(env, cid, []);
  return { students: order.map((user_id, i) => ({ user_id, seat_no: i + 1 })) };
}
