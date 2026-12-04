/**
 * Minimal xlsx reader on fflate (T-QST-14, SDD §22.25): the first worksheet as rows of cell text. Shared and
 * inline strings, numbers and booleans; no formulas (the cached value is used), dates stay serial numbers.
 * Every part is size-checked before inflating (zip-bomb guard). Throws XlsxReadError on anything unreadable.
 */
import { strFromU8, unzipSync } from 'fflate';

export class XlsxReadError extends Error {}

/** Largest single inflated part (sheet XML, shared strings). */
const PART_MAX = 16 * 1024 * 1024;
/** Largest row number read; row numbers beyond it are dropped (the caller caps rows anyway). */
const ROW_MAX = 10_000;
const COL_MAX = 200;

export const isZip = (bytes: Uint8Array) =>
  bytes.length >= 4 && bytes[0] === 0x50 && bytes[1] === 0x4b && bytes[2] === 0x03 && bytes[3] === 0x04;

function unescapeXml(s: string): string {
  return s.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|lt|gt|amp|quot|apos);/g, (_, e: string) => {
    if (e === 'lt') return '<';
    if (e === 'gt') return '>';
    if (e === 'amp') return '&';
    if (e === 'quot') return '"';
    if (e === 'apos') return "'";
    const n = e.startsWith('#x') ? parseInt(e.slice(2), 16) : parseInt(e.slice(1), 10);
    return Number.isFinite(n) && n >= 0 && n <= 0x10ffff ? String.fromCodePoint(n) : '';
  });
}

/** Text of every `<t>` run (rich text included, phonetic `<rPh>` runs excluded). */
function runsText(xml: string): string {
  const plain = xml.replace(/<rPh\b[\s\S]*?<\/rPh>/g, '');
  let out = '';
  for (const m of plain.matchAll(/<t\b[^>]*?(?:\/>|>([\s\S]*?)<\/t>)/g)) out += unescapeXml(m[1] ?? '');
  return out;
}

function attr(attrs: string, name: string): string | undefined {
  const m = new RegExp(`(?:^|\\s)${name}="([^"]*)"`).exec(attrs);
  return m?.[1];
}

/** "AB12" → column index 27 (0-based); null without letters. */
function colOf(ref: string | undefined): number | null {
  const m = /^([A-Z]+)/.exec(ref ?? '');
  if (!m?.[1]) return null;
  let n = 0;
  for (const ch of m[1]) n = n * 26 + (ch.charCodeAt(0) - 64);
  return n - 1;
}

function firstSheetPath(files: Record<string, Uint8Array>): string {
  const wb = files['xl/workbook.xml'];
  const rels = files['xl/_rels/workbook.xml.rels'];
  if (wb && rels) {
    const sheet = /<sheet\b([^>]*)\/?>/.exec(strFromU8(wb));
    const rid = sheet?.[1] ? attr(sheet[1], 'r:id') : undefined;
    if (rid !== undefined) {
      for (const m of strFromU8(rels).matchAll(/<Relationship\b([^>]*)\/?>/g)) {
        if (attr(m[1] ?? '', 'Id') !== rid) continue;
        const target = attr(m[1] ?? '', 'Target') ?? '';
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
 * report spreadsheet row numbers. Cell text is untrimmed.
 */
export function readXlsxRows(bytes: Uint8Array): string[][] {
  if (!isZip(bytes)) throw new XlsxReadError('not a zip');
  let files: Record<string, Uint8Array>;
  try {
    files = unzipSync(bytes, {
      filter: (f) => {
        const wanted =
          f.name === 'xl/workbook.xml' ||
          f.name === 'xl/_rels/workbook.xml.rels' ||
          f.name === 'xl/sharedStrings.xml' ||
          /^xl\/worksheets\/[^/]+\.xml$/.test(f.name);
        if (wanted && f.originalSize > PART_MAX) throw new XlsxReadError('part too large');
        return wanted;
      },
    });
  } catch (e) {
    if (e instanceof XlsxReadError) throw e;
    throw new XlsxReadError('bad zip');
  }
  const shared: string[] = [];
  const ss = files['xl/sharedStrings.xml'];
  if (ss) for (const m of strFromU8(ss).matchAll(/<si\b[^>]*>([\s\S]*?)<\/si>|<si\b[^>]*\/>/g)) shared.push(runsText(m[1] ?? ''));

  const sheet = files[firstSheetPath(files)];
  if (!sheet) throw new XlsxReadError('no worksheet');
  const xml = strFromU8(sheet);
  const rows: string[][] = [];
  let nextRow = 0;
  for (const rm of xml.matchAll(/<row\b([^>]*?)(?:\/>|>([\s\S]*?)<\/row>)/g)) {
    const rAttr = attr(rm[1] ?? '', 'r');
    const rowIdx = rAttr !== undefined && /^\d+$/.test(rAttr) ? Number(rAttr) - 1 : nextRow;
    nextRow = rowIdx + 1;
    if (rowIdx >= ROW_MAX) break;
    const cells: string[] = [];
    let nextCol = 0;
    for (const cm of (rm[2] ?? '').matchAll(/<c\b([^>]*?)(?:\/>|>([\s\S]*?)<\/c>)/g)) {
      const a = cm[1] ?? '';
      const col = colOf(attr(a, 'r')) ?? nextCol;
      nextCol = col + 1;
      if (col >= COL_MAX) continue;
      const body = cm[2] ?? '';
      const t = attr(a, 't');
      const v = /<v\b[^>]*>([\s\S]*?)<\/v>/.exec(body)?.[1];
      let text: string;
      if (t === 's') text = shared[Number(v)] ?? '';
      else if (t === 'inlineStr') text = runsText(/<is\b[^>]*>([\s\S]*?)<\/is>/.exec(body)?.[1] ?? '');
      else if (t === 'b') text = v === '1' ? 'TRUE' : 'FALSE';
      else text = unescapeXml(v ?? '');
      while (cells.length < col) cells.push('');
      cells[col] = text;
    }
    while (rows.length < rowIdx) rows.push([]);
    rows[rowIdx] = cells;
  }
  return rows;
}
