/**
 * Streaming xlsx (SpreadsheetML) writer on fflate (SDD §15, A-16). Inline strings only (no sharedStrings),
 * one worksheet, rows streamed through a deflate entry so memory stays flat regardless of row count.
 * Text cells get the same formula-injection guard as CSV (SDD §7 #38). Style 1 is the Text number format (`@`):
 * with `textColumns` the first columns are formatted as text, so what a user types there later (1,2 · 3/4 · 50%)
 * stays as typed instead of becoming a number or a date (the question import template, SDD §22.27).
 */
import { strToU8, Zip, ZipDeflate } from 'fflate';

const STATIC: Record<string, string> = {
  '[Content_Types].xml':
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>',
  '_rels/.rels':
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>',
  'xl/workbook.xml':
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>',
  'xl/_rels/workbook.xml.rels':
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>',
  'xl/styles.xml':
    '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="1"><font><sz val="11"/><name val="Calibri"/></font></fonts><fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="49" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/></cellXfs></styleSheet>',
};

const SHEET_OPEN =
  '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">';
/** Style index of the Text number format in styles.xml. */
const TEXT_STYLE = 1;
const SHEET_TAIL = '</sheetData></worksheet>';

// eslint-disable-next-line no-control-regex
const INVALID_XML = /[\u0000-\u0008\u000B\u000C\u000E-\u001F￾￿]/g;
const FORMULA_START = /^[=+\-@\t\r\n＝＋－＠]/;

export function xmlEscape(s: string): string {
  return s.replace(INVALID_XML, '').replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' })[c] ?? c);
}

export function cellXml(v: unknown, style?: number): string {
  const st = style === undefined ? '' : ` s="${style}"`;
  if (v === null || v === undefined || v === '') return `<c${st}/>`;
  if (typeof v === 'number' && Number.isFinite(v)) return `<c${st} t="n"><v>${v}</v></c>`;
  if (typeof v === 'boolean') return `<c${st} t="b"><v>${v ? 1 : 0}</v></c>`;
  let s = typeof v === 'string' ? v : JSON.stringify(v);
  if (FORMULA_START.test(s)) s = `'${s}`;
  return `<c${st} t="inlineStr"><is><t xml:space="preserve">${xmlEscape(s)}</t></is></c>`;
}

export class XlsxWriter {
  private readonly zip: Zip;
  private readonly sheet: ZipDeflate;
  private readonly out: Uint8Array[] = [];
  private done = false;
  private error: Error | null = null;
  private readonly textColumns: number;

  /** `textColumns`: format columns 1…n as text (style 1), including cells written later in Excel. */
  constructor(opts: { textColumns?: number } = {}) {
    this.textColumns = opts.textColumns ?? 0;
    this.zip = new Zip((err, chunk, final) => {
      if (err) this.error = err;
      else this.out.push(chunk);
      if (final) this.done = true;
    });
    for (const [name, xml] of Object.entries(STATIC)) {
      const f = new ZipDeflate(name, { level: 6 });
      this.zip.add(f);
      f.push(strToU8(xml), true);
    }
    this.sheet = new ZipDeflate('xl/worksheets/sheet1.xml', { level: 6 });
    this.zip.add(this.sheet);
    const cols =
      this.textColumns > 0 ? `<cols><col min="1" max="${this.textColumns}" width="18" style="${TEXT_STYLE}" customWidth="1"/></cols>` : '';
    this.sheet.push(strToU8(`${SHEET_OPEN}${cols}<sheetData>`));
  }

  addRows(rows: readonly (readonly unknown[])[]): void {
    if (rows.length === 0) return;
    const n = this.textColumns;
    this.sheet.push(
      strToU8(rows.map((r) => `<row>${r.map((v, i) => cellXml(v, i < n ? TEXT_STYLE : undefined)).join('')}</row>`).join('')),
    );
  }

  finish(): void {
    this.sheet.push(strToU8(SHEET_TAIL), true);
    this.zip.end();
  }

  /** Bytes produced since the last drain. */
  drain(): Uint8Array[] {
    if (this.error) throw this.error;
    return this.out.splice(0);
  }

  get finished(): boolean {
    return this.done;
  }
}
