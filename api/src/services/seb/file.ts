/**
 * The `.seb` file format (docs/05-seb-api.md §1). A file is gzip over a 4-letter prefix and a payload:
 *   plnd + gzip(plist XML)                 not encrypted
 *   pswd + RNCryptor-style blob            encrypted with a password; the plaintext is gzip(plist XML)
 * Reading also accepts a bare plist and a gzip-less payload. Certificate encryption (pkhs, phsk) and the
 * configure-client password (pwcc) are not supported. Writing produces `plnd`, or `pswd` when the exam has a proctor
 * password (the students' SEB then asks for it on site).
 */
import { AppError } from '../../lib/errors';
import { PlistError, buildPlist, parsePlist, type PDict } from './plist';

const enc = new TextEncoder();
const dec = new TextDecoder();

async function pipe(bytes: Uint8Array, stream: CompressionStream | DecompressionStream): Promise<Uint8Array> {
  const out = new Response(new Blob([bytes]).stream().pipeThrough(stream));
  return new Uint8Array(await out.arrayBuffer());
}
const gzip = (b: Uint8Array) => pipe(b, new CompressionStream('gzip'));
const isGzip = (b: Uint8Array) => b.length > 2 && b[0] === 0x1f && b[1] === 0x8b;

const bad = (reason: string) => new AppError('common.errValidation', { extra: { reason } });

/** The unlimited-expansion guard: a settings file is small, so refuse anything that inflates past this. */
const MAX_INFLATED = 4 * 1024 * 1024;
/** Compressed bytes handed over at a time: one slice can inflate a thousandfold before it can be counted. */
const SLICE = 1024;
async function safeGunzip(b: Uint8Array): Promise<Uint8Array> {
  let at = 0;
  const input = new ReadableStream<Uint8Array>({
    pull(controller) {
      if (at >= b.length) controller.close();
      else controller.enqueue(b.slice(at, (at += SLICE)));
    },
  });
  // Read chunk by chunk, so what is too big is dropped at the limit, not after it is all in memory.
  const reader = input.pipeThrough(new DecompressionStream('gzip')).getReader();
  const chunks: Uint8Array[] = [];
  let size = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) break;
      size += value.byteLength;
      if (size > MAX_INFLATED) {
        reader.cancel().catch(() => undefined);
        throw bad('seb.template');
      }
      chunks.push(value);
    }
  } catch {
    throw bad('seb.template');
  }
  const out = new Uint8Array(size);
  let end = 0;
  for (const c of chunks) {
    out.set(c, end);
    end += c.byteLength;
  }
  return out;
}

async function pbkdf2(password: string, salt: Uint8Array): Promise<ArrayBuffer> {
  const base = await crypto.subtle.importKey('raw', enc.encode(password), 'PBKDF2', false, ['deriveBits']);
  return crypto.subtle.deriveBits({ name: 'PBKDF2', hash: 'SHA-1', salt: salt as BufferSource, iterations: 10000 }, base, 256);
}

/**
 * The RNCryptor data format SEB uses for `pswd` (SEB's file-format page; SEB for Windows' PasswordEncryption.cs):
 * version, options, 8-byte encryption salt, 8-byte HMAC salt, 16-byte IV, AES-256-CBC ciphertext, 32-byte
 * HMAC-SHA256. Both keys are PBKDF2-HMAC-SHA1 of the password, 10 000 rounds, one per salt.
 */
const HEADER = 34;
const TAG = 32;

const hmacAlg = { name: 'HMAC', hash: 'SHA-256' } as const;
async function key(
  password: string,
  salt: Uint8Array,
  alg: 'AES-CBC' | typeof hmacAlg,
  use: 'encrypt' | 'decrypt' | 'sign' | 'verify',
): Promise<CryptoKey> {
  return crypto.subtle.importKey('raw', await pbkdf2(password, salt), alg, false, [use]);
}

