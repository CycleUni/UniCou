/** An object whose storage the previous code made (test/helpers/courseLiveOldSchema.ts) wakes with this code in the middle of a class. */
import { env } from 'cloudflare:workers';
import { evictDurableObject, runInDurableObject } from 'cloudflare:test';
import { expect, it } from 'vitest';
import { SCHEMA_VERSION } from '../../src/durable-objects/live/schemaVersion';
import { POLICY } from '../../src/lib/policy';
import { rawLiveStub } from '../../src/services/live/liveClient';
import { call } from '../helpers/app';
import { OLD_COURSE_LIVE_DDL } from '../helpers/courseLiveOldSchema';
import {
  answer,
  clock,
  connect,
  createQuestion,
  d1Activity,
  drainAlarms,
  liveCourse,
  opt,
  playQuestion,
  type LiveCourse,
} from '../helpers/live';

type Row = Record<string, SqlStorageValue>;
type Tables = Record<string, Row[]>;

const insert = (sql: SqlStorage, table: string, r: Row) =>
  sql.exec(
    `INSERT INTO ${table} (${Object.keys(r).join(', ')}) VALUES (${Object.keys(r)
      .map(() => '?')
      .join(', ')})`,
    ...Object.values(r),
  );

const tableNames = (sql: SqlStorage) =>
  sql
    .exec<{ name: string }>(
      `SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite%' AND name NOT LIKE '\\_%' ESCAPE '\\' ORDER BY name`,
    )
    .toArray()
    .map((r) => r.name);

const dump = (sql: SqlStorage): Tables =>
  Object.fromEntries(
    tableNames(sql).map((t) => [
      t,
      sql
        .exec<Row>(`SELECT * FROM ${t}`)
        .toArray()
        .sort((a, b) => (JSON.stringify(a) < JSON.stringify(b) ? -1 : 1)),
    ]),
  );

/** Rows of the tables a class rarely fills, one or two each, so every conversion has something to carry over. */
const RARE: [string, Row][] = [
  ['live_peer_targets', { activity_id: 'p1', run_no: 1, group_id: 'g1', opened_at: 5, closed_at: null, lseq: 4 }],
  ['live_peer_targets', { activity_id: 'p1', run_no: 1, group_id: 'g1', opened_at: 9, closed_at: 10, lseq: 5 }],
  ['live_exam_drafts', { activity_id: 'e1', run_no: 1, user_id: 'u1', answers_json: '[]', seq: 3, saved_at: 7 }],
  ['live_exam_windows', { activity_id: 'e1', run_no: 1, user_id: 'u1', extra_sec: 60 }],
  ['live_monitor_away', { activity_id: 'e1', user_id: 'u1', run_no: 1, at: 8 }],
  ['live_qa_question', { id: 'q1', user_id: 'u1', text: 'Why?', created_at: 6, votes: 1 }],
  ['live_qa_vote', { question_id: 'q1', user_id: 'u2' }],
  ...['c1', 'c2'].map((criterion_id): [string, Row] => [
    'live_peer_reviews',
    {
      activity_id: 'p1',
      run_no: 1,
      reviewer_id: 'u1',
      target_key: 'g:g1',
      criterion_id,
      id: `r-${criterion_id}`,
      lseq: 6,
      target_group_id: 'g1',
      score: 4,
      submitted_at: 9,
      rev: 1,
    },
  ]),
];

/** Moves the storage into the old tables, as the previous code would have left it, and puts the object to sleep. */
async function downgrade(lc: LiveCourse, t: number): Promise<Tables> {
  const before = await runInDurableObject(lc.stub, (_i, state) => {
    const { sql } = state.storage;
    const held = dump(sql);
    for (const name of tableNames(sql)) sql.exec(`DROP TABLE ${name}`);
    sql.exec(OLD_COURSE_LIVE_DDL);
    for (const [table, rows] of Object.entries(held)) {
      const cols = new Set(
        sql
          .exec<{ name: string }>(`PRAGMA table_info(${table})`)
          .toArray()
          .map((c) => c.name),
      );
      for (const r of rows) insert(sql, table, Object.fromEntries(Object.entries(r).filter(([k]) => cols.has(k))));
    }
    // That code kept the request of every answer in `idem`.
    for (const r of held.live_answers ?? []) {
      if (typeof r.request_json !== 'string' || r.activity_id === undefined) continue;
      const q = JSON.parse(r.request_json) as { user_id: string; key: string; hash: string; response: unknown };
      const { user_id, key, hash } = q;
      insert(sql, 'idem', { user_id, key, unit_id: r.activity_id, hash, response_json: JSON.stringify(q.response), expires_at: t + 1 });
    }
    for (const [table, r] of RARE) insert(sql, table, r);
    insert(sql, 'live_feedback', { user_id: 'u1', choice: 'ok', at: t });
    sql.exec(`UPDATE meta SET v = 'older' WHERE k = 'schema_v'`);
    return dump(sql);
  });
  await evictDurableObject(lc.stub);
  return before;
}

