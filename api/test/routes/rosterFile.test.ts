/** Roster files as schools export them (SDD §22.87). Every person below is made up. */
import { strFromU8, strToU8, unzipSync, zipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import { convertRoster } from '../../src/services/roster/convert/convert';
import { decodeBig5 } from '../../src/services/roster/convert/fileRows';
import { formatNumericCell } from '../../src/services/roster/convert/xlsx';
import { call } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

interface Preview {
  import_id: string;
  source: string;
  summary: Record<string, number>;
  groups: unknown[];
  rows: { line: number; email?: string; name: string; student_no: string; group: string | null; status: string; name_unclear?: true }[];
}

const xml = (s: string) => s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/\r/g, '_x000d_').replace(/\n/g, '_x000a_');
function xlsx(rows: string[][], merges: string[] = []): Uint8Array {
  const body = rows
    .map((r, i) => {
      const cells = r.map((c, k) =>
        c === '' ? '' : `<c r="${String.fromCharCode(65 + k)}${i + 1}" t="inlineStr"><is><t xml:space="preserve">${xml(c)}</t></is></c>`,
      );
      return `<row r="${i + 1}">${cells.join('')}</row>`;
    })
    .join('');
  const merged = merges.length ? `<mergeCells>${merges.map((m) => `<mergeCell ref="${m}"/>`).join('')}</mergeCells>` : '';
  return zipSync({ 'xl/worksheets/sheet1.xml': strToU8(`<worksheet><sheetData>${body}</sheetData>${merged}</worksheet>`) });
}

/** As the web App does it: convert, then send the rows. */
async function send(file: Uint8Array | string) {
  const { source, rows } = convertRoster(typeof file === 'string' ? strToU8(file) : file);
  const t = await createUser({ role: 'teacher' });
  const h = await bearer(t);
  const cid = await createCourse(t);
  return { res: await call('POST', `/courses/${cid}/roster-imports`, { headers: h, body: { source, rows } }), h };
}
async function preview(file: Uint8Array | string) {
  const { res } = await send(file);
  expect(res.status).toBe(201);
  return res.json<Preview>();
}
const people = (p: Preview) => p.rows.map((r) => [r.line, r.student_no, r.name]);

