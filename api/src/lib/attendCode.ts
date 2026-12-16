/**
 * Dynamic attendance code (SDD §10.11, A-04): HMAC over "<attendance_id>:<step>" with a key derived
 * from SECRET_KEY under info "unicou/v1/attend-code" (separate from every JWT key). Not stored;
 * accepted for the current and the previous 15-second step.
 */
import { derivedHmacKey, hmacSign, requireSecret, timingSafeEqual } from './crypto';
import { POLICY } from './policy';

export const ATTEND_CODE_INFO = 'unicou/v1/attend-code';

export function codeStep(nowMs: number): number {
  return Math.floor(nowMs / POLICY.ATT_CODE_STEP);
}

export async function attendCode(secret: string | undefined, attendanceId: string, step: number): Promise<string> {
  const key = await derivedHmacKey(requireSecret(secret), ATTEND_CODE_INFO);
  const mac = await hmacSign(key, `${attendanceId}:${step}`);
  const n = (((mac[0] ?? 0) << 24) | ((mac[1] ?? 0) << 16) | ((mac[2] ?? 0) << 8) | (mac[3] ?? 0)) >>> 0;
  return String(n % 10 ** POLICY.ATT_CODE_DIGITS).padStart(POLICY.ATT_CODE_DIGITS, '0');
}

/** Constant-time check against the current and previous step. */
export async function verifyAttendCode(secret: string | undefined, attendanceId: string, code: string, nowMs: number): Promise<boolean> {
  const enc = new TextEncoder();
  const got = enc.encode(code.padEnd(POLICY.ATT_CODE_DIGITS, ' ').slice(0, POLICY.ATT_CODE_DIGITS + 1));
  const step = codeStep(nowMs);
  let ok = false;
  for (const s of [step, step - 1]) {
    // Evaluate both windows regardless of the first result to keep timing flat.
    if (timingSafeEqual(got, enc.encode(await attendCode(secret, attendanceId, s)))) ok = true;
  }
  return ok;
}

/** Milliseconds until the current code rotates. */
export function codeExpiresInMs(nowMs: number): number {
  return (codeStep(nowMs) + 1) * POLICY.ATT_CODE_STEP - nowMs;
}
