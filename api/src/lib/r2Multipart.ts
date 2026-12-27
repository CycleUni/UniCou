/**
 * Buffered R2 multipart writer (SDD §15), so an export streams to R2 without holding the whole file. R2 wants every part but
 * the last to be of one size, at least 5 MiB: parts are cut at exactly MIN_PART. Small outputs become a single part.
 */
const MIN_PART = 5 * 1024 * 1024;

export class R2MultipartWriter {
  private upload: R2MultipartUpload | null = null;
  private readonly parts: R2UploadedPart[] = [];
  private buffer: Uint8Array[] = [];
  private buffered = 0;
  bytes = 0;

  constructor(
    private readonly bucket: R2Bucket,
    private readonly key: string,
    private readonly contentType: string,
  ) {}

  async write(chunk: Uint8Array): Promise<void> {
    if (chunk.byteLength === 0) return;
    this.buffer.push(chunk);
    this.buffered += chunk.byteLength;
    this.bytes += chunk.byteLength;
    while (this.buffered >= MIN_PART) await this.flushPart(MIN_PART);
  }

  /** Uploads the first `size` buffered bytes; the rest of a chunk cut in two stays for the next part. */
  private async flushPart(size: number): Promise<void> {
    this.upload ??= await this.bucket.createMultipartUpload(this.key, { httpMetadata: { contentType: this.contentType } });
    const body = new Uint8Array(size);
    let off = 0;
    while (off < size) {
      const chunk = this.buffer.shift() as Uint8Array;
      const take = chunk.subarray(0, size - off);
      body.set(take, off);
      off += take.byteLength;
      if (take.byteLength < chunk.byteLength) this.buffer.unshift(chunk.subarray(take.byteLength));
    }
    this.buffered -= size;
    this.parts.push(await this.upload.uploadPart(this.parts.length + 1, body));
  }

  async finish(): Promise<void> {
    if (this.buffered > 0) await this.flushPart(this.buffered);
    if (this.upload === null) {
      // Empty output: still produce an (empty) object.
      await this.bucket.put(this.key, new Uint8Array(0), { httpMetadata: { contentType: this.contentType } });
      return;
    }
    await this.upload.complete(this.parts);
  }

  async abort(): Promise<void> {
    try {
      await this.upload?.abort();
    } catch {
      // best effort
    }
  }
}