export async function decryptPassword(blob: Uint8Array, password: string): Promise<Uint8Array> {
  if (blob.length < HEADER + 16 + TAG) throw bad('seb.template');
  const encSalt = blob.slice(2, 10);
  const hmacSalt = blob.slice(10, 18);
  const iv = blob.slice(18, HEADER);
  const cipher = blob.slice(HEADER, blob.length - TAG);
  const tag = blob.slice(blob.length - TAG);
  const hmacKey = await key(password, hmacSalt, hmacAlg, 'verify');
  // The HMAC covers everything before it, as in versions 2 and 3 (what SEB writes, and all SEB opens). Version 1,
  // which the SEB page still describes, covered the ciphertext only; SEB for Windows refuses it too.
  if (!(await crypto.subtle.verify('HMAC', hmacKey, tag, blob.slice(0, blob.length - TAG)))) throw bad('seb.password');
  const aesKey = await key(password, encSalt, 'AES-CBC', 'decrypt');
  try {
    return new Uint8Array(await crypto.subtle.decrypt({ name: 'AES-CBC', iv }, aesKey, cipher));
  } catch {
    throw bad('seb.password');
  }
}

/** The two keys of a `pswd` blob and the salts they were derived from (PBKDF2, 10 000 rounds each). */
export interface PasswordKeys {
  encSalt: Uint8Array;
  hmacSalt: Uint8Array;
  aesKey: CryptoKey;
  hmacKey: CryptoKey;
}

export async function passwordKeys(password: string, encSalt: Uint8Array, hmacSalt: Uint8Array): Promise<PasswordKeys> {
  const [aesKey, hmacKey] = await Promise.all([key(password, encSalt, 'AES-CBC', 'encrypt'), key(password, hmacSalt, hmacAlg, 'sign')]);
  return { encSalt, hmacSalt, aesKey, hmacKey };
}

/**
 * Version 2, options 1 (password-based), the HMAC over everything before it: what SEB for Windows writes and
 * RNCryptor (SEB for macOS and iOS) reads. Version 2 had a bug with passwords that are not plain ASCII, so the
 * proctor password is limited to printable ASCII (schemas/seb.ts). [keys] are derived keys with their salts (the
 * proctor password's, fixed per exam and cached, staff.ts); a bare password gets fresh random salts. The IV is always
 * fresh.
 */
export async function encryptPassword(plain: Uint8Array, keys: string | PasswordKeys): Promise<Uint8Array> {
  const k =
    typeof keys === 'string'
      ? await passwordKeys(keys, crypto.getRandomValues(new Uint8Array(8)), crypto.getRandomValues(new Uint8Array(8)))
      : keys;
  const iv = crypto.getRandomValues(new Uint8Array(16));
  const cipher = new Uint8Array(await crypto.subtle.encrypt({ name: 'AES-CBC', iv }, k.aesKey, plain));
  const out = new Uint8Array(HEADER + cipher.length + TAG);
  out.set([0x02, 0x01], 0);
  out.set(k.encSalt, 2);
  out.set(k.hmacSalt, 10);
  out.set(iv, 18);
  out.set(cipher, HEADER);
  out.set(new Uint8Array(await crypto.subtle.sign('HMAC', k.hmacKey, out.slice(0, HEADER + cipher.length))), HEADER + cipher.length);
  return out;
}

/** Reads a `.seb` (or a bare plist) into its settings. */
export async function readSebFile(bytes: Uint8Array, password?: string): Promise<{ settings: PDict; xml: string }> {
  const data = isGzip(bytes) ? await safeGunzip(bytes) : bytes;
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
  const text = dec.decode(xml);
  try {
    return { settings: parsePlist(text), xml: text };
  } catch (e) {
    if (e instanceof PlistError) throw bad('seb.template');
    throw e;
  }
}

/** A downloadable `.seb`: `plnd`, or `pswd` encrypted with [password] (or its derived keys) when there is one. */
export async function writeSebFile(settings: PDict, password: string | PasswordKeys | null = null): Promise<Uint8Array> {
  const plist = await gzip(enc.encode(buildPlist(settings)));
  const inner = password === null ? plist : await encryptPassword(plist, password);
  const payload = new Uint8Array(4 + inner.length);
  payload.set(enc.encode(password === null ? 'plnd' : 'pswd'), 0);
  payload.set(inner, 4);
  return gzip(payload);
}
