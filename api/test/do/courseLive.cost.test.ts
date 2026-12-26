/**
 * Cost-shaped storage paths of CourseLive: the counts and lookups that run per check-in, per answer and
 * per reconnect must stay correct while reading or writing as little as they now do.
 */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { wsAllow, wsRatePersist } from '../../src/durable-objects/live/policies/wsRate';
import { Store, type AnswerRow, type CheckinRow, type UnitRow } from '../../src/durable-objects/live/store';
import { POLICY } from '../../src/lib/policy';
import { liveCourse } from '../helpers/live';

describe('ws rate window persistence', () => {
  it('persists only from half the limit, and the limit still closes the socket', () => {
    const { limit, windowMs } = POLICY.WS_MSG_LIMIT;
    expect(wsRatePersist({ start: 0, count: Math.ceil(limit / 2) - 1 })).toBe(false);
    expect(wsRatePersist({ start: 0, count: Math.ceil(limit / 2) })).toBe(true);
    let state = { start: 1_000, count: 0 };
    for (let i = 0; i < limit; i++) {
      const r = wsAllow(state, 1_000);
      expect(r.allowed).toBe(true);
      state = r.state;
    }
    expect(wsAllow(state, 1_000).allowed).toBe(false);
    // A new window starts clean.
    expect(wsAllow(state, 1_000 + windowMs)).toEqual({ allowed: true, state: { start: 1_000 + windowMs, count: 1 } });
  });
});

const checkin = (over: Partial<CheckinRow> & Pick<CheckinRow, 'user_id'>): CheckinRow => ({
  attendance_id: 'sheet-1',
  lseq: 1,
  status: 'on_time',
  leave_type: null,
  checked_in_at: 1,
  source: 'self',
  lat: null,
  lng: null,
  accuracy_m: null,
  distance_m: null,
  gps_flag: 'none',
  device_id: null,
  updated_by: over.user_id,
  updated_at: 1,
  rev: 1,
  mock_location: null,
  ...over,
});

const answer = (over: Partial<AnswerRow> & Pick<AnswerRow, 'item_id' | 'respondent_key'>): AnswerRow => ({
  run_no: 1,
  activity_id: 'act-1',
  id: `${over.item_id}-${over.respondent_key}`,
  submission_id: `sub-${over.respondent_key}`,
  lseq: 1,
  user_id: over.respondent_key.slice(2),
  group_id: null,
  answer_json: '{}',
  is_correct: null,
  submitted_at: 1,
  rev: 1,
  ...over,
});

const unit = (over: Partial<UnitRow> & Pick<UnitRow, 'unit_id' | 'kind'>): UnitRow => ({
  run_no: 1,
  phase: 'open',
  opened_at: 1,
  ends_at: null,
  hard_close_at: 1_000,
  effective_end_at: null,
  close_reason: null,
  sealed_at: null,
  sealed_count: null,
  sealed_rev_sum: null,
  sealed_sub_count: null,
  flush_step: null,
  flush_cursor: 0,
  flush_attempts: 0,
  next_retry_at: null,
  purge_after: null,
  phase_changed_at: 1,
  config_json: '{}',
  ...over,
});

