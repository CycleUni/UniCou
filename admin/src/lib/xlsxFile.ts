/**
 * Reads one sheet of a school's XLSX in the browser (SDD §22.117): the ZIP with the browser's own inflater, the sheets with the Worker's
 * reader (api/src/lib/xlsxSheet.ts). Refused: macros, links to anything outside the file, encryption, and a file that unpacks to more
 * than it may (counted while inflating, not as declared). A formula gives its stored value and is never evaluated.
 */
import { attr, elements, fillVerticalMerges, sharedStringsOf, sheetRows, unescapeXml } from '../../../api/src/lib/xlsxSheet';
import { ImportFileError } from './importFileError';

/** Inflated bytes of all the parts read, and entries of the archive. */
export const UNPACKED_MAX = 200 * 1024 * 1024;
const ENTRIES_MAX = 2000;

interface Entry {
  method: number;
  compressed: number;
  size: number;
  offset: number;
}

const bad = () => new ImportFileError('bad_file');

/** The archive's entries, from its central directory. */
function entries(bytes: Uint8Array): Map<string, Entry> {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  let end = bytes.length - 22;
  const stop = Math.max(0, end - 0xffff);
  while (end >= stop && view.getUint32(end, true) !== 0x06054b50) end--;
  if (end < stop || end < 0) throw bad();
  const count = view.getUint16(end + 10, true);
  let at = view.getUint32(end + 16, true);
  // ZIP64 holds what no school's list needs.
  if (count === 0xffff || at === 0xffffffff) throw bad();
  if (count > ENTRIES_MAX) throw new ImportFileError('unpacked');
  const out = new Map<string, Entry>();
  let declared = 0;
  const utf8 = new TextDecoder();
  for (let i = 0; i < count; i++) {
    if (at + 46 > bytes.length || view.getUint32(at, true) !== 0x02014b50) throw bad();
    const flags = view.getUint16(at + 8, true);
    const method = view.getUint16(at + 10, true);
    const compressed = view.getUint32(at + 20, true);
    const size = view.getUint32(at + 24, true);
    const name = view.getUint16(at + 28, true);
    const skip = name + view.getUint16(at + 30, true) + view.getUint16(at + 32, true);
    const offset = view.getUint32(at + 42, true);
    if ((flags & 1) !== 0 || (method !== 0 && method !== 8)) throw bad();
    declared += size;
    if (declared > UNPACKED_MAX) throw new ImportFileError('unpacked');
    out.set(utf8.decode(bytes.subarray(at + 46, at + 46 + name)), { method, compressed, size, offset });
    at += 46 + skip;
  }
  return out;
}

/** An entry's bytes; inflating stops where it passes what the directory declared. */
async function unpack(bytes: Uint8Array, e: Entry): Promise<Uint8Array> {
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (e.offset + 30 > bytes.length || view.getUint32(e.offset, true) !== 0x04034b50) throw bad();
  const start = e.offset + 30 + view.getUint16(e.offset + 26, true) + view.getUint16(e.offset + 28, true);
  const data = bytes.slice(start, start + e.compressed);
  if (data.length !== e.compressed) throw bad();
  if (e.method === 0) return data;
  if (typeof DecompressionStream === 'undefined') throw new ImportFileError('browser');
  const stream = new DecompressionStream('deflate-raw');
  const writer = stream.writable.getWriter();
  // Its refusal is read from the other side.
  void writer.write(data).catch(() => undefined);
  void writer.close().catch(() => undefined);
  const reader = stream.readable.getReader();
  const parts: Uint8Array[] = [];
  let length = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      length += value.length;
      if (length > e.size) {
        void reader.cancel().catch(() => undefined);
        throw new ImportFileError('unpacked');
      }
      parts.push(value);
    }
  } catch (err) {
    throw err instanceof ImportFileError ? err : bad();
  }
  const out = new Uint8Array(length);
  let at = 0;
  for (const p of parts) {
    out.set(p, at);
    at += p.length;
  }
  return out;
}

const resolve = (target: string) => (target.startsWith('/') ? target.slice(1) : `xl/${target}`);

