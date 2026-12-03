/** Sign-in methods of an account (SDD §22.15, migration 0008): at most one identity per provider. */
import { and, eq } from 'drizzle-orm';
import { createDb, userIdentities } from '../../db';
import type { Env } from '../../env';

export type IdentityProvider = 'google' | 'apple' | 'sso' | 'school';

/** The account this identity signs into, or null. */
export async function identityOwner(env: Env, provider: IdentityProvider, subject: string): Promise<string | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ id: userIdentities.userId })
    .from(userIdentities)
    .where(and(eq(userIdentities.provider, provider), eq(userIdentities.subject, subject)))
    .limit(1);
  return row?.id ?? null;
}

/** The subject of the account's identity at [provider], or null. */
export async function identityOf(env: Env, userId: string, provider: IdentityProvider): Promise<string | null> {
  const [row] = await createDb(env.UNICOU_DB)
    .select({ s: userIdentities.subject })
    .from(userIdentities)
    .where(and(eq(userIdentities.userId, userId), eq(userIdentities.provider, provider)))
    .limit(1);
  return row?.s ?? null;
}

/** GET /me/identities rows. */
export async function listIdentities(env: Env, userId: string) {
  const rows = await createDb(env.UNICOU_DB)
    .select({ provider: userIdentities.provider, email: userIdentities.email, created_at: userIdentities.createdAt })
    .from(userIdentities)
    .where(eq(userIdentities.userId, userId));
  return rows;
}
