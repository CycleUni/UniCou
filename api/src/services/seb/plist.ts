/**
 * Apple XML property lists, as SEB uses for settings: just enough to read a `.seb` and write the one we generate.
 * Values: string, integer/real (number), boolean, `PDate`, `PData` (Base64 text), arrays and dictionaries.
 */
export class PDate {
  constructor(readonly iso: string) {}
}
export class PData {
  constructor(readonly base64: string) {}
}
export type PValue = string | number | boolean | PDate | PData | PValue[] | PDict;
export interface PDict {
  [key: string]: PValue;
}

export class PlistError extends Error {}

const ENTITIES: Record<string, string> = { amp: '&', lt: '<', gt: '>', quot: '"', apos: "'" };
function decode(s: string): string {
  return s.replace(/&(#x[0-9a-fA-F]+|#[0-9]+|[a-z]+);/g, (m, e: string) => {
    if (e.startsWith('#x')) return String.fromCodePoint(parseInt(e.slice(2), 16));
    if (e.startsWith('#')) return String.fromCodePoint(parseInt(e.slice(1), 10));
    return ENTITIES[e] ?? m;
  });
}
function escape(s: string): string {
  return s.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
}

type Token = { open: string; selfClose: boolean } | { close: string } | { text: string };

/** A tag's `<`, slash and name; the name must be followed by space, `/>` or `>`. */
const TAG_START = /<(\/?)([A-Za-z]+)(?=\s|\/?>)/y;

/**
 * Text and tags; comments, processing instructions and the doctype are skipped, and a `<` that opens nothing is
 * dropped. By indexOf, and a terminator that is once missing is not searched for again: lazy regexes rescan to the
 * end of the input from every unclosed `<!--`, `<?` or tag (quadratic).
 */
function tokenize(xml: string): Token[] {
  const out: Token[] = [];
  const missing = new Set<string>();
  const find = (end: string, from: number): number => {
    if (missing.has(end)) return -1;
    const at = xml.indexOf(end, from);
    if (at === -1) missing.add(end);
    return at;
  };
  /** Reads the markup at `lt` and returns where it ends; a `<` that is none of it is passed over. */
  const markup = (lt: number): number => {
    for (const [open, close] of [
      ['<!--', '-->'],
      ['<?', '?>'],
      ['<!DOCTYPE', '>'],
    ] as const) {
      if (!xml.startsWith(open, lt)) continue;
      const end = find(close, lt + open.length);
      return end === -1 ? lt + 1 : end + close.length;
    }
    TAG_START.lastIndex = lt;
    const m = TAG_START.exec(xml);
    if (m === null) return lt + 1;
    const gt = find('>', TAG_START.lastIndex);
    if (gt === -1) return lt + 1;
    const name = m[2] as string;
    if (m[1] === '/') out.push({ close: name });
    else out.push({ open: name, selfClose: xml.charAt(gt - 1) === '/' });
    return gt + 1;
  };
  let pos = 0;
  while (pos < xml.length) {
    const lt = xml.indexOf('<', pos);
    const textEnd = lt === -1 ? xml.length : lt;
    if (textEnd > pos) out.push({ text: xml.slice(pos, textEnd) });
    if (lt === -1) break;
    pos = markup(lt);
  }
  return out;
}

const MAX_DEPTH = 64;

export function parsePlist(xml: string): PDict {
  const tokens = tokenize(xml);
  let i = 0;
  const peek = (): Token | undefined => tokens[i];
  const textUntilClose = (name: string): string => {
    let s = '';
    for (;;) {
      const t = tokens[i++];
      if (t === undefined) throw new PlistError(`unterminated <${name}>`);
      if ('text' in t) s += t.text;
      else if ('close' in t && t.close === name) return decode(s);
      else throw new PlistError(`unexpected token in <${name}>`);
    }
  };
  const value = (depth: number): PValue => {
    if (depth > MAX_DEPTH) throw new PlistError('too deeply nested');
    // Whitespace between elements is not a value.
    while (peek() !== undefined && 'text' in (peek() as Token) && (peek() as { text: string }).text.trim() === '') i++;
    const t = tokens[i++];
    if (t === undefined || !('open' in t)) throw new PlistError('a value was expected');
    switch (t.open) {
      case 'true':
        if (!t.selfClose) i++;
        return true;
      case 'false':
        if (!t.selfClose) i++;
        return false;
      case 'string':
        return t.selfClose ? '' : textUntilClose('string');
      case 'integer': {
        const n = Number(textUntilClose('integer').trim());
        if (!Number.isFinite(n)) throw new PlistError('bad integer');
        return n;
      }
      case 'real': {
        const n = Number(textUntilClose('real').trim());
        if (!Number.isFinite(n)) throw new PlistError('bad real');
        return n;
      }
      case 'date':
        return new PDate(textUntilClose('date').trim());
      case 'data':
        return new PData(textUntilClose('data').replace(/\s+/g, ''));
      case 'array': {
        const list: PValue[] = [];
        if (t.selfClose) return list;
        for (;;) {
          skipSpace();
          const n = peek();
          if (n !== undefined && 'close' in n && n.close === 'array') {
            i++;
            return list;
          }
          list.push(value(depth + 1));
        }
      }
      case 'dict': {
        const d: PDict = Object.create(null) as PDict;
        if (t.selfClose) return d;
        for (;;) {
          skipSpace();
          const n = tokens[i++];
          if (n === undefined) throw new PlistError('unterminated <dict>');
          if ('close' in n && n.close === 'dict') return d;
          if (!('open' in n) || n.open !== 'key') throw new PlistError('a <key> was expected');
          const key = n.selfClose ? '' : textUntilClose('key');
          d[key] = value(depth + 1);
        }
      }
      default:
        throw new PlistError(`unsupported element <${t.open}>`);
    }
  };
  const skipSpace = (): void => {
    for (;;) {
      const n = peek();
      if (n !== undefined && 'text' in n && n.text.trim() === '') i++;
      else return;
    }
  };
  skipSpace();
  const first = tokens[i++];
  if (first === undefined || !('open' in first) || first.open !== 'plist') throw new PlistError('not a property list');
  const root = value(0);
  if (typeof root !== 'object' || root instanceof PDate || root instanceof PData || Array.isArray(root)) {
    throw new PlistError('the root must be a dictionary');
  }
  return root;
}

function write(v: PValue, out: string[]): void {
  if (typeof v === 'string') out.push(`<string>${escape(v)}</string>`);
  else if (typeof v === 'boolean') out.push(v ? '<true/>' : '<false/>');
  else if (typeof v === 'number') out.push(Number.isInteger(v) ? `<integer>${v}</integer>` : `<real>${v}</real>`);
  else if (v instanceof PDate) out.push(`<date>${v.iso}</date>`);
  else if (v instanceof PData) out.push(`<data>${v.base64}</data>`);
  else if (Array.isArray(v)) {
    out.push('<array>');
    for (const x of v) write(x, out);
    out.push('</array>');
  } else {
    out.push('<dict>');
    for (const k of Object.keys(v).sort()) {
      out.push(`<key>${escape(k)}</key>`);
      write(v[k] as PValue, out);
    }
    out.push('</dict>');
  }
}

export function buildPlist(root: PDict): string {
  const out: string[] = [
    '<?xml version="1.0" encoding="UTF-8"?>',
    '<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">',
    '<plist version="1.0">',
  ];
  write(root, out);
  out.push('</plist>');
  return out.join('\n');
}
