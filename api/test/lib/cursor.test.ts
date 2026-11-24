import { describe, expect, it } from 'vitest';
import { decodeCursor, encodeCursor, pageQuery, toPage } from '../../src/lib/cursor';
import { uuidv7 } from '../../src/lib/ids';

describe('cursor encode/decode', () => {
  it('round-trips string and numeric sort keys, url-safe', () => {
    for (const k of ['陳小明', 1_790_000_000_000, '', 0, 'a/b+c=']) {
      const id = uuidv7();
      const enc = encodeCursor({ k, id });
      expect(enc).toMatch(/^[A-Za-z0-9_-]+$/);
      expect(decodeCursor(enc)).toEqual({ k, id });
    }
  });

  it.each([
    ['empty', ''],
    ['not base64url', 'abc$%'],
    ['not json', btoa('nope')],
    ['wrong shape', btoa(JSON.stringify({ x: 1 })).replace(/=+$/, '')],
    ['non-uuid id', btoa(JSON.stringify({ k: 1, id: 'x' })).replace(/=+$/, '')],
    ['object sort key', btoa(JSON.stringify({ k: { a: 1 }, id: uuidv7() })).replace(/=+$/, '')],
    ['oversized', 'A'.repeat(600)],
  ])('rejects %s', (_name, raw) => {
    expect(decodeCursor(raw)).toBeNull();
  });
});

describe('pageQuery', () => {
  it('defaults limit to 20 and caps at 100', () => {
    expect(pageQuery.parse({})).toEqual({ cursor: undefined, limit: 20 });
    expect(pageQuery.safeParse({ limit: '101' }).success).toBe(false);
    expect(pageQuery.safeParse({ limit: '0' }).success).toBe(false);
    expect(pageQuery.parse({ limit: '50' }).limit).toBe(50);
  });

  it('decodes a valid cursor and flags an invalid one with an i18n key', () => {
    const id = uuidv7();
    expect(pageQuery.parse({ cursor: encodeCursor({ k: 5, id }) }).cursor).toEqual({ k: 5, id });
    const bad = pageQuery.safeParse({ cursor: 'garbage!' });
    expect(bad.success).toBe(false);
    expect(bad.error?.issues[0]?.message).toBe('common.validation.invalidCursor');
  });
});

describe('toPage', () => {
  const rows = Array.from({ length: 3 }, (_, i) => ({ id: uuidv7(), seat: i + 1 }));
  it('emits next_cursor only when an extra row was fetched', () => {
    const page = toPage(
      rows,
      2,
      (r) => r.seat,
      (r) => ({ seat: r.seat }),
    );
    expect(page.results).toEqual([{ seat: 1 }, { seat: 2 }]);
    expect(decodeCursor(page.next_cursor ?? '')).toEqual({ k: 2, id: rows[1]?.id });
    expect(
      toPage(
        rows,
        3,
        (r) => r.seat,
        (r) => r,
      ).next_cursor,
    ).toBeNull();
  });
});
