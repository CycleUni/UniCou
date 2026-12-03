/**
 * Sign in with Apple (SDD §22.15): the identity token Apple hands the app (iOS natively, or the web services id),
 * verified like Google's — RS256 against Apple's published keys, issuer, audience (APPLE_CLIENT_IDS: the iOS
 * bundle id and the web services id), expiry. Apple sends the e-mail (possibly a private relay address) on every
 * token but the name only to the app on the first authorisation, so the client may pass it along.
 */
import { verifyRs256IdToken } from './google';

const CERTS_URL = 'https://appleid.apple.com/auth/keys';
const ISSUERS = new Set(['https://appleid.apple.com']);

export interface AppleClaims {
  sub: string;
  email?: string;
  email_verified?: boolean | string;
  is_private_email?: boolean | string;
}

export function appleClientIds(raw: string | undefined): string[] {
  return (raw ?? '')
    .split(',')
    .map((s) => s.trim())
    .filter(Boolean);
}

export async function verifyAppleIdToken(credential: string, clientIds: readonly string[]): Promise<AppleClaims> {
  return verifyRs256IdToken(credential, { certsUrl: CERTS_URL, issuers: ISSUERS, audiences: clientIds });
}

export function appleEmailVerified(c: AppleClaims): boolean {
  const v = c.email_verified;
  return v === true || String(v).toLowerCase() === 'true';
}
