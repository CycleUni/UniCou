/**
 * Google ID-token verification (ported from UniBooks server/src/services/accounts/google.ts): RS256 signature against
 * Google's published keys, issuer, audience (our GOOGLE_CLIENT_ID) and expiry, with 5 s of clock-skew leeway. Done
 * with WebCrypto directly: this is Google's token, not one of ours, so it does not go through lib/jwt.
 */
import { fetchWithTimeout } from '../../lib/http';

const CERTS_URL = 'https://www.googleapis.com/oauth2/v3/certs';
const ISSUERS = new Set(['accounts.google.com', 'https://accounts.google.com']);
const LEEWAY_SECONDS = 5;
/** A sign-in waits at most this long for Google's keys; then it is answered 503. */
const CERTS_TIMEOUT_MS = 5000;

export interface GoogleClaims {
  iss: string;
  aud: string | string[];
  sub: string;
  email?: string;
  email_verified?: boolean | string;
  name?: string;
  given_name?: string;
  family_name?: string;
  picture?: string;
  exp: number;
  iat?: number;
  hd?: string;
  nonce?: string;
}

/** The credential is not a valid Google ID token for this app (401). */
export class GoogleTokenInvalid extends Error {}
/** Google's keys could not be fetched: our outage, not a bad credential (503). */
export class GoogleUnavailable extends Error {}

interface Jwks {
  keys: (JsonWebKey & { kid?: string })[];
}

const keyCache = new Map<string, { at: number; maxAge: number; jwks: Jwks }>();

/** Test hook: forget cached keys. */
export function _resetGoogleKeyCache(): void {
  keyCache.clear();
}

async function fetchJwks(url: string): Promise<Jwks> {
  const cached = keyCache.get(url);
  if (cached && Date.now() - cached.at < cached.maxAge) return cached.jwks;
  let res: Response;
  try {
    res = await fetchWithTimeout(url, {}, CERTS_TIMEOUT_MS);
  } catch (e) {
    throw new GoogleUnavailable(String(e));
  }
  if (!res.ok) throw new GoogleUnavailable(`certs HTTP ${res.status}`);
  let jwks: Jwks;
  try {
    jwks = await res.json<Jwks>();
  } catch (e) {
    throw new GoogleUnavailable(String(e));
  }
  if (!Array.isArray(jwks.keys)) throw new GoogleUnavailable('certs: no keys');
  const maxAge = Number(/max-age=(\d+)/.exec(res.headers.get('Cache-Control') ?? '')?.[1] ?? 3600) * 1000;
  keyCache.set(url, { at: Date.now(), maxAge, jwks });
  return jwks;
}

function b64urlDecode(part: string): Uint8Array<ArrayBuffer> {
  const b64 = part
    .replace(/-/g, '+')
    .replace(/_/g, '/')
    .padEnd(Math.ceil(part.length / 4) * 4, '=');
  const bin = atob(b64);
  const out = new Uint8Array(bin.length);
  for (let i = 0; i < bin.length; i++) out[i] = bin.charCodeAt(i);
  return out;
}

function decodeJson(part: string): Record<string, unknown> {
  const v: unknown = JSON.parse(new TextDecoder().decode(b64urlDecode(part)));
  if (v === null || typeof v !== 'object' || Array.isArray(v)) throw new Error('not an object');
  return v as Record<string, unknown>;
}

export async function verifyGoogleIdToken(credential: string, clientId: string): Promise<GoogleClaims> {
  return (await verifyRs256IdToken(credential, {
    certsUrl: CERTS_URL,
    issuers: ISSUERS,
    audiences: [clientId],
  })) as unknown as GoogleClaims;
}

/**
 * An OpenID Connect ID token signed with RS256 by a provider's published keys (Google, Apple): signature, issuer,
 * one of [audiences], expiry and subject. Throws GoogleTokenInvalid / GoogleUnavailable (also used for Apple).
 */
export async function verifyRs256IdToken(
  credential: string,
  opts: { certsUrl: string; issuers: ReadonlySet<string>; audiences: readonly string[] },
): Promise<Record<string, unknown> & { sub: string }> {
  const parts = credential.split('.');
  if (parts.length !== 3) throw new GoogleTokenInvalid('not a JWT');
  const [h, p, s] = parts as [string, string, string];
  let header: Record<string, unknown>;
  let payload: Record<string, unknown>;
  let signature: Uint8Array<ArrayBuffer>;
  try {
    header = decodeJson(h);
    payload = decodeJson(p);
    signature = b64urlDecode(s);
  } catch {
    throw new GoogleTokenInvalid('malformed');
  }
  if (header.alg !== 'RS256' || typeof header.kid !== 'string') throw new GoogleTokenInvalid('bad header');

  const jwks = await fetchJwks(opts.certsUrl);
  const jwk = jwks.keys.find((k) => k.kid === header.kid);
  if (!jwk) throw new GoogleTokenInvalid('unknown kid');

  let ok: boolean;
  try {
    const key = await crypto.subtle.importKey(
      'jwk',
      { kty: jwk.kty, n: jwk.n, e: jwk.e, alg: 'RS256', ext: true },
      { name: 'RSASSA-PKCS1-v1_5', hash: 'SHA-256' },
      false,
      ['verify'],
    );
    ok = await crypto.subtle.verify('RSASSA-PKCS1-v1_5', key, signature, new TextEncoder().encode(`${h}.${p}`));
  } catch {
    ok = false;
  }
  if (!ok) throw new GoogleTokenInvalid('bad signature');

  const now = Math.floor(Date.now() / 1000);
  if (typeof payload.iss !== 'string' || !opts.issuers.has(payload.iss)) throw new GoogleTokenInvalid('bad issuer');
  const aud = payload.aud;
  const audOk = opts.audiences.some((a) => a !== '' && (aud === a || (Array.isArray(aud) && aud.includes(a))));
  if (!audOk) throw new GoogleTokenInvalid('bad audience');
  if (typeof payload.exp !== 'number' || payload.exp + LEEWAY_SECONDS < now) throw new GoogleTokenInvalid('expired');
  if (typeof payload.iat === 'number' && payload.iat - LEEWAY_SECONDS > now) throw new GoogleTokenInvalid('issued in the future');
  if (typeof payload.sub !== 'string' || !payload.sub) throw new GoogleTokenInvalid('no subject');
  return payload as Record<string, unknown> & { sub: string };
}

/** Google's `email_verified` may arrive as a boolean or as the string "true". */
export function googleEmailVerified(claims: GoogleClaims): boolean {
  const v = claims.email_verified;
  return v === true || String(v).toLowerCase() === 'true';
}
