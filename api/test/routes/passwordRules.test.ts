/** Password rules ported from UniBooks, and links that survive a refused password. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { issueOneTimeToken } from '../../src/services/accounts/oneTimeTokens';
import { tooSimilar } from '../../src/services/accounts/passwordRules';
import { call } from '../helpers/app';
import { createUser } from '../helpers/fixtures';

async function fieldOf(res: Response, field = 'password') {
  return (await res.json<{ error: { fields?: Record<string, string> } }>()).error.fields?.[field];
}

describe('password rules', () => {
  it('refuses common, numeric and look-alike passwords', async () => {
    const u = await createUser({ email: 'chen.daming@school.edu' });
    const reset = async (password: string) =>
      call('POST', '/auth/password/reset', {
        body: { token: await issueOneTimeToken(env, u.id, 'reset_password', 60_000), password },
        browser: false,
      });
    expect(await fieldOf(await reset('password123'))).toBe('auth.validation.passwordTooCommon');
    expect(await fieldOf(await reset('2026120112'))).toBe('auth.validation.passwordNumeric');
    expect(await fieldOf(await reset('chendaming'))).toBe('auth.validation.passwordTooSimilar');
    expect((await reset('violet-harbour-42')).status).toBe(204);
    expect(tooSimilar('a-totally-different-phrase', { email: 'chen@school.edu', displayName: '陳大明' })).toBe(false);
  });

  it('a refused password leaves the reset link usable', async () => {
    const u = await createUser({ email: 'lin.xiaomei@school.edu' });
    const token = await issueOneTimeToken(env, u.id, 'reset_password', 60_000);
    const body = (password: string) => ({ body: { token, password }, browser: false });
    expect((await call('POST', '/auth/password/reset', body('linxiaomei'))).status).toBe(400);
    expect((await call('POST', '/auth/password/reset', body('violet-harbour-42'))).status).toBe(204);
    // Now spent.
    expect((await call('POST', '/auth/password/reset', body('another-good-phrase-7'))).status).toBe(400);
  });
});