describe('Chihlee course system reports', () => {
  it('空白點名表1 xlsx: the name sits under 座號', async () => {
    const p = await preview(
      xlsx([
        ['班級', '學號', '座號', '姓名', '缺', '遲'],
        ['資一A', '10900001', '王小明'],
        ['資一B', '1090002X', 'Mary Ann Lee'],
      ]),
    );
    expect(p.source).toBe('chihlee');
    expect(people(p)).toEqual([
      [2, '10900001', '王小明'],
      [3, '1090002X', 'Mary Ann Lee'],
    ]);
    // The home class is not a UniCou group.
    expect(p.groups).toEqual([]);
  });

  it('空白點名表2 xlsx: skips a seat number and the signature line', async () => {
    const p = await preview(
      xlsx([
        ['班級', '學號', '座號', '姓名'],
        ['資一A', '10900001', '7', '王小明'],
        ['資一A', '10900002', '', '李小華'],
        ['', '任課教師簽名'],
      ]),
    );
    expect(people(p).map((r) => r[2])).toEqual(['王小明', '李小華']);
  });

  it('keeps e-mail and group columns the teacher added, with the name still under 座號', async () => {
    const p = await preview(
      xlsx([
        ['班級', '學號', '座號', '姓名', 'Email', '組別'],
        ['資一A', '10900001', '王小明', '', 'ming@example.edu', '第 1 組'],
      ]),
    );
    expect(p.rows).toMatchObject([{ student_no: '10900001', name: '王小明', email: 'ming@example.edu', group: '第 1 組' }]);
  });

  it('空白點名表 csv: every record repeats the labels, and the first student is kept', async () => {
    const labels =
      '"115學年度1學期　點名單","開課代碼：1151001077     開課班級：日通識A班","第 -1 頁 / 共 1 頁","班級","學號","座號","姓名","一","缺","遲"';
    const p = await preview(
      `${labels},"資一A","10900001","王小明"\r\n${labels},"資一B","10900002",,"李小華",,"任課教師簽名"\r\n${labels},"資一B","10900003",,,,"任課教師簽名"\r\n`,
    );
    expect(p.source).toBe('chihlee');
    expect(people(p)).toEqual([
      [1, '10900001', '王小明'],
      [2, '10900002', '李小華'],
      [3, '10900003', ''],
    ]);
  });

  it('空白缺曠總表 xlsx: number, name and class share a cell merged over the class periods', async () => {
    const p = await preview(
      xlsx(
        [
          ['教師姓名：教師某'],
          [],
          ['', '', '第01週', '第02週'],
          ['', '', '15/09/15', '15/09/22'],
          ['10900001\r\n王小明\r\n資一A', '8'],
          ['', '9'],
          ['10900002\r\nMary Lee\r\n資一B', '8'],
          ['', '9'],
        ],
        ['A5:A6', 'A7:A8'],
      ),
    );
    expect(people(p)).toEqual([
      [5, '10900001', '王小明'],
      [7, '10900002', 'Mary Lee'],
    ]);
  });

  it('缺曠總表: an "xls" that is an HTML page, with one table per printed page', async () => {
    const page = (rows: string) =>
      `<table><tr><td>課程名稱：某課</td><td>學生缺曠課總表</td></tr></table><table class="tbl"><tr><td></td><td>第01週</td></tr><tr><td>115/09/15</td></tr>${rows}</table>`;
    const student = (cell: string) => `<tr><td rowspan="2">${cell}</td><td>8</td><td>曠課</td></tr><tr><td>9</td><td>病假</td></tr>`;
    const p = await preview(
      `<html><head><meta charset="utf-8"></head><body>${page(student('10900001        王小明        資一A'))}${page(student('10900002&nbsp;&nbsp;&nbsp;Mary Lee&nbsp;&nbsp;資一B'))}</body></html>`,
    );
    expect(p.rows.map((r) => [r.student_no, r.name])).toEqual([
      ['10900001', '王小明'],
      ['10900002', 'Mary Lee'],
    ]);
    // Leave records are personal data the import has no use for.
    expect(JSON.stringify(p)).not.toMatch(/曠課|病假/);
  });

  it('says a seating chart has no students', () => {
    const chart = xlsx([['選修課程座位表\n(115學年度 第1學期)'], ['', '7a'], ['', '6a']]);
    expect(() => convertRoster(chart)).toThrow('roster.validation.fileNoStudents');
  });

  it('RTF (also saved as .doc): Big5 bytes, a school-made character, a blank name and a page header in between', () => {
    const cell = (s: string) => `{\\pard ${s}\\par}\n`;
    const head = `${cell("\\'be\\'c7\\'b8\\'b9")}${cell("\\'a9m\\'a6W")}`; // 學號, 姓名 (second bytes written as letters)
    const cls = "\\'b8\\'ea\\'a4@A"; // 資一A
    const student = (no: string, name: string) => `${cell(cls)}${cell(no)}${name === '' ? '' : cell(name)}`;
    const rtf =
      `{\\rtf1\\ansi\\ansicpg950{\\fonttbl{\\f0 10900099;}}${head}` +
      `${student('10900001', "\\'a4\\'fd\\'a4\\'a4")}${student('1090002X', '\\u26446?\\u-7796?')}${student('10900003', '')}` +
      `${head}${student('10900004', 'Mary Lee')}${student('10900005', "\\'a4\\'fd")}}`;
    const { source, rows } = convertRoster(strToU8(rtf));
    expect(source).toBe('chihlee');
    expect(rows.map((r) => [r.line, r.student_no, r.name])).toEqual([
      [1, '10900001', '王中'],
      [2, '1090002X', '李〓'],
      [3, '10900003', ''],
      [4, '10900004', 'Mary Lee'],
      [5, '10900005', '王'],
    ]);
  });

  it('RTF laid out with tabs', () => {
    const rtf = "{\\rtf1\\ansicpg950 \\'be\\'c7\\'b8\\'b9\t\\'a9\\'6d\\'a6\\'57\\par A1\t10900001\tAnn\\par A1\t10900002\tBob\\par}";
    expect(convertRoster(strToU8(rtf)).rows.map((r) => [r.student_no, r.name])).toEqual([
      ['10900001', 'Ann'],
      ['10900002', 'Bob'],
    ]);
  });

  it('Crystal Reports XML, and the absence report whose XML has no students', () => {
    const field = (name: string, value: string) =>
      `<Field Name="x" FieldName="{@${name}}"><FormattedValue>${value}</FormattedValue><Value>${value}</Value></Field>`;
    const report = (body: string) =>
      strToU8(`<?xml version="1.0" encoding="UTF-8" ?>\n<CrystalReport xmlns="urn:x">${body}</CrystalReport>`);
    const file = report(
      `<Section>${field('sStdID', '10900001')}${field('sStdName', '&#29579;小明')}</Section><Section>${field('sStdID', '10900002')}</Section><Section>${field('sStdID', '10900003')}${field('sStdName', '丙')}</Section>`,
    );
    expect(convertRoster(file).rows.map((r) => [r.student_no, r.name])).toEqual([
      ['10900001', '王小明'],
      ['10900002', ''],
      ['10900003', '丙'],
    ]);
    expect(() => convertRoster(report('<CrossTab/>'))).toThrow('roster.validation.fileNoStudents');
  });

  it('imports what was previewed', async () => {
    const no = `T${crypto.randomUUID().replace(/-/g, '').slice(0, 9)}1`;
    const { res, h } = await send(
      xlsx([
        ['班級', '學號', '座號', '姓名', 'Email'],
        ['資一A', no, '王小明', '', `${no}@school.edu.tw`],
      ]),
    );
    const p = await res.json<Preview>();
    expect(p.rows[0]?.status).toBe('new_account');
    const commit = await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h });
    expect(await commit.json()).toMatchObject({ added: 1, created_accounts: 1 });
  });
});

