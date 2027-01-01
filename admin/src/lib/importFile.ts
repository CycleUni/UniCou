/**
 * A school's enrolment file as a table (SDD §22.117): CSV in UTF-8 (with or without a byte-order mark) or Big5, or one sheet of an XLSX.
 * Runs in a worker (importFile.worker.ts), so a large file does not freeze the page.
 */
import { parseCsv } from '../../../api/src/lib/csv';
import { ImportFileError } from './importFileError';
import { readXlsx } from './xlsxFile';

/** As POLICY.SCHOOL_IMPORT_ROWS_MAX (api/src/lib/policy.ts); test/importFile.test.ts holds them together. */
export const ROWS_MAX = 100_000;
export const FILE_MAX = 30 * 1024 * 1024;
const COLUMNS_MAX = 200;
/** Blank lines a file may have between and above its rows, on top of the rows. */
const BLANK_ROWS = 1000;

export interface Table {
  /** The file's sheets; empty for a CSV. */
  sheets: string[];
  sheet: number;
  /** One name per column, each different. */
  headers: string[];
  /** Every row has one cell per header; blank lines are left out. */
  rows: string[][];
  /** The line (CSV record or sheet row) of each row, from 1. */
  lines: number[];
}

/** UTF-8 (its byte-order mark dropped), else Big5: what Excel's "CSV" writes on a Traditional Chinese Windows. */
export function decodeText(bytes: Uint8Array): string {
  for (const encoding of ['utf-8', 'big5']) {
    try {
      const text = new TextDecoder(encoding, { fatal: true }).decode(bytes);
      if (text.includes('\0')) break;
      return text;
    } catch {
      // the next one
    }
  }
  throw new ImportFileError('encoding');
}

/** A, B, …, Z, AA: a column without a heading is called by its letter. */
export function columnLetter(index: number): string {
  let out = '';
  for (let n = index + 1; n > 0; n = Math.floor((n - 1) / 26)) out = String.fromCharCode(65 + ((n - 1) % 26)) + out;
  return out;
}

/** The first row with a value names the columns; the rest are the rows. */
export function toTable(all: readonly string[][]): Omit<Table, 'sheets' | 'sheet'> {
  const filled = (r: readonly string[] | undefined) => r?.some((c) => c.trim() !== '') === true;
  const head = all.findIndex((r) => filled(r));
  if (head < 0) return { headers: [], rows: [], lines: [] };
  const rows: string[][] = [];
  const lines: number[] = [];
  let width = all[head]!.length;
  for (let i = head + 1; i < all.length; i++) {
    const row = all[i]!;
    if (!filled(row)) continue;
    if (rows.length >= ROWS_MAX) throw new ImportFileError('too_many_rows');
    rows.push(row);
    lines.push(i + 1);
    width = Math.max(width, row.length);
  }
  width = Math.min(width, COLUMNS_MAX);
  const seen = new Set<string>();
  const headers = Array.from({ length: width }, (_, i) => {
    const name = (all[head]![i] ?? '').normalize('NFKC').trim() || columnLetter(i);
    let unique = name;
    for (let n = 2; seen.has(unique); n++) unique = `${name} (${n})`;
    seen.add(unique);
    return unique;
  });
  return { headers, rows: rows.map((r) => headers.map((_, i) => r[i] ?? '')), lines };
}

const starts = (bytes: Uint8Array, ...head: number[]) => head.every((b, i) => bytes[i] === b);

/** [sheet]: which sheet of an XLSX. */
export async function readTable(bytes: Uint8Array, sheet = 0): Promise<Table> {
  if (bytes.length > FILE_MAX) throw new ImportFileError('too_big');
  // The old binary Excel, and an XLSX with a password, which Excel wraps in the same container.
  if (starts(bytes, 0xd0, 0xcf, 0x11, 0xe0)) throw new ImportFileError('old_excel');
  if (starts(bytes, 0x50, 0x4b, 0x03, 0x04)) {
    const book = await readXlsx(bytes, sheet, ROWS_MAX + BLANK_ROWS);
    return { sheets: book.sheets, sheet: book.sheets[sheet] === undefined ? 0 : sheet, ...toTable(book.rows) };
  }
  return { sheets: [], sheet: 0, ...toTable(parseCsv(decodeText(bytes), { keepBlank: true })) };
}
