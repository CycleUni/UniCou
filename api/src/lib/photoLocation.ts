/**
 * Where a photo was taken (SDD §22.76). Phones write it into the file and the App's re-encoding keeps it, so a student's answer photo
 * could tell its reader where they live. It is blanked in place in the JPEG header as the upload streams through: the length, the
 * picture and its orientation stay as they were. JPEG only; PNG, WebP and HEIC are stored as sent.
 */

/** Header bytes held back at most while looking (normal photos need under 100 KB); beyond it the rest passes untouched. */
export const HEADER_MAX = 256 * 1024;

const EXIF = 'Exif\0\0';
const XMP = ['http://ns.adobe.com/xap/1.0/\0', 'http://ns.adobe.com/xmp/extension/\0'];
const GPS_IFD = 0x8825;
/** Bytes per value of the TIFF types 1–12. */
const TYPE_SIZE = [0, 1, 1, 2, 4, 8, 1, 1, 2, 4, 8, 4, 8];

const startsWith = (b: Uint8Array, at: number, text: string) => {
  for (let i = 0; i < text.length; i++) if (b[at + i] !== text.charCodeAt(i)) return false;
  return true;
};

/** Empties the GPS directory of the TIFF block `t` (an Exif segment's content), values first. */
function clearGps(t: Uint8Array): void {
  if (t.length < 8) return;
  const v = new DataView(t.buffer, t.byteOffset, t.byteLength);
  const little = t[0] === 0x49;
  const count = (ifd: number) => (ifd >= 8 && ifd + 2 <= t.length ? v.getUint16(ifd, little) : 0);
  const main = v.getUint32(4, little);
  for (let i = 0, n = count(main); i < n; i++) {
    const at = main + 2 + i * 12;
    if (at + 12 > t.length) return;
    if (v.getUint16(at, little) !== GPS_IFD) continue;
    const gps = v.getUint32(at + 8, little);
    const entries = count(gps);
    // The format defines 32 GPS tags; a longer list is a crafted file.
    for (let k = 0; k < Math.min(entries, 64); k++) {
      const e = gps + 2 + k * 12;
      if (e + 12 > t.length) break;
      const size = (TYPE_SIZE[v.getUint16(e + 2, little)] ?? 1) * v.getUint32(e + 4, little);
      const value = v.getUint32(e + 8, little);
      if (size > 4 && value >= 8) t.fill(0, value, Math.min(value + size, t.length));
    }
    // No entries left, and no next directory.
    if (entries > 0) t.fill(0, gps, Math.min(gps + 2 + entries * 12 + 4, t.length));
    return;
  }
}

/**
 * Blanks the location in the header segments `b` holds, in place. Returns how many bytes it needs to see the next one whole
 * (more than `b.length`: call again with that many), or 0 when the header is done or this is no JPEG.
 */
export function clearPhotoLocation(b: Uint8Array): number {
  if (b.length < 2) return 2;
  if (b[0] !== 0xff || b[1] !== 0xd8) return 0;
  let at = 2;
  for (;;) {
    if (at + 4 > b.length) return at + 4;
    const marker = b[at + 1] ?? 0;
    // Not a marker, or the picture itself begins.
    if (b[at] !== 0xff || marker === 0xda || marker === 0xd9) return 0;
    if (marker === 0xff) {
      at++; // fill byte
      continue;
    }
    const end = at + 2 + (((b[at + 2] ?? 0) << 8) | (b[at + 3] ?? 0));
    if (end < at + 4) return 0;
    if (marker === 0xe1) {
      if (end > b.length) return end;
      if (startsWith(b, at + 4, EXIF)) clearGps(b.subarray(at + 10, end));
      // XMP repeats the coordinates as text, sometimes split over segments: the whole packet becomes an empty comment.
      else if (XMP.some((p) => startsWith(b, at + 4, p))) {
        b[at + 1] = 0xfe;
        b.fill(0, at + 4, end);
      }
    }
    at = end;
  }
}
