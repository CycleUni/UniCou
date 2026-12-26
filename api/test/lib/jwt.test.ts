import { describe, expect, it } from 'vitest';
import { derivedHmacKey, hmacSign, toBase64Url } from '../../src/lib/crypto';
import { AppError } from '../../src/lib/errors';
import { jwtInfo, signJwt, TOKEN_TYPES, verifyJwt } from '../../src/lib/jwt';
import { withOtherSignature } from '../helpers/forge';

const SECRET = 'jwt-test-secret-0123456789abcdef-0123456789';

describe('HKDF-typed JWT (SDD §6.3)', () => {
  it('uses unicou/v1/jwt/<type> info strings', () => {
    expect(TOKEN_TYPES.map(jwtInfo)).toEqual([
      'unicou/v1/jwt/access',
      'unicou/v1/jwt/refresh',
      'unicou/v1/jwt/ws',
      'unicou/v1/jwt/upload',
      'unicou/v1/jwt/download',
      'unicou/v1/jwt/merge',
      'unicou/v1/jwt/rebind',
      'unicou/v1/jwt/mcp',
      'unicou/v1/jwt/mcp_identity',
    ]);
  });

  it('round-trips claims with sub, token_type, jti, iat, exp', async () => {
    const t = await signJwt(SECRET, 'access', 'user-1', { fam: 'f', tv: 0, auth_time: 1 }, { ttlSeconds: 60 });
    const c = await verifyJwt<{ fam: string }>(SECRET, 'access', t);
    expect(c).toMatchObject({ sub: 'user-1', token_type: 'access', fam: 'f' });
    expect(c.exp - c.iat).toBe(60);
    expect(typeof c.jti).toBe('string');
  });

  it('a token of one type never verifies as another type', async () => {
    const refresh = await signJwt(SECRET, 'refresh', 'u', {}, { ttlSeconds: 60 });
    await expect(verifyJwt(SECRET, 'access', refresh)).rejects.toMatchObject({ reason: 'signature' });
  });

  it('rejects a forged token_type even when signed with the right key (claim check)', async () => {
    const key = await derivedHmacKey(SECRET, jwtInfo('access'));
    const header = toBase64Url(new TextEncoder().encode(JSON.stringify({ alg: 'HS256', typ: 'JWT' })));
    const payload = toBase64Url(
      new TextEncoder().encode(JSON.stringify({ sub: 'u', token_type: 'refresh', jti: 'x', iat: 1, exp: 9_999_999_999 })),
    );
    const sig = toBase64Url(await hmacSign(key, `${header}.${payload}`));
    await expect(verifyJwt(SECRET, 'access', `${header}.${payload}.${sig}`)).rejects.toMatchObject({ reason: 'type' });
  });

  it('rejects UniBooks-style keys (different HKDF info) under the same secret', async () => {
    const key = await derivedHmacKey(SECRET, 'unibooks/jwt/access');
    const header = toBase64Url(new TextEncoder().encode(JSON.stringify({ alg: 'HS256', typ: 'JWT' })));
    const payload = toBase64Url(
      new TextEncoder().encode(JSON.stringify({ sub: 'u', token_type: 'access', jti: 'x', iat: 1, exp: 9_999_999_999 })),
    );
    const sig = toBase64Url(await hmacSign(key, `${header}.${payload}`));
    await expect(verifyJwt(SECRET, 'access', `${header}.${payload}.${sig}`)).rejects.toMatchObject({ reason: 'signature' });
  });

  it('rejects alg=none, tampering, expiry and garbage', async () => {
    const t = await signJwt(SECRET, 'access', 'u', {}, { ttlSeconds: 60 });
    const [, p] = t.split('.');
    const none = toBase64Url(new TextEncoder().encode(JSON.stringify({ alg: 'none', typ: 'JWT' })));
    await expect(verifyJwt(SECRET, 'access', `${none}.${p ?? ''}.`)).rejects.toMatchObject({ reason: 'malformed' });
    await expect(verifyJwt(SECRET, 'access', withOtherSignature(t))).rejects.toMatchObject({ reason: 'signature' });
    await expect(verifyJwt(SECRET, 'access', t, Math.floor(Date.now() / 1000) + 61)).rejects.toMatchObject({ reason: 'expired' });
    await expect(verifyJwt(SECRET, 'access', 'a.b')).rejects.toMatchObject({ reason: 'malformed' });
  });

  it('is deterministic given identical claims (refresh grace replay)', async () => {
    const opts = { jti: 'fixed', iat: 100, exp: 9_999_999_999 };
    expect(await signJwt(SECRET, 'refresh', 'u', { fam: 'f' }, opts)).toBe(await signJwt(SECRET, 'refresh', 'u', { fam: 'f' }, opts));
  });

  it('fails closed with a short or missing SECRET_KEY', async () => {
    await expect(signJwt('short', 'access', 'u', {})).rejects.toBeInstanceOf(AppError);
    await expect(verifyJwt(undefined, 'access', 'x.y.z')).rejects.toMatchObject({ code: 'common.errUnavailable' });
  });
});
