/**
 * Roster (T-ROS-01～04, D-13): list with cursors, single add, CSV import preview/commit, removal.
 * Unknown e-mails become unactivated accounts (password NULL) and receive an activation link by mail.
 * Commit runs under JobLock `roster-import:<cid>` and as ONE db.batch, so a conflicting concurrent
 * write rolls the whole import back instead of leaving it half-applied.
 */
import { z } from 'zod';
import type { Env } from '../../env';
import { bumpVersion } from '../../lib/cache';
import { parseCsv } from '../../lib/csv';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { runAlone } from '../../lib/jobLock';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { findUserByEmail, normaliseEmail } from '../accounts/users';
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

async function invalidateCourse(env: Env, cid: string, userIds: readonly string[]): Promise<void> {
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
  const t = now();
  await env.DB.batch([
    env.DB.prepare(
      `UPDATE course_members SET status = 'removed', removed_at = ? WHERE course_id = ? AND user_id = ? AND status = 'active'`,
    ).bind(t, cid, userId),
    bumpStatsRevStmt(env, cid),
    auditStmt(env, { actorId, courseId: cid, action: 'roster.remove', targetType: 'user', targetId: userId, ...meta }),
  ]);
  await invalidateCourse(env, cid, [userId]);
}

// ── CSV import (T-ROS-02) ───────────────────────────────
const HEADER_ALIASES: Record<string, 'name' | 'email' | 'student_no'> = {
  name: 'name',
  姓名: 'name',
  display_name: 'name',
  email: 'email',
  'e-mail': 'email',
  電子郵件: 'email',
  信箱: 'email',
  student_no: 'student_no',
  學號: 'student_no',
};

export type RowStatus = 'new_account' | 'existing_account' | 'already_member' | 'error';

export interface PreviewRow {
  line: number;
  email: string;
  name: string;
  student_no: string | null;
  status: RowStatus;
  error?: string;
}

export interface ImportSummary {
  total: number;
  new_accounts: number;
  existing_accounts: number;
  already_members: number;
  errors: number;
}

const emailCheck = z.email();

export async function previewImport(env: Env, cid: string, actorId: string, csvText: string) {
  const rows = parseCsv(csvText);
  const header = (rows[0] ?? []).map((h) => HEADER_ALIASES[h.trim().toLowerCase()] ?? HEADER_ALIASES[h.trim()]);
  const col = (k: 'name' | 'email' | 'student_no') => header.indexOf(k);
  if (col('email') < 0)
    throw new AppError('common.errValidation', { extra: { fields: { csv: 'roster.validation.csvMissingEmailColumn' } } });
  const data = rows.slice(1);
  if (data.length === 0) throw new AppError('common.errValidation', { extra: { fields: { csv: 'roster.validation.csvEmpty' } } });
  if (data.length > POLICY.ROSTER_MAX)
    throw new AppError('common.errValidation', {
      extra: { fields: { csv: 'roster.validation.csvTooManyRows' }, max_rows: POLICY.ROSTER_MAX },
    });

  // Current course state, fetched once.
  const { results: members } = await env.DB.prepare(
    `SELECT u.email, cm.student_no, cm.course_role FROM course_members cm JOIN users u ON u.id = cm.user_id WHERE cm.course_id = ? AND cm.status = 'active'`,
  )
    .bind(cid)
    .all<{ email: string; student_no: string | null; course_role: string }>();
  const memberEmails = new Map(members.map((m) => [m.email, m.course_role]));
  const takenNos = new Set(members.filter((m) => m.student_no !== null).map((m) => m.student_no));

  const parsed = data.map((cells, i) => {
    const get = (k: 'name' | 'email' | 'student_no') => (col(k) >= 0 ? (cells[col(k)] ?? '').trim() : '');
    return { line: i + 2, email: normaliseEmail(get('email')), name: get('name'), student_no: get('student_no') || null };
  });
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
  const id = uuidv7();
  const t = now();
  await env.DB.prepare(
    `INSERT INTO roster_imports (id, course_id, created_by, rows_json, summary_json, status, expires_at, created_at) VALUES (?, ?, ?, ?, ?, 'preview', ?, ?)`,
  )
    .bind(id, cid, actorId, JSON.stringify(out), JSON.stringify(summary), t + POLICY.ROSTER_IMPORT_PREVIEW_TTL, t)
    .run();
  return { import_id: id, expires_at: t + POLICY.ROSTER_IMPORT_PREVIEW_TTL, summary, rows: out };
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
    const rows = (JSON.parse(imp.rows_json) as PreviewRow[]).filter((r) => r.status === 'new_account' || r.status === 'existing_account');
    if ((await activeStudentCount(env, cid)) + rows.length > POLICY.ROSTER_MAX) throw new AppError('courses.errRosterFull');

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
      bumpStatsRevStmt(env, cid),
      auditStmt(env, {
        actorId,
        courseId: cid,
        action: 'roster.import',
        targetType: 'roster_import',
        targetId: importId,
        details: { rows: rows.length },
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
      userIds: affected.map((a) => a.id),
      pendingActivation: affected.filter((a) => a.activated_at === null).map((a) => a.id),
    };
  });
  if (!res.ran) throw new AppError('roster.errImportInProgress');
  await enqueueEmails(env, 'activate', res.result.pendingActivation);
  await invalidateCourse(env, cid, res.result.userIds);
  return { created_accounts: res.result.created_accounts, added: res.result.added, activation_emails: res.result.pendingActivation.length };
}
