/**
 * Two accounts that may be one student (SDD §22.37), for course staff. Suspected, never acted on: merging is the
 * student's own action in their UniAuth account.
 *   student_no  the same student number (a join-code student whose number was already taken keeps it on their profile)
 *   name        the same name, and at least one of the two has no student number
 */
import { and, eq, inArray, isNull, or, sql } from 'drizzle-orm';
import { courseMembers, mergeRefusals as refusals, users, type Database } from '../../db';
import { read, type Read } from '../../db/read';
import { studentNoKeySql } from './studentNo';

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
export function suspectedDuplicates(db: Database, courseId: string): Read<Map<string, Duplicate[]>> {
  const students = db
    .select({
      user_id: users.id,
      display_name: users.displayName,
      email: users.email,
      activated_at: users.activatedAt,
      no: sql<string | null>`${studentNoKeySql(sql`COALESCE(${courseMembers.studentNo}, ${users.defaultStudentNo})`)}`,
    })
    .from(courseMembers)
    .innerJoin(users, eq(users.id, courseMembers.userId))
    .where(
      and(
        eq(courseMembers.courseId, courseId),
        eq(courseMembers.status, 'active'),
        eq(courseMembers.courseRole, 'student'),
        isNull(users.deletedAt),
      ),
    )
    .orderBy(courseMembers.seatNo, users.id);
  return read([students], ([rows]) => twinsOf(rows));
}

function twinsOf(results: readonly Row[]): Map<string, Duplicate[]> {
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
  /** The error code the merge was refused with (auth.errMergeBusy, …). */
  reason: string;
  at: number;
}

/** The latest refused account merge of each member of the course (whatever their status), if any. */
export function mergeRefusals(db: Database, courseId: string): Read<Map<string, MergeRefusal>> {
  const t = refusals;
  const members = db.select({ id: courseMembers.userId }).from(courseMembers).where(eq(courseMembers.courseId, courseId));
  const refused = db
    .select({ from: t.fromUserId, to: t.toUserId, reason: t.reason, at: t.createdAt })
    .from(t)
    .where(or(inArray(t.fromUserId, members), inArray(t.toUserId, members)))
    .orderBy(t.createdAt);
  return read([refused], ([rows]) => {
    const out = new Map<string, MergeRefusal>();
    for (const r of rows) for (const id of [r.from, r.to]) out.set(id, { reason: r.reason, at: r.at });
    return out;
  });
}
