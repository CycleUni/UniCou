/** SDD §12.2 #3: every write that changes grade statistics bumps courses.stats_rev. */
import { env } from 'cloudflare:workers';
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
  (await env.UNICOU_DB.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(cid).first<{ stats_rev: number }>())?.stats_rev ?? 0;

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
