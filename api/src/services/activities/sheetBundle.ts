/**
 * Multi-file sheet bundle reader (SDD §22.27): a zip archive containing .xlsx / .csv files (e.g. Zuvio
 * single-question downloads) and no .xml / .qti entries. Does not import from questionImport.ts to avoid cycles.
 */
import { unzipSync } from 'fflate';
import { AppError } from '../../lib/errors';
import { POLICY } from '../../lib/policy';
import { isZip } from '../../lib/xlsxRead';

const SHEET_NAME = /\.(xlsx|csv)$/i;
const XML_NAME = /\.(xml|qti)$/i;
const MACOSX_PATH = /(^|\/)__MACOSX\//;

function isIgnoredEntry(name: string): boolean {
  if (name.endsWith('/') || MACOSX_PATH.test(name)) return true;
  const base = name.slice(name.lastIndexOf('/') + 1);
  return base === '' || base.startsWith('._') || base.startsWith('~$');
}

/**
 * True when `bytes` is a zip containing at least one readable .xlsx/.csv entry and NO .xml/.qti entry anywhere.
 * Lists entry names without inflating; any exception or exceeding QTI_ZIP_ENTRIES_MAX returns false so the QTI reader reports it.
 */
export function isSheetBundle(bytes: Uint8Array): boolean {
  if (!isZip(bytes)) return false;
  const names: string[] = [];
  try {
    unzipSync(bytes, {
      filter: (f) => {
        if (names.push(f.name) > POLICY.QTI_ZIP_ENTRIES_MAX) throw new Error('too many entries');
        return false;
      },
    });
  } catch {
    return false;
  }
  return names.some((n) => !isIgnoredEntry(n) && SHEET_NAME.test(n)) && !names.some((n) => XML_NAME.test(n));
}

export interface BundleEntry {
  name: string;
  /** File bytes, or null when the entry's declared size exceeds QUESTION_IMPORT_BODY_MAX (not inflated). */
  bytes: Uint8Array | null;
}

/**
 * Unpacks readable .xlsx/.csv entries in zip order, skipping directories, `__MACOSX/`, `._*`, `~$*`, and other extensions.
 * Entries over QUESTION_IMPORT_BODY_MAX are returned with `bytes: null` without inflating.
 */
export function readBundle(bytes: Uint8Array): BundleEntry[] {
  if (!isZip(bytes)) throw new AppError('qimport.errUnreadable');
  let entries = 0;
  let total = 0;
  let sheetCount = 0;
  const order: { name: string; oversized: boolean }[] = [];
  let files: Record<string, Uint8Array>;
  try {
    files = unzipSync(bytes, {
      filter: (f) => {
        if (++entries > POLICY.QTI_ZIP_ENTRIES_MAX) throw new AppError('qimport.errTooLarge');
        const size = Math.max(f.size, f.originalSize);
        total += size;
        if (total > POLICY.QTI_IMPORT_BODY_MAX * 2) throw new AppError('qimport.errTooLarge');
        if (isIgnoredEntry(f.name) || !SHEET_NAME.test(f.name)) return false;
        if (++sheetCount > POLICY.QUESTION_IMPORT_MAX_ROWS) {
          throw new AppError('qimport.errTooManyRows', { extra: { max: POLICY.QUESTION_IMPORT_MAX_ROWS } });
        }
        if (size > POLICY.QUESTION_IMPORT_BODY_MAX) {
          order.push({ name: f.name, oversized: true });
          return false;
        }
        order.push({ name: f.name, oversized: false });
        return true;
      },
    });
  } catch (e) {
    if (e instanceof AppError) throw e;
    throw new AppError('qimport.errUnreadable');
  }
  return order.map(({ name, oversized }) => ({ name, bytes: oversized ? null : (files[name] ?? null) }));
}
