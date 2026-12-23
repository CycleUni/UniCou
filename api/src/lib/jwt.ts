/**
 * HS256 JWTs with per-type keys (SDD §6.3): key = HKDF(SECRET_KEY, info "unicou/v1/jwt/<type>").
 * A token of one type can never verify as another type (different key AND token_type claim check),
 * and UniBooks tokens (info "unibooks/jwt/*") never verify here even under the same SECRET_KEY.
 */
import { derivedHmacKey, fromBase64Url, hmacSign, requireSecret, timingSafeEqual, toBase64Url } from './crypto';
import { uuidv7 } from './ids';
import { nowSeconds } from './time';

export const TOKEN_TYPES = ['access', 'refresh', 'ws', 'upload', 'download', 'merge', 'rebind', 'mcp', 'mcp_identity'] as const;
export type TokenType = (typeof TOKEN_TYPES)[number];

export const jwtInfo = (type: TokenType): string => `unicou/v1/jwt/${type}`;

export interface BaseClaims {
  sub: string;
  token_type: TokenType;
  jti: string;
  iat: number;
  exp: number;
}

export type Claims<Extra extends object = object> = BaseClaims & Extra;

export class JwtError extends Error {
  constructor(readonly reason: 'malformed' | 'signature' | 'type' | 'expired') {
    super(`jwt ${reason}`);
    this.name = 'JwtError';
  }
}

const HEADER = toBase64Url(new TextEncoder().encode(JSON.stringify({ alg: 'HS256', typ: 'JWT' })));

export interface SignOptions {
  /** Lifetime in seconds (ignored when `exp` is given). */
  ttlSeconds?: number;
  /** Explicit claims for deterministic re-signing (refresh grace replay). */
  iat?: number;
  exp?: number;
  jti?: string;
}

export async function signJwt(
  secret: string | undefined,
  type: TokenType,
  sub: string,
  extra: object,
  opts: SignOptions = {},
): Promise<string> {
  const key = await derivedHmacKey(requireSecret(secret), jwtInfo(type));
  const iat = opts.iat ?? nowSeconds();
  const exp = opts.exp ?? iat + (opts.ttlSeconds ?? 0);
  const claims = { ...extra, sub, token_type: type, jti: opts.jti ?? uuidv7(), iat, exp };
  const payload = toBase64Url(new TextEncoder().encode(JSON.stringify(claims)));
  const sig = toBase64Url(await hmacSign(key, `${HEADER}.${payload}`));
  return `${HEADER}.${payload}.${sig}`;
}

export async function verifyJwt<E extends object = object>(
  secret: string | undefined,
  type: TokenType,
  token: string,
  at: number = nowSeconds(),
): Promise<Claims<E>> {
  const key = await derivedHmacKey(requireSecret(secret), jwtInfo(type));
  const parts = token.split('.');
  if (parts.length !== 3 || token.length > 4096) throw new JwtError('malformed');
  const [h, p, s] = parts as [string, string, string];
  if (h !== HEADER) throw new JwtError('malformed'); // pins alg=HS256, rejects alg=none / RS* confusion
  let sig: Uint8Array;
  try {
    sig = fromBase64Url(s);
  } catch {
    throw new JwtError('malformed');
  }
  if (!timingSafeEqual(sig, await hmacSign(key, `${h}.${p}`))) throw new JwtError('signature');
  let claims: Claims<E>;
  try {
    claims = JSON.parse(new TextDecoder().decode(fromBase64Url(p))) as Claims<E>;
  } catch {
    throw new JwtError('malformed');
  }
  if (typeof claims.sub !== 'string' || typeof claims.exp !== 'number' || typeof claims.iat !== 'number') throw new JwtError('malformed');
  if (claims.token_type !== type) throw new JwtError('type');
  if (claims.exp <= at) throw new JwtError('expired');
  return claims;
}

/**
 * Signature, header and type checks only, expiry ignored. For rate-limit keys (apiThrottle, /auth/refresh): an
 * expired token still proves which user / family minted it, it just must not authorise anything. Never use this to
 * authenticate a request.
 */
export function verifyJwtSignature<E extends object = object>(
  secret: string | undefined,
  type: TokenType,
  token: string,
): Promise<Claims<E>> {
  return verifyJwt<E>(secret, type, token, Number.NEGATIVE_INFINITY);
}
