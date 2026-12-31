/**
 * Statements the statistics, grade, early-warning and export routes send to Postgres (see perf-budget.test.ts: every statement counts
 * toward the daily allowance, BEGIN and COMMIT included). Pinned: a change that sends more fails here and has to raise the number on purpose.
 */
import { describe, expect, it } from 'vitest';
import { setQueryProbe } from '../../src/db';
import { DEFAULT_GRADE_CONFIG } from '../../src/schemas/grades';
import { call, fakeQueue, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { liveCourse } from '../helpers/live';
import { d1 } from '../pg';
import { noHints } from '../helpers/statements';

noHints();

type Send = () => Promise<Response>;

async function counted(send: Send): Promise<{ status: number; statements: number; body: unknown }> {
  const sent: string[] = [];
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
  try {
    const res = await send();
    const text = new TextDecoder().decode(await res.arrayBuffer());
    return { status: res.status, statements: sent.length, body: text.startsWith('{') ? (JSON.parse(text) as unknown) : null };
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

const run = (q: string, ...args: unknown[]) =>
  d1
    .prepare(q)
    .bind(...args)
    .run();

/** Two students, five closed questions each with an option: student 0 answers all of them wrong, student 1 none. */
async function seeded() {
  const lc = await liveCourse(2);
  const [first = lc.teacher, second = lc.teacher] = lc.students;
  const start = Date.now() - 40 * 86_400_000;
  await run(`UPDATE course_members SET created_at = ? WHERE course_id = ?`, start - 1, lc.cid);
  for (let i = 0; i < 5; i++) {
    const [aid, item, sub, at] = [crypto.randomUUID(), crypto.randomUUID(), crypto.randomUUID(), start + i * 1000];
    await run(
      `INSERT INTO activities (id, course_id, kind, title, status, closed_at, status_changed_at, flushed_at, created_by, created_at, updated_at)
       VALUES (?, ?, 'question', 'Q', 'closed', ?, ?, ?, ?, ?, ?)`,
      aid,
      lc.cid,
      at,
      at,
      at,
      lc.teacher.id,
      at,
      at,
    );
    await run(`INSERT INTO activity_items (id, activity_id, type, prompt) VALUES (?, ?, 'single', 'Which one?')`, item, aid);
    await run(`INSERT INTO item_options (id, item_id, label, is_correct, sort) VALUES (?, ?, 'A', 1, 0)`, crypto.randomUUID(), item);
    await run(
      `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status, submitted_at) VALUES (?, ?, 1, ?, ?, 'submitted', ?)`,
      sub,
      aid,
      `u:${first.id}`,
      first.id,
      at,
    );
    await run(
      `INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, answer_json, is_correct, submitted_at)
       VALUES (?, ?, ?, ?, 1, ?, ?, '{}', 0, ?)`,
      crypto.randomUUID(),
      sub,
      aid,
      item,
      `u:${first.id}`,
      first.id,
      at,
    );
  }
  await new Promise((r) => setTimeout(r, 500)); // what creating the course left running
  return { cid: lc.cid, first, second, url: `/courses/${lc.cid}`, headers: lc.staffHeaders, mine: await bearer(first) };
}

describe('statements per request', () => {
  it('early warning', async () => {
    const { first, url, headers } = await seeded();
    const { students } = await within<{ students: unknown[] }>('GET early-warning', 3, () =>
      call('GET', `${url}/early-warning`, { headers }),
    );
    expect(students).toHaveLength(2);
    const put = (body: unknown) => () => call('PUT', `${url}/early-warning/${first.id}`, { headers, body });
    await within('PUT early-warning: confirm', 4, put({ decision: 'confirmed', note: 'a' }));
    await within('PUT early-warning: note', 2, put({ decision: 'confirmed', note: 'b' }));
    await within('PUT early-warning: same again', 1, put({ decision: 'confirmed', note: 'b' }));
    await within('POST early-warning/handoff', 3, () => call('POST', `${url}/early-warning/handoff`, { headers }));
    await within('PUT early-warning: take back', 2, put({ decision: null }));
  });

  it('grades', async () => {
    const { cid, url, headers, mine } = await seeded();
    await within('GET grade-scheme', 1, () => call('GET', `${url}/grade-scheme`, { headers }));
    const scheme = { ...DEFAULT_GRADE_CONFIG, visible_to_students: false };
    const put = (body: unknown) => () => call('PUT', `${url}/grade-scheme`, { headers, body });
    await within('PUT grade-scheme', 2, put({ ...scheme, rev: 0 }));
    await within('PUT grade-scheme (stale)', 3, put({ ...scheme, rev: 0 }), 409);
    // The refused write leaves no audit row.
    const audits = await d1.prepare(`SELECT 1 FROM audit_events WHERE course_id = ? AND action = 'grade.scheme'`).bind(cid).all();
    expect(audits.results).toHaveLength(1);
    await within('GET me/grade (hidden)', 1, () => call('GET', `${url}/me/grade`, { headers: mine }), 403);
    await run(`UPDATE grade_schemes SET visible_to_students = 1 WHERE course_id = ?`, cid);
    // Read with the sign-in check, whose cells pass through JSON: still a boolean.
    expect(await (await call('GET', `${url}/grade-scheme`, { headers })).json()).toMatchObject({ visible_to_students: true, rev: 1 });
    await within('GET me/grade', 2, () => call('GET', `${url}/me/grade`, { headers: mine }));
    await within('GET grades', 2, () => call('GET', `${url}/grades`, { headers }));
    await within('GET gradebook/sources', 2, () => call('GET', `${url}/gradebook/sources`, { headers }));
  });

  it('statistics', async () => {
    const { url, headers, mine } = await seeded();
    await within('GET stats/students', 2, () => call('GET', `${url}/stats/students`, { headers }));
    await within('GET stats/folders', 2, () => call('GET', `${url}/stats/folders`, { headers }));
    await within('GET stats/summary', 2, () => call('GET', `${url}/stats/summary`, { headers }));
    await within('GET me/stats', 2, () => call('GET', `${url}/me/stats`, { headers: mine }));
    await within('GET review-hotspots (none; one more for the misconceptions of those found)', 2, () =>
      call('GET', `${url}/review-hotspots`, { headers }),
    );
    await within('GET calibration', 2, () => call('GET', `${url}/calibration`, { headers }));
    await within('GET my-calibration', 2, () => call('GET', `${url}/my-calibration`, { headers: mine }));
  });

  it('exports', async () => {
    const { url, headers } = await seeded();
    const env = testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue });
    const body = { kind: 'grade_summary' };
    const { id } = await within<{ id: string }>('POST exports', 2, () => call('POST', `${url}/exports`, { headers, body, env }), 202);
    await within('GET exports/{eid}/download (not ready)', 2, () => call('GET', `/exports/${id}/download`, { headers }), 409);
    const layouts = `${url}/export-layouts/weighted_grades`;
    const layout = { columns: [{ key: 'student_no' }] };
    await within('GET export-layouts', 2, () => call('GET', layouts, { headers }));
    await within('PUT export-layouts', 3, () => call('PUT', layouts, { headers, body: { scope: 'mine', layout } }));
    await within('GET question-exports/qti', 3, () => call('GET', `${url}/question-exports/qti`, { headers }));
  });
});
