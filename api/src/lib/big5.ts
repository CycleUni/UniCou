/**
 * Big5 encoding for school systems that cannot read UTF-8 (SDD §22.43). The runtime only decodes Big5, so the encoder
 * is the decoder read backwards: every double byte of Windows code page 950 (lead A1–F9; the HKSCS and user-defined
 * ranges outside it are left out, school systems cannot read them). Built on first use.
 */
let table: Map<string, number> | null = null;

/** Code points with two Big5 codes where the later one is the normal one (the two CJK numerals and the box-drawing doubles). */
const PREFER_LAST = new Set(['═', '╞', '╡', '╪', '十', '卅']);

function big5Table(): Map<string, number> {
  if (table !== null) return table;
  const decoder = new TextDecoder('big5');
  const out = new Map<string, number>();
  for (let lead = 0xa1; lead <= 0xf9; lead++)
    for (let trail = 0x40; trail <= 0xfe; trail++) {
      if (trail > 0x7e && trail < 0xa1) continue;
      const s = decoder.decode(new Uint8Array([lead, trail]));
      if (s.length !== 1 || s === '�') continue;
      if (!out.has(s) || PREFER_LAST.has(s)) out.set(s, (lead << 8) | trail);
    }
  table = out;
  return out;
}

/** ASCII and code page 950; anything else becomes `?` and is added to `missing`. */
export function encodeBig5(text: string, missing: Set<string>): Uint8Array {
  const map = big5Table();
  const out = new Uint8Array(text.length * 2);
  let n = 0;
  for (const ch of text) {
    const cp = ch.codePointAt(0) ?? 0;
    if (cp < 0x80) {
      out[n++] = cp;
      continue;
    }
    const code = map.get(ch);
    if (code === undefined) {
      missing.add(ch);
      out[n++] = 0x3f;
      continue;
    }
    out[n++] = code >> 8;
    out[n++] = code & 0xff;
  }
  return out.subarray(0, n);
}
