/**
 * The first sheet of an Excel 97-2003 workbook (BIFF8 inside an OLE compound file) as rows of cell text (SDD §22.82).
 * Text and number cells only: formulas and formatting are not read. Every offset comes from the file, so every read is
 * bounds-checked (DataView throws) and every chain of sectors is limited.
 */
import { RosterFileError } from './error';

const END = 0xfffffffa;
const ROWS_MAX = 10_000;
const COLS_MAX = 200;

function workbookStream(bytes: Uint8Array): Uint8Array {
  const v = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const size = 1 << v.getUint16(30, true);
  if (size !== 512 && size !== 4096) throw new RangeError('sector size');
  const sector = (n: number) => bytes.subarray((n + 1) * size, (n + 2) * size);
  // The first 109 sectors of the allocation table are listed in the header: enough for 6 MB, and uploads stop at 1 MB.
  const fat: number[] = [];
  for (let i = 0; i < 109; i++) {
    const n = v.getUint32(76 + i * 4, true);
    if (n >= END) break;
    for (let k = 0; k < size; k += 4) fat.push(v.getUint32((n + 1) * size + k, true));
  }
  const chain = (first: number) => {
    const parts: Uint8Array[] = [];
    for (let n = first; n < END; n = fat[n] ?? END) {
      if (parts.length > bytes.length / size) throw new RangeError('sector loop');
      parts.push(sector(n));
    }
    const out = new Uint8Array(parts.reduce((s, p) => s + p.length, 0));
    let at = 0;
    for (const p of parts) {
      out.set(p, at);
      at += p.length;
    }
    return out;
  };
  const dir = chain(v.getUint32(48, true));
  const d = new DataView(dir.buffer);
  for (let at = 0; at + 128 <= dir.length; at += 128) {
    const name = new TextDecoder('utf-16le').decode(dir.subarray(at, at + 64)).replace(/\0[\s\S]*$/, '');
    // Streams below the header's cut-off sit in "mini" sectors; a workbook with a roster in it is never that small.
    if (name === 'Workbook' && d.getUint32(at + 120, true) >= v.getUint32(56, true))
      return chain(d.getUint32(at + 116, true)).subarray(0, d.getUint32(at + 120, true));
  }
  throw new RangeError('no workbook');
}

/** The shared string table. A string may run on into the next CONTINUE record, which then starts with a new width flag. */
function sharedStrings(blocks: Uint8Array[]): string[] {
  let block = 0;
  let at = 0;
  const byte = () => {
    while (at >= (blocks[block]?.length ?? 0)) {
      block++;
      at = 0;
      if (block >= blocks.length) throw new RangeError('strings');
    }
    return blocks[block]?.[at++] ?? 0;
  };
  const u16 = () => byte() | (byte() << 8);
  const u32 = () => u16() + u16() * 65536;
  u32();
  const count = u32();
  const out: string[] = [];
  for (let i = 0; i < count; i++) {
    const length = u16();
    let flags = byte();
    const runs = flags & 8 ? u16() : 0;
    const phonetic = flags & 4 ? u32() : 0;
    let s = '';
    for (let k = 0; k < length; k++) {
      if (at >= (blocks[block]?.length ?? 0)) {
        block++;
        at = 0;
        flags = byte();
      }
      s += String.fromCharCode(flags & 1 ? u16() : byte());
    }
    for (let k = runs * 4 + phonetic; k > 0; k--) byte();
    out.push(s);
  }
  return out;
}

const rkNumber = (rk: number, scratch = new DataView(new ArrayBuffer(8))) => {
  let n = rk >> 2;
  if (!(rk & 2)) {
    scratch.setInt32(0, rk & ~3);
    scratch.setInt32(4, 0);
    n = scratch.getFloat64(0);
  }
  return rk & 1 ? n / 100 : n;
};

export function readXlsRows(bytes: Uint8Array): string[][] {
  try {
    const book = workbookStream(bytes);
    const v = new DataView(book.buffer, book.byteOffset, book.byteLength);
    const rows: string[][] = [];
    const put = (at: number, col: number, text: string) => {
      const row = v.getUint16(at, true);
      if (row >= ROWS_MAX || col >= COLS_MAX) return;
      while (rows.length <= row) rows.push([]);
      const cells = rows[row] ?? [];
      while (cells.length < col) cells.push('');
      cells[col] = text;
    };
    let strings: string[] = [];
    let sheets = 0;
    for (let at = 0; at + 4 <= book.length;) {
      const type = v.getUint16(at, true);
      const length = v.getUint16(at + 2, true);
      const data = at + 4;
      at = data + length;
      if (type === 0x809) {
        if (v.getUint16(data, true) !== 0x600) throw new RangeError('not Excel 97-2003');
        // Substream 1 is the workbook's own; 2 is the first sheet.
        if (++sheets > 2) break;
      } else if (type === 0x2f) {
        throw new RangeError('encrypted');
      } else if (type === 0xfc) {
        const blocks = [book.subarray(data, at)];
        while (at + 4 <= book.length && v.getUint16(at, true) === 0x3c) {
          const end = at + 4 + v.getUint16(at + 2, true);
          blocks.push(book.subarray(at + 4, end));
          at = end;
        }
        strings = sharedStrings(blocks);
      } else if (type === 0xfd) {
        put(data, v.getUint16(data + 2, true), strings[v.getUint32(data + 6, true)] ?? '');
      } else if (type === 0x203) {
        put(data, v.getUint16(data + 2, true), String(v.getFloat64(data + 6, true)));
      } else if (type === 0x27e) {
        put(data, v.getUint16(data + 2, true), String(rkNumber(v.getInt32(data + 6, true))));
      } else if (type === 0xbd) {
        const first = v.getUint16(data + 2, true);
        for (let k = 0; data + 4 + k * 6 + 6 <= at - 2; k++) put(data, first + k, String(rkNumber(v.getInt32(data + 6 + k * 6, true))));
      }
    }
    return rows;
  } catch (e) {
    if (e instanceof RangeError) throw new RosterFileError('roster.validation.fileUnreadable');
    throw e;
  }
}
