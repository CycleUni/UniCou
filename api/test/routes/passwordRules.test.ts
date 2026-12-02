/** Password rules ported from UniBooks (checked on password change; no reset link exists while no e-mail is sent). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { hashPassword } from '../../src/services/accounts/passwords';
import { tooSimilar } from '../../src/services/accounts/passwordRules';
import { call } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';

const PW = 'correct horse battery';

async function fieldOf(res: Response, field = 'new_password') {
  return (await res.json<{ error: { fields?: Record<string, string> } }>()).error.fields?.[field];
}

describe('password rules', () => {
  it('refuses common, numeric and look-alike passwords', async () => {
    const u = await createUser({ email: 'chen.daming@school.edu' });
    const { hash, params } = await hashPassword(PW);
    await env.UNICOU_DB.prepare(`UPDATE users SET password_hash = ?, password_params = ? WHERE id = ?`).bind(hash, params, u.id).run();
    const headers = await bearer(u);
    const change = (new_password: string) =>
      call('POST', '/auth/password/change', { body: { current_password: PW, new_password }, headers, browser: false });
    expect(await fieldOf(await change('password123'))).toBe('auth.validation.passwordTooCommon');
    expect(await fieldOf(await change('2026120112'))).toBe('auth.validation.passwordNumeric');
    expect(await fieldOf(await change('chendaming'))).toBe('auth.validation.passwordTooSimilar');
    expect((await change('violet-harbour-42')).status).toBe(200);
    expect(tooSimilar('a-totally-different-phrase', { email: 'chen@school.edu', displayName: '陳大明' })).toBe(false);
  });
});
