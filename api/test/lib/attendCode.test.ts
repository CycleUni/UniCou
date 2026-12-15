import { describe, expect, it } from 'vitest';
import {
  acceptedSteps,
  attendCode,
  ATTEND_CODE_INFO,
  codeBatch,
  codeExpiresInMs,
  codeStep,
  stepStart,
  verifyAttendCode,
} from '../../src/lib/attendCode';
import { signJwt } from '../../src/lib/jwt';
import { POLICY } from '../../src/lib/policy';

const SECRET = 'attend-code-secret-0123456789abcdef-012345';
const ID = '0190f5c4-8a2b-7c3d-9e4f-0123456789ab';
const STEP = POLICY.ATT_CODE_STEP;
// The middle of a step: neither neighbour counts here.
const T = 179_000_001 * STEP + STEP / 2;

describe('dynamic attendance code (SDD §10.11)', () => {
  it('uses its own HKDF info, separate from JWT keys', () => {
    expect(ATTEND_CODE_INFO).toBe('unicou/v1/attend-code');
  });

  it('rotates every 10 s with a 5 s grace and a 1 s lead', () => {
    expect(STEP).toBe(10_000);
    expect(POLICY.ATT_CODE_GRACE_MS).toBe(5_000);
    expect(POLICY.ATT_CODE_LEAD_MS).toBe(1_000);
  });

  it('is 6 digits, deterministic per step, and differs between sheets and steps', async () => {
    const c = await attendCode(SECRET, ID, codeStep(T));
    expect(c).toMatch(/^\d{6}$/);
    expect(await attendCode(SECRET, ID, codeStep(T))).toBe(c);
    expect(await attendCode(SECRET, ID, codeStep(T) + 1)).not.toBe(c);
    expect(await attendCode(SECRET, '0190f5c4-8a2b-7c3d-9e4f-0123456789ac', codeStep(T))).not.toBe(c);
  });

  it('takes the current code, the previous one only for the grace, the next one only for the lead', async () => {
    const s = codeStep(T);
    const cur = await attendCode(SECRET, ID, s);
    const next = await attendCode(SECRET, ID, s + 1);
    const end = stepStart(s + 1);
    expect(await verifyAttendCode(SECRET, ID, cur, T)).toBe(true);
    expect(await verifyAttendCode(SECRET, ID, next, T)).toBe(false);
    // the next code, just before its step: counts within the lead only
    expect(await verifyAttendCode(SECRET, ID, next, end - 1_000)).toBe(true);
    expect(await verifyAttendCode(SECRET, ID, next, end - 1_001)).toBe(false);
    // the current code after the switch: counts within the grace only
    expect(await verifyAttendCode(SECRET, ID, cur, end + 4_999)).toBe(true);
    expect(await verifyAttendCode(SECRET, ID, cur, end + 5_000)).toBe(false);
    // two steps old: never
    expect(await verifyAttendCode(SECRET, ID, cur, end + STEP)).toBe(false);
    expect(await verifyAttendCode(SECRET, ID, `${cur}0`, T)).toBe(false);
  });

  it('lists the accepted steps', () => {
    const s = codeStep(T);
    expect(acceptedSteps(T)).toEqual([s]);
    expect(acceptedSteps(stepStart(s))).toEqual([s, s - 1]);
    expect(acceptedSteps(stepStart(s + 1) - 1)).toEqual([s, s + 1]);
  });

  it('reports time to rotation', () => {
    expect(codeExpiresInMs(STEP * 10 + 3_000)).toBe(7_000);
  });

  it('hands the projector the current code and the next five, contiguous and aligned', async () => {
    const batch = await codeBatch(SECRET, ID, T, null);
    expect(batch).toHaveLength(POLICY.ATT_CODE_BATCH);
    const s = codeStep(T);
    for (const [i, slot] of batch.entries()) {
      expect(slot.starts_at).toBe(stepStart(s + i));
      expect(slot.ends_at).toBe(stepStart(s + i + 1));
      expect(slot.code).toBe(await attendCode(SECRET, ID, s + i));
    }
  });

  it('leaves out steps that start after the sheet closes, but always the current one', async () => {
    const s = codeStep(T);
    expect(await codeBatch(SECRET, ID, T, stepStart(s + 2))).toHaveLength(2);
    expect(await codeBatch(SECRET, ID, T, T)).toHaveLength(1);
  });

  it('cannot be derived from a JWT signed with the same secret', async () => {
    const jwt = await signJwt(SECRET, 'access', ID, {}, { ttlSeconds: 60 });
    expect(jwt).not.toContain(await attendCode(SECRET, ID, codeStep(T)));
  });
});
