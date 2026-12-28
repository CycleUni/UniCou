import { describe, expect, it } from 'vitest';
import { safeReturnTo } from '../../src/services/accounts/schoolSso';

const HOME = 'https://unicou.app';

describe('safeReturnTo', () => {
  it('keeps a path of this site', () => {
    for (const path of ['/', '/courses', '/courses/1?tab=grades#top', '/join//x']) expect(safeReturnTo(path)).toBe(path);
  });

  it('never lets the browser leave the site', () => {
    const bad = [
      undefined,
      '',
      'https://evil.example',
      'courses',
      '//evil.example',
      '/\\evil.example',
      ...['\t', '\r', '\n', '\r\n', '\0'].flatMap((c) => [`/${c}/evil.example`, `/${c}\\evil.example`, `/courses${c}`]),
    ];
    for (const raw of bad) {
      expect(safeReturnTo(raw)).toBe('/');
      expect(new URL(safeReturnTo(raw), HOME).origin).toBe(HOME);
    }
  });
});
