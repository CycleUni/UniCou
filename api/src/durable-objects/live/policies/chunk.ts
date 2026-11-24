/** Split rows into flush chunks: ≤ LIVE_FLUSH_CHUNK_ROWS rows and ≤ LIVE_FLUSH_CHUNK_BYTES of JSON each. */
import { POLICY } from '../../../lib/policy';

export function chunkRows<T>(rows: readonly T[], maxRows = POLICY.LIVE_FLUSH_CHUNK_ROWS, maxBytes = POLICY.LIVE_FLUSH_CHUNK_BYTES): T[][] {
  const out: T[][] = [];
  let cur: T[] = [];
  let bytes = 2;
  for (const r of rows) {
    const size = new TextEncoder().encode(JSON.stringify(r)).byteLength + 1;
    if (cur.length > 0 && (cur.length >= maxRows || bytes + size > maxBytes)) {
      out.push(cur);
      cur = [];
      bytes = 2;
    }
    cur.push(r);
    bytes += size;
  }
  if (cur.length > 0) out.push(cur);
  return out;
}
