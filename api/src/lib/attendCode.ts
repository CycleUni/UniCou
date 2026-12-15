/**
 * Dynamic attendance code (SDD §10.11, A-04): HMAC over "<attendance_id>:<step>" with a key derived
 * from SECRET_KEY under info "unicou/v1/attend-code" (separate from every JWT key). Not stored and never
 * pushed by the DO: the projector fetches a batch of upcoming codes over REST and switches on its own.
 *
 * A step's code is accepted from ATT_CODE_LEAD_MS before the step starts (a projector clock slightly ahead)
 * until ATT_CODE_GRACE_MS after it ends (the student's scan still in flight), so at most
 * step + lead + grace (16 s) in all.
 */
import { derivedHmacKey, hmacSign, requireSecret, timingSafeEqual } from './crypto';
import { POLICY } from './policy';

export const ATTEND_CODE_INFO = 'unicou/v1/attend-code';

export function codeStep(nowMs: number): number {
  return Math.floor(nowMs / POLICY.ATT_CODE_STEP);
}

export function stepStart(step: number): number {
  return step * POLICY.ATT_CODE_STEP;
}

export async function attendCode(secret: string | undefined, attendanceId: string, step: number): Promise<string> {
  const key = await derivedHmacKey(requireSecret(secret), ATTEND_CODE_INFO);
  return codeWithKey(key, attendanceId, step);
}

async function codeWithKey(key: CryptoKey, attendanceId: string, step: number): Promise<string> {
  const mac = await hmacSign(key, `${attendanceId}:${step}`);
  const n = (((mac[0] ?? 0) << 24) | ((mac[1] ?? 0) << 16) | ((mac[2] ?? 0) << 8) | (mac[3] ?? 0)) >>> 0;
  return String(n % 10 ** POLICY.ATT_CODE_DIGITS).padStart(POLICY.ATT_CODE_DIGITS, '0');
}

/** The steps whose code the server takes at [nowMs]: always the current one, plus its neighbours near a boundary. */
export function acceptedSteps(nowMs: number): number[] {
  const step = codeStep(nowMs);
  const out = [step];
  if (nowMs - stepStart(step) < POLICY.ATT_CODE_GRACE_MS) out.push(step - 1);
  if (stepStart(step + 1) - nowMs <= POLICY.ATT_CODE_LEAD_MS) out.push(step + 1);
  return out;
}

/** Constant-time check against the current step and the neighbours [acceptedSteps] allows. */
export async function verifyAttendCode(secret: string | undefined, attendanceId: string, code: string, nowMs: number): Promise<boolean> {
  const enc = new TextEncoder();
  const got = enc.encode(code.padEnd(POLICY.ATT_CODE_DIGITS, ' ').slice(0, POLICY.ATT_CODE_DIGITS + 1));
  const key = await derivedHmacKey(requireSecret(secret), ATTEND_CODE_INFO);
  const step = codeStep(nowMs);
  const accepted = new Set(acceptedSteps(nowMs));
  let ok = false;
  // Always compute all three candidates so the timing does not reveal how close to a boundary the request came.
  for (const s of [step - 1, step, step + 1]) {
    const match = timingSafeEqual(got, enc.encode(await codeWithKey(key, attendanceId, s)));
    if (match && accepted.has(s)) ok = true;
  }
  return ok;
}

/** Milliseconds until the current code rotates. */
export function codeExpiresInMs(nowMs: number): number {
  return stepStart(codeStep(nowMs) + 1) - nowMs;
}

export interface CodeSlot {
  code: string;
  /** Server ms when the projector should start showing it. */
  starts_at: number;
  /** Server ms when the projector switches to the next one (the server still takes it for ATT_CODE_GRACE_MS). */
  ends_at: number;
}

/**
 * The current code and the next ATT_CODE_BATCH - 1, so the projector switches on time without a request each
 * step. Steps that start at or after [until] (the sheet's close) are left out: nobody could use them.
 */
export async function codeBatch(
  secret: string | undefined,
  attendanceId: string,
  nowMs: number,
  until: number | null,
): Promise<CodeSlot[]> {
  const key = await derivedHmacKey(requireSecret(secret), ATTEND_CODE_INFO);
  const first = codeStep(nowMs);
  const slots: CodeSlot[] = [];
  for (let s = first; s < first + POLICY.ATT_CODE_BATCH; s++) {
    if (s !== first && until !== null && stepStart(s) >= until) break;
    slots.push({ code: await codeWithKey(key, attendanceId, s), starts_at: stepStart(s), ends_at: stepStart(s + 1) });
  }
  return slots;
}
