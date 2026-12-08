/**
 * The `.seb` file format (docs/05-seb-api.md §1). A file is gzip over a 4-letter prefix and a payload:
 *   plnd + gzip(plist XML)                 not encrypted
 *   pswd + RNCryptor-style blob            encrypted with a password; the plaintext is gzip(plist XML)
 * Reading also accepts a bare plist and a gzip-less payload. Certificate encryption (pkhs, phsk) and the
 * configure-client password (pwcc) are not supported. Writing produces only `plnd`.
 */
import { AppError } from '../../lib/errors';
import { PlistError, buildPlist, parsePlist, type PDict } from './plist';

const enc = new TextEncoder();
const dec = new TextDecoder();

async function pipe(bytes: Uint8Array, stream: CompressionStream | DecompressionStream): Promise<Uint8Array> {
  const out = new Response(new Blob([bytes as unknown as ArrayBuffer]).stream().pipeThrough(stream));
  return new Uint8Array(await out.arrayBuffer());
}
const gzip = (b: Uint8Array) => pipe(b, new CompressionStream('gzip'));
const gunzip = (b: Uint8Array) => pipe(b, new DecompressionStream('gzip'));
const isGzip = (b: Uint8Array) => b.length > 2 && b[0] === 0x1f && b[1] === 0x8b;

const bad = (reason: string) => new AppError('common.errValidation', { extra: { reason } });

/** The unlimited-expansion guard: a settings file is small, so refuse anything that inflates past this. */
const MAX_INFLATED = 4 * 1024 * 1024;
async function safeGunzip(b: Uint8Array): Promise<Uint8Array> {
  let out: Uint8Array;
  try {
    out = await gunzip(b);
  } catch {
    throw bad('seb.template');
  }
  if (out.length > MAX_INFLATED) throw bad('seb.template');
  return out;
}

async function pbkdf2(password: string, salt: Uint8Array): Promise<CryptoKeyPair | CryptoKey | ArrayBuffer> {
  const base = await crypto.subtle.importKey('raw', enc.encode(password), 'PBKDF2', false, ['deriveBits']);
  return crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-1', salt: salt as BufferSource, iterations: 10000 }, base, 256);
}

/** Layout (SEB docs): version, options, 8-byte encryption salt, 8-byte HMAC salt, 16-byte IV, ciphertext, 32-byte HMAC. */
export async function decryptPassword(blob: Uint8Array, password: string): Promise<Uint8Array> {
  if (blob.length < 34 + 16 + 32) throw bad('seb.template');
  const encSalt = blob.slice(2, 10);
  const hmacSalt = blob.slice(10, 18);
  const iv = blob.slice(18, 34);
  const cipher = blob.slice(34, blob.length - 32);
  const tag = blob.slice(blob.length - 32);
  const hmacKey = await crypto.subtle.importKey(
    'raw',
    (await pbkdf2(password, hmacSalt)) as ArrayBuffer,
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['verify'],
  );
  // The SEB page says the HMAC covers the encrypted data; RNCryptor's later versions also cover the header. Accept either.
  const ok =
    (await crypto.subtle.verify('HMAC', hmacKey, tag, cipher)) ||
    (await crypto.subtle.verify('HMAC', hmacKey, tag, blob.slice(0, blob.length - 32)));
  if (!ok) throw bad('seb.password');
  const aesKey = await crypto.subtle.importKey('raw', (await pbkdf2(password, encSalt)) as ArrayBuffer, 'AES-CBC', false, ['decrypt']);
  try {
    return new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-CBC', iv }, aesKey, cipher));
  } catch {
    throw bad('seb.password');
  }
}

/** Test support and nothing else uses this: the same layout, so a round trip can be checked. */
export async function encryptPassword(plain: Uint8Array, password: string): Promise<Uint8Array> {
  const encSalt = crypto.getRandomValues(new Uint8Array(8));
  const hmacSalt = crypto.getRandomValues(new Uint8Array(8));
  const iv = crypto.getRandomValues(new Uint8Array(16));
  const aesKey = await crypto.subtle.importKey('raw', (await pbkdf2(password, encSalt)) as ArrayBuffer, 'AES-CBC', false, ['encrypt']);
  const cipher = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-CBC', iv }, aesKey, plain));
  const hmacKey = await crypto.subtle.importKey(
    'raw',
    (await pbkdf2(password, hmacSalt)) as ArrayBuffer,
    { name: 'HMAC', hash: 'SHA-256' },
    false,
    ['sign'],
  );
  const tag = new Uint8Array(await crypto.subtle.sign('HMAC', hmacKey, cipher));
  const out = new Uint8Array(2 + 8 + 8 + 16 + cipher.length + 32);
  out.set([1, 0], 0);
  out.set(encSalt, 2);
  out.set(hmacSalt, 10);
  out.set(iv, 18);
  out.set(cipher, 34);
  out.set(tag, 34 + cipher.length);
  return out;
}

/** Reads a `.seb` (or a bare plist) into its settings. */
export async function readSebFile(bytes: Uint8Array, password?: string): Promise<{ settings: PDict; xml: string }> {
  let data = isGzip(bytes) ? await safeGunzip(bytes) : bytes;
  let xml: Uint8Array;
  const prefix = dec.decode(data.slice(0, 4));
  if (prefix === 'plnd') {
    const rest = data.slice(4);
    xml = isGzip(rest) ? await safeGunzip(rest) : rest;
  } else if (prefix === 'pswd') {
    if (password === undefined || password === '') throw bad('seb.password');
    const inner = await decryptPassword(data.slice(4), password);
    xml = isGzip(inner) ? await safeGunzip(inner) : inner;
  } else if (prefix === 'pkhs' || prefix === 'phsk' || prefix === 'pwcc') {
    throw bad('seb.unsupported');
  } else {
    xml = data;
  }
  data = xml;
  const text = dec.decode(xml);
  try {
    return { settings: parsePlist(text), xml: text };
  } catch (e) {
    if (e instanceof PlistError) throw bad('seb.template');
    throw e;
  }
}

/** A downloadable, unencrypted `.seb`. */
export async function writeSebFile(settings: PDict): Promise<Uint8Array> {
  const inner = await gzip(enc.encode(buildPlist(settings)));
  const payload = new Uint8Array(4 + inner.length);
  payload.set(enc.encode('plnd'), 0);
  payload.set(inner, 4);
  return gzip(payload);
}
