import { d1 } from '../pg';
/** SDD §12.2 #3: every write that changes grade statistics bumps courses.stats_rev. */
import { env } from 'cloudflare:workers';
import postgres from 'postgres';
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { createUser } from '../helpers/fixtures';
import {
  answer,
  checkIn,
  closeAndSettle,
  createQuestion,
  drainAlarms,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
  type LiveCourse,
} from '../helpers/live';

const rev = async (cid: string) =>
  (await d1.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(cid).first<{ stats_rev: number }>())?.stats_rev ?? 0;

async function bumps(lc: LiveCourse, fn: () => Promise<unknown>): Promise<number> {
  const before = await rev(lc.cid);
  await fn();
  return (await rev(lc.cid)) - before;
}

describe('stats_rev audit', () => {
  it('attendance: settle, closed override, manual sheet, delete closed', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc);
    await checkIn(lc, st, s.id);
    expect(await bumps(lc, () => closeAndSettle(lc, s.id))).toBe(1);
    expect(
      await bumps(lc, () =>
        call('PATCH', `/attendance/${s.id}/records/${st.id}`, { body: { rev: 1, status: 'late' }, headers: lc.staffHeaders }),
      ),
    ).toBe(1);
    expect(await bumps(lc, () => openSheet(lc, { mode: 'manual' }))).toBe(1);
    expect(await bumps(lc, () => call('DELETE', `/attendance/${s.id}`, { headers: lc.staffHeaders }))).toBe(1);
  });

  it('activities: settle, re-open, delete closed', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await answer(lc.students[0] ?? lc.teacher, q, { options: [opt(q, 'B')] });
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    expect(await bumps(lc, () => drainAlarms(lc.stub))).toBe(1);
    expect(await bumps(lc, () => playQuestion(lc, q))).toBe(1);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect(await bumps(lc, () => call('DELETE', `/activities/${q.id}`, { headers: lc.staffHeaders }))).toBe(1);
  });

  it('an exam published while its settle is being written', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc, { kind: 'exam' }, { points: 1 });
    await playQuestion(lc, q);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    const waiting = async (n: number) => {
      for (let i = 0; i < 100; i++) {
        const row = await d1
          .prepare(`SELECT COUNT(*) AS n FROM pg_stat_activity WHERE datname = current_database() AND wait_event_type = 'Lock'`)
          .first<{ n: number }>();
        if ((row?.n ?? 0) >= n) return;
        await new Promise((r) => setTimeout(r, 50));
      }
      throw new Error(`fewer than ${n} waited`);
    };
    // The settle has written `closed`, unpublished, and waits for the course row; the publishing waits in the live object for the settle.
    const other = postgres(env.UNICOU_DB.connectionString, { max: 1, fetch_types: false });
    await other.unsafe('BEGIN');
    await other.unsafe(`SELECT 1 FROM courses WHERE id = $1 FOR NO KEY UPDATE`, [lc.cid]);
    const bumped = await bumps(lc, async () => {
      const settled = drainAlarms(lc.stub);
      await waiting(1);
      const published = call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: lc.staffHeaders });
      expect(await Promise.race([published, scheduler.wait(300).then(() => 'waits')])).toBe('waits');
      await other.unsafe('COMMIT');
      await other.end();
      await settled;
      expect((await published).status).toBe(200);
    });
    expect(await d1.prepare(`SELECT status, revealed FROM activities WHERE id = ?`).bind(q.id).first()).toEqual({
      status: 'closed',
      revealed: 1,
    });
    // Once for the settle, once more for the publishing.
    expect(bumped).toBe(2);
  });

  it('roster: add, remove, join by code, import', async () => {
    const lc = await liveCourse(0);
    const u = await createUser();
    expect(await bumps(lc, () => call('POST', `/courses/${lc.cid}/members`, { body: { email: u.email }, headers: lc.staffHeaders }))).toBe(
      1,
    );
    expect(await bumps(lc, () => call('DELETE', `/courses/${lc.cid}/members/${u.id}`, { headers: lc.staffHeaders }))).toBe(1);
    const code = (await (await call('POST', `/courses/${lc.cid}/join-code`, { headers: lc.staffHeaders })).json<{ join_code: string }>())
      .join_code;
    const j = await createUser();
    const { bearer } = await import('../helpers/fixtures');
    const jh = await bearer(j);
    expect(await bumps(lc, () => call('POST', '/courses/join', { body: { code }, headers: jh }))).toBe(1);
    const p = await (
      await call('POST', `/courses/${lc.cid}/roster-imports`, {
        body: { csv: `email\nimp-${crypto.randomUUID()}@school.edu` },
        headers: lc.staffHeaders,
      })
    ).json<{ import_id: string }>();
    expect(await bumps(lc, () => call('POST', `/roster-imports/${p.import_id}/commit`, { headers: lc.staffHeaders }))).toBe(1);
  });

  it('reads and live-only changes do not bump', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc);
    expect(await bumps(lc, () => checkIn(lc, lc.students[0] ?? lc.teacher, s.id))).toBe(0);
    expect(await bumps(lc, () => call('GET', `/courses/${lc.cid}/stats/summary`, { headers: lc.staffHeaders }))).toBe(0);
  });
});
