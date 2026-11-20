// Shared k6 helpers for UniCou load tests (SDD §17.4). Runs in k6, not Node.
import http from 'k6/http';
import { check, fail } from 'k6';

export const BASE = `${__ENV.BASE_URL}/api/v1`;
// Staging uses Cloudflare's always-pass Turnstile test keys; any token string is accepted.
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
