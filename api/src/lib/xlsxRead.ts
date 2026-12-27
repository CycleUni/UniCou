/**
 * Minimal xlsx reader on fflate (T-QST-14, SDD §22.27): the first worksheet as rows of cell text. Shared and
 * inline strings, numbers and booleans; no formulas (the cached value is used), dates stay serial numbers.
 * Every part, and all parts together, are size-checked before inflating (zip-bomb guard). Blank rows (cells
 * with formatting only) read as []; a vertically merged cell repeats its value down the merged rows.
 * Throws XlsxReadError on anything unreadable.
 */
import { strFromU8, unzipSync } from 'fflate';

export class XlsxReadError extends Error {}

/** Largest single inflated part (sheet XML, shared strings). */
const PART_MAX = 16 * 1024 * 1024;
/** All inflated parts together (the declared sizes; fflate never inflates past them). */
const TOTAL_MAX = 32 * 1024 * 1024;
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

/** OOXML string escapes (`_x000D_` for a carriage return, `_x005F_` for a literal `_`). */
const unescapeOoxml = (s: string) => s.replace(/_x([0-9a-fA-F]{4})_/g, (_, h: string) => String.fromCharCode(parseInt(h, 16)));

export interface Element {
  attrs: string;
  /** Text between the tags; undefined for a self-closing element. */
  body: string | undefined;
  /** Where the element starts and ends (exclusive) in the input, tags included. */
  start: number;
  end: number;
}

/**
 * Elements named `tag` in document order (`<tag a="…"/>` or `<tag …>body</tag>`; not nested into itself, the first
 * closing tag ends it). A linear indexOf scan: an unclosed element ends the walk, because no later start can find a
 * closing tag either. (A lazy `[\s\S]*?` regex rescans to the end of the input from every unclosed start: O(n²).)
 */
export function* elements(xml: string, tag: string): Generator<Element> {
  const open = `<${tag}`;
  const close = `</${tag}>`;
  let pos = 0;
  for (;;) {
    const start = xml.indexOf(open, pos);
    if (start === -1) return;
    const after = start + open.length;
    if (/\w/.test(xml.charAt(after))) {
      pos = after; // `<rows`, `<cols`… is another element
      continue;
    }
    const gt = xml.indexOf('>', after);
    if (gt === -1) return;
    if (xml.charAt(gt - 1) === '/') {
      yield { attrs: xml.slice(after, gt - 1), body: undefined, start, end: gt + 1 };
      pos = gt + 1;
      continue;
    }
    const end = xml.indexOf(close, gt + 1);
    if (end === -1) return;
    yield { attrs: xml.slice(after, gt), body: xml.slice(gt + 1, end), start, end: end + close.length };
    pos = end + close.length;
  }
}

const firstBody = (xml: string, tag: string): string | undefined => {
  for (const e of elements(xml, tag)) return e.body;
  return undefined;
};

/** Text of every `<t>` run (rich text included, phonetic `<rPh>` runs excluded). */
function runsText(xml: string): string {
  let plain = '';
  let from = 0;
  for (const e of elements(xml, 'rPh')) {
    plain += xml.slice(from, e.start);
    from = e.end;
  }
  plain += xml.slice(from);
  let out = '';
  for (const e of elements(plain, 't')) out += unescapeOoxml(unescapeXml(e.body ?? ''));
  return out;
}

export function attr(attrs: string, name: string): string | undefined {
  const m = new RegExp(`(?:^|\\s)${name}="([^"]*)"`).exec(attrs);
  return m?.[1];
}

/** "AB12" → column index 27 (0-based); null without letters. */
export function colOf(ref: string | undefined): number | null {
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
  const shared: string[] = [];
  const ss = files['xl/sharedStrings.xml'];
  if (ss) for (const e of elements(strFromU8(ss), 'si')) shared.push(runsText(e.body ?? ''));
  return shared;
}

/** The cell text of one worksheet's XML, indexed by row number − 1; merged cells are not filled in. */
export function sheetRows(xml: string, shared: readonly string[], numeric: (raw: string) => string = (raw) => raw): string[][] {
  const rows: string[][] = [];
  let nextRow = 0;
  for (const rm of elements(xml, 'row')) {
    const rAttr = attr(rm.attrs, 'r');
    const rowIdx = rAttr !== undefined && /^\d+$/.test(rAttr) ? Number(rAttr) - 1 : nextRow;
    nextRow = rowIdx + 1;
    if (rowIdx >= ROW_MAX) break;
    const cells: string[] = [];
    let nextCol = 0;
    for (const cm of elements(rm.body ?? '', 'c')) {
      const a = cm.attrs;
      const col = colOf(attr(a, 'r')) ?? nextCol;
      nextCol = col + 1;
      if (col >= COL_MAX) continue;
      const body = cm.body ?? '';
      const t = attr(a, 't');
      const v = firstBody(body, 'v');
      let text: string;
      if (t === 's') text = shared[Number(v)] ?? '';
      else if (t === 'inlineStr') text = runsText(firstBody(body, 'is') ?? '');
      else if (t === 'b') text = v === '1' ? 'TRUE' : 'FALSE';
      else if (t === undefined || t === 'n') text = numeric(unescapeXml(v ?? ''));
      else text = unescapeXml(v ?? '');
      while (cells.length < col) cells.push('');
      cells[col] = text;
    }
    while (rows.length < rowIdx) rows.push([]);
    rows[rowIdx] = cells;
  }
  // Formatting-only cells (Excel writes them for bordered or cleared ranges) do not make a row.
  return rows.map((r) => (r.some((c) => c.trim() !== '') ? r : []));
}

/** "A2:A5" → the value of A2 repeated in A3…A5 (a merged chapter column); wider merges are left alone. */
function fillVerticalMerges(xml: string, rows: string[][]): void {
  for (const m of xml.matchAll(/<mergeCell\b[^<>]*?\bref="([A-Z]+)(\d+):([A-Z]+)(\d+)"/g)) {
    if (m[1] !== m[3]) continue;
    const col = colOf(m[1]);
    const top = Number(m[2]) - 1;
    const bottom = Math.min(Number(m[4]) - 1, rows.length - 1);
    const value = col === null ? undefined : rows[top]?.[col];
    if (col === null || value === undefined || value === '') continue;
    for (let r = top + 1; r <= bottom; r++) {
      const row = rows[r];
      if (row === undefined || row.length === 0 || (row[col] ?? '') !== '') continue; // blank rows stay blank
      while (row.length < col) row.push('');
      row[col] = value;
    }
  }
}
