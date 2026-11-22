/**
 * Teaching assistants (T-AUTH-02; SDD §6.6, D-11). Owner only (route guard).
 *  - Invite by e-mail. Unknown e-mail → a new account with global role `ta`, no password, and an
 *    activation link (D-13 flow, `activate` template). No `ta_` accounts are made (D-11).
 *  - Existing accounts must be global `ta` or `teacher` (teachers may assist in others' courses);
 *    student and admin accounts are refused with tas.errNotEligible (a student account cannot hold a
 *    staff seat; admins have no course rights by design). The owner cannot invite themselves.
 *  - Already an active TA → 200 (idempotent). A removed TA is re-activated.
 *  - Removal flips course_members.status to `removed` (history kept) and closes the TA's live sockets.
 */
import type { Env } from '../../env';
import { bumpVersion } from '../../lib/cache';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { normaliseEmail, findUserByEmail } from '../accounts/users';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { courseNs, userCoursesNs } from '../courses/courses';
import { liveStub } from '../live/liveClient';
import { enqueueEmail } from '../notify/enqueue';
import { membershipOf } from './members';

interface TaRow {
  user_id: string;
  email: string;
  display_name: string;
  role: string;
  activated_at: number | null;
  joined_via: string;
  created_at: number;
}

const toTaJson = (r: TaRow) => ({
  user_id: r.user_id,
  email: r.email,
  display_name: r.display_name,
  global_role: r.role,
  activated: r.activated_at !== null,
  added_at: r.created_at,
});

export async function listTas(env: Env, cid: string) {
  const { results } = await env.DB.prepare(
    `SELECT cm.user_id, u.email, u.display_name, u.role, u.activated_at, cm.joined_via, cm.created_at
       FROM course_members cm JOIN users u ON u.id = cm.user_id
      WHERE cm.course_id = ? AND cm.course_role = 'ta' AND cm.status = 'active'
      ORDER BY cm.created_at, cm.user_id`,
  )
    .bind(cid)
    .all<TaRow>();
  return { results: results.map(toTaJson) };
}

function placeholderName(email: string): string {
  return (email.split('@')[0] ?? email).slice(0, 50) || email.slice(0, 50);
}

export async function addTa(
  env: Env,
  cid: string,
  actorId: string,
  input: { email: string; display_name?: string | undefined },
  meta: RequestMeta,
): Promise<{ ta: ReturnType<typeof toTaJson>; created_account: boolean; already_member: boolean }> {
  const email = normaliseEmail(input.email);
  let user = await findUserByEmail(env, email);
  let created = false;
  if (user === null) {
    const id = uuidv7();
    const t = now();
    await env.DB.prepare(
      `INSERT INTO users (id, email, display_name, role, created_at, updated_at) VALUES (?, ?, ?, 'ta', ?, ?) ON CONFLICT DO NOTHING`,
    )
      .bind(id, email, input.display_name ?? placeholderName(email), t, t)
      .run();
    user = await findUserByEmail(env, email);
    created = user?.id === id;
  }
  if (user === null) throw new AppError('common.errInternal');
  if (user.id === actorId) throw new AppError('tas.errIsOwner');
  if (user.role !== 'ta' && user.role !== 'teacher') throw new AppError('tas.errNotEligible');

  const existing = await membershipOf(env, cid, user.id);
  let already = false;
  if (existing?.status === 'active') {
    if (existing.course_role === 'owner') throw new AppError('tas.errIsOwner');
    if (existing.course_role !== 'ta') throw new AppError('tas.errNotEligible');
    already = true;
  } else if (existing !== null && existing.course_role !== 'ta') {
    // A removed student seat cannot be turned into a staff seat (keeps the student's history intact).
    throw new AppError('tas.errNotEligible');
  } else {
    const t = now();
    await env.DB.batch([
      env.DB.prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, joined_via, status, created_at)
         VALUES (?1, ?2, 'ta', 'invite', 'active', ?3)
         ON CONFLICT (course_id, user_id) DO UPDATE SET status = 'active', removed_at = NULL, joined_via = 'invite'
         WHERE course_members.status = 'removed' AND course_members.course_role = 'ta'`,
      ).bind(cid, user.id, t),
      auditStmt(env, {
        actorId,
        courseId: cid,
        action: 'course.ta_add',
        targetType: 'user',
        targetId: user.id,
        details: { created_account: created },
        ...meta,
      }),
    ]);
    await Promise.all([bumpVersion(env, userCoursesNs(user.id)), bumpVersion(env, courseNs(cid))]);
  }
  // Pending accounts (new or never activated) get a fresh activation link on every invite.
  if (user.activated_at === null && user.is_banned === 0) await enqueueEmail(env, 'activate', user.id);

  const row = await env.DB.prepare(
    `SELECT cm.user_id, u.email, u.display_name, u.role, u.activated_at, cm.joined_via, cm.created_at
       FROM course_members cm JOIN users u ON u.id = cm.user_id WHERE cm.course_id = ? AND cm.user_id = ?`,
  )
    .bind(cid, user.id)
    .first<TaRow>();
  if (row === null) throw new AppError('common.errInternal');
  return { ta: toTaJson(row), created_account: created, already_member: already };
}

export async function removeTa(env: Env, cid: string, actorId: string, userId: string, meta: RequestMeta): Promise<void> {
  const existing = await membershipOf(env, cid, userId);
  if (existing === null || existing.course_role !== 'ta') throw new AppError('common.errNotFound');
  if (existing.status === 'removed') return; // idempotent
  const t = now();
  await env.DB.batch([
    env.DB.prepare(
      `UPDATE course_members SET status = 'removed', removed_at = ? WHERE course_id = ? AND user_id = ? AND course_role = 'ta' AND status = 'active'`,
    ).bind(t, cid, userId),
    auditStmt(env, { actorId, courseId: cid, action: 'course.ta_remove', targetType: 'user', targetId: userId, ...meta }),
  ]);
  await Promise.all([bumpVersion(env, userCoursesNs(userId)), bumpVersion(env, courseNs(cid))]);
  try {
    await liveStub(env, cid).kick({ userId, code: 4003 });
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'live.kick_failed', course_id: cid, err: String(e) }));
  }
}
