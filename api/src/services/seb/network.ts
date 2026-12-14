/**
 * The classroom network allowlist (docs/05-seb-api.md §2.8): CIDR ranges, IPv4 and IPv6. The address checked is
 * Cloudflare's `CF-Connecting-IP`; it is compared at request time and never stored or logged.
 */

type Addr = { v: 4 | 6; n: bigint };

function v4(text: string): bigint | null {
  const parts = text.split('.');
  if (parts.length !== 4) return null;
  let n = 0n;
  for (const p of parts) {
    if (!/^\d{1,3}$/.test(p) || Number(p) > 255) return null;
    n = (n << 8n) | BigInt(Number(p));
  }
  return n;
}

function v6(text: string): bigint | null {
  if (!/^[0-9a-f:.]+$/i.test(text) || text.split('::').length > 2) return null;
  const groups = (s: string): number[] | null => {
    if (s === '') return [];
    const out: number[] = [];
    const parts = s.split(':');
    for (let i = 0; i < parts.length; i++) {
      const p = parts[i] as string;
      if (i === parts.length - 1 && p.includes('.')) {
        const four = v4(p);
        if (four === null) return null;
        out.push(Number(four >> 16n), Number(four & 0xffffn));
      } else if (/^[0-9a-f]{1,4}$/i.test(p)) out.push(parseInt(p, 16));
      else return null;
    }
    return out;
  };
  const [head = '', tail] = text.split('::');
  const a = groups(head);
  const b = tail === undefined ? [] : groups(tail);
  if (a === null || b === null) return null;
  const missing = 8 - a.length - b.length;
  if (tail === undefined ? missing !== 0 : missing < 1) return null;
  let n = 0n;
  for (const g of [...a, ...Array<number>(tail === undefined ? 0 : missing).fill(0), ...b]) n = (n << 16n) | BigInt(g);
  return n;
}

function parseAddr(text: string): Addr | null {
  const four = v4(text);
  if (four !== null) return { v: 4, n: four };
  const six = text.includes(':') ? v6(text) : null;
  if (six === null) return null;
  // An IPv4-mapped IPv6 address (::ffff:a.b.c.d) is that IPv4 address.
  if (six >> 32n === 0xffffn) return { v: 4, n: six & 0xffffffffn };
  return { v: 6, n: six };
}

function parseCidr(text: string): { v: 4 | 6; n: bigint; bits: number } | null {
  const parts = text.split('/');
  if (parts.length !== 2 || !/^\d{1,3}$/.test(parts[1] as string)) return null;
  const bits = Number(parts[1]);
  const four = v4(parts[0] as string);
  if (four !== null) return bits <= 32 ? { v: 4, n: four, bits } : null;
  const six = (parts[0] as string).includes(':') ? v6(parts[0] as string) : null;
  return six !== null && bits <= 128 ? { v: 6, n: six, bits } : null;
}

export const isCidr = (text: string): boolean => parseCidr(text) !== null;

/** Whether `ip` is inside any of the ranges. No address (no Cloudflare header) is outside. */
export function inAllowlist(ip: string | undefined, ranges: string[]): boolean {
  const a = ip === undefined ? null : parseAddr(ip.trim());
  if (a === null) return false;
  const width = a.v === 4 ? 32 : 128;
  return ranges.some((r) => {
    const c = parseCidr(r);
    if (c === null || c.v !== a.v) return false;
    const shift = BigInt(width - c.bits);
    return a.n >> shift === c.n >> shift;
  });
}
