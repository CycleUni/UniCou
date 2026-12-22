import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import type { Env } from '../../src/env';
import { resetAuthBreaker } from '../../src/lib/uniauthCall';
import { checkUniauthSession } from '../../src/services/accounts/uniauthSession';

beforeEach(() => {
  resetAuthBreaker();
  vi.spyOn(console, 'warn').mockImplementation(() => undefined);
  vi.spyOn(console, 'error').mockImplementation(() => undefined);
});
afterEach(() => vi.restoreAllMocks());

const ok = { ok: true, data: { status: 'ok', tokenVersion: 3, consentsOutdated: false } } as const;
/** Past the 6h grace: the first refresh after opening the app is one-shot without the retry. */
const staleStamp = { authTokenVersion: 3, authCheckedAt: Date.now() - 7 * 3_600_000 };
const envWith = (checkSession: unknown) => ({ UNICOU_AUTH: { checkSession } }) as unknown as Env;

describe('checkUniauthSession retry', () => {
  it('a transient failure then an answer lets the refresh through, even past the grace period', async () => {
    const checkSession = vi.fn().mockRejectedValueOnce(new Error('net')).mockResolvedValue(ok);
    const verdict = await checkUniauthSession(envWith(checkSession), 'u1', staleStamp, staleStamp.authCheckedAt);
    expect(checkSession).toHaveBeenCalledTimes(2);
    expect(verdict.kind).toBe('ok');
  });

  it('unreachable twice past the grace period is stale, classified uniauth_stale', async () => {
    const checkSession = vi.fn().mockRejectedValue(new Error('net'));
    const verdict = await checkUniauthSession(envWith(checkSession), 'u1', staleStamp, staleStamp.authCheckedAt);
    expect(checkSession).toHaveBeenCalledTimes(2);
    expect(verdict).toEqual({ kind: 'stale', reason: 'uniauth_stale' });
  });

  it('a definite refusal is not retried and gets no grace, classified uniauth_refused', async () => {
    const checkSession = vi.fn().mockResolvedValue({ ok: false, code: 'common.errForbidden' });
    const fresh = { authTokenVersion: 3, authCheckedAt: Date.now() };
    const verdict = await checkUniauthSession(envWith(checkSession), 'u1', fresh, fresh.authCheckedAt);
    expect(checkSession).toHaveBeenCalledTimes(1);
    expect(verdict).toEqual({ kind: 'stale', reason: 'uniauth_refused' });
  });
});
