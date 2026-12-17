/**
 * Two accounts that may be one student (SDD §22.37), for course staff. Suspected, never acted on: merging is the
 * student's own action in their UniAuth account.
 *   student_no  the same student number (a join-code student whose number was already taken keeps it on their profile)
 *   name        the same name, and at least one of the two has no student number
 */
import { or, sql } from 'drizzle-orm';
import { createDb, mergeRefusals as refusals, rowsOf } from '../../db';
import type { Env } from '../../env';
import { inList } from '../../lib/sql';

export interface Duplicate {
  user_id: string;
  display_name: string;
  email: string;
  activated: boolean;
  reason: 'student_no' | 'name';
}

interface Row {
  user_id: string;
  display_name: string;
  email: string;
  activated_at: number | null;
  no: string | null;
}

/** Every active student of the course that has a suspected twin → the twins. */
export async function suspectedDuplicates(env: Env, courseId: string): Promise<Map<string, Duplicate[]>> {
  const results = await rowsOf<Row>(
    createDb(env.UNICOU_DB),
    sql`SELECT u.id AS user_id, u.display_name, u.email, u.activated_at,
            UPPER(TRIM(COALESCE(m.student_no, u.default_student_no))) AS no
       FROM course_members m JOIN users u ON u.id = m.user_id
      WHERE m.course_id = ${courseId} AND m.status = 'active' AND m.course_role = 'student' AND u.deleted_at IS NULL
      ORDER BY m.seat_no, u.id`,
  );
  const out = new Map<string, Duplicate[]>();
  const link = (a: Row, b: Row, reason: Duplicate['reason']) => {
    const list = out.get(a.user_id) ?? [];
    if (list.some((d) => d.user_id === b.user_id)) return;
    list.push({ user_id: b.user_id, display_name: b.display_name, email: b.email, activated: b.activated_at !== null, reason });
    out.set(a.user_id, list);
  };
  const pairs = (key: (r: Row) => string, reason: Duplicate['reason'], match: (a: Row, b: Row) => boolean) => {
    const groups = new Map<string, Row[]>();
    for (const r of results) {
      const k = key(r);
      if (k === '') continue;
      const group = groups.get(k) ?? [];
      for (const other of group) {
        if (!match(r, other)) continue;
        link(r, other, reason);
        link(other, r, reason);
      }
      groups.set(k, [...group, r]);
    }
  };
  pairs(
    (r) => r.no ?? '',
    'student_no',
    () => true,
  );
  pairs(
    (r) => r.display_name.trim().toLowerCase(),
    'name',
    (a, b) => !a.no || !b.no,
  );
  return out;
}

export interface MergeRefusal {
  /** The error code the merge was refused with (auth.errMergeSharedCourse, auth.errMergeBusy, …). */
  reason: string;
  at: number;
}

/** The latest refused account merge of each of these users, if any. */
export async function mergeRefusals(env: Env, userIds: readonly string[]): Promise<Map<string, MergeRefusal>> {
  const out = new Map<string, MergeRefusal>();
  if (userIds.length === 0) return out;
  const t = refusals;
  const rows = await createDb(env.UNICOU_DB)
    .select({ from: t.fromUserId, to: t.toUserId, reason: t.reason, at: t.createdAt })
    .from(t)
    .where(or(inList(t.fromUserId, userIds), inList(t.toUserId, userIds)))
    .orderBy(t.createdAt);
  const wanted = new Set(userIds);
  for (const r of rows) for (const id of [r.from, r.to]) if (wanted.has(id)) out.set(id, { reason: r.reason, at: r.at });
  return out;
}
