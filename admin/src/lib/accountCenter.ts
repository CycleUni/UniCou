/**
 * Shared CycleUni accounts (API with AUTH_BACKEND=uniauth, SDD §22.39): signing in on CycleUni's own page, which is
 * where a passkey, Google, Apple or a school signs in. Authorization code + PKCE; the account centre sends the browser back to
 * /auth/callback, the one address of UniCou registered there. The Worker passes the answer on to the part whose name is in front of the
 * `state` (api/src/lib/signInCallback.ts), here /admin/login/, and the code is exchanged at POST /auth/uniauth/exchange.
 */
import { api, API_BASE, loginUrl, type Me } from './api';
import { beforeSignInElsewhere, signIn } from './signOut';

const KEY = 'uc-admin-pkce';

/** The account centre's address, or '' when this deployment keeps its own accounts. */
export async function accountCenterUrl(): Promise<string> {
  const res = await fetch(`${API_BASE}/config`);
  const { account_center_url: url = '' } = (await res.json()) as { account_center_url?: string };
  return url.startsWith('https://') || url.startsWith('http://localhost') ? url.replace(/\/*$/, '/') : '';
}

const base64url = (bytes: Uint8Array): string =>
  btoa(String.fromCharCode(...bytes))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replace(/=+$/, '');
const random = (): string => base64url(crypto.getRandomValues(new Uint8Array(32)));
const STATE_PREFIX = 'admin.';
const redirectUri = (): string => `${location.origin}/auth/callback`;

/** Leave for CycleUni; [next] is the console page to open afterwards. Throws while a sign-out is owed and cannot be sent. */
export async function goToAccountCenter(center: string, next: string | null): Promise<void> {
  await beforeSignInElsewhere();
  const verifier = random();
  const state = STATE_PREFIX + random();
  sessionStorage.setItem(KEY, JSON.stringify({ verifier, state, next }));
  const challenge = base64url(new Uint8Array(await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))));
  const query = new URLSearchParams({
    client_id: 'unicou',
    redirect_uri: redirectUri(),
    state,
    code_challenge: challenge,
    code_challenge_method: 'S256',
    // Ask for a fresh sign-in: an old session there may be past the console's 12 hours.
    prompt: 'login',
  });
  location.assign(`${center}authorize?${query.toString()}`);
}

/**
 * Back from CycleUni with `?code&state`: sign in. Null when this page load is not that return, or the state is not the
 * one this tab sent (then nothing is exchanged). Refused while a sign-out is owed and cannot be sent: the code and what this
 * tab kept for it are then left alone, so loading the page again tries once more for as long as the code lives.
 */
export async function finishAccountCenterSignIn(params: URLSearchParams): Promise<{ user: Me; next: string | null } | null> {
  const code = params.get('code');
  const saved = sessionStorage.getItem(KEY);
  if (!code || saved === null) return null;
  const spend = () => {
    sessionStorage.removeItem(KEY);
    history.replaceState(null, '', location.pathname);
  };
  const { verifier, state, next } = JSON.parse(saved) as { verifier: string; state: string; next: string | null };
  if (params.get('state') !== state) {
    spend();
    return null;
  }
  // A login page loaded before /auth/callback existed left with its own address. Can go when UniAuth drops that one (docs/backlog.md).
  const redirect = state.startsWith(STATE_PREFIX) ? redirectUri() : new URL(loginUrl(), location.origin).href;
  const { user } = await signIn(() => {
    spend();
    return api<{ user: Me }>('POST', '/auth/uniauth/exchange', {
      code,
      code_verifier: verifier,
      redirect_uri: redirect,
      client: 'web',
      device_label: 'admin-console',
    });
  });
  return { user, next };
}
