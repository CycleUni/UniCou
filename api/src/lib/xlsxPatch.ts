/**
 * Writing numbers into someone else's xlsx (SDD §22.43, P1-18). Every part of the file is kept as it is except the
 * cells written (their style stays) — so a school's gradebook keeps its columns, formats, merged headings and formulas.
 * Only numbers are ever written, so nothing here can become a formula. A cell holding a formula is never overwritten.
 *
 * Unlike the reader this inflates the whole archive, so the caps are on the archive: entry count, each part and all
 * parts together, checked against the declared sizes before inflating.
 */
import { strFromU8, strToU8, unzipSync, zipSync } from 'fflate';
import { attr, colOf, elements, isZip, sharedStrings, sheetRows, XlsxReadError } from './xlsxRead';

const ENTRIES_MAX = 300;
const PART_MAX = 8 * 1024 * 1024;
const TOTAL_MAX = 20 * 1024 * 1024;

export interface Sheet {
  name: string;
  path: string;
  hidden: boolean;
}

export interface Workbook {
  files: Record<string, Uint8Array>;
  sheets: Sheet[];
}

const READ_ONLY_PART = /^xl\/(workbook\.xml|_rels\/workbook\.xml\.rels|sharedStrings\.xml|worksheets\/[^/]+\.xml)$/;

export function openWorkbook(bytes: Uint8Array, opts: { readOnly?: boolean } = {}): Workbook {
  if (!isZip(bytes)) throw new XlsxReadError('not a zip');
  let files: Record<string, Uint8Array>;
  let total = 0;
  let entries = 0;
  try {
    files = unzipSync(bytes, {
      filter: (f) => {
        entries++;
        total += Math.max(f.originalSize, f.size);
        if (entries > ENTRIES_MAX || f.originalSize > PART_MAX || total > TOTAL_MAX) throw new XlsxReadError('too large');
        // A macro workbook would be handed back with its macros.
        if (f.name.toLowerCase().endsWith('vbaproject.bin')) throw new XlsxReadError('macros');
        return opts.readOnly ? READ_ONLY_PART.test(f.name) : true;
      },
    });
  } catch (e) {
    if (e instanceof XlsxReadError) throw e;
    throw new XlsxReadError('bad zip');
  }
  const wb = files['xl/workbook.xml'];
  const rels = files['xl/_rels/workbook.xml.rels'];
  if (!wb || !rels) throw new XlsxReadError('no workbook');
  const targets = new Map<string, string>();
  for (const m of strFromU8(rels).matchAll(/<Relationship\b([^>]*)\/?>/g)) {
    const a = m[1] ?? '';
    const target = attr(a, 'Target') ?? '';
    targets.set(attr(a, 'Id') ?? '', target.startsWith('/') ? target.slice(1) : `xl/${target}`);
  }
  const sheets: Sheet[] = [];
  for (const m of strFromU8(wb).matchAll(/<sheet\b([^>]*?)\/?>/g)) {
    const a = m[1] ?? '';
    const path = targets.get(attr(a, 'r:id') ?? '');
    if (path === undefined || !/^xl\/worksheets\/[^/]+\.xml$/.test(path) || !files[path]) continue;
    sheets.push({ name: decodeName(attr(a, 'name') ?? ''), path, hidden: (attr(a, 'state') ?? 'visible') !== 'visible' });
  }
  if (sheets.length === 0) throw new XlsxReadError('no worksheet');
  return { files, sheets };
}

const decodeName = (s: string) =>
  s.replace(/&(lt|gt|quot|apos|amp);/g, (_, e: string) => ({ lt: '<', gt: '>', quot: '"', apos: "'", amp: '&' })[e] ?? '');

const xmlOf = (wb: Workbook, sheet: Sheet): string => strFromU8(wb.files[sheet.path] as Uint8Array);

