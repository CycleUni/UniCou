/**
 * Statements the course, roster and attendance routes send to Postgres (see perf-budget.test.ts: every statement counts toward the
 * daily allowance, BEGIN and COMMIT included). Pinned: a change that sends more fails here and has to raise the number on purpose.
 */
import { describe, expect, it } from 'vitest';
import { setQueryProbe } from '../../src/db';
import { now } from '../../src/lib/time';
import { selectableTerms } from '../../src/services/courses/terms';
import { call } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { liveCourse } from '../helpers/live';

type Send = () => Promise<Response>;

async function counted(send: Send): Promise<{ status: number; statements: number; body: unknown }> {
  const sent: string[] = [];
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
  try {
    const res = await send();
    const text = await res.text();
    return { status: res.status, statements: sent.length, body: text === '' ? null : (JSON.parse(text) as unknown) };
  } finally {
    setQueryProbe(undefined);
  }
}

/** Sends the request and checks its budget; returns the answer's body. */
async function within<T>(name: string, budget: number, send: Send, status = 200): Promise<T> {
  const n = await counted(send);
  console.log(`statements ${name}: ${n.statements}`);
  expect.soft({ name, status: n.status }).toEqual({ name, status });
  expect.soft({ name, statements: Math.min(n.statements, budget) }).toEqual({ name, statements: n.statements });
  return n.body as T;
}

const settled = () => new Promise((r) => setTimeout(r, 500));

describe('statements per request', () => {
  it('course writes', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const headers = await bearer(teacher);
    const c = await within<{ id: string; rev: number }>(
      'POST /courses',
      4,
      () => call('POST', '/courses', { headers, body: { title: 'Budget', semester: selectableTerms('tw', now()).current.code } }),
      201,
    );
    const url = `/courses/${c.id}`;
    const meetings = [{ weekday: 1, period_from: 0, period_to: 1 }];
    await within('PATCH /courses/{cid}', 4, () => call('PATCH', url, { headers, body: { rev: c.rev, title: 'Renamed' } }));
    await within('PUT meetings', 6, () => call('PUT', `${url}/meetings`, { headers, body: { meetings } }));
    await within('POST join-code', 2, () => call('POST', `${url}/join-code`, { headers }));
    await within('GET /courses/{cid}?open=true', 2, () => call('GET', `${url}?open=true`, { headers }));
    await within('GET /courses/{cid}?open=true (again)', 1, () => call('GET', `${url}?open=true`, { headers }));
    await within('GET badges', 1, () => call('GET', `${url}/badges`, { headers }));
    await within('POST archive', 4, () => call('POST', `${url}/archive`, { headers }));
    await within('POST unarchive', 3, () => call('POST', `${url}/unarchive`, { headers }));
    await within('DELETE /courses/{cid}', 3, () => call('DELETE', url, { headers }), 204);
  });

  it('roster', async () => {
    const lc = await liveCourse(3);
    const headers = lc.staffHeaders;
    const url = `/courses/${lc.cid}`;
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    const [newcomer, ta, joiner] = [await createUser(), await createUser({ role: 'ta' }), await createUser()];
    const joinerHeaders = await bearer(joiner);
    const code = (await (await call('POST', `${url}/join-code`, { headers })).json<{ join_code: string }>()).join_code;
    await settled();
    await within('GET members', 2, () => call('GET', `${url}/members`, { headers }));
    await within('POST members', 6, () => call('POST', `${url}/members`, { headers, body: { email: newcomer.email } }), 201);
    await within('DELETE members/{uid}', 3, () => call('DELETE', `${url}/members/${newcomer.id}`, { headers }), 204);
    await call('GET', `${url}?open=true`, { headers });
    await within('POST join', 6, () => call('POST', '/courses/join', { headers: joinerHeaders, body: { code } }), 201);
    // Nothing in the cached detail depends on who is in the course, so somebody joining leaves it in place.
    await within('GET /courses/{cid}?open=true (after a join)', 1, () => call('GET', `${url}?open=true`, { headers }));
    await within('POST leave', 3, () => call('POST', `${url}/leave`, { headers: joinerHeaders }), 204);
    await within('POST tas', 6, () => call('POST', `${url}/tas`, { headers, body: { email: ta.email } }), 201);
    await within('DELETE tas/{uid}', 3, () => call('DELETE', `${url}/tas/${ta.id}`, { headers }), 204);
    const g = await within<{ id: string }>(
      'POST groups',
      7,
      () => call('POST', `${url}/groups`, { headers, body: { name: 'G', user_ids: [a.id] } }),
      201,
    );
    await within('PUT groups/{gid}/members', 5, () => call('PUT', `/groups/${g.id}/members`, { headers, body: { user_ids: [b.id] } }));
    await within('DELETE groups/{gid}', 3, () => call('DELETE', `/groups/${g.id}`, { headers }), 204);
    await within('POST groups/auto', 8, () => call('POST', `${url}/groups/auto`, { headers, body: { group_count: 2 } }));
  });

  it('attendance', async () => {
    const lc = await liveCourse(2);
    const headers = lc.staffHeaders;
    const url = `/courses/${lc.cid}`;
    const [a = lc.teacher] = lc.students;
    const manual = { mode: 'manual', on_time_min: 5, late_min: 5, record_late: true, code_required: false };
    await settled();
    const sheet = await within<{ id: string }>(
      'POST attendance',
      3,
      () => call('POST', `${url}/attendance`, { headers, body: manual }),
      201,
    );
    const at = `/attendance/${sheet.id}`;
    await within('GET records', 2, () => call('GET', `${at}/records`, { headers }));
    await within('GET locations', 2, () => call('GET', `${at}/locations`, { headers }));
    await within('PATCH record (closed sheet)', 3, () =>
      call('PATCH', `${at}/records/${a.id}`, { headers, body: { rev: 0, status: 'late' } }),
    );
    await within('DELETE attendance', 3, () => call('DELETE', at, { headers }), 204);
    const day = (n: number) => new Date(now() + n * 86_400_000).toISOString().slice(0, 10);
    const body = {
      mode: 'quick',
      start_date: day(1),
      end_date: day(60),
      weekdays: [0, 1, 2, 3, 4, 5, 6],
      time_of_day: '09:00',
      timezone: 'Asia/Taipei',
      on_time_min: 5,
      late_min: 5,
      record_late: true,
      code_required: false,
    };
    const made = await within<{ id: string }>(
      'POST attendance-schedules (60 sheets)',
      4,
      () => call('POST', `${url}/attendance-schedules`, { headers, body }),
      201,
    );
    const sid = `/attendance-schedules/${made.id}`;
    await within('GET attendance-schedules', 2, () => call('GET', `${url}/attendance-schedules`, { headers }));
    await within('PATCH schedule', 4, () => call('PATCH', sid, { headers, body: { auto_open: true } }));
    await within('DELETE schedule', 3, () => call('DELETE', sid, { headers }));
  });
});
