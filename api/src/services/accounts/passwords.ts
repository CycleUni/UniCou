/**
 * PBKDF2-SHA256 password hashing (SDD §7 #7, carried over): 100k iterations (Workers' maximum), 16-byte salt,
 * 32-byte hash, constant-time verify, needsRehash when parameters fall behind policy, and a dummy
 * verify for unknown accounts so response time does not reveal whether an e-mail exists.
 */
import { fromBase64Url, randomBytes, timingSafeEqual, toBase64Url } from '../../lib/crypto';
import { POLICY } from '../../lib/policy';

export interface PasswordParams {
  alg: 'pbkdf2-sha256';
  iter: number;
  salt: string;
}

const enc = new TextEncoder();

async function derive(password: string, salt: Uint8Array, iter: number): Promise<Uint8Array> {
  const key = await crypto.subtle.importKey('raw', enc.encode(password), 'PBKDF2', false, ['deriveBits']);
  return new Uint8Array(await crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-256', salt, iterations: iter }, key, 256));
}

export async function hashPassword(password: string): Promise<{ hash: string; params: string }> {
  const salt = randomBytes(16);
  const iter = POLICY.PBKDF2_ITERATIONS;
  const hash = toBase64Url(await derive(password, salt, iter));
  const params: PasswordParams = { alg: 'pbkdf2-sha256', iter, salt: toBase64Url(salt) };
  return { hash, params: JSON.stringify(params) };
}

function parseParams(raw: string | null): PasswordParams | null {
  if (raw === null) return null;
  try {
    const p = JSON.parse(raw) as Partial<PasswordParams>;
    if (p.alg === 'pbkdf2-sha256' && typeof p.iter === 'number' && typeof p.salt === 'string') return p as PasswordParams;
  } catch {
    // fall through
  }
  return null;
}

export async function verifyPassword(password: string, hash: string | null, paramsRaw: string | null): Promise<boolean> {
  const params = parseParams(paramsRaw);
  if (hash === null || params === null) {
    await dummyVerify(password);
    return false;
  }
  const got = await derive(password, fromBase64Url(params.salt), params.iter);
  return timingSafeEqual(got, fromBase64Url(hash));
}

export function needsRehash(paramsRaw: string | null): boolean {
  const p = parseParams(paramsRaw);
  return p === null || p.iter < POLICY.PBKDF2_ITERATIONS;
}

const DUMMY_SALT = new Uint8Array(16);

/** Same cost as a real verify; result discarded. */
export async function dummyVerify(password: string): Promise<void> {
  await derive(password, DUMMY_SALT, POLICY.PBKDF2_ITERATIONS);
}
