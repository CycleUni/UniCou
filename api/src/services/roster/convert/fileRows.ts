/**
 * A roster file as downloaded → rows of cell text (SDD §22.82): csv in UTF-8 or Big5, xlsx, xls, RTF, Crystal
 * Reports XML, and the "xls" some school systems produce that is really an HTML page. Recognized by content, never by file name. What the rows mean is
 * convert.ts's business.
 */
import { parseCsv } from '../../../lib/csv';
import { decodeEntities } from '../../../lib/xml';
import { elements, isZip, readXlsxRows, XlsxReadError } from '../../../lib/xlsxRead';
import { RosterFileError } from './error';
import { readRtfPieces } from './rtf';
import { readXlsRows } from './xls';

/** Stands for a character the school made itself: its code means nothing outside the school's own fonts. */
export const UNREADABLE_CHAR = '〓';

const refuse = (key: string) => new RosterFileError(key);

/**
 * Big5 user-defined areas (cp950). TextDecoder reads some of them as unrelated Hong Kong characters, which would
 * silently put a wrong character in a student's name.
 */
function isUserDefined(lead: number, trail: number): boolean {
  if (lead >= 0xfa || (lead >= 0x81 && lead <= 0xa0)) return true;
  return lead === 0xc7 || lead === 0xc8 || (lead === 0xc6 && trail >= 0xa1);
}

/** Strict Big5 with user-defined characters as UNREADABLE_CHAR; null when the bytes are not Big5. */
export function decodeBig5(bytes: Uint8Array): string | null {
  const decoder = new TextDecoder('big5', { fatal: true });
  let out = '';
  let from = 0;
  try {
    for (let i = 0; i < bytes.length; i++) {
      const lead = bytes[i] ?? 0;
      if (lead < 0x81) continue;
      const trail = bytes[i + 1] ?? 0;
      if (trail < 0x40 || lead === 0xff) return null;
      if (isUserDefined(lead, trail)) {
        out += decoder.decode(bytes.subarray(from, i)) + UNREADABLE_CHAR;
        from = i + 2;
      }
      i++;
    }
    return out + decoder.decode(bytes.subarray(from));
  } catch {
    return null;
  }
}

function decodeText(bytes: Uint8Array): string {
  let text: string | null;
  try {
    text = new TextDecoder('utf-8', { fatal: true }).decode(bytes);
  } catch {
    text = decodeBig5(bytes);
  }
  if (text === null || text.includes('\u0000')) throw refuse('roster.validation.fileUnreadable');
  return text;
}

const cellText = (html: string) =>
  decodeEntities(
    html
      .replace(/[\r\n]+/g, ' ')
      .replace(/<br\b[^<>]*>/gi, '\n')
      .replace(/<[^<>]*>/g, ''),
  ).trim();

const htmlRows = (html: string): string[][] =>
  [...elements(html, 'tr')].map((tr) => [...elements(tr.body ?? '', 'td')].map((td) => cellText(td.body ?? '')));

const startsWith = (bytes: Uint8Array, magic: readonly number[]) => magic.every((b, i) => bytes[i] === b);

/** `rows` when the file is a table; `pieces` when only the order of its texts is known; `xml` for a Crystal Reports export. */
export type FileContent = { rows: string[][]; printed?: true } | { pieces: string[] } | { xml: string };

export function readFileContent(bytes: Uint8Array): FileContent {
  if (isZip(bytes)) {
    try {
      return { rows: readXlsxRows(bytes) };
    } catch (e) {
      if (e instanceof XlsxReadError) throw refuse('roster.validation.fileUnreadable');
      throw e;
    }
  }
  if (startsWith(bytes, [0xd0, 0xcf, 0x11, 0xe0])) return { rows: readXlsRows(bytes), printed: true };
  if (startsWith(bytes, [0x7b, 0x5c, 0x72, 0x74, 0x66])) return { pieces: readRtfPieces(bytes) };
  if (startsWith(bytes, [0x25, 0x50, 0x44, 0x46])) throw refuse('roster.validation.fileUnsupported');
  const text = decodeText(bytes);
  const head = text
    .slice(0, 2000)
    .replace(/^\ufeff/, '')
    .trimStart()
    .toLowerCase();
  if (!head.startsWith('<')) return { rows: parseCsv(text) };
  if (head.includes('<crystalreport')) return { xml: text };
  if (head.startsWith('<?xml') && !head.includes('<html')) throw refuse('roster.validation.fileUnsupported');
  return { rows: htmlRows(text) };
}
