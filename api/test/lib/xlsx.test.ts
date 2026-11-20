import { strFromU8, unzipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import { cellXml, XlsxWriter, xmlEscape } from '../../src/lib/xlsx';

function build(rows: unknown[][]): Record<string, string> {
  const w = new XlsxWriter();
  const chunks: Uint8Array[] = [];
  w.addRows(rows);
  chunks.push(...w.drain());
  w.finish();
  chunks.push(...w.drain());
  expect(w.finished).toBe(true);
  const total = chunks.reduce((n, c) => n + c.byteLength, 0);
  const buf = new Uint8Array(total);
  let off = 0;
  for (const c of chunks) {
    buf.set(c, off);
    off += c.byteLength;
  }
  return Object.fromEntries(Object.entries(unzipSync(buf)).map(([k, v]) => [k, strFromU8(v)]));
}

describe('XlsxWriter (SpreadsheetML, inline strings)', () => {
  it('produces a valid package with the required parts', () => {
    const files = build([
      ['姓名', '分數'],
      ['王小明', 90],
    ]);
    expect(Object.keys(files).sort()).toEqual([
      '[Content_Types].xml',
      '_rels/.rels',
      'xl/_rels/workbook.xml.rels',
      'xl/styles.xml',
      'xl/workbook.xml',
      'xl/worksheets/sheet1.xml',
    ]);
    const sheet = files['xl/worksheets/sheet1.xml'] ?? '';
    expect(sheet).toContain('<row><c t="inlineStr"><is><t xml:space="preserve">姓名</t></is></c>');
    expect(sheet).toContain('<c t="n"><v>90</v></c>');
    expect(sheet.endsWith('</sheetData></worksheet>')).toBe(true);
    expect(sheet).not.toContain('sharedStrings');
  });

  it('streams many rows', () => {
    const rows = Array.from({ length: 5000 }, (_, i) => [i, `row ${i}`]);
    const sheet = build(rows)['xl/worksheets/sheet1.xml'] ?? '';
    expect(sheet.match(/<row>/g)?.length).toBe(5000);
  });

  it('escapes XML, strips invalid control chars and neutralises formulas', () => {
    expect(xmlEscape('a<b>&"c"\u0001')).toBe('a&lt;b&gt;&amp;&quot;c&quot;');
    expect(cellXml('=HYPERLINK("http://x")')).toContain(`'=HYPERLINK(&quot;http://x&quot;)`);
    expect(cellXml('+1')).toContain(`'+1`);
    expect(cellXml(null)).toBe('<c/>');
    expect(cellXml(true)).toBe('<c t="b"><v>1</v></c>');
    expect(cellXml(Number.NaN)).toContain('inlineStr');
  });
});
