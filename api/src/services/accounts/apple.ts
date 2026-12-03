/**
 * Sign in with Apple (SDD §22.15): the identity token Apple hands the app (iOS natively, or the web services id),
 * verified like Google's — RS256 against Apple's published keys, issuer, audience (APPLE_CLIENT_IDS: the iOS
 * bundle id; APPLE_SERVICES_ID: the web services id), expiry, and the nonce (nonce.ts). Apple sends the e-mail (possibly a private relay address) on every
 * token but the name only to the app on the first authorisation, so the client may pass it along.
 */
import type { Env } from '../../env';
import { verifyRs256IdToken } from './google';

const CERTS_URL = 'https://appleid.apple.com/auth/keys';
const ISSUERS = new Set(['https://appleid.apple.com']);

export interface AppleClaims {
  sub: string;
  email?: string;
  email_verified?: boolean | string;
  is_private_email?: boolean | string;
  nonce?: string;
}

export function appleClientIds(raw: string | undefined): string[] {
  return (raw ?? '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
}

/** Every audience an Apple identity token may carry: APPLE_CLIENT_IDS plus the web services id. Empty = Apple is off. */
export function appleAudiences(env: Pick<Env, 'APPLE_CLIENT_IDS' | 'APPLE_SERVICES_ID'>): string[] {
  return [...new Set([...appleClientIds(env.APPLE_CLIENT_IDS), ...appleClientIds(env.APPLE_SERVICES_ID)])];
}

export async function verifyAppleIdToken(credential: string, clientIds: readonly string[]): Promise<AppleClaims> {
  return verifyRs256IdToken(credential, { certsUrl: CERTS_URL, issuers: ISSUERS, audiences: clientIds });
}

export function appleEmailVerified(c: AppleClaims): boolean {
  const v = c.email_verified;
  return v === true || String(v).toLowerCase() === 'true';
}
