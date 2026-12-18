// Shared k6 helpers for UniCou load tests (SDD §17.4). Runs in k6, not Node.
import http from 'k6/http';
import { check, fail } from 'k6';

// A load test fires hundreds of real requests (and sign-ins) at whatever BASE_URL points to. Refuse to start unless the
// operator says so on purpose, so a stray `k6 run` never hits production.
if (__ENV.CONFIRM_LOADTEST !== 'yes') {
  throw new Error(`Refusing to run: this sends real load to ${__ENV.BASE_URL}. Re-run with --env CONFIRM_LOADTEST=yes to confirm.`);
}

export const BASE = `${__ENV.BASE_URL}/api/v1`;
// Logins need Turnstile. For the pre-launch run, temporarily set Cloudflare's always-pass test secret
// (`npx wrangler secret put TURNSTILE_SECRET` → 1x0000000000000000000000000000000AA), then any token string is
// accepted; put the real secret back afterwards. Locally .dev.vars already uses the test secret.
const TURNSTILE = __ENV.TURNSTILE_TOKEN || 'XXXX.DUMMY.TOKEN.XXXX';

export function uuid() {
  // RFC 4122 v4 from Math.random — good enough for idempotency keys in a load test.
  return 'xxxxxxxx-xxxx-4xxx-yxxx-xxxxxxxxxxxx'.replace(/[xy]/g, (c) => {
    const r = (Math.random() * 16) | 0;
    return (c === 'x' ? r : (r & 0x3) | 0x8).toString(16);
  });
}

export function login(email, password) {
  const res = http.post(`${BASE}/auth/login`, JSON.stringify({ email, password, client: 'native', turnstile_token: TURNSTILE }), {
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
