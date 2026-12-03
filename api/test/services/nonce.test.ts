/** services/accounts/nonce.ts: binding a provider ID token to the client's raw nonce. */
import { describe, expect, it } from 'vitest';
import { sha256Hex } from '../../src/lib/crypto';
import { nonceBound } from '../../src/services/accounts/nonce';

describe('nonceBound', () => {
  const raw = 'raw-nonce-0123456789abcdefghij';

  it('matches the SHA-256 (hex, any case) of the raw nonce', async () => {
    const h = await sha256Hex(raw);
    expect(await nonceBound(h, raw, true)).toBe(true);
    expect(await nonceBound(h.toUpperCase(), raw, false)).toBe(true);
    expect(await nonceBound(raw, raw, false)).toBe(false); // the raw value itself is not what the provider signed
    expect(await nonceBound(h, `${raw}-`, false)).toBe(false);
    expect(await nonceBound(undefined, raw, true)).toBe(false);
    expect(await nonceBound(42, raw, false)).toBe(false);
  });

  it('a token without a nonce passes only when none is required', async () => {
    expect(await nonceBound(undefined, undefined, false)).toBe(true);
    expect(await nonceBound(undefined, raw, false)).toBe(true);
    expect(await nonceBound(undefined, undefined, true)).toBe(false);
    expect(await nonceBound(await sha256Hex(raw), undefined, false)).toBe(false);
  });
});
