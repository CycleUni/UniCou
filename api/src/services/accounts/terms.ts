/**
 * Consent to the Terms of Service and Privacy Policy (migration 0001). The documents are published separately
 * (vars PRIVACY_URL / TERMS_URL) and carry POLICY.TERMS_VERSION (see termsVersion.ts for the version in force with
 * UniAuth accounts); accepting records that version and the time.
 */
import { createDb, userConsents, runBatch, writtenRows } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { currentTermsVersion } from './termsVersion';
import { acceptInUniauth, uniauthEnabled } from './uniauth';
import { auditInsert, type RequestMeta } from '../admin/audit';

/**
 * Records that [userId] accepted [version]. The client sends the version it showed, so a document that changed
 * while it was open is not accepted unseen (409 auth.errTermsOutdated). Accepting again keeps the first time.
 */
export async function acceptTerms(env: Env, userId: string, version: string, meta: RequestMeta): Promise<void> {
  const current = await currentTermsVersion(env);
  if (version !== current) throw new AppError('auth.errTermsOutdated', { extra: { version: current } });
  if (uniauthEnabled(env)) await acceptInUniauth(env, userId);
  const db = createDb(env.UNICOU_DB);
  const insert = await db.insert(userConsents).values({ userId, version, acceptedAt: now() }).onConflictDoNothing();
  if (writtenRows(insert) === 0) return;
  await runBatch(db, [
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
