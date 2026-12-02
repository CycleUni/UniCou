/** Friend pass (SDD §22.13): HMAC over "<user id>:<step>", nothing stored. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { issueFriendPass, passStep, verifyFriendPass } from '../../src/lib/friendPass';
import { attendCode } from '../../src/lib/attendCode';

const UID = '0192a5b4-1c2d-7e3f-8a9b-0c1d2e3f4a5b';
const T = 1_790_000_012_345;

describe('friend pass', () => {
  it('issues <uid>.<step>.<32 hex> with the time left in the step', async () => {
    const p = await issueFriendPass(env.SECRET_KEY, UID, T);
    expect(p.token).toMatch(new RegExp(`^${UID}\\.${passStep(T)}\\.[0-9a-f]{32}$`));
    expect(p.step_seconds).toBe(30);
    expect(p.expires_in_ms).toBe((passStep(T) + 1) * 30_000 - T);
  });

  it('accepts the current and neighbouring steps; older ones are expired but say whose they are', async () => {
    const { token } = await issueFriendPass(env.SECRET_KEY, UID, T);
    for (const d of [-30_000, 0, 30_000])
      expect(await verifyFriendPass(env.SECRET_KEY, token, T + d)).toMatchObject({ valid: true, userId: UID });
    expect(await verifyFriendPass(env.SECRET_KEY, token.toUpperCase(), T)).toMatchObject({ valid: true });
    for (const d of [-60_000, 60_000, 86_400_000])
      expect(await verifyFriendPass(env.SECRET_KEY, token, T + d)).toEqual({
        valid: false,
        reason: 'expired',
        userId: UID,
        step: passStep(T),
      });
  });

  it('rejects malformed, forged and tampered passes', async () => {
    const { token } = await issueFriendPass(env.SECRET_KEY, UID, T);
    const [uid, step, sig] = token.split('.') as [string, string, string];
    const other = '0192a5b4-1c2d-7e3f-8a9b-0c1d2e3f4a5c';
    expect(await verifyFriendPass(env.SECRET_KEY, `${other}.${step}.${sig}`, T)).toEqual({ valid: false, reason: 'bad_signature' });
    expect(await verifyFriendPass(env.SECRET_KEY, `${uid}.${Number(step) - 1}.${sig}`, T)).toEqual({
      valid: false,
      reason: 'bad_signature',
    });
    // A stale step is checked for its signature too: a forged old pass is not "expired".
    expect(await verifyFriendPass(env.SECRET_KEY, `${uid}.1.${sig}`, T)).toEqual({ valid: false, reason: 'bad_signature' });
    const other_secret = 'x'.repeat(40);
    expect(await verifyFriendPass(other_secret, token, T)).toEqual({ valid: false, reason: 'bad_signature' });
    for (const bad of ['', 'abc', `${uid}.${step}`, `${uid}.${step}.${sig}0`, `${uid}.x.${sig}`, `${token}.extra`])
      expect(await verifyFriendPass(env.SECRET_KEY, bad, T)).toEqual({ valid: false, reason: 'malformed' });
  });

  it('uses its own key, apart from the attendance code', async () => {
    const { token } = await issueFriendPass(env.SECRET_KEY, UID, T);
    const code = await attendCode(env.SECRET_KEY, UID, passStep(T));
    expect(token).not.toContain(code);
  });
});
