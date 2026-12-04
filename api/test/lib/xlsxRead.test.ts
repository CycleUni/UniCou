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
