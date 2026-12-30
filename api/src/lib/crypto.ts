/** Crypto primitives (WebCrypto). Key derivation: HKDF-SHA256 from SECRET_KEY with typed `info` strings. */
import { AppError } from './errors';
import { POLICY } from './policy';

const enc = new TextEncoder();

export function toBase64Url(bytes: ArrayBuffer | Uint8Array): string {
  const u8 = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes);
  let bin = '';
  for (const b of u8) bin += String.fromCharCode(b);
  return btoa(bin).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
}

export function fromBase64Url(s: string): Uint8Array {
  const b64 = s.replace(/-/g, '+').replace(/_/g, '/') + '='.repeat((4 - (s.length % 4)) % 4);
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

export function randomBytes(n: number): Uint8Array {
  const out = new Uint8Array(n);
  crypto.getRandomValues(out);
  return out;
}

/** URL-safe random token with `bytes` of entropy (default 32 = 256 bit). */
export function randomToken(bytes = 32): string {
  return toBase64Url(randomBytes(bytes));
}

export async function sha256Hex(input: string | Uint8Array): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', typeof input === 'string' ? enc.encode(input) : input);
  return [...new Uint8Array(digest)].map((b) => b.toString(16).padStart(2, '0')).join('');
}

/** Constant-time comparison of equal-length byte arrays (length mismatch returns false immediately). */
export function timingSafeEqual(a: Uint8Array, b: Uint8Array): boolean {
  if (a.byteLength !== b.byteLength) return false;
  let diff = 0;
  for (let i = 0; i < a.byteLength; i++) diff |= (a[i] ?? 0) ^ (b[i] ?? 0);
  return diff === 0;
}

/** SECRET_KEY must be ≥ 32 chars; anything else fails closed with 503 (SDD §4.3, §7 #1). */
export function requireSecret(secret: string | undefined): string {
  if (secret === undefined || secret.length < POLICY.SECRET_KEY_MIN_LEN) {
    console.error(JSON.stringify({ level: 'fatal', msg: 'SECRET_KEY missing or shorter than SECRET_KEY_MIN_LEN' }));
    throw new AppError('common.errUnavailable');
  }
  return secret;
}

type DerivedAlgorithm = { name: 'HMAC'; hash: 'SHA-256'; length: 256 } | { name: 'AES-GCM'; length: 256 };

const keyCache = new Map<string, Promise<CryptoKey>>();

/** A key derived via HKDF(SECRET_KEY, salt="unicou", info) for [algorithm]. Memoised per isolate. */
function derivedKey(
  secret: string,
  info: string,
  algorithm: DerivedAlgorithm,
  usages: ('sign' | 'verify' | 'encrypt' | 'decrypt')[],
): Promise<CryptoKey> {
  const cacheKey = `${algorithm.name}\u0000${info}\u0000${secret}`;
  let key = keyCache.get(cacheKey);
  if (!key) {
    key = (async () => {
      const ikm = await crypto.subtle.importKey('raw', enc.encode(secret), 'HKDF', false, ['deriveKey']);
      return crypto.subtle.deriveKey(
        { name: 'HKDF', hash: 'SHA-256', salt: enc.encode('unicou'), info: enc.encode(info) },
        ikm,
        algorithm,
        false,
        usages,
      );
    })();
    keyCache.set(cacheKey, key);
  }
  return key;
}

/** HMAC-SHA256 key derived via HKDF(SECRET_KEY, salt="unicou", info). Memoised per isolate. */
export function derivedHmacKey(secret: string, info: string): Promise<CryptoKey> {
  return derivedKey(secret, info, { name: 'HMAC', hash: 'SHA-256', length: 256 }, ['sign', 'verify']);
}

export async function hmacSign(key: CryptoKey, data: string): Promise<Uint8Array> {
  return new Uint8Array(await crypto.subtle.sign('HMAC', key, enc.encode(data)));
}

const AES: DerivedAlgorithm = { name: 'AES-GCM', length: 256 };

/**
 * Seal a third-party secret (a school's OAuth client secret, an enrollment API token) for storage in D1: AES-256-GCM
 * under a key derived from SECRET_KEY with [info], "v1.<iv>.<ciphertext>" in base64url. Rotating SECRET_KEY keeps
 * them readable only while SECRET_KEY_PREVIOUS holds the old one ([openSealed]).
 */
export async function sealSecret(secret: string, info: string, plaintext: string): Promise<string> {
  const iv = randomBytes(12);
  const ct = await crypto.subtle.encrypt(
    { name: 'AES-GCM', iv },
    await derivedKey(secret, info, AES, ['encrypt', 'decrypt']),
    enc.encode(plaintext),
  );
  return `v1.${toBase64Url(iv)}.${toBase64Url(ct)}`;
}

/** The plaintext of [sealSecret], or null when it was sealed under another key or [info], or is malformed. */
export async function openSecret(secret: string, info: string, sealed: string): Promise<string | null> {
  const [v, iv, ct] = sealed.split('.');
  if (v !== 'v1' || iv === undefined || ct === undefined) return null;
  try {
    const pt = await crypto.subtle.decrypt(
      { name: 'AES-GCM', iv: fromBase64Url(iv) as Uint8Array<ArrayBuffer> },
      await derivedKey(secret, info, AES, ['encrypt', 'decrypt']),
      fromBase64Url(ct),
    );
    return new TextDecoder().decode(pt);
  } catch {
    return null;
  }
}

/**
 * [openSecret] under SECRET_KEY, else under SECRET_KEY_PREVIOUS (rotation, SDD §22.46); `previous` says the value
 * still needs re-sealing. The old key opens stored secrets only: tokens and codes never verify under it.
 */
export async function openSealed(
  env: { SECRET_KEY?: string; SECRET_KEY_PREVIOUS?: string },
  info: string,
  sealed: string,
): Promise<{ plaintext: string; previous: boolean } | null> {
  const current = await openSecret(requireSecret(env.SECRET_KEY), info, sealed);
  if (current !== null) return { plaintext: current, previous: false };
  if (!env.SECRET_KEY_PREVIOUS) return null;
  const old = await openSecret(env.SECRET_KEY_PREVIOUS, info, sealed);
  return old === null ? null : { plaintext: old, previous: true };
}

/** base64url(SHA-256(input)): the PKCE S256 code challenge of a verifier. */
export async function sha256B64Url(input: string): Promise<string> {
  return toBase64Url(await crypto.subtle.digest('SHA-256', enc.encode(input)));
}
