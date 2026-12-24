// Shared k6 helpers for UniCou load tests (SDD §17.4). Runs in k6, not Node.
import http from 'k6/http';
import { check, fail } from 'k6';

// A load test fires hundreds of real requests (and sign-ins) at whatever BASE_URL points to. Refuse to start unless the
// operator says so on purpose, so a stray `k6 run` never hits production.
if (__ENV.CONFIRM_LOADTEST !== 'yes') {
  throw new Error(`Refusing to run: this sends real load to ${__ENV.BASE_URL}. Re-run with --env CONFIRM_LOADTEST=yes to confirm.`);
}

export const BASE = `${__ENV.BASE_URL}/api/v1`;
// The scripts sign in with a password, which only a Worker with local accounts takes (AUTH_BACKEND=local and ENVIRONMENT
// not "production", as in .dev.vars.example). Production answers 404 to POST /auth/login.

export function uuid() {
  // RFC 4122 v4 from Math.random — good enough for idempotency keys in a load test.
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    return (c === 'x' ? r : (r & 0x3) | 0x8).toString(16);
  });
}

export function login(email, password) {
  const res = http.post(`${BASE}/auth/login`, JSON.stringify({ email, password, client: 'native' }), {
    headers: { 'Content-Type': 'application/json' },
    tags: { name: 'login' },
  });
  if (!check(res, { 'login 200': (r) => r.status === 200 })) fail(`login failed for ${email}: ${res.status} ${res.body}`);
  return res.json('access_token');
}

export function api(method, path, token, body, extraHeaders = {}, name = path) {
  const headers = { Authorization: `Bearer ${token}`, ...extraHeaders };
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  return http.request(method, `${BASE}${path}`, body === undefined ? null : JSON.stringify(body), { headers, tags: { name } });
}
