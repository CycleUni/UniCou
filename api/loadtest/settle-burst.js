// 20 courses stop a 300-answer question at the same moment (SDD §10.9 "下課整點"), and the D1 p95 of an
// unrelated read is sampled during the flush storm.
//   k6 run loadtest/settle-burst.js --env BASE_URL=http://localhost:8787 --env SEED=./seed.json
// Note: inside one course the students answer one after another, so this measures 20 DOs flushing at once, not
// 300 concurrent answers in one DO — that is answer-300.js. Run all three before launch.
// The "300 × 50-item exam" scenario needs exams (v1.1, M5-B06) and is added with them.
import { check, sleep } from 'k6';
import exec from 'k6/execution';
import { Trend } from 'k6/metrics';
import { api, login, uuid } from './lib.js';

const seed = JSON.parse(open(__ENV.SEED || './seed.json'));
const COURSES = seed.burst_courses.slice(0, 20); // [{course_id, teacher:{email,password}, students:[{email,password}]}]
const settleMs = new Trend('settle_ms', true);
const otherReadMs = new Trend('other_read_ms', true);

export const options = {
  scenarios: {
    answer: { executor: 'per-vu-iterations', vus: COURSES.length, iterations: 1, maxDuration: '10m', exec: 'course' },
    reader: { executor: 'constant-arrival-rate', rate: 5, timeUnit: '1s', duration: '90s', preAllocatedVUs: 5, exec: 'reader' },
  },
  thresholds: { settle_ms: ['p(95)<10000'], checks: ['rate==1'] },
};

export function setup() {
  return {
    readerToken: login(seed.teacher.email, seed.teacher.password),
    // Everyone stops at the same wall-clock second.
    stopAt: Date.now() + 60_000,
  };
}

export function course(data) {
  // __VU is numbered across all scenarios (the reader's VUs take ids too), so index by this scenario's iteration.
  const c = COURSES[exec.scenario.iterationInTest];
  const teacher = login(c.teacher.email, c.teacher.password);
  const q = api('POST', `/courses/${c.course_id}/activities`, teacher, {
    items: [{ type: 'single', prompt: 'burst', options: [{ label: 'A' }, { label: 'B' }] }],
  }).json();
  api('POST', `/activities/${q.id}/open`, teacher, {});
  for (const s of c.students) {
    const tok = login(s.email, s.password);
    api(
      'POST',
      `/activities/${q.id}/responses`,
      tok,
      { item_id: q.items[0].id, answer: { options: [q.items[0].options[0].id] } },
      { 'Idempotency-Key': uuid() },
      'answer',
    );
  }
  sleep(Math.max(0, data.stopAt - Date.now()) / 1000);
  api('POST', `/activities/${q.id}/close`, teacher);
  const start = Date.now();
  let row = {};
  for (let i = 0; i < 600; i++) {
    row = api('GET', `/activities/${q.id}`, teacher, undefined, {}, 'poll').json();
    if (row.status === 'closed') break;
    sleep(0.1);
  }
  settleMs.add(Date.now() - start);
  check(row, { closed: (r) => r.status === 'closed', 'all answers flushed': (r) => r.response_count === c.students.length });
}

export function reader(data) {
  const res = api('GET', `/courses/${seed.course_id}/attendance/summary`, data.readerToken, undefined, {}, 'other-read');
  otherReadMs.add(res.timings.duration);
}
