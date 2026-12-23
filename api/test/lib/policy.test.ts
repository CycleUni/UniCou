import { describe, expect, it } from 'vitest';
import { POLICY, PUBLIC_POLICY } from '../../src/lib/policy';
import { DAY, HOUR, MINUTE, SECOND } from '../../src/lib/time';
import { clampPageLimit } from '../../src/lib/limits';

describe('POLICY (SDD §12.5)', () => {
  it('auth values match the SDD table', () => {
    expect(POLICY.ACCESS_TTL).toBe(15 * MINUTE);
    expect(POLICY.ACCESS_TTL_NATIVE).toBe(60 * MINUTE);
    expect(POLICY.REFRESH_TTL).toBe(14 * DAY);
    expect(POLICY.REFRESH_REPLAY_GRACE).toBe(60 * SECOND);
    expect(POLICY.REFRESH_TTL_WEB_BEARER).toBe(12 * HOUR);
    expect(POLICY.WS_TICKET_TTL).toBe(20 * SECOND);
    expect(POLICY.PBKDF2_ITERATIONS).toBe(100_000);
    expect(POLICY.SECRET_KEY_MIN_LEN).toBe(32);
  });

  it('rate limits match the SDD table', () => {
    expect(POLICY.API_READ_LIMIT).toEqual({ limit: 15_000, windowMs: 60 * SECOND });
    expect(POLICY.API_WRITE_LIMIT).toEqual({ limit: 15_000, windowMs: 60 * SECOND });
    expect(POLICY.API_USER_READ_LIMIT).toEqual({ limit: 1200, windowMs: 60 * SECOND });
    expect(POLICY.API_USER_WRITE_LIMIT).toEqual({ limit: 300, windowMs: 60 * SECOND });
    expect(POLICY.LOGIN_IP_LIMIT).toEqual({ limit: 6000, windowMs: MINUTE });
    expect(POLICY.AUTH_IP_LIMIT).toEqual({ limit: 6000, windowMs: MINUTE });
    expect(POLICY.LOGIN_FAIL_LIMIT).toEqual({ limit: 5, windowMs: 15 * MINUTE });
    expect(POLICY.WS_MSG_LIMIT).toEqual({ limit: 20, windowMs: 10 * SECOND });
  });

  it('every window limit is a positive integer over a positive window', () => {
    for (const [key, value] of Object.entries(POLICY)) {
      if (typeof value === 'object' && 'limit' in value) {
        expect(Number.isInteger(value.limit) && value.limit > 0, key).toBe(true);
        expect(value.windowMs > 0, key).toBe(true);
      }
    }
  });

  it('request and live values match the SDD table', () => {
    expect(POLICY.JSON_BODY_MAX).toBe(64 * 1024);
    expect(POLICY.SUBMISSION_BODY_MAX).toBe(256 * 1024);
    expect(POLICY.TEXT_ANSWER_MAX_CHARS).toBe(1000);
    expect(POLICY.LIVE_SUBMIT_GRACE_MS).toBe(1500);
    expect(POLICY.LIVE_IDLE_CLOSE).toBe(12 * HOUR);
    expect(POLICY.LIVE_FLUSH_CHUNK_ROWS).toBe(200);
    expect(POLICY.CORS_MAX_AGE_SECONDS).toBe(7200);
  });

  it('join-code alphabet is uppercase alnum without 0, O, 1, I (D-10)', () => {
    const a = POLICY.JOIN_CODE_ALPHABET;
    expect(a).toMatch(/^[A-Z2-9]+$/);
    for (const banned of ['0', 'O', '1', 'I']) expect(a).not.toContain(banned);
    expect(new Set(a).size).toBe(a.length);
    expect(a.length).toBe(32);
  });

  it('GPS radius default lies within its bounds', () => {
    expect(POLICY.ATT_GPS_RADIUS_M).toBeGreaterThanOrEqual(POLICY.ATT_GPS_RADIUS_MIN_M);
    expect(POLICY.ATT_GPS_RADIUS_M).toBeLessThanOrEqual(POLICY.ATT_GPS_RADIUS_MAX_M);
  });

  it('PUBLIC_POLICY only re-exports POLICY values', () => {
    for (const [key, value] of Object.entries(PUBLIC_POLICY)) {
      expect((POLICY as Record<string, unknown>)[key], key).toEqual(value);
    }
  });

  it('clampPageLimit applies default and bounds', () => {
    expect(clampPageLimit(undefined)).toBe(20);
    expect(clampPageLimit(Number.NaN)).toBe(20);
    expect(clampPageLimit(0)).toBe(1);
    expect(clampPageLimit(500)).toBe(100);
    expect(clampPageLimit(7.9)).toBe(7);
  });
});
