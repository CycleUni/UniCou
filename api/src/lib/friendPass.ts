/**
 * Friend pass (SDD §22.13): a short-lived QR code that says whose it is, shown on the friends page so a person
 * next to you can send you a friend request. Ported from UniBooks' member pass; nothing about it is stored.
 *
 *   <user id>.<time step>.<first 16 bytes of HMAC-SHA256("<user id>:<time step>"), hex>
 *
 * A step is POLICY.FRIEND_PASS_STEP long. The key is HKDF(SECRET_KEY, info "unicou/friend-pass"), apart from the
 * JWT and attendance-code keys, so a pass can never stand in for a session. verifyFriendPass checks the signature
 * of every well-formed pass and reports a stale step separately ('expired', with the holder), because whether a
 * stale pass is still good depends on the holder (friend_requests_open): the caller decides.
 */
import { derivedHmacKey, hmacSign, requireSecret, timingSafeEqual } from './crypto';
import { POLICY } from './policy';

export const FRIEND_PASS_INFO = 'unicou/friend-pass';
const SIGNATURE_BYTES = 16;
const PASS_RE = /^([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.(\d{1,12})\.([0-9a-f]{32})$/;

export interface FriendPass {
  token: string;
  step_seconds: number;
  /** Until the step ends, measured on this server: the client's clock may be off. */
  expires_in_ms: number;
}

export type FriendPassCheck =
  | { valid: true; userId: string; step: number }
  | { valid: false; reason: 'malformed' | 'bad_signature' }
  /** Genuine (signature checks out) but its step is not within one of now. */
  | { valid: false; reason: 'expired'; userId: string; step: number };

export function passStep(nowMs: number): number {
  return Math.floor(nowMs / POLICY.FRIEND_PASS_STEP);
}

async function signature(secret: string | undefined, userId: string, step: number): Promise<Uint8Array> {
  const key = await derivedHmacKey(requireSecret(secret), FRIEND_PASS_INFO);
  return (await hmacSign(key, `${userId}:${step}`)).slice(0, SIGNATURE_BYTES);
}

const hex = (b: Uint8Array) => Array.from(b, (x) => x.toString(16).padStart(2, '0')).join('');

export async function issueFriendPass(secret: string | undefined, userId: string, nowMs = Date.now()): Promise<FriendPass> {
  const step = passStep(nowMs);
  return {
    token: `${userId}.${step}.${hex(await signature(secret, userId, step))}`,
    step_seconds: POLICY.FRIEND_PASS_STEP / 1000,
    expires_in_ms: (step + 1) * POLICY.FRIEND_PASS_STEP - nowMs,
  };
}

/** Format, then the signature (constant-time), then whether the step is the current one ± 1. */
export async function verifyFriendPass(secret: string | undefined, token: string, nowMs = Date.now()): Promise<FriendPassCheck> {
  const m = PASS_RE.exec(token.trim().toLowerCase());
  if (!m) return { valid: false, reason: 'malformed' };
  const [, userId = '', rawStep = '', sig = ''] = m;
  const step = Number(rawStep);
  const got = Uint8Array.from({ length: SIGNATURE_BYTES }, (_, i) => parseInt(sig.slice(i * 2, i * 2 + 2), 16));
  if (!timingSafeEqual(got, await signature(secret, userId, step))) return { valid: false, reason: 'bad_signature' };
  if (Math.abs(passStep(nowMs) - step) > 1) return { valid: false, reason: 'expired', userId, step };
  return { valid: true, userId, step };
}