describe('CourseLive storage cost paths', () => {
  it('statusCounts keeps its meaning in one scan: statuses, out-of-range, needs-review', async () => {
    const lc = await liveCourse(0);
    await runInDurableObject(lc.stub, (_i, state) => {
      const store = new Store(state.storage.sql);
      store.init();
      const rows: CheckinRow[] = [
        checkin({ user_id: 'u1', device_id: 'd1' }),
        checkin({ user_id: 'u2', status: 'late', gps_flag: 'out_of_range', device_id: 'd2' }),
        checkin({ user_id: 'u3', gps_flag: 'low_accuracy', device_id: 'd3' }),
        checkin({ user_id: 'u4', status: 'absent', device_id: 'd4', mock_location: 1 }),
        checkin({ user_id: 'u5', device_id: 'shared' }),
        checkin({ user_id: 'u6', device_id: 'shared' }),
        // Staff confirmed this one: a shared device alone no longer flags it.
        checkin({ user_id: 'u7', status: 'leave', gps_flag: 'confirmed', device_id: 'shared' }),
        checkin({ user_id: 'u8', status: 'late', gps_flag: 'out_of_range', device_id: 'd8' }),
        // The same device on another sheet is not shared on this one.
        checkin({ user_id: 'u1', attendance_id: 'sheet-2', device_id: 'shared' }),
      ];
      for (const r of rows) store.upsertCheckin(r);
      expect(store.statusCounts('sheet-1')).toEqual({
        on_time: 4,
        late: 2,
        absent: 1,
        leave: 1,
        out_of_range: 2,
        needs_review: 6,
      });
      expect(store.statusCounts('sheet-2')).toEqual({ on_time: 1, out_of_range: 0, needs_review: 0 });
      expect(store.statusCounts('no-sheet')).toEqual({ out_of_range: 0, needs_review: 0 });
    });
  });

  it('next() block-allocates: monotonic, meta is the ceiling, a fresh Store never reuses a value', async () => {
    const lc = await liveCourse(0);
    await runInDurableObject(lc.stub, (_i, state) => {
      const store = new Store(state.storage.sql);
      store.init();
      const a = store.next('seq');
      const b = store.next('seq');
      expect(b).toBe(a + 1);
      // Meta holds the reserved ceiling, ahead of the values handed out.
      expect(Number(store.meta('seq'))).toBeGreaterThan(b);
      const ceiling = Number(store.meta('seq'));
      for (let i = 0; i < 200; i++) expect(store.next('seq')).toBe(b + 1 + i);
      expect(Number(store.meta('seq'))).toBeGreaterThan(ceiling);
      // A wake builds a new Store over the same storage: it resumes above the ceiling, skipping the tail.
      const last = store.next('lseq');
      expect(new Store(state.storage.sql).next('lseq')).toBeGreaterThan(last);
      // The newest stored event is what resume stamps, not the ceiling.
      store.appendEvent(5, 'activity.updated', 'all', {}, 1, 10, 50);
      store.appendEvent(9, 'answer.accepted', 'user:u1', {}, 1, 10, 50);
      expect(store.lastEventSeq()).toBe(9);
    });
  });

  it('answersFor reads one respondent and respondentCount counts distinct respondents', async () => {
    const lc = await liveCourse(0);
    await runInDurableObject(lc.stub, (_i, state) => {
      const store = new Store(state.storage.sql);
      store.init();
      store.upsertAnswer(answer({ item_id: 'i1', respondent_key: 'u:u1' }));
      store.upsertAnswer(answer({ item_id: 'i2', respondent_key: 'u:u1' }));
      store.upsertAnswer(answer({ item_id: 'i1', respondent_key: 'u:u2' }));
      store.upsertAnswer(answer({ item_id: 'i1', respondent_key: 'g:g1', user_id: 'u3', group_id: 'g1' }));
      store.upsertAnswer(answer({ item_id: 'i1', respondent_key: 'u:u9', activity_id: 'act-2' }));
      expect(store.answersFor('act-1', 1, 'u:u1').map((a) => a.item_id)).toEqual(['i1', 'i2']);
      expect(store.answersFor('act-1', 1, 'u:nobody')).toEqual([]);
      expect(store.respondentCount('act-1', 1)).toBe(3);
      expect(store.respondentCount('act-1', 2)).toBe(0);
    });
  });

  it('extendIdle only moves an open activity deadline later', async () => {
    const lc = await liveCourse(0);
    await runInDurableObject(lc.stub, (_i, state) => {
      const store = new Store(state.storage.sql);
      store.init();
      store.insertUnit(unit({ unit_id: 'act-1', kind: 'activity' }));
      store.insertUnit(unit({ unit_id: 'sheet-1', kind: 'attendance' }));
      store.extendIdle('act-1', 100_000);
      expect(store.unit('act-1')?.hard_close_at).toBe(100_000);
      store.extendIdle('act-1', 90_000);
      expect(store.unit('act-1')?.hard_close_at).toBe(100_000);
      // Less than a minute later: not worth a row.
      store.extendIdle('act-1', 159_999);
      expect(store.unit('act-1')?.hard_close_at).toBe(100_000);
      store.extendIdle('act-1', 160_000);
      expect(store.unit('act-1')?.hard_close_at).toBe(160_000);
      store.patchUnit('act-1', { phase: 'closing' });
      store.extendIdle('act-1', 900_000);
      expect(store.unit('act-1')?.hard_close_at).toBe(160_000);
      store.extendIdle('sheet-1', 900_000);
      expect(store.unit('sheet-1')?.hard_close_at).toBe(1_000);
    });
  });

  it('one person costs one row a table, and one more when the unit is purged', async () => {
    const lc = await liveCourse(0);
    await runInDurableObject(lc.stub, (_i, state) => {
      const written = (sql: string, ...args: SqlStorageValue[]) => state.storage.sql.exec(sql, ...args).rowsWritten;
      const values = (r: object) => Object.values(r) as SqlStorageValue[];
      const insert = (table: string, r: object) =>
        written(
          `INSERT INTO ${table} (${Object.keys(r).join(', ')}) VALUES (${Object.keys(r)
            .map(() => '?')
            .join(', ')})`,
          ...values(r),
        );
      const idem = { user_id: 'u1', key: 'k', unit_id: 'act-1', hash: 'h', response_json: '{}', expires_at: 1 };
      const sub = { activity_id: 'act-1', run_no: 1, respondent_key: 'u:u1', id: 's', lseq: 1, user_id: 'u1', status: 'submitted', rev: 1 };
      expect({
        checkin: insert('live_checkins', checkin({ user_id: 'u1' })),
        submission: insert('live_submissions', sub),
        answer: insert('live_answers', answer({ item_id: 'i1', respondent_key: 'u:u1' })),
        idem: insert('idem', idem),
        meta: insert('meta', { k: 'x', v: '1' }),
      }).toEqual({ checkin: 1, submission: 1, answer: 1, idem: 1, meta: 1 });
      const purge = (table: string) => written(`DELETE FROM ${table} WHERE activity_id = 'act-1'`);
      expect([purge('live_answers'), purge('live_submissions')]).toEqual([1, 1]);
    });
  });

  it('a peer score, a vote, a question, a draft and a window cost one row each, written, changed or deleted', async () => {
    const lc = await liveCourse(0);
    await runInDurableObject(lc.stub, (_i, state) => {
      const rows: Record<string, [insert: string, change: string]> = {
        live_peer_reviews: [
          `(activity_id, run_no, reviewer_id, target_key, criterion_id, id, lseq, score, submitted_at, rev) VALUES ('a', 1, 'u', 'g:g', 'c', 'r', 1, 4, 1, 1)`,
          `lseq = 2, score = 5, rev = 2`,
        ],
        live_peer_targets: [`(activity_id, run_no, group_id, opened_at, lseq) VALUES ('a', 1, 'g', 1, 1)`, `closed_at = 2, lseq = 2`],
        live_qa_question: [`(id, user_id, text, created_at) VALUES ('q', 'u', 'Why?', 1)`, `votes = 1, dirty = 1`],
        live_qa_vote: [`(question_id, user_id) VALUES ('q', 'u')`, ``],
        live_exam_drafts: [
          `(activity_id, run_no, user_id, answers_json, seq, saved_at) VALUES ('a', 1, 'u', '[]', 1, 1)`,
          `answers_json = '[1]', seq = 2, saved_at = 2`,
        ],
        live_exam_windows: [`(activity_id, run_no, user_id, extra_sec) VALUES ('a', 1, 'u', 60)`, `extra_sec = 120`],
        live_monitor_away: [`(activity_id, user_id, run_no, at) VALUES ('a', 'u', 1, 1)`, `at = 2`],
      };
      const written = (sql: string) => state.storage.sql.exec(sql).rowsWritten;
      for (const [table, [insert, change]] of Object.entries(rows)) {
        const cost = [written(`INSERT INTO ${table} ${insert}`), change && written(`UPDATE ${table} SET ${change}`)];
        expect([table, ...cost, written(`DELETE FROM ${table}`)]).toEqual([table, 1, change && 1, 1]);
      }
    });
  });

  it('converts the rowid tables of an object older code made, rows and added columns included', async () => {
    const lc = await liveCourse(0);
    await runInDurableObject(lc.stub, (_i, state) => {
      const { sql } = state.storage;
      sql.exec(`DROP TABLE live_answers`);
      sql.exec(`CREATE TABLE live_answers (item_id TEXT NOT NULL, run_no INTEGER NOT NULL, respondent_key TEXT NOT NULL, activity_id TEXT NOT NULL,
        id TEXT NOT NULL, submission_id TEXT NOT NULL, lseq INTEGER NOT NULL, user_id TEXT NOT NULL, group_id TEXT, answer_json TEXT NOT NULL,
        is_correct INTEGER, submitted_at INTEGER NOT NULL, rev INTEGER NOT NULL, score REAL, PRIMARY KEY (item_id, run_no, respondent_key))`);
      sql.exec(`CREATE INDEX ix_la_lseq ON live_answers (activity_id, lseq)`);
      sql.exec(`CREATE INDEX ix_la_sub ON live_answers (activity_id, submitted_at, id)`);
      const store = new Store(sql);
      const before = [
        answer({ item_id: 'i1', respondent_key: 'u:u1', score: 2.5 }),
        answer({ item_id: 'i1', respondent_key: 'u:u2', lseq: 2 }),
      ];
      for (const r of before)
        sql.exec(
          `INSERT INTO live_answers (${Object.keys(r).join(', ')}) VALUES (${Object.keys(r)
            .map(() => '?')
            .join(', ')})`,
          ...(Object.values(r) as SqlStorageValue[]),
        );
      store.setMeta('kept', 'yes');
      store.init();
      const made = sql.exec<{ sql: string }>(`SELECT sql FROM sqlite_master WHERE name = 'live_answers'`).one().sql;
      expect(made).toContain('WITHOUT ROWID');
      expect(sql.exec(`SELECT name FROM sqlite_master WHERE name LIKE '%_rowid' OR name LIKE 'ix_la_%'`).toArray()).toEqual([]);
      expect(store.answers('act-1', 1)).toEqual([before[0], { ...before[1], score: null }]);
      expect(store.meta('kept')).toBe('yes');
      // Running it again changes nothing.
      store.init();
      expect(store.answers('act-1', 1)).toHaveLength(2);
    });
  });
});
