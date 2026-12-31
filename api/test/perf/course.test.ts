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
    await within('GET members', 1, () => call('GET', `${url}/members`, { headers }));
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
    await within('GET groups', 1, () => call('GET', `${url}/groups`, { headers }));
    await within('PATCH groups/{gid}', 3, () => call('PATCH', `/groups/${g.id}`, { headers, body: { name: 'H' } }));
    await within('PUT groups/{gid}/members', 4, () => call('PUT', `/groups/${g.id}/members`, { headers, body: { user_ids: [b.id] } }));
    await within('DELETE groups/{gid}', 2, () => call('DELETE', `/groups/${g.id}`, { headers }), 204);
    await within('POST groups/auto', 8, () => call('POST', `${url}/groups/auto`, { headers, body: { group_count: 2 } }));
    const list = `${url}/roster-list`;
    const rows = [{ student_no: 'S1', name: 'A', group: '' }];
    await within('PUT roster-list', 2, () => call('PUT', list, { headers, body: { rows } }), 204);
    await within('GET roster-list', 1, () => call('GET', list, { headers }));
    await within('DELETE roster-list', 2, () => call('DELETE', list, { headers }), 204);
    await within('GET roster-freeze', 1, () => call('GET', `${url}/roster-freeze`, { headers }));
    await within('GET roster-diffs (none)', 1, () => call('GET', `${url}/roster-diffs`, { headers }));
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
      2,
      () => call('POST', `${url}/attendance`, { headers, body: manual }),
      201,
    );
    const at = `/attendance/${sheet.id}`;
    await within('GET attendance (list)', 1, () => call('GET', `${url}/attendance`, { headers }));
    await within('GET attendance', 1, () => call('GET', at, { headers }));
    await within('GET records', 1, () => call('GET', `${at}/records`, { headers }));
    await within('GET record', 1, () => call('GET', `${at}/records/${a.id}`, { headers }));
    await within('GET locations', 1, () => call('GET', `${at}/locations`, { headers }));
    await within('PATCH record (closed sheet)', 2, () =>
      call('PATCH', `${at}/records/${a.id}`, { headers, body: { rev: 0, status: 'late' } }),
    );
    const marked = await within<{ changed: { user_id: string; rev: number }[] }>('POST records:bulk', 2, () =>
      call('POST', `${at}/records:bulk`, { headers, body: { status: 'on_time' } }),
    );
    await within('POST records:bulk-undo', 2, () =>
      call('POST', `${at}/records:bulk-undo`, { headers, body: { records: marked.changed } }),
    );
    await within('GET attendance matrix', 2, () => call('GET', `${url}/attendance/matrix`, { headers }));
    await within('GET attendance matrix (again)', 1, () => call('GET', `${url}/attendance/matrix`, { headers }));
    await within('DELETE attendance', 2, () => call('DELETE', at, { headers }), 204);
    // The settings given are remembered the first time; the second sheet with the same ones changes nothing.
    const quick = { ...manual, mode: 'quick', code_required: true };
    const live = await within<{ id: string }>(
      'POST attendance (quick, new settings)',
      4,
      () => call('POST', `${url}/attendance`, { headers, body: quick }),
      201,
    );
    await within('GET code', 1, () => call('GET', `/attendance/${live.id}/code`, { headers }));
    await within('PATCH record (open sheet)', 1, () =>
      call('PATCH', `/attendance/${live.id}/records/${a.id}`, { headers, body: { rev: 0, status: 'late' } }),
    );
    await within('POST close', 2, () => call('POST', `/attendance/${live.id}/close`, { headers }));
    const other = await (await call('POST', '/courses', { headers, body: { title: 'Other' } })).json<{ id: string }>();
    await settled();
    await within('POST attendance (quick)', 3, () => call('POST', `/courses/${other.id}/attendance`, { headers, body: quick }), 201);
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
      3,
      () => call('POST', `${url}/attendance-schedules`, { headers, body }),
      201,
    );
    const sid = `/attendance-schedules/${made.id}`;
    await within('GET attendance-schedules', 1, () => call('GET', `${url}/attendance-schedules`, { headers }));
    await within('PATCH schedule', 3, () => call('PATCH', sid, { headers, body: { auto_open: true } }));
    await within('DELETE schedule', 2, () => call('DELETE', sid, { headers }));
  });
});
