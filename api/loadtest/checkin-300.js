// 300 students check in within 30 s (SDD §17.4).
//   k6 run loadtest/checkin-300.js --env BASE_URL=$STAGING_API_URL --env SEED=loadtest/seed.json
import { check, sleep } from 'k6';
import { SharedArray } from 'k6/data';
import { Trend } from 'k6/metrics';
import { api, login, uuid } from './lib.js';

const seed = JSON.parse(open(__ENV.SEED || './seed.json'));
const students = new SharedArray('students', () => seed.students.slice(0, 300));
const settleMs = new Trend('settle_ms', true);

export const options = {
  scenarios: { checkin: { executor: 'per-vu-iterations', vus: 300, iterations: 1, maxDuration: '3m' } },
  thresholds: {
    'http_req_duration{name:check-in}': ['p(95)<400', 'p(99)<1000'],
    'http_req_failed{name:check-in}': ['rate==0'],
    settle_ms: ['max<5000'],
    checks: ['rate==1'],
  },
};

export function setup() {
  const teacher = login(seed.teacher.email, seed.teacher.password);
  const tokens = students.map((s) => login(s.email, s.password));
  const sheet = api('POST', `/courses/${seed.course_id}/attendance`, teacher, { mode: 'quick', on_time_min: 1, late_min: 1 }).json();
  return { teacher, tokens, atid: sheet.id };
}

export default function (data) {
  sleep(Math.random() * 30);
  const key = uuid();
  let res = api(
    'POST',
    `/attendance/${data.atid}/check-in`,
    data.tokens[__VU - 1],
    { device_id: `k6-${__VU}` },
    { 'Idempotency-Key': key },
    'check-in',
  );
  if (res.status >= 500 || res.status === 0)
    res = api(
      'POST',
      `/attendance/${data.atid}/check-in`,
      data.tokens[__VU - 1],
      { device_id: `k6-${__VU}` },
      { 'Idempotency-Key': key },
      'check-in-retry',
    );
  check(res, { 'check-in 200': (r) => r.status === 200 });
}

export function teardown(data) {
  api('POST', `/attendance/${data.atid}/close`, data.teacher);
  const start = Date.now();
  let records = 0;
  for (let i = 0; i < 150; i++) {
    const list = api('GET', `/courses/${seed.course_id}/attendance?limit=1`, data.teacher, undefined, {}, 'poll').json();
    const row = list.results.find((r) => r.id === data.atid);
    if (row && row.status === 'closed') {
      records = row.record_count;
      break;
    }
    sleep(0.1);
  }
  settleMs.add(Date.now() - start);
  check(records, { 'record_count = 300': (n) => n === data.tokens.length });
}
