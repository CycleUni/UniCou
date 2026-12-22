/** CSV parsing (RFC 4180): quoted fields, escaped quotes, CRLF/LF, UTF-8 BOM. Export helpers land in M2-B05. */

/** `keepBlank` keeps blank records (as []) so indexes stay record numbers − 1 (T-QST-14 row numbers). */
export function parseCsv(text: string, opts: { keepBlank?: boolean } = {}): string[][] {
  const src = text.charCodeAt(0) === 0xfeff ? text.slice(1) : text;
  const rows: string[][] = [];
  let row: string[] = [];
  let field = '';
  let quoted = false;
  for (let i = 0; i < src.length; i++) {
    const ch = src[i] ?? '';
    if (quoted) {
      if (ch === '"') {
        if (src[i + 1] === '"') {
          field += '"';
          i++;
        } else quoted = false;
      } else field += ch;
      continue;
    }
    if (ch === '"' && field === '') quoted = true;
    else if (ch === ',') {
      row.push(field);
      field = '';
    } else if (ch === '\n' || ch === '\r') {
      if (ch === '\r' && src[i + 1] === '\n') i++;
      row.push(field);
      rows.push(row);
      row = [];
      field = '';
    } else field += ch;
  }
  if (field !== '' || row.length > 0) {
    row.push(field);
    rows.push(row);
  }
  // Drop fully blank lines (e.g. trailing newline, empty rows left by spreadsheets).
  const blank = (r: string[]) => !r.some((f) => f.trim() !== '');
  if (opts.keepBlank === true) return rows.map((r) => (blank(r) ? [] : r));
  return rows.filter((r) => !blank(r));
}

/** Cells starting with these characters are prefixed with `'` (SDD §7 #38, formula injection). */
const FORMULA_START = /^[=+\-@\t\r\n＝＋－＠]/;

export function csvCell(value: unknown): string {
  let s =
    value === null || value === undefined
      ? ''
      : typeof value === 'string'
        ? value
        : typeof value === 'number' || typeof value === 'boolean'
          ? String(value)
          : JSON.stringify(value);
  if (FORMULA_START.test(s)) s = `'${s}`;
  return /[",\r\n]/.test(s) ? `"${s.replace(/"/g, '""')}"` : s;
}

/** UTF-8 with BOM (Excel-friendly, CSV_ENCODING), CRLF line endings. */
export function toCsv(rows: readonly (readonly unknown[])[]): string {
  return `\uFEFF${rows.map((r) => r.map(csvCell).join(',')).join('\r\n')}\r\n`;
}