it('keeps every row, sends a client that missed something one snapshot, and finishes the class', async () => {
  const lc = await liveCourse(3);
  const [s1 = lc.teacher, s2 = lc.teacher, s3 = lc.teacher] = lc.students;
  const settled = await createQuestion(lc);
  await playQuestion(lc, settled);
  await answer(s1, settled, { options: [opt(settled, 'A')] });
  await call('POST', `/activities/${settled.id}/close`, { headers: lc.staffHeaders });
  await drainAlarms(lc.stub);
  const q = await createQuestion(lc);
  await playQuestion(lc, q);
  const key = crypto.randomUUID();
  const first = await (await answer(s1, q, { options: [opt(q, 'B')] }, key)).json<Record<string, unknown>>();
  await drainAlarms(lc.stub);

  const before = await downgrade(lc, clock());
  const lastSeq = Math.max(...(before.events ?? []).map((e) => Number(e.seq)));
  expect(lastSeq).toBeGreaterThan(0);

  // Wakes with this code: one client saw everything, the other missed the last event.
  const stub = rawLiveStub(env, lc.cid);
  const upToDate = (await connect(lc, s2)).socket;
  upToDate?.send('hello', { last_seq: lastSeq });
  const behind = (await connect(lc, s3)).socket;
  behind?.send('hello', { last_seq: lastSeq - 1 });
  const snap = await behind?.next('snapshot');
  expect(snap?.seq).toBe(lastSeq);
  expect((snap?.data.activities as { activity_id: string }[]).map((a) => a.activity_id)).toEqual([q.id]);

  const after = await runInDurableObject(stub, (_i, state) => dump(state.storage.sql));
  expect(Object.keys(after)).toEqual(Object.keys(before));
  const others = (t: Tables) => Object.fromEntries(Object.entries(t).filter(([name]) => name !== 'events' && name !== 'meta'));
  const withRequest = (rows: Row[] = []) => rows.map((r) => ({ ...r, request_json: null })); // the column this code added
  expect(others(after)).toEqual({ ...others(before), live_answers: withRequest(before.live_answers), live_checkins: [] });
  expect(after.events).toEqual([]);
  expect(after.meta).toContainEqual({ k: 'schema_v', v: SCHEMA_VERSION });
  // The same tables and indexes as an object this code made.
  const made = (sql: SqlStorage) =>
    sql.exec(`SELECT type, name, sql FROM sqlite_master WHERE name NOT LIKE '\\_%' ESCAPE '\\' ORDER BY type, name`).toArray();
  const fresh = await runInDurableObject((await liveCourse(0)).stub, (_i, state) => made(state.storage.sql));
  expect(await runInDurableObject(stub, (_i, state) => made(state.storage.sql))).toEqual(fresh);

  // The class goes on: an old idempotency key still replays, new answers and the close reach both clients.
  expect(await (await answer(s1, q, { options: [opt(q, 'B')] }, key)).json()).toEqual(first);
  for (const s of [s2, s3]) expect((await answer(s, q, { options: [opt(q, 'B')] })).status).toBe(200);
  await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
  for (const socket of [upToDate, behind]) expect((await socket?.next('activity.closed'))?.seq).toBeGreaterThan(lastSeq);
  expect(upToDate?.messages.some((m) => m.type === 'snapshot')).toBe(false);
  expect(behind?.messages.filter((m) => m.type === 'snapshot')).toHaveLength(1);
  await drainAlarms(stub);
  expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 3 });

  // The next wake migrates nothing (it would empty the events), and a client that slept through the close replays it.
  await evictDurableObject(stub);
  const late = (await connect(lc, s2)).socket;
  const stored = (await runInDurableObject(stub, (_i, state) => dump(state.storage.sql))).events ?? [];
  const broadcast = stored.filter((e) => typeof e.audience === 'string' && !e.audience.startsWith('user:')).map((e) => Number(e.seq));
  late?.send('hello', { last_seq: Math.min(...broadcast) });
  expect((await late?.next('activity.settled'))?.data).toMatchObject({ activity_id: q.id });
  expect(late?.messages.some((m) => m.type === 'snapshot')).toBe(false);

  await drainAlarms(stub, { until: clock() + POLICY.LIVE_PURGE_AFTER + 60 * 60_000 });
  const purged = await runInDurableObject(stub, (_i, state) => dump(state.storage.sql));
  expect([purged.live_units, purged.live_answers, purged.live_submissions, purged.idem]).toEqual([[], [], [], []]);
});
