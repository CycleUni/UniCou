/** Streaming, size-capped body reader (carried over from UniBooks' readCapped; SDD §7 #16). */
import { AppError } from './errors';

/**
 * Read a request (or response) body as bytes, aborting as soon as `max` bytes are exceeded.
 * Rejects early when Content-Length already exceeds the cap. Never buffers more than max + one chunk.
 */
export async function readCapped(req: Pick<Request, 'headers' | 'body'>, max: number): Promise<Uint8Array> {
  const declared = req.headers.get('content-length');
  if (declared !== null) {
    const n = Number(declared);
    if (Number.isFinite(n) && n > max) throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: max } });
  }
  if (req.body === null) return new Uint8Array(0);

  const reader = (req.body as ReadableStream<Uint8Array>).getReader();
  const chunks: Uint8Array[] = [];
  let total = 0;
  for (;;) {
    const { done, value } = await reader.read();
    if (done) break;
    total += value.byteLength;
    if (total > max) {
      await reader.cancel();
      throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: max } });
    }
    chunks.push(value);
  }
  if (chunks.length === 1 && chunks[0]) return chunks[0];
  const out = new Uint8Array(total);
  let offset = 0;
  for (const c of chunks) {
    out.set(c, offset);
    offset += c.byteLength;
  }
  return out;
}

export async function readCappedText(req: Pick<Request, 'headers' | 'body'>, max: number): Promise<string> {
  return new TextDecoder().decode(await readCapped(req, max));
}
