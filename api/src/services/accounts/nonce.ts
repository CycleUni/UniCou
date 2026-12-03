/**
 * OpenID Connect nonce binding for Google / Apple ID tokens (SDD §22.15, gap review §5).
 *
 * The client makes a random nonce for each sign-in, hands its SHA-256 (hex) to the provider, which signs it into the
 * ID token's `nonce` claim, and sends the raw value to us with the token. A token lifted from a log, a crash report
 * or another app's flow is useless without the raw nonce, which only the client that started the flow has.
 *  - Apple: always required (every client that signs in with Apple sends one).
 *  - Google: a token minted with a nonce needs its raw value. Tokens without one stay accepted (app versions from
 *    before nonces), whatever the client sent: refusing them would add nothing, since leaving the raw nonce out
 *    would get them through anyway.
 */
import { sha256Hex, timingSafeEqual } from '../../lib/crypto';

/** Whether the token's `nonce` claim is the SHA-256 (hex) of [raw]; a token without a claim passes unless [required]. */
export async function nonceBound(claim: unknown, raw: string | undefined, required: boolean): Promise<boolean> {
  if (claim === undefined) return !required;
  if (typeof claim !== 'string' || raw === undefined) return false;
  const enc = new TextEncoder();
  return timingSafeEqual(enc.encode(claim.toLowerCase()), enc.encode(await sha256Hex(raw)));
}
