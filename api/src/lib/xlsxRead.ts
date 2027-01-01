/**
 * Minimal xlsx reader on fflate (T-QST-14, SDD §22.27): the first worksheet as rows of cell text. Shared and
 * inline strings, numbers and booleans; no formulas (the cached value is used), dates stay serial numbers.
 * Every part, and all parts together, are size-checked before inflating (zip-bomb guard). Blank rows (cells
 * with formatting only) read as []; a vertically merged cell repeats its value down the merged rows.
 * Throws XlsxReadError on anything unreadable.
 */
import { strFromU8, unzipSync } from 'fflate';
import { attr, elements, fillVerticalMerges, sharedStringsOf, sheetRows } from './xlsxSheet';

export { attr, colOf, type Element, elements, sheetRows } from './xlsxSheet';

export class XlsxReadError extends Error {}

/** Largest single inflated part (sheet XML, shared strings). */
const PART_MAX = 16 * 1024 * 1024;
/** All inflated parts together (the declared sizes; fflate never inflates past them). */
const TOTAL_MAX = 32 * 1024 * 1024;

export const isZip = (bytes: Uint8Array) =>
  bytes.length >= 4 && bytes[0] === 0x50 && bytes[1] === 0x4b && bytes[2] === 0x03 && bytes[3] === 0x04;

function firstSheetPath(files: Record<string, Uint8Array>): string {
  const wb = files['xl/workbook.xml'];
  const rels = files['xl/_rels/workbook.xml.rels'];
  if (wb && rels) {
    // The first sheet the teacher can see (a hidden first sheet, e.g. lookup lists, is skipped).
    const sheets = Array.from(elements(strFromU8(wb), 'sheet'), (e) => e.attrs);
    const sheet = sheets.find((a) => (attr(a, 'state') ?? 'visible') === 'visible') ?? sheets[0];
    const rid = sheet !== undefined ? attr(sheet, 'r:id') : undefined;
    if (rid !== undefined) {
      for (const { attrs } of elements(strFromU8(rels), 'Relationship')) {
        if (attr(attrs, 'Id') !== rid) continue;
        const target = attr(attrs, 'Target') ?? '';
        const path = target.startsWith('/') ? target.slice(1) : `xl/${target}`;
        if (files[path]) return path;
      }
    }
  }
  if (files['xl/worksheets/sheet1.xml']) return 'xl/worksheets/sheet1.xml';
  throw new XlsxReadError('no worksheet');
}

/**
 * Rows of the first worksheet, indexed by row number − 1 (blank or missing rows are []), so callers can
 * report spreadsheet row numbers. Cell text is untrimmed. When `budget` is given, each wanted part's
 * `originalSize` is subtracted from `budget.left` before inflating, throwing XlsxReadError below 0. `numeric` rewrites the raw
 * text of number cells.
 */
export function readXlsxRows(bytes: Uint8Array, budget?: { left: number }, numeric?: (raw: string) => string): string[][] {
  if (!isZip(bytes)) throw new XlsxReadError('not a zip');
  let files: Record<string, Uint8Array>;
  let total = 0;
  try {
    files = unzipSync(bytes, {
      filter: (f) => {
        const wanted =
          f.name === 'xl/workbook.xml' ||
          f.name === 'xl/_rels/workbook.xml.rels' ||
          f.name === 'xl/sharedStrings.xml' ||
          /^xl\/worksheets\/[^/]+\.xml$/.test(f.name);
        if (!wanted) return false;
        total += f.originalSize;
        if (f.originalSize > PART_MAX || total > TOTAL_MAX) throw new XlsxReadError('part too large');
        if (budget !== undefined) {
          budget.left -= f.originalSize;
          if (budget.left < 0) throw new XlsxReadError('budget exceeded');
        }
        return true;
      },
    });
  } catch (e) {
    if (e instanceof XlsxReadError) throw e;
    throw new XlsxReadError('bad zip');
  }
  const sheet = files[firstSheetPath(files)];
  if (!sheet) throw new XlsxReadError('no worksheet');
  const xml = strFromU8(sheet);
  const out = sheetRows(xml, sharedStrings(files), numeric);
  fillVerticalMerges(xml, out);
  return out;
}

export function sharedStrings(files: Record<string, Uint8Array>): string[] {
  const ss = files['xl/sharedStrings.xml'];
  return ss ? sharedStringsOf(strFromU8(ss)) : [];
}
