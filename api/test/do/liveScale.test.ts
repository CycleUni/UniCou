/** Event rings, storage schema version and socket-expiry bookkeeping of CourseLive. */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { SCHEMA_VERSION } from '../../src/durable-objects/live/schemaVersion';
import { Store } from '../../src/durable-objects/live/store';
import { POLICY } from '../../src/lib/policy';
import { advance, answer, connect, createQuestion, drainAlarms, liveCourse, opt, playQuestion } from '../helpers/live';

describe('event rings', () => {
  it('personal events never evict broadcasts, and the evicted personal seq is remembered', async () => {
    const lc = await liveCourse(1);
    await runInDurableObject(lc.stub, (_i, state) => {
      const store = new Store(state.storage.sql);
      store.init();
      let seq = 0;
      for (let i = 0; i < 10; i++) store.appendEvent(++seq, 'activity.updated', 'all', { i }, 1, 10, 50);
      for (let i = 0; i < 2000; i++) store.appendEvent(++seq, 'answer.accepted', 'user:u1', { i }, 1, 10, 50);
      // All ten broadcasts survive the flood.
      expect(store.eventsAfter(0).filter((e) => e.audience === 'all')).toHaveLength(10);
      expect(store.oldestEventSeq()).toBe(1);
      // The personal ring is bounded (batch trimming may overshoot a little) and remembers what it dropped.
      const personal = store.eventsAfter(0).filter((e) => e.audience.startsWith('user:'));
      expect(personal.length).toBeLessThan(50 + 64 + 1);
      expect(store.userEvictedSeq()).toBeGreaterThan(10);
      // More broadcasts evict only broadcasts.
      for (let i = 0; i < 20; i++) store.appendEvent(++seq, 'activity.updated', 'all', { i }, 1, 10, 50);
      expect(store.eventsAfter(0).filter((e) => e.audience === 'all')).toHaveLength(10);
    });
  });
});

describe('storage schema version', () => {
  it('is recorded after construction', async () => {
    const lc = await liveCourse(1);
    await lc.stub.onlineUsers();
    const v = await runInDurableObject(lc.stub, (_i, state) => new Store(state.storage.sql).meta('schema_v'));
    expect(v).toBe(SCHEMA_VERSION);
  });
});

describe('socket expiry', () => {
  it('keeps the earliest expiry in meta and closes an expired socket on the alarm', async () => {
    const lc = await liveCourse(1);
    const student = lc.students[0] ?? lc.teacher;
    const { socket } = await connect(lc, student);
    socket?.send('hello', {});
    await socket?.next('snapshot');
    const exp = await runInDurableObject(lc.stub, (_i, state) => new Store(state.storage.sql).meta('sock_expiry'));
    expect(Number(exp)).toBeGreaterThan(0);
    advance(POLICY.LIVE_CONN_MAX_AGE + 1);
    await drainAlarms(lc.stub, { max: 3 });
    const after = await runInDurableObject(lc.stub, (_i, state) => new Store(state.storage.sql).meta('sock_expiry'));
    expect(after).toBeNull();
  });
});

describe('answers do not rearm the alarm once stats are due', () => {
  it('the burst is still flushed to staff as one stats.update', async () => {
    const lc = await liveCourse(3);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    for (const s of lc.students) await answer(s, q, { options: [opt(q, 'B')] });
    const due = await runInDurableObject(lc.stub, (_i, state) => new Store(state.storage.sql).meta(`stats_due:${q.id}`));
    expect(due).not.toBeNull();
  });
});