/** Number formats that show a day, by their built-in ids (ECMA-376 §18.8.30, CJK ones included). */
const DATE_IDS = new Set([14, 15, 16, 17, 22, 27, 28, 29, 30, 31, 34, 35, 36, 50, 51, 52, 53, 54, 55, 56, 57, 58]);
const isDateCode = (code: string) => /[ydｙ年日]/i.test(code.replace(/"[^"]*"|\\.|\[[^\]]*\]|_.|\*./g, ''));

/** The stored number as the sheet shows it: a day as `YYYY-MM-DD`, a zero-padded number with its zeros, else without rounding noise. */
function numberText(styles: readonly { id: number; code: string }[], epoch1904: boolean) {
  return (raw: string, attrs: string): string => {
    if (raw === '') return '';
    const n = Number(raw);
    if (!Number.isFinite(n)) return raw;
    const style = styles[Number(attr(attrs, 's') ?? 0)];
    if (style !== undefined && (DATE_IDS.has(style.id) || isDateCode(style.code))) {
      const day = new Date(Date.UTC(1899, 11, 30) + (Math.floor(n) + (epoch1904 ? 1462 : 0)) * 86_400_000);
      if (!Number.isNaN(day.getTime())) return day.toISOString().slice(0, 10);
    }
    const text = Number.isSafeInteger(n) ? String(n) : /^\d+$/.test(raw) ? raw : String(Number(n.toPrecision(15)));
    return style !== undefined && /^0{2,32}$/.test(style.code) && /^\d+$/.test(text) ? text.padStart(style.code.length, '0') : text;
  };
}

export interface XlsxSheet {
  /** The sheets a person sees, in order. */
  sheets: string[];
  /** Rows by row number − 1; a blank one is []. */
  rows: string[][];
}

/** Sheet [index] of the file. [rowMax]: rows with a value beyond it refuse the file. */
export async function readXlsx(bytes: Uint8Array, index: number, rowMax: number): Promise<XlsxSheet> {
  const all = entries(bytes);
  let budget = UNPACKED_MAX;
  const text = async (name: string): Promise<string> => {
    const e = all.get(name);
    if (e === undefined) return '';
    budget -= e.size;
    if (budget < 0) throw new ImportFileError('unpacked');
    return new TextDecoder().decode(await unpack(bytes, e));
  };

  for (const name of all.keys()) {
    if (/vbaproject\.bin$|^xl\/macrosheets\/|^xl\/dialogsheets\//i.test(name)) throw new ImportFileError('macros');
    if (/^xl\/externallinks\/|^xl\/connections\.xml$/i.test(name)) throw new ImportFileError('external');
  }
  if (/macroEnabled/i.test(await text('[Content_Types].xml'))) throw new ImportFileError('macros');
  for (const name of all.keys()) {
    if (!name.endsWith('.rels')) continue;
    // A link a person may press (an e-mail address in a cell) is not read by anything; every other outside target is.
    for (const { attrs } of elements(await text(name), 'Relationship'))
      if (attr(attrs, 'TargetMode') === 'External' && !(attr(attrs, 'Type') ?? '').endsWith('/hyperlink'))
        throw new ImportFileError('external');
  }

  const workbook = await text('xl/workbook.xml');
  const targets = new Map(
    Array.from(elements(await text('xl/_rels/workbook.xml.rels'), 'Relationship'), ({ attrs }) => [
      attr(attrs, 'Id'),
      resolve(attr(attrs, 'Target') ?? ''),
    ]),
  );
  const listed = Array.from(elements(workbook, 'sheet'), ({ attrs }) => ({
    name: unescapeXml(attr(attrs, 'name') ?? ''),
    visible: (attr(attrs, 'state') ?? 'visible') === 'visible',
    path: targets.get(attr(attrs, 'r:id')) ?? '',
  })).filter((s) => all.has(s.path));
  const shown = listed.some((s) => s.visible) ? listed.filter((s) => s.visible) : listed;
  const sheet = shown[index] ?? shown[0];
  if (sheet === undefined) throw bad();

  const styleXml = await text('xl/styles.xml');
  const codes = new Map(Array.from(elements(styleXml, 'numFmt'), ({ attrs }) => [Number(attr(attrs, 'numFmtId')), unescapeXml(attr(attrs, 'formatCode') ?? '')]));
  let cellStyles: { id: number; code: string }[] = [];
  for (const xfs of elements(styleXml, 'cellXfs'))
    cellStyles = Array.from(elements(xfs.body ?? '', 'xf'), ({ attrs }) => {
      const id = Number(attr(attrs, 'numFmtId') ?? 0);
      return { id, code: codes.get(id) ?? '' };
    });
  const epoch1904 = /<workbookPr\b[^>]*\bdate1904="(1|true)"/.test(workbook);

  const xml = await text(sheet.path);
  const rows = sheetRows(xml, sharedStringsOf(await text('xl/sharedStrings.xml')), numberText(cellStyles, epoch1904), {
    rowMax,
    onOver: () => {
      throw new ImportFileError('too_many_rows');
    },
  });
  fillVerticalMerges(xml, rows);
  return { sheets: shown.map((s) => s.name), rows };
}
