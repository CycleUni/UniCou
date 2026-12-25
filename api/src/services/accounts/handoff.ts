/**
 * The one-time code a native sign-in through the browser ends with (SDD §22.20): made at the callback, bound to the app's PKCE
 * challenge, traded once by the app with its verifier for a session (schoolSso.ts) or as a proof of who is there (auth.ts).
 */
import { and, eq, gt, isNull } from 'drizzle-orm';
import { createDb, ssoHandoffs } from '../../db';
import type { Env } from '../../env';
import { randomToken, sha256B64Url, sha256Hex, timingSafeEqual } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';

const HANDOFF_TTL_MS = 2 * 60 * 1000;

const enc = new TextEncoder();
export const sameHash = (a: string, b: string) => timingSafeEqual(enc.encode(a), enc.encode(b));

export async function createHandoff(
  env: Env,
  userId: string,
  bindingHash: string,
  created: boolean,
  /** Through UniAuth: what the session it is traded for will start with. */
  uniauth?: { tokenVersion: number; provenAt: number | undefined },
): Promise<string> {
  const code = randomToken();
  const t = now();
  await createDb(env.UNICOU_DB)
    .insert(ssoHandoffs)
    .values({
      codeHash: await sha256Hex(code),
      userId,
      bindingHash,
      created,
      authTokenVersion: uniauth?.tokenVersion ?? null,
      provenAt: uniauth?.provenAt ?? null,
      expiresAt: t + HANDOFF_TTL_MS,
      createdAt: t,
    });
  return code;
}

/** Consumed once (atomic), even when the verifier is wrong. */
export async function consumeHandoff(env: Env, input: { code: string; verifier: string }) {
  const t = now();
  const [row] = await createDb(env.UNICOU_DB)
    .update(ssoHandoffs)
    .set({ consumedAt: t })
    .where(and(eq(ssoHandoffs.codeHash, await sha256Hex(input.code)), isNull(ssoHandoffs.consumedAt), gt(ssoHandoffs.expiresAt, t)))
    .returning();
  if (row === undefined || !sameHash(await sha256B64Url(input.verifier), row.bindingHash))
    throw new AppError('auth.errSchoolHandoffInvalid');
  return row;
}
