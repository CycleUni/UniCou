// 300 students hold a live WebSocket, one question opens, everyone answers inside a 10 s window (SDD §10.9, §17.4).
// Measures what answer-300.js cannot: how long `activity.opened` takes to reach the class, and how fresh the staff
// stats are while the class answers.
//   k6 run loadtest/ws-answer.js --env BASE_URL=https://<site> --env SEED=./seed.json --env CONFIRM_LOADTEST=yes
// Latencies are server push time (`ts` of the envelope) → arrival here, corrected by the offset between the server
// clock and this machine's clock measured on the `snapshot` message; they carry that estimate's error (≈ one-way RTT).
// Pass criteria: activity_opened_ms p95 < 1500, answer p95 < 400 ms, stats_push_ms p95 < 1500,
// stats_complete_ms (final count seen by staff, after the last scheduled answer) < 1500.
import { check, sleep } from 'k6';

import ws from 'k6/ws';
import { SharedArray } from 'k6/data';
import { Trend, Counter } from 'k6/metrics';
import { api, BASE, login, uuid } from './lib.js';

const seed = JSON.parse(open(__ENV.SEED || './seed.json'));
const N = Number(__ENV.STUDENTS || 300);
const students = new SharedArray('students', () => seed.students.slice(0, N));
const openedMs = new Trend('activity_opened_ms', true);
const statsPushMs = new Trend('stats_push_ms', true);
const statsCompleteMs = new Trend('stats_complete_ms', true);
const resyncs = new Counter('snapshots_after_hello');

const ANSWER_WINDOW_SEC = 10;
const DURATION_SEC = 45;
const WS_URL = `${BASE.replace(/^http/, 'ws')}/courses/${seed.course_id}/live/ws`;

export const options = {
  scenarios: {
    students: { executor: 'per-vu-iterations', vus: N, iterations: 1, maxDuration: '4m', exec: 'student' },
    teacher: { executor: 'per-vu-iterations', vus: 1, iterations: 1, maxDuration: '4m', exec: 'teacher', startTime: '0s' },
  },
  thresholds: {
    activity_opened_ms: ['p(95)<1500'],
    stats_push_ms: ['p(95)<1500'],
    'http_req_duration{name:answer}': ['p(95)<400', 'p(99)<1000'],
    'http_req_failed{name:answer}': ['rate==0'],
    checks: ['rate>0.99'],
  },
};

export function setup() {
  const teacher = login(seed.teacher.email, seed.teacher.password);
  const q = api('POST', `/courses/${seed.course_id}/activities`, teacher, {
    title: `k6 ws ${Date.now()}`,
    items: [
      { type: 'single', prompt: 'Load test', options: [{ label: 'A' }, { label: 'B', is_correct: true }, { label: 'C' }, { label: 'D' }] },
    ],
  }).json();
  const tokens = students.map((s) => login(s.email, s.password));
  // Everyone connects first (VUs start together; sockets are up within a few seconds); the teacher opens at `openAt`.
  return { teacher, tokens, aid: q.id, itemId: q.items[0].id, options: q.items[0].options.map((o) => o.id), openAt: Date.now() + 25000 };
}

function dial(token, handlers) {
  const t = api('POST', `/courses/${seed.course_id}/live/ticket`, token, undefined, {}, 'ticket').json();
  return ws.connect(WS_URL, { headers: { 'Sec-WebSocket-Protocol': t.protocols.join(', ') }, tags: { name: 'live-ws' } }, handlers);
}

export function student(data) {
  const token = data.tokens[__VU - 1];
  let offset = 0; // server clock − local clock, from the snapshot
  dial(token, (socket) => {
    socket.on('open', () => socket.send(JSON.stringify({ type: 'hello', data: { last_seq: null } })));
    socket.on('message', (raw) => {
      const m = JSON.parse(raw);
      if (m.type === 'snapshot') {
        resyncs.add(1);
        offset = m.ts - Date.now();
      } else if (m.type === 'activity.opened' && m.data.activity_id === data.aid) {
        openedMs.add(Date.now() + offset - m.ts);
        socket.setTimeout(
          () => {
            const body = { item_id: data.itemId, answer: { options: [data.options[__VU % 4]] } };
            const res = api('POST', `/activities/${data.aid}/responses`, token, body, { 'Idempotency-Key': uuid() }, 'answer');
            check(res, { 'answer 200': (r) => r.status === 200 });
          },
          Math.random() * ANSWER_WINDOW_SEC * 1000,
        );
      }
    });
    socket.setTimeout(() => socket.close(), (DURATION_SEC + 60) * 1000);
  });
}

export function teacher(data) {
  let offset = 0;
  let openedTs = 0;
  dial(data.teacher, (socket) => {
    socket.on('open', () => {
      socket.send(JSON.stringify({ type: 'hello', data: { last_seq: null } }));
      socket.setTimeout(
        () => {
          const res = api('POST', `/activities/${data.aid}/open`, data.teacher, { duration_sec: DURATION_SEC });
          check(res, { 'open 200': (r) => r.status === 200 });
        },
        Math.max(0, data.openAt - Date.now()),
      );
    });
    socket.on('message', (raw) => {
      const m = JSON.parse(raw);
      if (m.type === 'snapshot') offset = m.ts - Date.now();
      else if (m.type === 'activity.opened' && m.data.activity_id === data.aid) openedTs = m.ts;
      else if (m.type === 'stats.update' && m.data.activity_id === data.aid) {
        const arrived = Date.now() + offset;
        statsPushMs.add(arrived - m.ts);
        if (m.data.answered_count >= N && openedTs > 0) statsCompleteMs.add(Math.max(0, arrived - (openedTs + ANSWER_WINDOW_SEC * 1000)));
      }
    });
    socket.setTimeout(() => socket.close(), (DURATION_SEC + 40) * 1000);
  });
  sleep(1);
}
