/**
 * Audit trail (SDD §7 #21). auditStmt() returns a prepared statement so it can join the business
 * write's db.batch (same transaction). Never put passwords, tokens, coordinates or e-mail addresses
 * in `details`.
 */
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
  requestId?: string;
}

export function auditStmt(env: Env, e: AuditEntry): D1PreparedStatement {
  return env.DB.prepare(
    `INSERT INTO audit_events (id, actor_id, course_id, action, target_type, target_id, details_json, ip, ua, request_id, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  ).bind(
    uuidv7(),
    e.actorId,
    e.courseId ?? null,
    e.action,
    e.targetType ?? null,
    e.targetId ?? null,
    e.details ? JSON.stringify(e.details) : null,
    e.ip ?? null,
    e.ua?.slice(0, 200) ?? null,
    e.requestId ?? null,
    now(),
  );
}

export async function audit(env: Env, e: AuditEntry): Promise<void> {
  await auditStmt(env, e).run();
}

/** Request metadata for audit rows. */
export interface RequestMeta {
  ip?: string;
  ua?: string;
  requestId?: string;
}
