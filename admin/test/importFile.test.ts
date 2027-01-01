import { describe, expect, it } from 'vitest';
import { POLICY } from '../../api/src/lib/policy';
import { matchColumns, missingFields, prepareRows } from '../src/lib/importColumns';
import { columnLetter, decodeText, FILE_MAX, readTable, ROWS_MAX, toTable } from '../src/lib/importFile';
import { textRows, workbook, zip } from './helpers/xlsx';

const csv = (text: string) => new TextEncoder().encode(text);
const table = (text: string) => readTable(csv(text));
const problem = (bytes: Uint8Array, sheet = 0) =>
  readTable(bytes, sheet).then(
    () => 'read',
    (e: { problem?: string }) => e.problem,
  );

describe('CSV', () => {
  it('reads quotes, commas and line ends inside quotes, and skips empty lines keeping the line numbers', async () => {
    const t = await table('課號,課名\r\n\r\nCS1,"程式, ""甲""\r\n班"\r\n,\r\nCS2,x\r\n');
    expect(t.headers).toEqual(['課號', '課名']);
    expect(t.rows).toEqual([
      ['CS1', '程式, "甲"\r\n班'],
      ['CS2', 'x'],
    ]);
    expect(t.lines).toEqual([3, 5]);
  });

  it('reads UTF-8 with a byte-order mark and Big5 alike', async () => {
    const big5 = Uint8Array.from([189, 210, 184, 185, 44, 189, 210, 166, 87, 44, 168, 173, 164, 192, 44, 69, 109, 97, 105, 108, 10, 67, 83, 49, 44, 181, 123, 166, 161, 179, 93, 173, 112, 44, 190, 199, 165, 205, 44, 97, 64, 101, 120, 97, 109, 112, 108, 101, 46, 101, 100, 117, 10]);
    const expected = { headers: ['課號', '課名', '身分', 'Email'], rows: [['CS1', '程式設計', '學生', 'a@example.edu']] };
    expect(await readTable(big5)).toMatchObject(expected);
    expect(await table('\uFEFF課號,課名,身分,Email\nCS1,程式設計,學生,a@example.edu\n')).toMatchObject(expected);
    expect(() => decodeText(Uint8Array.from([0x41, 0, 0x42, 0]))).toThrow('encoding');
  });

  it('gives a file without rows none, and tells headings that repeat or are empty apart', async () => {
    expect(await table('')).toMatchObject({ headers: [], rows: [] });
    expect(await table('課號,課名\n')).toMatchObject({ headers: ['課號', '課名'], rows: [] });
    expect((await table('name,name,,ｎａｍｅ\na,b,c,d,e\n')).headers).toEqual(['name', 'name (2)', 'C', 'name (3)', 'E']);
    expect([columnLetter(0), columnLetter(25), columnLetter(26)]).toEqual(['A', 'Z', 'AA']);
  });

  it('refuses more rows than the policy takes, and a file over the size', async () => {
    expect(ROWS_MAX).toBe(POLICY.SCHOOL_IMPORT_ROWS_MAX);
    const rows = Array.from({ length: ROWS_MAX + 2 }, () => ['x']);
    expect(() => toTable(rows)).toThrow('too_many_rows');
    expect(toTable(rows.slice(0, -1)).rows).toHaveLength(ROWS_MAX);
    expect(await problem(new Uint8Array(FILE_MAX + 1))).toBe('too_big');
  });
});

