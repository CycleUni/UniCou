/** The place a photo was taken is blanked in its header; nothing else changes (SDD §22.76). */
import { describe, expect, it } from 'vitest';
import { clearPhotoLocation } from '../../src/lib/photoLocation';
import { GPS_AT, GPS_END, ORIENTATION_AT, phoneJpeg } from '../helpers/jpeg';

const text = (b: Uint8Array) => new TextDecoder('latin1').decode(b);

describe('clearPhotoLocation', () => {
  it.each([true, false])(
    'empties the GPS directory and the XMP copy, keeps length, orientation and picture (little-endian: %s)',
    (little) => {
      const before = phoneJpeg(little);
      const b = before.slice();
      expect(clearPhotoLocation(b)).toBe(0);
      expect(b.length).toBe(before.length);
      expect([...b.subarray(GPS_AT, GPS_END)].every((x) => x === 0)).toBe(true);
      expect(text(b)).not.toContain('GPS');
      expect(b.subarray(ORIENTATION_AT, ORIENTATION_AT + 12)).toEqual(before.subarray(ORIENTATION_AT, ORIENTATION_AT + 12));
      // Everything after the XMP packet: tables (7), scan header (5), picture (40).
      expect(b.subarray(-52)).toEqual(before.subarray(-52));
    },
  );

  it('asks for more until the header is whole, and gives the same result', () => {
    const whole = phoneJpeg(true);
    clearPhotoLocation(whole);
    const raw = phoneJpeg(true);
    let have = 1;
    let b = raw.slice(0, have);
    for (;;) {
      const need = clearPhotoLocation(b);
      if (need === 0) break;
      expect(need).toBeGreaterThan(have);
      have = need;
      b = new Uint8Array([...b, ...raw.slice(b.length, have)]);
    }
    expect(b).toEqual(whole.subarray(0, have));
  });

  it('leaves other files alone and survives broken headers', () => {
    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 1, 2]);
    expect(clearPhotoLocation(png)).toBe(0);
    expect(png).toEqual(new Uint8Array([0x89, 0x50, 0x4e, 0x47, 1, 2]));
    // Every single corrupted byte and every truncation: no exception, no endless loop.
    const good = phoneJpeg(true);
    for (let i = 2; i < 200 && i < good.length; i++) {
      for (const x of [0, 0x7f, 0xff]) {
        const bad = good.slice();
        bad[i] = x;
        expect(clearPhotoLocation(bad)).toBeGreaterThanOrEqual(0);
      }
      clearPhotoLocation(good.slice(0, i));
    }
  });
});