describe('Zuvio attendance download', () => {
  it('reads the students of the summary block only, and not their school e-mail', async () => {
    const head = ['編號', '學號', '信箱', '姓名', '準時次數', '遲到次數'];
    const p = await preview(
      xlsx([
        head,
        ['1', 'chihlee_10900001', 'someone@mail.example.edu', '王小明（10900001）', '3', '0'],
        ['2', 'chihlee_1090002X', '', 'Mary (Ann) Lee', '3', '0'],
        [],
        ['2026/09/15'],
        head.slice(0, 4),
        ['1', 'chihlee_10900001', 'someone@mail.example.edu', '王小明（10900001）', '準時'],
      ]),
    );
    expect(p.source).toBe('zuvio_attendance');
    expect(people(p)).toEqual([
      [2, '10900001', '王小明'],
      [3, '1090002X', 'Mary (Ann) Lee'],
    ]);
  });

  it('reads the file the question import refuses: the header of a real download, with half-width brackets', async () => {
    const head = ['編號', '學號', '信箱', '姓名', '全部(記錄次數)', '準時次數', '遲到次數', '未到次數', '請假次數'];
    const numbers = [1, 2, 3, 4, 5, 6].map((n) => `1090000${n}`);
    const rows = numbers.map((no, i) => [
      `${i + 1}`,
      `chihlee_${no}`,
      `${no}@mail.example.edu`,
      `學生${i + 1}(${no})`,
      '3',
      '3',
      '0',
      '0',
      '0',
    ]);
    const p = await preview(xlsx([head, ...rows, [], ['*請假(未註記請假事由)']]));
    expect(p.source).toBe('zuvio_attendance');
    expect(people(p)).toEqual(numbers.map((no, i) => [i + 2, no, `學生${i + 1}`]));
  });

  it('an odd or blank student number does not cut off the students after it', async () => {
    const p = await preview(
      xlsx([
        ['編號', '學號', '信箱', '姓名', '準時次數'],
        ['1', 'chihlee_12', 'a@example.edu', '甲（12）', '3'],
        ['2', '', 'b@example.edu', '乙', '3'],
        ['3', 'chihlee_10900003', 'c@example.edu', '丙（10900003）', '3'],
        [],
        ['*請假（未註記請假事由）'],
      ]),
    );
    expect(p.rows.map((r) => [r.student_no, r.name])).toEqual([
      ['12', '甲'],
      [null, '乙'],
      ['10900003', '丙'],
    ]);
  });
});