export function rowsOf(wb: Workbook, sheet: Sheet): string[][] {
  return sheetRows(xmlOf(wb, sheet), sharedStrings(wb.files));
}

/** 0 → A, 27 → AB. */
export function columnName(index: number): string {
  let n = index + 1;
  let out = '';
  while (n > 0) {
    const r = (n - 1) % 26;
    out = String.fromCharCode(65 + r) + out;
    n = Math.floor((n - 1) / 26);
  }
  return out;
}

/** "AB" → 27. */
export const columnIndex = (name: string): number => colOf(name) ?? -1;

/** Cell references (`C5`) that hold a formula. */
export function formulaCells(wb: Workbook, sheet: Sheet): Set<string> {
  const out = new Set<string>();
  let rowNo = 0;
  for (const row of elements(xmlOf(wb, sheet), 'row')) {
    const r = Number(attr(row.attrs, 'r') ?? rowNo + 1);
    rowNo = r;
    let col = -1;
    for (const c of elements(row.body ?? '', 'c')) {
      col = colOf(attr(c.attrs, 'r')) ?? col + 1;
      if (/<f[\s/>]/.test(c.body ?? '')) out.add(`${columnName(col)}${r}`);
    }
  }
  return out;
}

/**
 * The workbook with `writes` (row number → column index → number) put into `sheet`. Rows not in the sheet are
 * ignored: only rows that were read can be written.
 */
export function writeNumbers(wb: Workbook, sheet: Sheet, writes: ReadonlyMap<number, ReadonlyMap<number, number>>): Uint8Array {
  const xml = xmlOf(wb, sheet);
  let out = '';
  let from = 0;
  let rowNo = 0;
  for (const row of elements(xml, 'row')) {
    const r = Number(attr(row.attrs, 'r') ?? rowNo + 1);
    rowNo = r;
    const mine = writes.get(r);
    if (mine === undefined || mine.size === 0) continue;
    out += xml.slice(from, row.start) + patchRow(row.attrs, row.body ?? '', r, mine);
    from = row.end;
  }
  out += xml.slice(from);
  const files = { ...wb.files, [sheet.path]: strToU8(out) };
  // Formulas that read the written cells must be recalculated when the file is opened.
  const book = strFromU8(wb.files['xl/workbook.xml'] as Uint8Array);
  if (/<calcPr\b/.test(book) && !/\bfullCalcOnLoad=/.test(book))
    files['xl/workbook.xml'] = strToU8(book.replace(/<calcPr\b/, '<calcPr fullCalcOnLoad="1"'));
  return zipSync(files, { level: 0 });
}

function patchRow(attrs: string, body: string, r: number, writes: ReadonlyMap<number, number>): string {
  const cells: { col: number; xml: string; style: string | undefined }[] = [];
  let col = -1;
  let tail = 0;
  for (const c of elements(body, 'c')) {
    const ref = attr(c.attrs, 'r');
    col = colOf(ref) ?? col + 1;
    let source = body.slice(c.start, c.end);
    // A cell without a reference takes its position from its neighbours, which inserting would change.
    if (ref === undefined) source = source.replace(/^<c/, `<c r="${columnName(col)}${r}"`);
    cells.push({ col, xml: source, style: attr(c.attrs, 's') });
    tail = c.end;
  }
  for (const [target, value] of writes) {
    const old = cells.find((c) => c.col === target);
    const style = old?.style === undefined ? '' : ` s="${old.style}"`;
    const cell = `<c r="${columnName(target)}${r}"${style}><v>${value}</v></c>`;
    if (old) old.xml = cell;
    else cells.push({ col: target, xml: cell, style: undefined });
  }
  cells.sort((a, b) => a.col - b.col);
  // `spans` is only a hint, and a new cell may fall outside it.
  return `<row${attrs.replace(/\s+spans="[^"]*"/, '')}>${cells.map((c) => c.xml).join('')}${body.slice(tail)}</row>`;
}
