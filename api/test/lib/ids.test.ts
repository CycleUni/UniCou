import { describe, expect, it } from 'vitest';
import { isUuid, uuidv7 } from '../../src/lib/ids';

describe('uuidv7', () => {
  it('is a well-formed RFC 9562 v7 UUID', () => {
    const id = uuidv7();
    expect(id).toMatch(/^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/);
    expect(isUuid(id)).toBe(true);
  });

  it('embeds the timestamp', () => {
    const ms = Date.UTC(2026, 10, 20, 8, 30, 0, 123);
    expect(parseInt(uuidv7(ms).replaceAll('-', '').slice(0, 12), 16)).toBe(ms);
  });

  it('is strictly increasing within the same millisecond', () => {
    const ms = Date.UTC(2026, 0, 1);
    const ids = Array.from({ length: 1000 }, () => uuidv7(ms));
    const sorted = [...ids].sort();
    expect(ids).toEqual(sorted);
    expect(new Set(ids).size).toBe(ids.length);
  });

  it('sorts by time across milliseconds', () => {
    const a = uuidv7(1_000_000);
    const b = uuidv7(1_000_001);
    expect(a < b).toBe(true);
  });
});

describe('isUuid', () => {
  it.each([
    ['0190f5c4-8a2b-7c3d-9e4f-0123456789ab', true],
    ['0190F5C4-8A2B-7C3D-9E4F-0123456789AB', true],
    ['550e8400-e29b-41d4-a716-446655440000', true],
    ['not-a-uuid', false],
    ['0190f5c4-8a2b-7c3d-9e4f-0123456789a', false],
    ['0190f5c4-8a2b-0c3d-9e4f-0123456789ab', false],
    ['0190f5c4-8a2b-7c3d-7e4f-0123456789ab', false],
    ['', false],
  ])('%s → %s', (input, expected) => {
    expect(isUuid(input)).toBe(expected);
  });
});
