import { describe, expect, it, vi } from 'vitest';
import { ApiError } from '../src/lib/api';
import type { UploadRow } from '../src/lib/importColumns';
import { CHUNK_BYTES, CHUNK_ROWS, chunks, retried, rowUpload, type Waits } from '../src/lib/importUpload';

const row = (n: number, title = 'T'): UploadRow => ({ n, course_code: 'C', course_title: title, role: 'student', email: `s${n}@x.tw` });
const rows = (n: number) => Array.from({ length: n }, (_, i) => row(i + 1));

function waits() {
  const slept: number[] = [];
  const w: Waits = { sleep: async (ms) => void slept.push(ms), online: async () => undefined };
  return { slept, w };
}
const answers = (list: (() => unknown)[]) => {
  let i = 0;
  return vi.fn(async () => list[Math.min(i++, list.length - 1)]!());
};
const fail = (status: number, retryAfter = 0) => () => {
  throw new ApiError(status, '', {}, retryAfter);
};

describe('chunks', () => {
  it('keeps to the rows and bytes a request may hold, and loses none', () => {
    expect(chunks(rows(1201)).map((c) => c.length)).toEqual([CHUNK_ROWS, CHUNK_ROWS, 201]);
    const long = Array.from({ length: 700 }, (_, i) => row(i + 1, '課'.repeat(300)));
    const parts = chunks(long);
    expect(parts.length).toBeGreaterThan(2);
    for (const p of parts) expect(new TextEncoder().encode(JSON.stringify({ rows: p })).length).toBeLessThan(CHUNK_BYTES + 100);
    expect(parts.flat()).toEqual(long);
    expect(chunks([])).toEqual([]);
  });
});

describe('retried', () => {
  it('waits out the rate limit, backs off after a lost connection or a server error, and throws the rest at once', async () => {
    const { slept, w } = waits();
    const send = answers([fail(429, 7), fail(0), fail(503), () => 'ok']);
    expect(await retried(send, w)).toBe('ok');
    expect(slept).toEqual([7000, 1000, 2000]);
    const refused = answers([fail(409)]);
    await expect(retried(refused, w)).rejects.toMatchObject({ status: 409 });
    expect(refused).toHaveBeenCalledTimes(1);
    const gone = answers([fail(500)]);
    await expect(retried(gone, w)).rejects.toMatchObject({ status: 500 });
    expect(gone).toHaveBeenCalledTimes(8);
  });

  it('waits for the network before it sends', async () => {
    let back = () => undefined as void;
    const send = vi.fn(async () => 1);
    const done = retried(send, { sleep: async () => undefined, online: () => new Promise<void>((r) => (back = r)) });
    await Promise.resolve();
    expect(send).not.toHaveBeenCalled();
    back();
    expect(await done).toBe(1);
  });
});

describe('rowUpload', () => {
  it('sends at most two requests at a time, and after a failure only what did not arrive', async () => {
    let open = 0;
    let most = 0;
    let refuse = true;
    const got: number[] = [];
    vi.stubGlobal(
      'fetch',
      vi.fn(async (_: string, init: RequestInit) => {
        open++;
        most = Math.max(most, open);
        const sent = (JSON.parse(String(init.body)) as { rows: UploadRow[] }).rows;
        await new Promise((r) => setTimeout(r, 1));
        open--;
        if (refuse && sent[0]!.n === 1001) return new Response(JSON.stringify({ error: { code: 'common.errValidation' } }), { status: 400 });
        got.push(...sent.map((r) => r.n));
        return new Response('{}', { status: 200 });
      }),
    );
    const progress: number[] = [];
    const upload = rowUpload('/admin/schools/s/imports/r', rows(2600), (done) => progress.push(done), waits().w);
    await expect(upload.send()).rejects.toMatchObject({ status: 400 });
    expect(open).toBe(0);
    expect(most).toBe(2);
    const first = got.length;
    expect(first).toBeLessThan(2600);
    refuse = false;
    await upload.send();
    expect([...got].sort((a, b) => a - b)).toEqual(rows(2600).map((r) => r.n));
    expect(progress.at(-1)).toBe(2600);
  });
});
