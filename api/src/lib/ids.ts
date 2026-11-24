/**
 * UUIDv7 (RFC 9562): 48-bit unix ms timestamp + version + 74 random bits.
 * Time-ordered, so it doubles as a cursor tiebreaker and keeps D1 B-tree inserts append-mostly.
 */
import { now } from './time';

const HEX: string[] = Array.from({ length: 256 }, (_, i) => i.toString(16).padStart(2, '0'));

let lastMs = -1;
let lastSeq = 0;

export function uuidv7(ms: number = now()): string {
  const bytes = new Uint8Array(16);
  crypto.getRandomValues(bytes);

  // Monotonic within the same millisecond: 12-bit counter in rand_a, seeded randomly.
  if (ms === lastMs) {
    lastSeq = (lastSeq + 1) & 0x0fff;
    if (lastSeq === 0) ms = lastMs + 1; // counter overflow: borrow the next ms
  } else {
    lastSeq = (((bytes[6] ?? 0) & 0x07) << 8) | (bytes[7] ?? 0); // start in lower half to leave headroom
  }
  lastMs = ms;

  bytes[0] = Math.floor(ms / 2 ** 40) & 0xff;
  bytes[1] = Math.floor(ms / 2 ** 32) & 0xff;
  bytes[2] = (ms >>> 24) & 0xff;
  bytes[3] = (ms >>> 16) & 0xff;
  bytes[4] = (ms >>> 8) & 0xff;
  bytes[5] = ms & 0xff;
  bytes[6] = 0x70 | ((lastSeq >>> 8) & 0x0f); // version 7
  bytes[7] = lastSeq & 0xff;
  bytes[8] = ((bytes[8] ?? 0) & 0x3f) | 0x80; // variant 10

  let out = '';
  for (let i = 0; i < 16; i++) {
    if (i === 4 || i === 6 || i === 8 || i === 10) out += '-';
    out += HEX[bytes[i] ?? 0] ?? '00';
  }
  return out;
}

/** Any RFC 9562 UUID (versions 1–8), lowercase or uppercase. Used for path params and X-Request-Id. */
export const UUID_RE = /^[0-9a-f]{8}-[0-9a-f]{4}-[1-8][0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$/i;

export function isUuid(value: string): boolean {
  return UUID_RE.test(value);
}

/** Extract the embedded timestamp (ms) from a UUIDv7. */
export function uuidv7Time(id: string): number {
  const hex = id.replace(/-/g, '').slice(0, 12);
  return parseInt(hex, 16);
}