describe('XLSX', () => {
  it('lists the sheets a person sees and reads the chosen one, with shared strings and merged cells', async () => {
    const book = await workbook(
      [
        ['lookup', textRows([['no']]), 'hidden'],
        ['上學期', '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row><row r="2"><c r="A2" t="inlineStr"><is><t>CS1</t></is></c><c r="B2"><v>7</v></c></row><row r="3"><c r="B3"><v>8</v></c></row>'],
        ['other', textRows([['x'], ['y']])],
      ],
      { 'xl/worksheets/sheet2.xml': '<worksheet><sheetData><row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row><row r="2"><c r="A2" t="inlineStr"><is><t>CS1</t></is></c><c r="B2"><v>7</v></c></row><row r="3"><c r="B3"><v>8</v></c></row></sheetData><mergeCells><mergeCell ref="A2:A3"/></mergeCells></worksheet>' },
      ['課號', 'n'],
    );
    expect(await readTable(book)).toMatchObject({ sheets: ['上學期', 'other'], sheet: 0, headers: ['課號', 'n'], rows: [['CS1', '7'], ['CS1', '8']] });
    expect(await readTable(book, 1)).toMatchObject({ sheet: 1, headers: ['x'], rows: [['y']] });
  });

  it('keeps student numbers as shown, reads dates as days, and takes a formula’s stored value only', async () => {
    const cells = [
      '<c r="A2"><v>412345678</v></c>',
      '<c r="B2" s="3"><v>123</v></c>',
      '<c r="C2" t="str"><f>"00"&amp;"12"</f><v>0012</v></c>',
      '<c r="D2" s="1"><v>46388</v></c>',
      '<c r="E2" s="2"><v>46388.5</v></c>',
      '<c r="F2"><f>0.1+0.2</f><v>0.30000000000000004</v></c>',
      '<c r="G2"><f>A1</f></c>',
    ];
    const book = await workbook([['s', `${textRows([['a', 'b', 'c', 'd', 'e', 'f', 'g']])}<row r="2">${cells.join('')}</row>`]]);
    expect((await readTable(book)).rows).toEqual([['412345678', '00000123', '0012', '2027-01-01', '2027-01-01', '0.3', '']]);
  });

  it('refuses macros, links outside the file, the old format and what is no workbook', async () => {
    const sheet: [string, string][] = [['s', textRows([['a'], ['b']])]];
    expect(await problem(await workbook(sheet, { 'xl/vbaProject.bin': 'x' }))).toBe('macros');
    expect(await problem(await workbook(sheet, { '[Content_Types].xml': '<Types><Override ContentType="application/vnd.ms-excel.sheet.macroEnabled.main+xml"/></Types>' }))).toBe('macros');
    expect(await problem(await workbook(sheet, { 'xl/externalLinks/externalLink1.xml': '<x/>' }))).toBe('external');
    expect(await problem(await workbook(sheet, { 'xl/connections.xml': '<x/>' }))).toBe('external');
    const rel = (type: string) => ({
      'xl/worksheets/_rels/sheet1.xml.rels': `<Relationships><Relationship Id="h" Type="http://x/${type}" Target="mailto:a@example.edu" TargetMode="External"/></Relationships>`,
    });
    expect(await problem(await workbook(sheet, rel('oleObject')))).toBe('external');
    // An address somebody can press in a cell is what Excel writes for every e-mail typed in.
    expect(await problem(await workbook(sheet, rel('hyperlink')))).toBe('read');
    expect(await problem(Uint8Array.from([0xd0, 0xcf, 0x11, 0xe0, 0, 0]))).toBe('old_excel');
    expect(await problem(Uint8Array.from([0x50, 0x4b, 0x03, 0x04, 1, 2, 3]))).toBe('bad_file');
    expect(await problem(await zip({ 'a.txt': 'a' }))).toBe('bad_file');
  });

  it('refuses a file that unpacks to more than it may, or than it says', async () => {
    const sheet: [string, string][] = [['s', textRows([['a'], ['b']])]];
    const book = await workbook(sheet);
    expect(await problem(book)).toBe('read');
    const lying = await zip({ 'xl/workbook.xml': '<workbook/>'.repeat(1000) }, { 'xl/workbook.xml': 10 });
    expect(await problem(lying)).toBe('unpacked');
    const declared = await zip({ 'xl/workbook.xml': '<workbook/>' }, { 'xl/workbook.xml': 300 * 1024 * 1024 });
    expect(await problem(declared)).toBe('unpacked');
    const many = await zip(Object.fromEntries(Array.from({ length: 2001 }, (_, i) => [`f${i}`, ''])));
    expect(await problem(many)).toBe('unpacked');
  });

  it('refuses a value beyond the row limit and not the formatting Excel leaves far down', async () => {
    const head = textRows([['a'], ['b']]);
    const far = (cell: string) => workbook([['s', `${head}<row r="500000">${cell}</row>`]]);
    expect(await problem(await far('<c r="A500000" s="1"/>'))).toBe('read');
    expect(await problem(await far('<c r="A500000"><v>1</v></c>'))).toBe('too_many_rows');
  });
});

describe('columns and rows', () => {
  const headers = ['課程代碼', '課程名稱', '身份', 'E-mail', '姓名', 'Student Number', '備註'];
  const of = (...rows: string[][]) => ({ headers, rows, lines: rows.map((_, i) => i + 2) });

  it('matches known Chinese and English names and names what is missing', () => {
    const columns = matchColumns(headers);
    expect(columns).toEqual({ course_code: '課程代碼', course_title: '課程名稱', role: '身份', email: 'E-mail', name: '姓名', student_no: 'Student Number' });
    expect(missingFields(columns)).toEqual([]);
    expect(matchColumns(['course_code', 'Course Name', 'ROLE', 'email', 'name', 'student_no'])).toMatchObject({ course_title: 'Course Name', role: 'ROLE' });
    expect(missingFields(matchColumns(['課號', '姓名']))).toEqual(['course_title', 'role', 'email']);
  });

  it('turns rows into the API’s, with full-width codes, numbers and addresses made half-width', () => {
    const { rows, bad } = prepareRows(
      of(
        ['ＣＳ１０１', '程式（一）', '授課教師', 'ｔ＠example.edu', '王　老師', '', 'x'],
        ['CS101', '程式（一）', 'Student', ' s@Example.EDU ', '', '００１２３', ''],
        ['CS101', '程式（一）', 'constructor', 'c@example.edu', '', '', ''],
        ['', '程式', '學生', 'n@example.edu', '', '', ''],
        ['CS101', '程式（一）', '學生', 'not an address', '', '', ''],
      ),
      matchColumns(headers),
    );
    expect(rows).toEqual([
      { n: 1, course_code: 'CS101', course_title: '程式（一）', role: 'teacher', email: 't@example.edu', name: '王　老師' },
      { n: 2, course_code: 'CS101', course_title: '程式（一）', role: 'student', email: 's@example.edu', student_no: '00123' },
    ]);
    expect(bad).toEqual([
      { line: 4, field: 'role', code: 'unknown_value' },
      { line: 5, field: 'course_code', code: 'required' },
      { line: 6, field: 'email', code: 'invalid_email' },
    ]);
  });

  it('does not use a column that was unchosen', () => {
    const columns = { ...matchColumns(headers), name: '' };
    expect(prepareRows(of(['C', 'T', 'ta', 'a@example.edu', 'N', '', '']), columns).rows).toEqual([
      { n: 1, course_code: 'C', course_title: 'T', role: 'ta', email: 'a@example.edu' },
    ]);
  });
});
