import { describe, expect, it } from 'vitest';
import { csvCell, toCsv } from '../../src/lib/csv';

describe('CSV export helpers (SDD §7 #38)', () => {
  it.each(['=1+1', '+SUM(A1)', '-2', '@cmd', '\tx', '\rx', '\nx', '＝1+1', '＠cmd'])('neutralises formula-looking cell %j', (v) => {
    expect(csvCell(v).replace(/^"|"$/g, '').startsWith(`'`)).toBe(true);
  });

  it('quotes commas, quotes and newlines; leaves plain text alone', () => {
    expect(csvCell('a,b')).toBe('"a,b"');
    expect(csvCell('say "hi"')).toBe('"say ""hi"""');
    expect(csvCell('line\nbreak')).toBe('"line\nbreak"');
    expect(csvCell('王小明')).toBe('王小明');
    expect(csvCell(null)).toBe('');
    expect(csvCell(3)).toBe('3');
  });

  it('starts with a UTF-8 BOM and uses CRLF', () => {
    expect(
      toCsv([
        ['a', 'b'],
        [1, 2],
      ]),
    ).toBe('﻿a,b\r\n1,2\r\n');
  });
});
