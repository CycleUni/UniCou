import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { finishAccountCenterSignIn, goToAccountCenter } from '../src/lib/accountCenter';
import { loginUrl } from '../src/lib/api';

describe('signing in at CycleUni', () => {
  const assign = vi.fn();
  const fetched = vi.fn(() => Promise.resolve(Response.json({ user: { id: 'u1' } })));

  beforeEach(() => {
    sessionStorage.clear();
    vi.stubGlobal('location', { origin: 'https://unicou.app', pathname: '/admin/login/', assign });
    vi.stubGlobal('fetch', fetched);
  });
  afterEach(() => {
    vi.unstubAllGlobals();
    vi.clearAllMocks();
  });

  const leave = async () => {
    await goToAccountCenter('https://cycleuni.com/account/', '/admin/users/');
    return new URL(String(assign.mock.calls[0]?.[0])).searchParams;
  };

  it('comes back by the address all of UniCou shares, and redeems the code with the same one', async () => {
    const sent = await leave();
    expect(sent.get('redirect_uri')).toBe('https://unicou.app/auth/callback');
    expect(sent.get('state')).toMatch(/^admin\.[\w-]{43}$/);

    const done = await finishAccountCenterSignIn(new URLSearchParams({ code: 'one-time', state: sent.get('state') ?? '' }));
    expect(done).toMatchObject({ user: { id: 'u1' }, next: '/admin/users/' });
    const [, init] = fetched.mock.calls[0] as unknown as [string, RequestInit];
    expect(JSON.parse(String(init.body))).toMatchObject({ code: 'one-time', redirect_uri: 'https://unicou.app/auth/callback' });
  });

  it('still redeems for a page that left before that address existed, with the address it left with', async () => {
    sessionStorage.setItem('uc-admin-pkce', JSON.stringify({ verifier: 'v', state: 'r4ndom', next: null }));
    await finishAccountCenterSignIn(new URLSearchParams({ code: 'one-time', state: 'r4ndom' }));
    const [, init] = fetched.mock.calls[0] as unknown as [string, RequestInit];
    expect(JSON.parse(String(init.body))).toMatchObject({ redirect_uri: `https://unicou.app${loginUrl()}` });
  });

  it('exchanges nothing for a state this tab did not send', async () => {
    await leave();
    expect(await finishAccountCenterSignIn(new URLSearchParams({ code: 'one-time', state: 'admin.other' }))).toBeNull();
    expect(fetched).not.toHaveBeenCalled();
  });
});
