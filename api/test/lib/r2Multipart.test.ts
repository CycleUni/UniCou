import { describe, expect, it } from 'vitest';
import { R2MultipartWriter } from '../../src/lib/r2Multipart';

const MB = 1024 * 1024;
const PART = 5 * MB;

/** R2 refuses parts of unequal size (all but the last); the test binding does not, so the sizes are recorded. */
function fakeBucket() {
  const parts: Uint8Array[] = [];
  const puts: number[] = [];
  let completed = 0;
  const bucket = {
    createMultipartUpload: () =>
      Promise.resolve({
        uploadPart: (partNumber: number, body: Uint8Array) => {
          parts.push(body);
          return Promise.resolve({ partNumber, etag: String(partNumber) });
        },
        complete: (uploaded: unknown[]) => Promise.resolve(void (completed = uploaded.length)),
        abort: () => Promise.resolve(),
      }),
    put: (_key: string, body: Uint8Array) => Promise.resolve(void puts.push(body.byteLength)),
  } as unknown as R2Bucket;
  return { bucket, parts, puts, completed: () => completed };
}

/** Bytes that differ from part to part, so a slice taken from the wrong place shows. */
const filled = (size: number, from: number) => Uint8Array.from({ length: size }, (_, i) => (from + i) % 251);

async function run(sizes: number[]) {
  const r2 = fakeBucket();
  const writer = new R2MultipartWriter(r2.bucket, 'k', 'text/csv');
  let at = 0;
  for (const size of sizes) {
    await writer.write(filled(size, at));
    at += size;
  }
  await writer.finish();
  return { ...r2, total: at, bytes: writer.bytes };
}

const joinedMatches = (parts: Uint8Array[], total: number) => {
  const joined = parts.flatMap((p) => Array.from(p));
  const expected = filled(total, 0);
  return joined.length === total && joined.every((byte, i) => byte === expected[i]);
};

describe('R2MultipartWriter', () => {
  it.each([
    ['uneven chunks', [3 * MB, 3 * MB, 3 * MB, 3 * MB], [PART, PART, 2 * MB]],
    ['one chunk spanning several parts', [MB, 16 * MB], [PART, PART, PART, 2 * MB]],
    ['an exact multiple of the part size', [4 * MB, 6 * MB], [PART, PART]],
    ['less than one part', [MB, MB], [2 * MB]],
  ])('uploads parts of one size: %s', async (_name, chunks, sizes) => {
    const r = await run(chunks);
    expect(r.parts.map((p) => p.byteLength)).toEqual(sizes);
    expect(joinedMatches(r.parts, r.total)).toBe(true);
    expect(r.completed()).toBe(sizes.length);
    expect(r.bytes).toBe(r.total);
  });

  it('puts an empty object when nothing was written', async () => {
    const r = await run([]);
    expect(r.puts).toEqual([0]);
    expect(r.parts).toEqual([]);
  });
});
