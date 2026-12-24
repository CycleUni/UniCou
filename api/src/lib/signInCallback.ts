/**
 * The one address CycleUni sends people back to after signing in, whichever part of UniCou asked (docs/02-SDD.md §22.39). Whoever starts
 * a sign-in puts its name in front of the random `state`; that is all this needs to pass the answer on. It keeps nothing and checks
 * nothing: the part that asked holds the PKCE verifier and compares the state itself, as before.
 *
 * The App (app/lib/shared/account_center/) and the console (admin/src/lib/accountCenter.ts) repeat the path and their prefix;
 * test/lib/signInCallback.test.ts and admin/test/accountCenter.test.ts hold them to it.
 */
export const SIGN_IN_CALLBACK = '/auth/callback';

/** Where each part takes its answer. Fixed addresses of this site: nothing in a request can name another one. */
const TARGETS = { 'app.': '/login', 'admin.': '/admin/login/', 'mcp.': '/mcp/callback' } as const;

/** What UniAuth answers with (api/src/services/authorize.ts there); anything else is left out. */
const PASSED_ON = ['code', 'error', 'state'];

/** The answer to a request for that address; null = it is for something else. */
export function signInCallback(request: Request): Response | null {
  const url = new URL(request.url);
  if (url.pathname !== SIGN_IN_CALLBACK) return null;
  const headers = new Headers({
    // The address holds a one-time code.
    'Cache-Control': 'no-store',
    'Referrer-Policy': 'no-referrer',
    'X-Content-Type-Options': 'nosniff',
    'X-Robots-Tag': 'noindex, nofollow',
  });
  if (request.method !== 'GET') {
    headers.set('Allow', 'GET');
    return new Response(null, { status: 405, headers });
  }
  const state = url.searchParams.get('state') ?? '';
  const target = Object.entries(TARGETS).find(([prefix]) => state.startsWith(prefix))?.[1];
  const query = new URLSearchParams();
  // Not ours: nobody is waiting for the code, so it goes nowhere and the person can start again.
  if (target) for (const [name, value] of url.searchParams) if (PASSED_ON.includes(name)) query.append(name, value);
  headers.set('Location', target ? `${target}?${query.toString()}` : TARGETS['app.']);
  return new Response(null, { status: 302, headers });
}
