import { d1 } from '../pg';
/** Provider sign-in only merges by e-mail when the address is verified on both sides (school SSO pre-hijack). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { resolveProviderAccount } from '../../src/services/accounts/auth';
import { createSchool, createUser } from '../helpers/fixtures';

const row = (email: string) =>
  d1
    .prepare(`SELECT id, email_verified_at IS NOT NULL AS verified FROM users WHERE email = ?`)
    .bind(email)
    .first<{ id: string; verified: number }>();

describe('school sign-in with an address outside the school domains', () => {
  it('creates an account whose address is not verified, and a later Google sign-in does not merge into it', async () => {
    const school = await createSchool();
    const email = `victim-${crypto.randomUUID().slice(0, 8)}@gmail.com`;
    const planted = await resolveProviderAccount(
      env,
      {
        provider: 'school',
        subject: `${school}:attacker`,
        email,
        displayName: 'Attacker',
        linkByEmail: false,
        school: { schoolId: school, teacher: false, studentNo: null },
      },
      true,
    );
    expect(planted.created).toBe(true);
    expect(await row(email)).toMatchObject({ verified: 0 });

    // The real owner of the mailbox signs in with Google: refused, not signed into the attacker's account.
    const err = await resolveProviderAccount(env, { provider: 'google', subject: 'g-victim', email, displayName: 'Victim' }, true).catch(
      (e: unknown) => e,
    );
    expect(err).toMatchObject({ code: 'auth.errGoogleAccountMismatch' });
    expect(
      await d1.prepare(`SELECT COUNT(*) AS n FROM user_identities WHERE provider = 'google' AND user_id = ?`).bind(planted.user.id).first(),
    ).toEqual({ n: 0 });
  });

  it('an address inside the school domains is verified', async () => {
    const school = await createSchool();
    const email = `s-${crypto.randomUUID().slice(0, 8)}@example.edu`;
    await resolveProviderAccount(
      env,
      {
        provider: 'school',
        subject: `${school}:ok`,
        email,
        displayName: 'Ok',
        linkByEmail: true,
        school: { schoolId: school, teacher: false, studentNo: null },
      },
      true,
    );
    expect(await row(email)).toMatchObject({ verified: 1 });
  });

  it('a verified account still merges with a Google sign-in, and a pending invitation is still claimed', async () => {
    const u = await createUser({ email: `v-${crypto.randomUUID().slice(0, 8)}@gmail.com` });
    const merged = await resolveProviderAccount(env, { provider: 'google', subject: 'g-ok', email: u.email, displayName: 'V' }, true);
    expect(merged.user.id).toBe(u.id);
    const invited = await createUser({ email: `i-${crypto.randomUUID().slice(0, 8)}@gmail.com`, activated: false });
    const claimed = await resolveProviderAccount(
      env,
      { provider: 'google', subject: 'g-inv', email: invited.email, displayName: 'I' },
      true,
    );
    expect(claimed.user.id).toBe(invited.id);
  });
});
