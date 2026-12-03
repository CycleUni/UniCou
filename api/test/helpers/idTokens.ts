/** RS256 ID tokens for Google / Apple tests, signed by a key served at the provider's certs URL. */
import { sha256Hex } from '../../src/lib/crypto';
import { _resetGoogleKeyCache } from '../../src/services/accounts/google';
import { mockOutbound } from './outbound';

const KID = 'test-kid-1';
let keys: CryptoKeyPair | null = null;

async function keyPair(): Promise<CryptoKeyPair> {
  keys ??= (await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  )) as CryptoKeyPair;
  return keys;
}

export const GOOGLE_CERTS = 'https://www.googleapis.com/oauth2/v3/certs';
export const APPLE_CERTS = 'https://appleid.apple.com/auth/keys';

/** The JWKS document holding the public half of the key [signIdToken] signs with. */
export async function testJwks(): Promise<{ keys: JsonWebKey[] }> {
  const jwk = (await crypto.subtle.exportKey('jwk', (await keyPair()).publicKey)) as JsonWebKey;
  return { keys: [{ ...jwk, kid: KID, alg: 'RS256', use: 'sig' } as JsonWebKey] };
}

/** Serves the test key at both providers' certs URLs; returns the restore function. */
export async function serveProviderKeys(): Promise<() => void> {
  const jwks = await testJwks();
  const body = () => Response.json(jwks);
  const m = mockOutbound({ [GOOGLE_CERTS]: body, [APPLE_CERTS]: body });
  return () => {
    m.restore();
    _resetGoogleKeyCache();
  };
}

const b64url = (s: string) => btoa(s).replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, '');
const utf8 = (o: unknown) => new TextEncoder().encode(JSON.stringify(o)).reduce((s, b) => s + String.fromCharCode(b), '');

export async function signIdToken(claims: Record<string, unknown>): Promise<string> {
  const now = Math.floor(Date.now() / 1000);
  const h = b64url(utf8({ alg: 'RS256', kid: KID, typ: 'JWT' }));
  const p = b64url(utf8({ iat: now, exp: now + 3600, ...claims }));
  const sig = new Uint8Array(
    await crypto.subtle.sign('RSASSA-PKCS1-v1_5', (await keyPair()).privateKey, new TextEncoder().encode(`${h}.${p}`)),
  );
  return `${h}.${p}.${b64url(String.fromCharCode(...sig))}`;
}

export const GOOGLE_CLIENT = 'test-client.apps.googleusercontent.com';

export const googleToken = (sub: string, email: string) =>
  signIdToken({ iss: 'https://accounts.google.com', aud: GOOGLE_CLIENT, sub, email, email_verified: true, name: '測試' });

/** The raw nonce Apple tokens from [appleToken] are bound to (send it as `nonce`). */
export const APPLE_NONCE = 'test-nonce-0123456789abcdefghijklmnopqrstuv';

export const appleToken = async (sub: string, email: string, opts: { nonce?: string | null; aud?: string } = {}) =>
  signIdToken({
    iss: 'https://appleid.apple.com',
    aud: opts.aud ?? 'com.cycleuni.unicou',
    sub,
    email,
    email_verified: 'true',
    ...(opts.nonce === null ? {} : { nonce: await sha256Hex(opts.nonce ?? APPLE_NONCE) }),
  });
