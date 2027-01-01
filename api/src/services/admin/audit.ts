/**
 * Audit trail (SDD §7 #21). auditInsert() returns a drizzle insert so it can join the business
 * write's db.batch (same transaction). Never put passwords, tokens, coordinates or e-mail addresses
 * in `details`.
 */
import { sql, type SQL } from 'drizzle-orm';
import { auditEvents, createDb, type Database } from '../../db';
import type { Env } from '../../env';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';

export interface AuditEntry {
  actorId: string | null;
  courseId?: string | null;
  action: string;
  targetType?: string;
  targetId?: string;
  details?: Record<string, unknown>;
  ip?: string;
  ua?: string;
}

const auditRow = (e: AuditEntry) => ({
  id: uuidv7(),
  actorId: e.actorId,
  courseId: e.courseId ?? null,
  action: e.action,
  targetType: e.targetType ?? null,
  targetId: e.targetId ?? null,
  detailsJson: e.details ? JSON.stringify(e.details) : null,
  ip: e.ip ?? null,
  ua: e.ua?.slice(0, 200) ?? null,
  createdAt: now(),
});

export function auditInsert(db: Database, e: AuditEntry) {
  return db.insert(auditEvents).values(auditRow(e));
}

/** `auditInsert` beside a write that may be refused (`writeCounted`): no row unless `when` holds. */
export function auditInsertIf(db: Database, e: AuditEntry, when: SQL) {
  const r = auditRow(e);
  return db.insert(auditEvents).select(
    sql`SELECT ${r.id}::text, ${r.actorId}::text, ${r.courseId}::text, ${r.action}::text, ${r.targetType}::text, ${r.targetId}::text,
               ${r.detailsJson}::text, ${r.ip}::text, ${r.ua}::text, ${r.createdAt}::bigint WHERE ${when}`,
  );
}

export async function audit(env: Env, e: AuditEntry): Promise<void> {
  await auditInsert(createDb(env.UNICOU_DB), e);
}

/** Request metadata for audit rows. */
export interface RequestMeta {
  ip?: string;
  ua?: string;
}
