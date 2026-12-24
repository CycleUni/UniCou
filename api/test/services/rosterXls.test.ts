/** Excel 97-2003 reading (SDD §22.82) on workbooks built here, with made-up people. */
import { describe, expect, it } from 'vitest';
import { convertRoster } from '../../src/services/roster/convert/convert';
import { readXlsRows } from '../../src/services/roster/convert/xls';

const u16 = (n: number) => [n & 255, (n >> 8) & 255];
const u32 = (n: number) => [...u16(n & 0xffff), ...u16(Math.floor(n / 65536))];
const record = (type: number, data: number[]) => [...u16(type), ...u16(data.length), ...data];
const wide = (s: string) => Array.from(s, (c) => u16(c.charCodeAt(0))).flat();
const BOF = record(0x809, [...u16(0x600), ...Array<number>(14).fill(0)]);
const EOF = record(0x0a, []);

/** An OLE file holding one Workbook stream. */
function ole(stream: number[]): Uint8Array {
  const size = Math.max(stream.length, 4096);
  const data = [...stream, ...Array<number>(Math.ceil(size / 512) * 512 - stream.length).fill(0)];
  const sectors = data.length / 512;
  const header = [
    0xd0,
    0xcf,
    0x11,
    0xe0,
    0xa1,
    0xb1,
    0x1a,
    0xe1,
    ...Array<number>(16).fill(0),
    ...u16(0x3e),
    ...u16(3),
    ...u16(0xfffe),
    ...u16(9),
  ];
  header.push(...Array<number>(44 - header.length).fill(0), ...u32(1), ...u32(1), ...u32(0), ...u32(4096));
  header.push(...Array<number>(76 - header.length).fill(0), ...u32(0));
  header.push(...Array<number>(512 - header.length).fill(255));
  const fat = [0xfffffffd, 0xfffffffe, ...Array.from({ length: sectors }, (_, i) => (i === sectors - 1 ? 0xfffffffe : i + 3))].flatMap(u32);
  fat.push(...Array<number>(512 - fat.length).fill(255));
  const name = wide('Workbook');
  const entry = [...name, ...Array<number>(116 - name.length).fill(0), ...u32(2), ...u32(size), ...u32(0)];
  return new Uint8Array([...header, ...fat, ...entry, ...Array<number>(512 - entry.length).fill(0), ...data]);
}

/** `split`: cut the string table after this many bytes; the rest follows in a CONTINUE record. */
function workbook(rows: (string | number)[][], split?: { at: number; flag: number }): Uint8Array {
  const strings = rows.flat().filter((c): c is string => typeof c === 'string' && c !== '');
  const table = [...u32(strings.length), ...u32(strings.length), ...strings.flatMap((s) => [...u16(s.length), 1, ...wide(s)])];
  const sst = split
    ? [...record(0xfc, table.slice(0, split.at)), ...record(0x3c, [split.flag, ...table.slice(split.at)])]
    : record(0xfc, table);
  let n = 0;
  const cells = rows.flatMap((r, i) =>
    r.flatMap((c, k) => {
      if (c === '') return [];
      const where = [...u16(i), ...u16(k), ...u16(0)];
      return typeof c === 'number' ? record(0x27e, [...where, ...u32(c * 4 + 2)]) : record(0xfd, [...where, ...u32(n++)]);
    }),
  );
  return ole([...BOF, ...sst, ...EOF, ...BOF, ...cells, ...EOF]);
}

describe('xls rosters', () => {
  it('reads text and numbers, and a string table that runs on into another record in the middle of a name', () => {
    const rows = [
      ['學號', '姓名'],
      [10900001, '王小明'],
      ['1090002X', 'Mary Lee'],
    ];
    const text = rows.map((r) => r.map(String));
    expect(readXlsRows(workbook(rows))).toEqual(text);
    // 8 bytes of counts, two labels of 3 + 4 bytes, then 3 + 2 bytes into 王小明.
    expect(readXlsRows(workbook(rows, { at: 27, flag: 1 }))).toEqual(text);
    expect(convertRoster(workbook(rows))).toMatchObject({
      source: 'table',
      rows: [{ student_no: '10900001', name: '王小明' }, { student_no: '1090002X' }],
    });
  });

  it('a printed roll-call sheet: labels and data in different columns, and a page header between students', () => {
    const page = (n: number) => [
      ['', '點名日期：', '', `第 ${n} 頁 / 共 2 頁`],
      ['', '班級', '學號', '', '座號', '姓名'],
      ['', '', '', '', '', '', '缺', '遲'],
    ];
    const file = workbook([
      ...page(1),
      ['', '資一A', '10900001', '', '', '', '王小明'],
      ['', '資一A', '10900002', '', '', '', '李小華'],
      ...page(2),
      ['', '資一B', '10900003', '', '', '', '陳同學'],
      ['', '資一B', '10900004', '', '', '', '林同學'],
    ]);
    const { source, rows } = convertRoster(file);
    expect(source).toBe('chihlee');
    expect(rows.map((r) => [r.student_no, r.name])).toEqual([
      ['10900001', '王小明'],
      ['10900002', '李小華'],
      ['10900003', '陳同學'],
      ['10900004', '林同學'],
    ]);
  });

  it('damaged files are refused, not looped over', () => {
    const file = workbook([
      ['學號', '姓名'],
      ['10900001', '王小明'],
    ]);
    for (const cut of [40, 600, 1100, 1600]) expect(() => readXlsRows(file.slice(0, cut))).toThrow('roster.validation.fileUnreadable');
    const loop = file.slice();
    loop.set(u32(2), 512 + 8); // the stream's first sector points at itself
    expect(() => readXlsRows(loop)).toThrow('roster.validation.fileUnreadable');
  });
});
