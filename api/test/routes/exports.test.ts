import { d1 } from '../pg';
/** POST/GET /courses/{cid}/exports, GET /exports/{eid}/download (T-ATT-07, T-GRD-05/06, T-LIVE-12). */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import worker from '../../src/index';
import { POLICY } from '../../src/lib/policy';
import { contentDisposition, exportFileName } from '../../src/services/exports/exports';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { answer, createQuestion, drainAlarms, liveCourse, opt, playQuestion } from '../helpers/live';

const quiet = () => testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue });

async function runJob(id: string) {
  const batch = createMessageBatch('unicou-export', [
    { id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body: { type: 'export', job_id: id } },
  ]);
  const ctx = createExecutionContext();
  await worker.queue(batch, env, ctx);
}

describe('export routes', () => {
  it('activity_result is 409 while settling, exports after close, and anonymous exports carry no identity', async () => {
    const lc = await liveCourse(2);
    const q = await createQuestion(lc, { anonymous: true });
    await playQuestion(lc, q);
    for (const s of lc.students) await answer(s, q, { options: [opt(q, 'B')] });
    const early = await call('POST', `/courses/${lc.cid}/exports`, {
      body: { kind: 'activity_result', params: { activity_id: q.id } },
      headers: lc.staffHeaders,
      env: quiet(),
    });
    expect(await errCode(early)).toBe('live.errSettling');
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    const created = await (
      await call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'activity_result', params: { activity_id: q.id } },
        headers: lc.staffHeaders,
        env: quiet(),
      })
    ).json<{ id: string }>();
    await runJob(created.id);
    const dl = await call('GET', `/exports/${created.id}/download`, { headers: lc.staffHeaders });
    expect(dl.status).toBe(200);
    expect(dl.headers.get('Content-Disposition')).toMatch(/filename\*=UTF-8''/);
    const text = await dl.text();
    expect(text).toContain('題目,回答,是否正確,送出時間');
    for (const s of lc.students) expect(text).not.toContain(s.email);
    expect(text).not.toContain('User ');
  });

  it('lists jobs; not-ready and expired downloads are refused; students cannot export', async () => {
    const lc = await liveCourse(1);
    const created = await (
      await call('POST', `/courses/${lc.cid}/exports`, { body: { kind: 'attendance' }, headers: lc.staffHeaders, env: quiet() })
    ).json<{ id: string }>();
    expect(await errCode(await call('GET', `/exports/${created.id}/download`, { headers: lc.staffHeaders }))).toBe('export.errNotReady');
    await runJob(created.id);
    await d1.prepare(`UPDATE export_jobs SET expires_at = 1 WHERE id = ?`).bind(created.id).run();
    const gone = await call('GET', `/exports/${created.id}/download`, { headers: lc.staffHeaders });
    expect(gone.status).toBe(410);
    const list = await (
      await call('GET', `/courses/${lc.cid}/exports`, { headers: lc.staffHeaders })
    ).json<{ results: { id: string }[] }>();
    expect(list.results.map((r) => r.id)).toEqual([created.id]);
    expect(
      (
        await call('POST', `/courses/${lc.cid}/exports`, {
          body: { kind: 'attendance' },
          headers: await bearer(lc.students[0] ?? lc.teacher),
          env: quiet(),
        })
      ).status,
    ).toBe(403);
    expect(
      (await call('POST', `/courses/${lc.cid}/exports`, { body: { kind: 'homework_zip' }, headers: lc.staffHeaders, env: quiet() })).status,
    ).toBe(400);
  });

  it('is limited to EXPORT_LIMIT per hour per user', async () => {
    const lc = await liveCourse(0);
    const e = testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue, RATE_LIMIT_IN_TEST: '1' });
    for (let i = 0; i < POLICY.EXPORT_LIMIT.limit; i++)
      expect(
        (await call('POST', `/courses/${lc.cid}/exports`, { body: { kind: 'attendance' }, headers: lc.staffHeaders, env: e })).status,
      ).toBe(202);
    expect(
      (await call('POST', `/courses/${lc.cid}/exports`, { body: { kind: 'attendance' }, headers: lc.staffHeaders, env: e })).status,
    ).toBe(429);
  });

  it('file names follow <課程名>_<類型>_<YYYYMMDD-HHmm> with RFC 5987 encoding', () => {
    const name = exportFileName('微積分/甲班', 'grade_summary', 'csv', Date.UTC(2026, 10, 20, 1, 5));
    expect(name).toBe('微積分_甲班_成績總表_20261120-0905.csv');
    const cd = contentDisposition(name);
    expect(cd).toMatch(/^attachment; filename="[\x20-\x7e]+_20261120-0905\.csv"; /); // ASCII fallback
    expect(cd.endsWith(`filename*=UTF-8''${encodeURIComponent(name)}`)).toBe(true);
  });
});
