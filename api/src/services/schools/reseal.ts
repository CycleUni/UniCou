/**
 * SECRET_KEY rotation (SDD §22.46, runbook §8): the secrets sealed at rest (a school's SSO client secret and its
 * enrollment API token, an exam's SEB proctor password) are re-sealed under the new key while SECRET_KEY_PREVIOUS still opens them.
 */
import { and, eq, isNotNull } from 'drizzle-orm';
import { createDb, importSources, schoolRosterSources, schoolSso, writtenRows } from '../../db';
import { sebDb, sebSettings } from '../../db/seb';
import type { Env } from '../../env';
import { openSealed, requireSecret, sealSecret } from '../../lib/crypto';
import { log } from '../../lib/log';
import { ROSTER_TOKEN_INFO } from './rosterSource';
import { SSO_SECRET_INFO } from './sso';
import { PROCTOR_PASSWORD_INFO } from '../seb/settings';

/** The new sealed value, null when [sealed] needs nothing (already current) or opens under neither key. */
async function reseal(env: Env, info: string, sealed: string, owner: Record<string, string>): Promise<string | null> {
  const opened = await openSealed(env, info, sealed);
  if (opened === null) {
    log('error', { msg: 'secret.cannot_be_opened', info, ...owner });
    return null;
  }
  return opened.previous ? sealSecret(requireSecret(env.SECRET_KEY), info, opened.plaintext) : null;
}

/** A no-op unless SECRET_KEY_PREVIOUS is set. One row per school and kind, so every run does them all. */
export async function resealSecrets(env: Env): Promise<number> {
  if (!env.SECRET_KEY_PREVIOUS) return 0;
  const db = createDb(env.UNICOU_DB);
  let n = 0;
  const sso = await db
    .select({ schoolId: schoolSso.schoolId, sealed: schoolSso.clientSecretSealed })
    .from(schoolSso)
    .where(isNotNull(schoolSso.clientSecretSealed));
  for (const row of sso) {
    const old = row.sealed ?? '';
    const next = await reseal(env, SSO_SECRET_INFO, old, { school_id: row.schoolId });
    if (next === null) continue;
    // Matching the old value: an admin who saved a new secret meanwhile keeps it.
    const res = await db
      .update(schoolSso)
      .set({ clientSecretSealed: next })
      .where(and(eq(schoolSso.schoolId, row.schoolId), eq(schoolSso.clientSecretSealed, old)));
    n += writtenRows(res);
  }
  const sources = await db
    .select({ schoolId: schoolRosterSources.schoolId, sealed: schoolRosterSources.tokenSealed })
    .from(schoolRosterSources)
    .where(isNotNull(schoolRosterSources.tokenSealed));
  for (const row of sources) {
    const old = row.sealed ?? '';
    const next = await reseal(env, ROSTER_TOKEN_INFO, old, { school_id: row.schoolId });
    if (next === null) continue;
    const res = await db
      .update(schoolRosterSources)
      .set({ tokenSealed: next })
      .where(and(eq(schoolRosterSources.schoolId, row.schoolId), eq(schoolRosterSources.tokenSealed, old)));
    n += writtenRows(res);
  }
  // The tokens of import sources (migration 0046), under the same purpose.
  const imports = await db
    .select({ id: importSources.id, sealed: importSources.secretSealed })
    .from(importSources)
    .where(isNotNull(importSources.secretSealed));
  for (const row of imports) {
    const old = row.sealed ?? '';
    const next = await reseal(env, ROSTER_TOKEN_INFO, old, { source_id: row.id });
    if (next === null) continue;
    const res = await db
      .update(importSources)
      .set({ secretSealed: next })
      .where(and(eq(importSources.id, row.id), eq(importSources.secretSealed, old)));
    n += writtenRows(res);
  }
  const seb = sebDb(env.UNICOU_DB);
  const exams = await seb
    .select({ activityId: sebSettings.activityId, sealed: sebSettings.proctorPasswordSealed })
    .from(sebSettings)
    .where(isNotNull(sebSettings.proctorPasswordSealed));
  for (const row of exams) {
    const old = row.sealed ?? '';
    const next = await reseal(env, PROCTOR_PASSWORD_INFO, old, { activity_id: row.activityId });
    if (next === null) continue;
    const res = await seb
      .update(sebSettings)
      .set({ proctorPasswordSealed: next })
      .where(and(eq(sebSettings.activityId, row.activityId), eq(sebSettings.proctorPasswordSealed, old)));
    n += writtenRows(res);
  }
  return n;
}
