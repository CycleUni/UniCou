/**
 * Buffered R2 multipart writer (SDD §15): parts of ≥ 5 MiB (R2's minimum for all but the last part), so
 * an export streams to R2 without holding the whole file. Small outputs become a single part.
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
    if (this.buffered >= MIN_PART) await this.flushPart();
  }

  private async flushPart(): Promise<void> {
    if (this.buffered === 0) return;
    this.upload ??= await this.bucket.createMultipartUpload(this.key, { httpMetadata: { contentType: this.contentType } });
    const body = new Uint8Array(this.buffered);
    let off = 0;
    for (const b of this.buffer) {
      body.set(b, off);
      off += b.byteLength;
    }
    this.buffer = [];
    this.buffered = 0;
    this.parts.push(await this.upload.uploadPart(this.parts.length + 1, body));
  }

  async finish(): Promise<void> {
    await this.flushPart();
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
