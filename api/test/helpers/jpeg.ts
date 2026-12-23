/** A small JPEG header as phones write it: orientation, GPS directory and an XMP packet, then "picture" bytes. */
const str = (s: string) => Array.from(s, (c) => c.charCodeAt(0));
const segment = (marker: number, body: number[]) => [0xff, marker, ((body.length + 2) >> 8) & 0xff, (body.length + 2) & 0xff, ...body];

export function phoneJpeg(little: boolean, scan = 40): Uint8Array {
  const u16 = (n: number) => (little ? [n & 255, n >> 8] : [n >> 8, n & 255]);
  const u32 = (n: number) => (little ? [...u16(n & 0xffff), ...u16(n >>> 16)] : [...u16(n >>> 16), ...u16(n & 0xffff)]);
  const tiff = [
    ...str(little ? 'II' : 'MM'),
    ...u16(42),
    ...u32(8),
    // IFD0 at 8: Orientation = 6, GPS directory at 38, no next.
    ...u16(2),
    ...[...u16(0x0112), ...u16(3), ...u32(1), ...u16(6), 0, 0],
    ...[...u16(0x8825), ...u16(4), ...u32(1), ...u32(38)],
    ...u32(0),
    // GPS at 38: LatitudeRef 'N' inline, Latitude = 3 rationals at 68, no next.
    ...u16(2),
    ...[...u16(1), ...u16(2), ...u32(2), ...str('N'), 0, 0, 0],
    ...[...u16(2), ...u16(5), ...u32(3), ...u32(68)],
    ...u32(0),
    ...[25, 1, 2, 1, 4242, 100].flatMap(u32),
  ];
  return new Uint8Array([
    0xff,
    0xd8,
    ...segment(0xe1, [...str('Exif\0\0'), ...tiff]),
    ...segment(0xe1, str('http://ns.adobe.com/xap/1.0/\0<x exif:GPSLatitude="25,2.42N"/>')),
    ...segment(0xdb, [1, 2, 3]),
    ...segment(0xda, [9]),
    ...Array.from({ length: scan }, (_, i) => i % 251),
  ]);
}
/** Offsets in the file above: the TIFF block starts at 12. */
export const ORIENTATION_AT = 12 + 8 + 2;
export const GPS_AT = 12 + 38;
export const GPS_END = 12 + 68 + 24;
