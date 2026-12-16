/** A one-sheet xlsx made with the app's own writer, as base64 (the gradebook routes' file field). */
import { XlsxWriter } from '../../src/lib/xlsx';

export const toBase64 = (bytes: Uint8Array): string => {
  let s = '';
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s);
};

export function xlsxBase64(rows: unknown[][]): string {
  const x = new XlsxWriter();
  x.addRows(rows);
  x.finish();
  const chunks = x.drain();
  const out = new Uint8Array(chunks.reduce((n, c) => n + c.length, 0));
  let at = 0;
  for (const c of chunks) {
    out.set(c, at);
    at += c.length;
  }
  return toBase64(out);
}