describe('ordinary files', () => {
  it('xlsx: finds the header under course information, skips blank rows and keeps groups', async () => {
    const p = await preview(
      xlsx([
        ['某課程 115-1'],
        ['教師：某'],
        ['學號', '姓名', '組別'],
        ['10900001', '王小明', '第 1 組'],
        [],
        ['10900002', '李小華', '第 1 組'],
      ]),
    );
    expect(p.source).toBe('table');
    expect(people(p).map((r) => [r[0], r[1]])).toEqual([
      [4, '10900001'],
      [6, '10900002'],
    ]);
    expect(p.rows.map((r) => r.group)).toEqual(['第 1 組', '第 1 組']);
  });

  it('csv in Big5: common characters read, a school-made character is marked instead of guessed', async () => {
    // 學號,姓名 / 10900001,王中文 / 10900002,王<FA40>
    const bytes = new Uint8Array([
      ...[0xbe, 0xc7, 0xb8, 0xb9, 0x2c, 0xa9, 0x6d, 0xa6, 0x57, 0x0d, 0x0a],
      ...strToU8('10900001,'),
      ...[0xa4, 0xfd, 0xa4, 0xa4, 0xa4, 0xe5, 0x0d, 0x0a],
      ...strToU8('10900002,'),
      ...[0xa4, 0xfd, 0xfa, 0x40, 0x0d, 0x0a],
    ]);
    const p = await preview(bytes);
    expect(p.rows.map((r) => [r.name, r.name_unclear])).toEqual([
      ['王中文', undefined],
      ['王〓', true],
    ]);
  });

  it('decodeBig5 refuses bytes that are not Big5', () => {
    expect(decodeBig5(new Uint8Array([0x41, 0xa4]))).toBeNull();
    expect(decodeBig5(new Uint8Array([0xff, 0x41]))).toBeNull();
    expect(decodeBig5(new Uint8Array([0xfc, 0xb4, 0x41]))).toBe('〓A');
  });

  it.each([
    ['broken xls', new Uint8Array([0xd0, 0xcf, 0x11, 0xe0, 0xa1, 0xb1, 0x1a, 0xe1]), 'fileUnreadable'],
    ['a file with no columns it knows', strToU8('a,b\n1,2'), 'fileMissingColumns'],
    ['pdf', strToU8('%PDF-1.4'), 'fileUnsupported'],
    ['rtf that is not a roster', strToU8('{\\rtf1\\ansi hello\\par}'), 'fileNoStudents'],
    ['xml', strToU8('<?xml version="1.0"?><other/>'), 'fileUnsupported'],
    ['broken xlsx', new Uint8Array([0x50, 0x4b, 0x03, 0x04, 1, 2, 3]), 'fileUnreadable'],
    ['not text', new Uint8Array([0xff, 0xfe, 0x41, 0x00]), 'fileUnreadable'],
  ])('refuses %s with its own message', (_, bytes, key) => {
    expect(() => convertRoster(bytes)).toThrow(`roster.validation.${key}`);
  });

  it('accepts student_no alone or email alone as a header, while a header with name still wins within 20 rows', () => {
    expect(convertRoster(strToU8('學號\nB11200001\n011200002')).rows).toEqual([
      { line: 2, name: '', student_no: 'B11200001', account: '', group: null },
      { line: 3, name: '', student_no: '011200002', account: '', group: null },
    ]);
    expect(convertRoster(strToU8('Email\na@example.edu')).rows).toEqual([
      { line: 2, name: '', student_no: null, account: 'a@example.edu', group: null },
    ]);
    // A title row like "學號名單" is not a header; the real header below it is used.
    expect(convertRoster(xlsx([['學號名單'], ['學號'], ['011200002']])).rows).toEqual([
      { line: 3, name: '', student_no: '011200002', account: '', group: null },
    ]);
    // A header with a name wins over a weaker one found earlier within the first 20 rows.
    expect(convertRoster(xlsx([['學號'], ['學號', '姓名'], ['B11200001', '王小明']])).rows).toEqual([
      { line: 3, name: '王小明', student_no: 'B11200001', account: '', group: null },
    ]);
    // A title row without a real header is rejected.
    expect(() => convertRoster(xlsx([['學號名單'], ['B11200001'], ['B11200002']]))).toThrow('roster.validation.fileMissingColumns');
  });

  it('imports headerless single-column student numbers including the first row, and rejects ambiguous files', () => {
    const csv = convertRoster(strToU8('011200002\nB112-0001\n1090002X\n'));
    expect(csv).toEqual({
      source: 'table',
      rows: [
        { line: 1, name: '', student_no: '011200002', account: '', group: null },
        { line: 2, name: '', student_no: 'B112-0001', account: '', group: null },
        { line: 3, name: '', student_no: '1090002X', account: '', group: null },
      ],
    });
    const sheet = convertRoster(xlsx([['A123'], [], ['12345678901234567890']]));
    expect(sheet.rows).toEqual([
      { line: 1, name: '', student_no: 'A123', account: '', group: null },
      { line: 3, name: '', student_no: '12345678901234567890', account: '', group: null },
    ]);
    for (const bad of [
      strToU8('B11200001,王小明\nB11200002,李小華'),
      strToU8('123\n456'),
      strToU8('ABCD\nEFGH'),
      strToU8('B11200001\n王小明'),
      strToU8(`${'1'.repeat(21)}\nB11200001`),
    ]) {
      expect(() => convertRoster(bad)).toThrow('roster.validation.fileMissingColumns');
    }
  });

  it('converts numeric xlsx cells without exponent or decimals while keeping text cells verbatim', () => {
    expect(formatNumericCell('10900001.0')).toBe('10900001');
    expect(formatNumericCell('1.0900001E+7')).toBe('10900001');
    expect(formatNumericCell('1.1201020304E+11')).toBe('112010203040');
    expect(formatNumericCell('85.5')).toBe('85.5');

    const sheet =
      '<worksheet><sheetData>' +
      '<row r="1"><c r="A1" t="inlineStr"><is><t>學號</t></is></c></row>' +
      '<row r="2"><c r="A2"><v>10900001.0</v></c></row>' +
      '<row r="3"><c r="A3" t="n"><v>1.1201020304E+11</v></c></row>' +
      '<row r="4"><c r="A4" t="inlineStr"><is><t>011200002</t></is></c></row>' +
      '<row r="5"><c r="A5" t="s"><v>0</v></c></row>' +
      '</sheetData></worksheet>';
    const file = zipSync({
      'xl/sharedStrings.xml': strToU8('<sst><si><t>112E05</t></si></sst>'),
      'xl/worksheets/sheet1.xml': strToU8(sheet),
    });
    expect(convertRoster(file).rows.map((r) => r.student_no)).toEqual(['10900001', '112010203040', '011200002', '112E05']);

    // Headerless single-column xlsx with numeric cells also works; non-integer decimals stay rejected.
    const headerlessNumeric = zipSync({
      'xl/worksheets/sheet1.xml': strToU8(
        '<worksheet><sheetData>' +
          '<row r="1"><c r="A1"><v>1.0900001E+7</v></c></row>' +
          '<row r="2"><c r="A2" t="n"><v>10900002.0</v></c></row>' +
          '</sheetData></worksheet>',
      ),
    });
    expect(convertRoster(headerlessNumeric).rows.map((r) => [r.line, r.student_no])).toEqual([
      [1, '10900001'],
      [2, '10900002'],
    ]);
    const decimals = zipSync({
      'xl/worksheets/sheet1.xml': strToU8('<worksheet><sheetData><row r="1"><c r="A1" t="n"><v>85.5</v></c></row></sheetData></worksheet>'),
    });
    expect(() => convertRoster(decimals)).toThrow('roster.validation.fileMissingColumns');
  });
});

