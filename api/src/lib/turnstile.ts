/** Turnstile siteverify (SDD §7 #15): fail closed, 5 s timeout. */
import type { Env } from '../env';
import { AppError } from './errors';
import { fetchWithTimeout } from './http';
import { POLICY } from './policy';

const SITEVERIFY = 'https://challenges.cloudflare.com/turnstile/v0/siteverify';

export async function verifyTurnstile(env: Env, token: string | undefined, ip: string | undefined): Promise<void> {
  if (token === undefined || token === '' || token.length > 2048) throw new AppError('auth.errTurnstileFailed');
  if (!env.TURNSTILE_SECRET) {
    console.error(JSON.stringify({ level: 'error', msg: 'TURNSTILE_SECRET not configured; failing closed' }));
    throw new AppError('auth.errTurnstileFailed');
  }
  const body = new FormData();
  body.set('secret', env.TURNSTILE_SECRET);
  body.set('response', token);
  if (ip !== undefined) body.set('remoteip', ip);
  try {
    const res = await fetchWithTimeout(SITEVERIFY, { method: 'POST', body }, POLICY.TURNSTILE_TIMEOUT);
    const data = await res.json<{ success?: boolean }>();
    if (res.ok && data.success === true) return;
  } catch {
    // timeout / network / bad JSON → fail closed
  }
  throw new AppError('auth.errTurnstileFailed');
}
