import { strToU8, zipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import { parseCsv } from '../../src/lib/csv';
import { XlsxReadError, readXlsxRows } from '../../src/lib/xlsxRead';

/** A workbook as Excel writes it: shared strings, rich text, numbers, booleans, gaps, sheet via the rels. */
function excelLike(): Uint8Array {
  return zipSync({
    'xl/workbook.xml': strToU8(
      '<workbook xmlns:r="r"><sheets><sheet name="題目" sheetId="1" r:id="rId3"/><sheet name="x" sheetId="2" r:id="rId9"/></sheets></workbook>',
    ),
    'xl/_rels/workbook.xml.rels': strToU8(
      '<Relationships><Relationship Id="rId9" Target="worksheets/sheet9.xml"/><Relationship Id="rId3" Type="ws" Target="worksheets/sheet2.xml"/></Relationships>',
    ),
    'xl/sharedStrings.xml': strToU8(
      '<sst><si><t>題型</t></si><si><r><t>題</t></r><r><rPr/><t xml:space="preserve">目</t></r><rPh><t>だい</t></rPh></si><si><t>A &amp; B &lt;ok&gt;</t></si></sst>',
    ),
    'xl/worksheets/sheet2.xml': strToU8(
      '<worksheet><sheetData>' +
        '<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c></row>' +
        '<row r="3"><c r="A3" t="inlineStr"><is><t>single</t></is></c><c r="C3" t="s"><v>2</v></c><c r="D3"><v>42</v></c><c r="E3" t="b"><v>1</v></c></row>' +
        '</sheetData></worksheet>',
    ),
    'xl/worksheets/sheet9.xml': strToU8(
      '<worksheet><sheetData><row r="1"><c r="A1" t="inlineStr"><is><t>wrong sheet</t></is></c></row></sheetData></worksheet>',
    ),
  });
}

describe('readXlsxRows (T-QST-14)', () => {
  it('reads the first sheet with shared / rich / inline strings, numbers, booleans and row numbers', () => {
    expect(readXlsxRows(excelLike())).toEqual([['題型', '題目'], [], ['single', '', 'A & B <ok>', '42', 'TRUE']]);
  });

  /** A one-sheet workbook from raw sheet XML (and optional shared strings / workbook). */
  const book = (sheet: string, extra: Record<string, string> = {}) =>
    zipSync({ 'xl/worksheets/sheet1.xml': strToU8(`<worksheet><sheetData>${sheet}</sheetData></worksheet>`), ...mapU8(extra) });
  const mapU8 = (o: Record<string, string>) => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, strToU8(v)]));

  it('unclosed rows / cells are linear-time (no regex rescans) and the closed rows before them still read', () => {
    const ok = '<row r="1"><c r="A1" t="inlineStr"><is><t>keep</t></is></c></row>';
    const t0 = performance.now();
    const rows = readXlsxRows(book(ok + '<row r="2"><c r="A2">'.repeat(200_000) + '<row'.repeat(100_000)));
    const rows2 = readXlsxRows(book('<row r="1">' + '<c r="A1"><v>'.repeat(200_000)));
    expect(performance.now() - t0).toBeLessThan(2000);
    expect(rows).toEqual([['keep']]);
    expect(rows2).toEqual([]);
  });

  it('drops phonetic runs and lists sheets in linear time when tags never close', () => {
    const cell = (inner: string) => `<row r="1"><c r="A1" t="inlineStr"><is>${inner}</is></c></row>`;
    expect(readXlsxRows(book(cell('<t>a</t><rPh sb="0"><t>x</t></rPh><t>b</t><rPh><t>c</t>')))).toEqual([['abc']]);
    const t0 = performance.now();
    expect(readXlsxRows(book(cell(`<t>k</t>${'<rPh '.repeat(40_000)}`)))).toEqual([['k']]);
    const rels = '<Relationships></Relationships>';
    const hostile = { 'xl/workbook.xml': '<sheet '.repeat(30_000), 'xl/_rels/workbook.xml.rels': rels };
    expect(readXlsxRows(book(cell('<t>k</t>'), hostile))).toEqual([['k']]);
    const links = {
      'xl/workbook.xml': '<sheets><sheet r:id="r1"/></sheets>',
      'xl/_rels/workbook.xml.rels': '<Relationship '.repeat(15_000),
    };
    expect(readXlsxRows(book(cell('<t>k</t>'), links))).toEqual([['k']]);
    expect(performance.now() - t0).toBeLessThan(1000);
  });

  it('reads rows of formatting-only cells as blank (before the header and after the data)', () => {
    const rows = readXlsxRows(
      book(
        '<row r="1"><c r="A1" s="3"/><c r="B1" s="3"/></row>' +
          '<row r="2"><c r="A2" t="inlineStr"><is><t>type</t></is></c><c r="B2" t="inlineStr"><is><t>prompt</t></is></c></row>' +
          '<row r="3"><c r="A3" t="inlineStr"><is><t>text</t></is></c><c r="B3" t="inlineStr"><is><t>Q</t></is></c></row>' +
          '<row r="4"><c r="A4" s="2"/><c r="B4" t="inlineStr"><is><t> </t></is></c></row>',
      ),
    );
    expect(rows).toEqual([[], ['type', 'prompt'], ['text', 'Q'], []]);
  });

  it('keeps shared-string indexes after a self-closing <si/> and decodes _xHHHH_ escapes', () => {
    const rows = readXlsxRows(
      book('<row r="1"><c r="A1" t="s"><v>0</v></c><c r="B1" t="s"><v>1</v></c><c r="C1" t="s"><v>2</v></c></row>', {
        'xl/sharedStrings.xml': '<sst><si/><si><t>b_x000D_</t></si><si><t>c</t></si></sst>',
      }),
    );
    expect(rows).toEqual([['', 'b\r', 'c']]);
  });

  it('skips a hidden first sheet', () => {
    const file = zipSync({
      'xl/workbook.xml': strToU8(
        '<workbook><sheets><sheet name="lists" state="hidden" sheetId="1" r:id="rId1"/><sheet name="q" sheetId="2" r:id="rId2"/></sheets></workbook>',
      ),
      'xl/_rels/workbook.xml.rels': strToU8(
        '<Relationships><Relationship Id="rId1" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Target="worksheets/sheet2.xml"/></Relationships>',
      ),
      'xl/worksheets/sheet1.xml': strToU8('<worksheet><sheetData><row r="1"><c r="A1"><v>1</v></c></row></sheetData></worksheet>'),
      'xl/worksheets/sheet2.xml': strToU8('<worksheet><sheetData><row r="1"><c r="A1"><v>2</v></c></row></sheetData></worksheet>'),
    });
    expect(readXlsxRows(file)).toEqual([['2']]);
  });

  it('repeats a vertically merged cell down its rows (a merged chapter), not into blank rows', () => {
    const cell = (ref: string, v: string) => `<c r="${ref}" t="inlineStr"><is><t>${v}</t></is></c>`;
    const file = zipSync({
      'xl/worksheets/sheet1.xml': strToU8(
        '<worksheet><sheetData>' +
          `<row r="1">${cell('A1', 'q1')}${cell('B1', 'ch1')}</row>` +
          `<row r="2">${cell('A2', 'q2')}<c r="B2" s="1"/></row>` +
          `<row r="3"><c r="B3" s="1"/></row>` +
          `<row r="4">${cell('A4', 'q4')}</row>` +
          `<row r="5">${cell('A5', 'q5')}${cell('B5', 'wide')}</row>` +
          '</sheetData><mergeCells count="2"><mergeCell ref="B1:B4"/><mergeCell ref="B5:C5"/></mergeCells></worksheet>',
      ),
    });
    expect(readXlsxRows(file)).toEqual([['q1', 'ch1'], ['q2', 'ch1'], [], ['q4', 'ch1'], ['q5', 'wide']]);
  });

  it('refuses a workbook whose parts together would inflate past the cap (zip bomb)', () => {
    const zeros = new Uint8Array(12 * 1024 * 1024);
    const file = zipSync({
      'xl/worksheets/sheet1.xml': zeros,
      'xl/worksheets/sheet2.xml': zeros,
      'xl/worksheets/sheet3.xml': zeros,
    });
    expect(file.length).toBeLessThan(1024 * 1024);
    expect(() => readXlsxRows(file)).toThrow(XlsxReadError);
  });

  it('refuses non-zip and broken zip input', () => {
    expect(() => readXlsxRows(strToU8('type,prompt'))).toThrow(XlsxReadError);
    expect(() => readXlsxRows(new Uint8Array([0x50, 0x4b, 0x03, 0x04, 9, 9, 9]))).toThrow(XlsxReadError);
    expect(() => readXlsxRows(zipSync({ 'a.txt': strToU8('x') }))).toThrow(XlsxReadError);
  });
});

describe('parseCsv keepBlank', () => {
  it('keeps blank records so indexes are record numbers', () => {
    expect(parseCsv('﻿a,b\n\n"c\nd",e\n', { keepBlank: true })).toEqual([['a', 'b'], [], ['c\nd', 'e']]);
    expect(parseCsv('a,b\n\nc,d\n')).toEqual([
      ['a', 'b'],
      ['c', 'd'],
    ]);
  });
});
