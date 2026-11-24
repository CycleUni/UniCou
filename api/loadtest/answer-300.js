// 300 students answer one single-choice question within a 10 s window (SDD §10.9, §17.4).
//   k6 run loadtest/answer-300.js --env BASE_URL=$STAGING_API_URL --env SEED=loadtest/seed.json
// Pass criteria: submit p95 < 400 ms, p99 < 1 s, zero errors (429 included), response_count = 300,
// countdown end → settled (D1 closed) < 5 s.
import { check, sleep } from 'k6';
import { SharedArray } from 'k6/data';
import { Trend } from 'k6/metrics';
import { api, login, uuid } from './lib.js';

const seed = JSON.parse(open(__ENV.SEED || './seed.json'));
const students = new SharedArray('students', () => seed.students.slice(0, 300));
const settleMs = new Trend('settle_ms', true);

export const options = {
  scenarios: { answer: { executor: 'per-vu-iterations', vus: 300, iterations: 1, maxDuration: '3m' } },
  thresholds: {
    'http_req_duration{name:answer}': ['p(95)<400', 'p(99)<1000'],
    'http_req_failed{name:answer}': ['rate==0'],
    settle_ms: ['max<5000'],
    checks: ['rate==1'],
  },
};

const DURATION_SEC = 30;

export function setup() {
  const teacher = login(seed.teacher.email, seed.teacher.password);
  const q = api('POST', `/courses/${seed.course_id}/activities`, teacher, {
    title: `k6 ${Date.now()}`,
    items: [
      { type: 'single', prompt: 'Load test', options: [{ label: 'A' }, { label: 'B', is_correct: true }, { label: 'C' }, { label: 'D' }] },
    ],
  }).json();
  // Students log in before the question opens so login load does not skew answer latency.
  const tokens = students.map((s) => login(s.email, s.password));
  const opened = api('POST', `/activities/${q.id}/open`, teacher, { duration_sec: DURATION_SEC }).json();
  return { teacher, tokens, aid: q.id, itemId: q.items[0].id, options: q.items[0].options.map((o) => o.id), endsAt: opened.ends_at };
}

export default function (data) {
  const token = data.tokens[__VU - 1];
  sleep(Math.random() * 10); // everyone answers inside a 10 s window
  const body = { item_id: data.itemId, answer: { options: [data.options[__VU % 4]] } };
  const key = uuid();
  let res = api('POST', `/activities/${data.aid}/responses`, token, body, { 'Idempotency-Key': key }, 'answer');
  if (res.status >= 500 || res.status === 0)
    res = api('POST', `/activities/${data.aid}/responses`, token, body, { 'Idempotency-Key': key }, 'answer-retry');
  check(res, { 'answer 200': (r) => r.status === 200 });
}

export function teardown(data) {
  // Wait for the countdown, then measure countdown end → closed in D1.
  const untilEnd = Math.max(0, data.endsAt - Date.now());
  sleep(untilEnd / 1000);
  const start = Date.now();
  let row;
  for (let i = 0; i < 150; i++) {
    row = api('GET', `/activities/${data.aid}`, data.teacher, undefined, {}, 'poll').json();
    if (row.status === 'closed') break;
    sleep(0.1);
  }
  settleMs.add(Date.now() - start);
  check(row, { closed: (r) => r.status === 'closed', 'response_count = 300': (r) => r.response_count === data.tokens.length });
}
