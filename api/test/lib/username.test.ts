import { describe, expect, it } from 'vitest';
import { isReservedUsername, isValidUsername, normaliseUsername, RESERVED_USERNAMES } from '../../src/lib/username';

describe('usernames', () => {
  it('normalises: trim, one leading @, lowercase', () => {
    expect(normaliseUsername('  @Ken.Chou ')).toBe('ken.chou');
    expect(normaliseUsername('@@x')).toBe('@x');
  });

  it.each(['abc', 'a_b', 'a.b.c', '___', '123', 'a'.repeat(20), 'ken_chou.2006'])('accepts %s', (n) => {
    expect(isValidUsername(n)).toBe(true);
  });

  it.each(['ab', 'a'.repeat(21), '.abc', 'abc.', 'a..b', 'ABC', 'a b', 'a-b', 'ä_bc', '@abc', ''])('rejects %j', (n) => {
    expect(isValidUsername(n)).toBe(false);
  });

  it('reserves route and staff names, all of them valid lowercase usernames', () => {
    for (const n of [
      'admin',
      'api',
      'login',
      'me',
      'home',
      'courses',
      'timetable',
      'settings',
      'help',
      'about',
      'unicou',
      'support',
      'root',
      'system',
    ])
      expect(isReservedUsername(n)).toBe(true);
    expect(isReservedUsername('kenchou')).toBe(false);
    for (const n of RESERVED_USERNAMES) if (n.length >= 3) expect(isValidUsername(n), n).toBe(true);
  });
});
