/**
 * The text of an RTF file as pieces, one per paragraph, table cell or tab stop (SDD §22.82). Chihlee's reports are saved
 * as RTF both as .rtf and as .doc. Layout is dropped: what a piece means is read from the order of the pieces.
 */
import { decodeBig5 } from './fileRows';
import { RosterFileError } from './error';

/** Groups that hold no document text. */
const NOT_TEXT = new Set(['fonttbl', 'colortbl', 'stylesheet', 'info', 'pict', 'object', 'themedata', 'datastore']);
const BREAKS = new Set(['par', 'cell', 'nestcell', 'row', 'tab', 'line', 'page', 'sect']);

export function readRtfPieces(bytes: Uint8Array): string[] {
  const src = new TextDecoder('latin1').decode(bytes);
  const pieces: string[] = [];
  const outer: { skip: boolean; fallback: number }[] = [];
  let skip = false;
  /** How many characters after a \u stand in for it, for readers without Unicode. */
  let fallback = 1;
  let ignore = 0;
  let text = '';
  // Bytes of the document's code page, kept until they are complete: one character's two bytes may be written differently.
  let raw: number[] = [];
  const flush = () => {
    if (raw.length === 0) return;
    const decoded = decodeBig5(new Uint8Array(raw));
    if (decoded === null) throw new RosterFileError('roster.validation.fileUnreadable');
    text += decoded;
    raw = [];
  };
  const end = () => {
    flush();
    if (text.trim() !== '') pieces.push(text.trim());
    text = '';
  };
  const byte = (b: number) => {
    if (ignore > 0) ignore--;
    else if (!skip) raw.push(b);
  };
  const word = /\\([a-zA-Z]+)(-?\d+)? ?/y;
  for (let i = 0; i < src.length;) {
    const ch = src.charAt(i);
    if (ch === '{') {
      outer.push({ skip, fallback });
      ignore = 0;
      i++;
    } else if (ch === '}') {
      flush();
      ({ skip, fallback } = outer.pop() ?? { skip: false, fallback: 1 });
      ignore = 0;
      i++;
    } else if (ch === '\r' || ch === '\n') {
      i++;
    } else if (ch === '\t') {
      if (!skip) end();
      i++;
    } else if (ch !== '\\') {
      byte(src.charCodeAt(i++));
    } else if (src.charAt(i + 1) === "'") {
      byte(parseInt(src.slice(i + 2, i + 4), 16) || 0x3f);
      i += 4;
    } else {
      word.lastIndex = i;
      const m = word.exec(src);
      if (m === null) {
        // \* marks a group readers may not know; \\ \{ \} are those characters.
        const symbol = src.charAt(i + 1);
        if (symbol === '*') skip = true;
        else if (symbol === '\\' || symbol === '{' || symbol === '}') byte(symbol.charCodeAt(0));
        else if (symbol === '~') byte(0x20);
        i += 2;
        continue;
      }
      i += m[0].length;
      const name = m[1] ?? '';
      if (NOT_TEXT.has(name)) skip = true;
      else if (name === 'uc') fallback = Number(m[2] ?? 1);
      else if (name === 'u') {
        if (!skip) {
          flush();
          text += String.fromCharCode(Number(m[2] ?? 0) & 0xffff);
        }
        ignore = fallback;
      } else if (name === 'bin') i += Math.max(0, Number(m[2] ?? 0));
      else if (!skip && BREAKS.has(name)) end();
    }
  }
  end();
  return pieces;
}