describe('roster import templates', () => {
  it('serves csv (UTF-8 BOM) and xlsx (text student_no column) templates that round-trip through the import parser', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const headers = await bearer(t);

    for (const kind of ['full', 'numbers'] as const) {
      for (const format of ['csv', 'xlsx'] as const) {
        for (const lang of ['zh', 'en'] as const) {
          const res = await call('GET', `/courses/${cid}/roster-imports/template?format=${format}&kind=${kind}&lang=${lang}`, { headers });
          expect(res.status).toBe(200);
          expect(res.headers.get('Content-Disposition')).toContain(`.${format}`);
          expect(res.headers.get('Cache-Control')).toBe('private, max-age=3600');
          const bytes = new Uint8Array(await res.arrayBuffer());

          if (format === 'csv') {
            // UTF-8 BOM so Excel opens Chinese cleanly.
            expect([...bytes.slice(0, 3)]).toEqual([0xef, 0xbb, 0xbf]);
          } else {
            const parts = unzipSync(bytes);
            expect(strFromU8(parts['xl/styles.xml'] ?? new Uint8Array())).toContain('<xf numFmtId="49"');
            const xmlText = strFromU8(parts['xl/worksheets/sheet1.xml'] ?? new Uint8Array());
            expect(xmlText).toMatch(/<cols><col min="1" max="1" width="\d+" style="1"/);
            expect(xmlText).toContain('<c s="1" t="inlineStr">');
          }

          // Round-trip through the browser converter + preview endpoint.
          const converted = convertRoster(bytes);
          expect(converted.source).toBe('table');
          expect(converted.rows.map((r) => r.student_no)).toEqual(['B11200001', '011200002']);

          const pv = await call('POST', `/courses/${cid}/roster-imports`, {
            headers,
            body: { source: converted.source, rows: converted.rows },
          });
          expect(pv.status).toBe(201);
          const body = await pv.json<{ mode?: string; summary: Record<string, number>; groups: { name: string }[] }>();
          if (kind === 'full') {
            expect(body.mode).toBeUndefined();
            expect(body.summary).toMatchObject({ total: 2, new_accounts: 2, errors: 0 });
            expect(body.groups).toHaveLength(2);
          } else {
            expect(body.mode).toBe('match');
            expect(body.summary).toMatchObject({ total: 2, not_joined: 2, errors: 0 });
          }

          // Native App CSV path round-trips as well.
          if (format === 'csv') {
            const csvPv = await call('POST', `/courses/${cid}/roster-imports`, {
              headers,
              body: { csv: strFromU8(bytes) },
            });
            expect(csvPv.status).toBe(201);
            const csvBody = await csvPv.json<{ mode?: string; summary: Record<string, number> }>();
            expect(csvBody.mode).toBe(kind === 'numbers' ? 'match' : undefined);
            expect(csvBody.summary.errors).toBe(0);
          }
        }
      }
    }
  });

  it('allows staff (teacher and TA), refuses students, and validates query parameters', async () => {
    const t = await createUser({ role: 'teacher' });
    const ta = await createUser({ role: 'teacher' });
    const student = await createUser({ role: 'student' });
    const cid = await createCourse(t);
    await addMember(cid, ta, 'ta');
    await addMember(cid, student, 'student', 1);

    expect((await call('GET', `/courses/${cid}/roster-imports/template`, { headers: await bearer(ta) })).status).toBe(200);
    expect((await call('GET', `/courses/${cid}/roster-imports/template`, { headers: await bearer(student) })).status).toBe(403);
    expect((await call('GET', `/courses/${cid}/roster-imports/template?format=pdf`, { headers: await bearer(t) })).status).toBe(400);
    expect((await call('GET', `/courses/${cid}/roster-imports/template?kind=other`, { headers: await bearer(t) })).status).toBe(400);
    expect((await call('GET', `/courses/${cid}/roster-imports/template?lang=ja`, { headers: await bearer(t) })).status).toBe(400);
  });
});
