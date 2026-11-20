import { describe, expect, it } from 'vitest';
import { attendCode, ATTEND_CODE_INFO, codeExpiresInMs, codeStep, verifyAttendCode } from '../../src/lib/attendCode';
import { signJwt } from '../../src/lib/jwt';

const SECRET = 'attend-code-secret-0123456789abcdef-012345';
const ID = '0190f5c4-8a2b-7c3d-9e4f-0123456789ab';
const T = 1_790_000_010_000;

describe('dynamic attendance code (SDD §10.11)', () => {
  it('uses its own HKDF info, separate from JWT keys', () => {
    expect(ATTEND_CODE_INFO).toBe('unicou/v1/attend-code');
  });

  it('is 6 digits, deterministic per step, and differs between sheets and steps', async () => {
    const c = await attendCode(SECRET, ID, codeStep(T));
    expect(c).toMatch(/^\d{6}$/);
    expect(await attendCode(SECRET, ID, codeStep(T))).toBe(c);
    expect(await attendCode(SECRET, ID, codeStep(T) + 1)).not.toBe(c);
    expect(await attendCode(SECRET, '0190f5c4-8a2b-7c3d-9e4f-0123456789ac', codeStep(T))).not.toBe(c);
  });

  it('accepts the current and previous 30 s windows only', async () => {
    const c = await attendCode(SECRET, ID, codeStep(T));
    expect(await verifyAttendCode(SECRET, ID, c, T)).toBe(true);
    expect(await verifyAttendCode(SECRET, ID, c, T + 30_000)).toBe(true);
    expect(await verifyAttendCode(SECRET, ID, c, T + 60_000)).toBe(false);
    expect(await verifyAttendCode(SECRET, ID, '000000', T)).toBe(c === '000000');
    expect(await verifyAttendCode(SECRET, ID, `${c}0`, T)).toBe(false);
  });

  it('reports time to rotation', () => {
    expect(codeExpiresInMs(30_000 * 10 + 5_000)).toBe(25_000);
  });

  it('cannot be derived from a JWT signed with the same secret', async () => {
    const jwt = await signJwt(SECRET, 'access', ID, {}, { ttlSeconds: 60 });
    expect(jwt).not.toContain(await attendCode(SECRET, ID, codeStep(T)));
  });
});
