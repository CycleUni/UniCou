/**
 * Consent to the Terms of Service and Privacy Policy (migration 0001). The documents are published separately
 * (vars PRIVACY_URL / TERMS_URL) and carry POLICY.TERMS_VERSION; accepting records that version and the time.
 */
import { createDb, userConsents } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { acceptInUniauth, uniauthEnabled } from './uniauth';
import { auditInsert, type RequestMeta } from '../admin/audit';

/**
 * Records that [userId] accepted [version]. The client sends the version it showed, so a document that changed
 * while it was open is not accepted unseen (409 auth.errTermsOutdated). Accepting again keeps the first time.
 */
export async function acceptTerms(env: Env, userId: string, version: string, meta: RequestMeta): Promise<void> {
  if (version !== POLICY.TERMS_VERSION) throw new AppError('auth.errTermsOutdated', { extra: { version: POLICY.TERMS_VERSION } });
  if (uniauthEnabled(env)) await acceptInUniauth(env, userId);
  const db = createDb(env.UNICOU_DB);
  const insert = await db.insert(userConsents).values({ userId, version, acceptedAt: now() }).onConflictDoNothing();
  if (insert.meta.changes === 0) return;
  await db.batch([
    auditInsert(db, {
      actorId: userId,
      action: 'account.terms_accept',
      targetType: 'user',
      targetId: userId,
      details: { version },
      ...meta,
    }),
  ]);
}
