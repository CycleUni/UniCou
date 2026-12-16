/**
 * The terms version users must have accepted. It is POLICY.TERMS_VERSION; once UniAuth has announced a new version of
 * its documents (`consent.changed`, AUTH_BACKEND=uniauth, SDD §22.39) the time of the latest announcement is appended,
 * so every earlier acceptance stops counting without being deleted. The table is empty with local accounts.
 */
import { sql } from 'drizzle-orm';
import { createDb, uniauthTerms } from '../../db';
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';

/** The same value as currentTermsVersion, inside a query (no extra round trip on every request). */
export const effectiveTermsVersion = sql<string>`(${POLICY.TERMS_VERSION} || COALESCE('+' || (SELECT MAX(changed_at) FROM uniauth_terms), ''))`;

export async function currentTermsVersion(env: Env): Promise<string> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ rev: sql<number | null>`MAX(${uniauthTerms.changedAt})` })
    .from(uniauthTerms);
  return row?.rev == null ? POLICY.TERMS_VERSION : `${POLICY.TERMS_VERSION}+${row.rev}`;
}

/** The documents UniCou users agree to: the CycleUni account terms and UniCou's own. */
const DOCUMENTS = new Set(['cycleuni', 'unicou']);

/** UniAuth published [version] of [document]. The same version announced again changes nothing. */
export async function recordTermsVersion(env: Env, document: string, version: string): Promise<void> {
  if (!DOCUMENTS.has(document)) return;
  await createDb(env.UNICOU_DB)
    .insert(uniauthTerms)
    .values({ document, version, changedAt: now() })
    .onConflictDoUpdate({
      target: uniauthTerms.document,
      set: { version, changedAt: now() },
      setWhere: sql`${uniauthTerms.version} != ${version}`,
    });
}
