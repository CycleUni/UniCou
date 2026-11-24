import { describe, expect, it } from 'vitest';
import { sniff } from '../../src/lib/media';

const bytes = (...xs: (number | string)[]) =>
  new Uint8Array(xs.flatMap((x) => (typeof x === 'string' ? Array.from(x, (c) => c.charCodeAt(0)) : [x])));

describe('sniff (SDD §13.2)', () => {
  it.each([
    ['jpeg', bytes(0xff, 0xd8, 0xff, 0xe0, 0, 0x10), 'image/jpeg'],
    ['png', bytes(0x89, 'PNG', 0x0d, 0x0a, 0x1a, 0x0a, 0), 'image/png'],
    ['webp', bytes('RIFF', 0, 0, 0, 0, 'WEBPVP8 '), 'image/webp'],
    ['heic', bytes(0, 0, 0, 0x18, 'ftypheic', 0, 0, 0, 0), 'image/heic'],
    ['heic mif1', bytes(0, 0, 0, 0x18, 'ftypmif1'), 'image/heic'],
    ['pdf', bytes('%PDF-1.7'), 'application/pdf'],
    ['gif (not allowed)', bytes('GIF89a'), null],
    ['mp4 ftyp (not heic)', bytes(0, 0, 0, 0x18, 'ftypisom'), null],
    ['html', bytes('<html>'), null],
    ['empty', new Uint8Array(0), null],
  ] as const)('%s', (_name, head, expected) => {
    expect(sniff(head)).toBe(expected);
  });
});
