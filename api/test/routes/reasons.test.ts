/**
 * One-line reasons next to choice answers (SDD §22.54.3): stored with the answer, never sent back with it, and listed
 * for staff only once the question is closed, without anything that says who wrote them.
 */
import { describe, expect, it } from 'vitest';
import { anonymousReasons } from '../../src/services/learning/reasons';
import { call } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { connect, createQuestion, drainAlarms, liveCourse, opt, playQuestion, type LiveCourse, type Question } from '../helpers/live';

async function ok<T>(res: Response): Promise<T> {
  if (res.status !== 200) throw new Error(`${res.status} ${await res.text()}`);
  return res.json<T>();
}

async function vote(s: TestUser, q: Question, label: string, reason?: string) {
  return call('POST', `/activities/${q.id}/responses`, {
    body: { item_id: q.items[0]?.id, answer: { options: [opt(q, label)] }, ...(reason === undefined ? {} : { reason }) },
    headers: { ...(await bearer(s)), 'Idempotency-Key': crypto.randomUUID() },
  });
}

const ask = async (lc: LiveCourse, q: Question, enabled: boolean) =>
  ok(await call('PUT', `/activities/${q.id}/reasons`, { body: { enabled }, headers: lc.staffHeaders }));

interface Report {
  enabled: boolean;
  count: number | null;
  results: { reason: string; option_ids: string[] | null }[];
}
const reasons = async (lc: LiveCourse, q: Question) =>
  ok<Report>(await call('GET', `/activities/${q.id}/reasons`, { headers: lc.staffHeaders }));

async function close(lc: LiveCourse, q: Question) {
  await ok(await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders }));
  await drainAlarms(lc.stub);
}

describe('reasons', () => {
  it('lists them after the close with no identity, and keeps them out of every per-answer response', async () => {
    const lc = await liveCourse(5);
    const q = await createQuestion(lc);
    await ask(lc, q, true);
    await playQuestion(lc, q);
    const [s1, s2, s3, s4, s5] = lc.students as [TestUser, TestUser, TestUser, TestUser, TestUser];
    await ok(await vote(s1, q, 'A', '理由甲'));
    await ok(await vote(s2, q, 'A', '理由乙'));
    await ok(await vote(s3, q, 'A', '  理由丙  '));
    await ok(await vote(s4, q, 'B', '理由丁'));
    await ok(await vote(s5, q, 'B', ''));

    // Nothing while the question is open.
    expect(await reasons(lc, q)).toMatchObject({ enabled: true, count: null, results: [] });
    const staffRows = await (await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders })).text();
    expect(staffRows).not.toContain('理由');

    // A student reads their own reason and nobody else's.
    const mine = await (await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s1) })).text();
    expect(mine).toContain('理由甲');
    expect(mine).not.toContain('理由乙');
    expect((await call('GET', `/activities/${q.id}/reasons`, { headers: await bearer(s1) })).status).toBe(403);

    await close(lc, q);
    const report = await reasons(lc, q);
    expect(report.count).toBe(4);
    expect(report.results.map((r) => r.reason).sort()).toEqual(['理由丁', '理由丙', '理由乙', '理由甲'].sort());
    // Only reason and options: no user, response, name or time.
    for (const r of report.results) expect(Object.keys(r).sort()).toEqual(['option_ids', 'reason']);
    // The single B voter would be named by the option, so it is blank, and A is blanked with it.
    expect(report.results.every((r) => r.option_ids === null)).toBe(true);
    const raw = JSON.stringify(report);
    for (const s of lc.students) expect(raw).not.toContain(s.id);

    for (const path of ['responses', 'review']) {
      const body = await (await call('GET', `/activities/${q.id}/${path}`, { headers: lc.staffHeaders })).text();
      expect(body).not.toContain('理由');
    }
  });

  it('ignores a reason the question did not ask for, and refuses one over 30 characters', async () => {
    const lc = await liveCourse(3);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const [s1, s2] = lc.students as [TestUser, TestUser];
    await ok(await vote(s1, q, 'A', '沒有人問'));
    expect((await vote(s2, q, 'A', '字'.repeat(31))).status).toBe(400);
    const mine = await (await call('GET', `/activities/${q.id}/my-response`, { headers: await bearer(s1) })).text();
    expect(mine).not.toContain('沒有人問');

    // Switched on while the question is up.
    await ask(lc, q, true);
    await ok(await vote(s2, q, 'A', '字'.repeat(30)));
    await close(lc, q);
    // One reason is fewer than the minimum: counted, not shown.
    expect(await reasons(lc, q)).toMatchObject({ count: 1, results: [] });
  });

  it('tells students whether to show the field, when the question opens and when it is switched on later', async () => {
    const lc = await liveCourse(2);
    const [s1, s2] = lc.students as [TestUser, TestUser];
    const asked = await createQuestion(lc);
    await ask(lc, asked, true);
    await playQuestion(lc, asked);
    const first = await connect(lc, s1);
    if (!first.socket) throw new Error('socket');
    first.socket.send('hello', {});
    expect(JSON.stringify(await first.socket.next('snapshot'))).toContain('"reason":true');

    const later = await createQuestion(lc);
    await playQuestion(lc, later);
    const w = (await connect(lc, s2)).socket;
    if (!w) throw new Error('socket');
    w.send('hello', {});
    await w.next('snapshot');
    await ask(lc, later, true);
    expect(await w.next('activity.updated')).toMatchObject({ data: { activity_id: later.id, reason: true } });
  });

  it('keeps the reason of the first vote when the second vote after a discussion has none', async () => {
    const lc = await liveCourse(3);
    const q = await createQuestion(lc);
    await ask(lc, q, true);
    await playQuestion(lc, q, { duration_sec: 60 });
    const [s1, s2, s3] = lc.students as [TestUser, TestUser, TestUser];
    await ok(await vote(s1, q, 'A', '第一輪甲'));
    await ok(await vote(s2, q, 'A', '第一輪乙'));
    await ok(await vote(s3, q, 'A', '第一輪丙'));
    const rounds = (body: Record<string, unknown>) => call('POST', `/activities/${q.id}/rounds`, { body, headers: lc.staffHeaders });
    await ok(await rounds({ action: 'discuss' }));
    await ok(await rounds({ action: 'revote' }));
    await ok(await vote(s1, q, 'B'));
    await ok(await vote(s2, q, 'B', '第二輪乙'));
    await close(lc, q);
    const report = await reasons(lc, q);
    expect(report.results.map((r) => r.reason).sort()).toEqual(['第一輪丙', '第一輪甲', '第二輪乙'].sort());
  });

  it('shows options only where enough reasons share them', () => {
    const rows = (n: number, options: string[]) => Array.from({ length: n }, (_, i) => ({ reason: `${options.join('')}${i}`, options }));
    const shown = (input: { reason: string; options: string[] }[]) => anonymousReasons(input).filter((r) => r.option_ids !== null).length;
    expect(shown([...rows(4, ['a']), ...rows(3, ['b'])])).toBe(7);
    expect(shown([...rows(4, ['a']), ...rows(3, ['b']), ...rows(3, ['c'])])).toBe(10);
    // Two left over: the smallest shown choice joins them.
    expect(shown([...rows(4, ['a']), ...rows(3, ['b']), ...rows(2, ['c'])])).toBe(4);
    // Three left over are already enough to hide in.
    expect(shown([...rows(4, ['a']), ...rows(2, ['b']), ...rows(1, ['c'])])).toBe(4);
  });
});
