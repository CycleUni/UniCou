// 300 students of one classroom log in within a few seconds — all from ONE client IP, like a campus NAT
// (SDD §9.2, §10.9). Guards against per-IP limits that would lock a whole lecture hall out.
//   k6 run loadtest/login-300.js --env BASE_URL=http://localhost:8787 --env SEED=./seed.json
// Pass criteria: zero 429 and zero failures; login p95 < 2 s (PBKDF2 dominates), p99 < 4 s.
// Run it WITHOUT disabling rate limits (do not set ENVIRONMENT=test), otherwise it proves nothing.
import { check } from 'k6';
import { SharedArray } from 'k6/data';
import { Counter } from 'k6/metrics';
import http from 'k6/http';
import { BASE } from './lib.js';

const seed = JSON.parse(open(__ENV.SEED || './seed.json'));
const students = new SharedArray('students', () => seed.students.slice(0, 300));
const throttled = new Counter('login_429');
const TURNSTILE = __ENV.TURNSTILE_TOKEN || 'XXXX.DUMMY.TOKEN.XXXX';

export const options = {
  scenarios: { login: { executor: 'per-vu-iterations', vus: 300, iterations: 1, maxDuration: '2m' } },
  thresholds: {
    'http_req_duration{name:login}': ['p(95)<2000', 'p(99)<4000'],
    'http_req_failed{name:login}': ['rate==0'],
    login_429: ['count==0'],
    checks: ['rate==1'],
  },
};

export default function () {
  const s = students[__VU - 1];
  const res = http.post(
    `${BASE}/auth/login`,
    JSON.stringify({ email: s.email, password: s.password, client: 'native', turnstile_token: TURNSTILE }),
    {
      headers: { 'Content-Type': 'application/json' },
      tags: { name: 'login' },
    },
  );
  if (res.status === 429) throttled.add(1);
  check(res, { 'login 200': (r) => r.status === 200 });
}
