/**
 * Audit trail (SDD §7 #21). auditInsert() returns a drizzle insert so it can join the business
 * write's db.batch (same transaction). Never put passwords, tokens, coordinates or e-mail addresses
 * in `details`.
 */
import { auditEvents, createDb, type Database } from '../../db';
import type { Env } from '../../env';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';

export interface AuditEntry {
  actorId: string | null;
  courseId?: string | null;
  /**
   * The school an administrator acted on, or in whose courses or people: what that school's administrators read. A row whose
   * target is a school has it anyway.
   */
  schoolId?: string | null;
  action: string;
  targetType?: string;
  targetId?: string;
  details?: Record<string, unknown>;
  ip?: string;
  ua?: string;
}

export const auditSchool = (e: AuditEntry): string | null => e.schoolId ?? (e.targetType === 'school' ? (e.targetId ?? null) : null);

export function auditInsert(db: Database, e: AuditEntry) {
  return db.insert(auditEvents).values({
    id: uuidv7(),
    actorId: e.actorId,
    courseId: e.courseId ?? null,
    schoolId: auditSchool(e),
    action: e.action,
    targetType: e.targetType ?? null,
    targetId: e.targetId ?? null,
    detailsJson: e.details ? JSON.stringify(e.details) : null,
    ip: e.ip ?? null,
    ua: e.ua?.slice(0, 200) ?? null,
    createdAt: now(),
  });
}

export async function audit(env: Env, e: AuditEntry): Promise<void> {
  await auditInsert(createDb(env.UNICOU_DB), e);
}

/** Request metadata for audit rows. */
export interface RequestMeta {
  ip?: string;
  ua?: string;
  /** See AuditEntry: set where an administrator's action concerns a school that the row's target does not name. */
  schoolId?: string | null;
}
