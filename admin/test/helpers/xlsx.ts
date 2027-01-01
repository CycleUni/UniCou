/** A small ZIP writer for the XLSX the tests read; no dependency. */
async function deflate(data: Uint8Array): Promise<Uint8Array> {
  const stream = new CompressionStream('deflate-raw');
  const writer = stream.writable.getWriter();
  void writer.write(data as Uint8Array<ArrayBuffer>);
  void writer.close();
  const parts: number[] = [];
  const reader = stream.readable.getReader();
  for (;;) {
    const { done, value } = await reader.read();
    if (done) return Uint8Array.from(parts);
    for (const b of value) parts.push(b);
  }
}

const u16 = (n: number) => [n & 255, (n >>> 8) & 255];
const u32 = (n: number) => [...u16(n & 0xffff), ...u16(n >>> 16)];

/** [declared] overrides an entry's stated unpacked size. */
export async function zip(files: Record<string, string>, declared: Record<string, number> = {}): Promise<Uint8Array> {
  const out: number[] = [];
  const directory: number[] = [];
  const names = Object.keys(files);
  for (const name of names) {
    const raw = new TextEncoder().encode(files[name]);
    const packed = await deflate(raw);
    const n = [...new TextEncoder().encode(name)];
    const size = declared[name] ?? raw.length;
    const offset = out.length;
    out.push(...u32(0x04034b50), ...u16(20), ...u16(0), ...u16(8), ...u32(0), ...u32(0), ...u32(packed.length), ...u32(size), ...u16(n.length), ...u16(0), ...n);
    for (const b of packed) out.push(b);
    directory.push(...u32(0x02014b50), ...u16(20), ...u16(20), ...u16(0), ...u16(8), ...u32(0), ...u32(0), ...u32(packed.length), ...u32(size), ...u16(n.length), ...u16(0), ...u16(0), ...u16(0), ...u16(0), ...u32(0), ...u32(offset), ...n);
  }
  const start = out.length;
  return Uint8Array.from([...out, ...directory, ...u32(0x06054b50), ...u32(0), ...u16(names.length), ...u16(names.length), ...u32(directory.length), ...u32(start), ...u16(0)]);
}

const rels = (items: [string, string, string?][]) =>
  `<Relationships>${items.map(([id, target, extra]) => `<Relationship Id="${id}" Target="${target}" ${extra ?? 'Type="x/worksheet"'}/>`).join('')}</Relationships>`;

/** A workbook of sheets given as `[name, sheetData, state?]`; [extra] adds or replaces parts. */
export function workbook(sheets: [string, string, string?][], extra: Record<string, string> = {}, shared: string[] = []) {
  return zip({
    '[Content_Types].xml': '<Types/>',
    'xl/workbook.xml': `<workbook><sheets>${sheets.map(([name, , state], i) => `<sheet name="${name}" sheetId="${i + 1}" r:id="r${i + 1}"${state ? ` state="${state}"` : ''}/>`).join('')}</sheets></workbook>`,
    'xl/_rels/workbook.xml.rels': rels(sheets.map((_, i) => [`r${i + 1}`, `worksheets/sheet${i + 1}.xml`])),
    ...Object.fromEntries(sheets.map(([, data], i) => [`xl/worksheets/sheet${i + 1}.xml`, `<worksheet><sheetData>${data}</sheetData></worksheet>`])),
    'xl/sharedStrings.xml': `<sst>${shared.map((s) => `<si><t>${s}</t></si>`).join('')}</sst>`,
    // Style 1: a day (built-in 14); style 2: a custom day; style 3: a number padded to eight.
    'xl/styles.xml':
      '<styleSheet><numFmts><numFmt numFmtId="164" formatCode="yyyy&quot;年&quot;m&quot;月&quot;d&quot;日&quot;"/><numFmt numFmtId="165" formatCode="00000000"/></numFmts><cellXfs><xf numFmtId="0"/><xf numFmtId="14"/><xf numFmtId="164"/><xf numFmtId="165"/></cellXfs></styleSheet>',
    ...extra,
  });
}

const column = (i: number) => String.fromCharCode(65 + i);
/** Rows of text cells. */
export const textRows = (rows: string[][]) =>
  rows.map((r, i) => `<row r="${i + 1}">${r.map((v, j) => `<c r="${column(j)}${i + 1}" t="inlineStr"><is><t>${v}</t></is></c>`).join('')}</row>`).join('');
