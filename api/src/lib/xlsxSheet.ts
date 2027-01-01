/**
 * The text of an xlsx worksheet from its XML parts: no imports and no unpacking, so the admin console reads a school's file in the
 * browser with the very same code as the Worker (xlsxRead.ts unzips there). Cells give their stored value; a formula is never evaluated.
 */
/** Largest row number read; row numbers beyond it are dropped (the caller caps rows anyway). */
const ROW_MAX = 10_000;
const COL_MAX = 200;

export function unescapeXml(s: string): string {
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

/** The strings of `xl/sharedStrings.xml`, in order. */
export function sharedStringsOf(xml: string): string[] {
  return Array.from(elements(xml, 'si'), (e) => runsText(e.body ?? ''));
}

export interface SheetOptions {
  /** Rows kept; [ROW_MAX] when left out. */
  rowMax?: number;
  /** Called for a row beyond [rowMax] that holds a value, instead of dropping it in silence. */
  onOver?: () => never;
}

/**
 * The cell text of one worksheet's XML, indexed by row number − 1; merged cells are not filled in. `numeric` rewrites the raw text of
 * number cells; it gets the cell's attributes, which name its style.
 */
export function sheetRows(
  xml: string,
  shared: readonly string[],
  numeric: (raw: string, attrs: string) => string = (raw) => raw,
  options: SheetOptions = {},
): string[][] {
  const rowMax = options.rowMax ?? ROW_MAX;
  const rows: string[][] = [];
  let nextRow = 0;
  for (const rm of elements(xml, 'row')) {
    const rAttr = attr(rm.attrs, 'r');
    const rowIdx = rAttr !== undefined && /^\d+$/.test(rAttr) ? Number(rAttr) - 1 : nextRow;
    nextRow = rowIdx + 1;
    if (rowIdx >= rowMax) {
      if (options.onOver === undefined) break;
      // Excel writes rows that only carry formatting far down a sheet; only a value beyond the limit counts.
      if (/<(?:v|is)[\s>]/.test(rm.body ?? '')) options.onOver();
      continue;
    }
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
      else if (t === undefined || t === 'n') text = numeric(unescapeXml(v ?? ''), a);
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
export function fillVerticalMerges(xml: string, rows: string[][]): void {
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
