import { d1 } from '../pg';
/** SDD §15: queued → running → done in R2; redelivery is a no-op; failures are classified. */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch, getQueueResult } from 'cloudflare:test';
import { strFromU8, unzipSync } from 'fflate';
import { describe, expect, it } from 'vitest';
import worker from '../../src/index';
import { processExport } from '../../src/services/exports/exports';
import { call, fakeQueue, testEnv } from '../helpers/app';
import { checkIn, closeAndSettle, liveCourse, openSheet } from '../helpers/live';

async function deliver(body: unknown) {
  const batch = createMessageBatch('unicou-export', [{ id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body }]);
  const ctx = createExecutionContext();
  await worker.queue(batch, env, ctx);
  return getQueueResult(batch, ctx);
}

async function job(id: string) {
  return d1
    .prepare(`SELECT * FROM export_jobs WHERE id = ?`)
    .bind(id)
    .first<{ status: string; r2_key: string; row_count: number; file_name: string; expires_at: number; error_code: string | null }>();
}

describe('export consumer', () => {
  it('writes a BOM CSV to R2 and marks the job done with a 7-day expiry', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await closeAndSettle(lc, s.id);
    const q = fakeQueue();
    const created = await (
      await call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'attendance', format: 'csv' },
        headers: lc.staffHeaders,
        env: testEnv({ UNICOU_EXPORT_QUEUE: q.queue }),
      })
    ).json<{ id: string; status: string }>();
    expect(created.status).toBe('queued');
    expect(q.sent).toEqual([{ type: 'export', job_id: created.id, traceId: expect.any(String) as string }]);

    const result = await deliver({ type: 'export', job_id: created.id });
    expect(result.explicitAcks).toHaveLength(1);
    const row = await job(created.id);
    expect(row).toMatchObject({ status: 'done', row_count: 3 });
    expect(row?.file_name).toMatch(/^Course_點名_\d{8}-\d{4}\.csv$/);
    expect(row?.expires_at ?? 0).toBeGreaterThan(Date.now());
    const obj = await env.UNICOU_R2_EXPORTS.get(row?.r2_key ?? '');
    const bytes = new Uint8Array(await (obj?.arrayBuffer() ?? Promise.resolve(new ArrayBuffer(0))));
    expect([...bytes.slice(0, 3)]).toEqual([0xef, 0xbb, 0xbf]);

    // redelivery after done: no-op
    expect((await deliver({ type: 'export', job_id: created.id })).explicitAcks).toHaveLength(1);
    expect((await job(created.id))?.status).toBe('done');
  });

  it('xlsx grade summary is a valid workbook', async () => {
    const lc = await liveCourse(2);
    const created = await (
      await call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'grade_summary', format: 'xlsx' },
        headers: lc.staffHeaders,
        env: testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue }),
      })
    ).json<{ id: string }>();
    await deliver({ type: 'export', job_id: created.id });
    const row = await job(created.id);
    expect(row?.status).toBe('done');
    const obj = await env.UNICOU_R2_EXPORTS.get(row?.r2_key ?? '');
    const files = unzipSync(new Uint8Array(await (obj?.arrayBuffer() ?? Promise.resolve(new ArrayBuffer(0)))));
    const sheet = strFromU8(files['xl/worksheets/sheet1.xml'] ?? new Uint8Array());
    expect(sheet).toContain('出席率');
    expect(sheet.match(/<row>/g)?.length).toBe(3); // header + 2 students
  });

  it('a job whose activity is gone fails without retrying', async () => {
    const lc = await liveCourse(0);
    const id = crypto.randomUUID();
    await d1
      .prepare(
        `INSERT INTO export_jobs (id, course_id, requested_by, kind, format, params_json, created_at) VALUES (?, ?, ?, 'activity_result', 'csv', ?, 1)`,
      )
      .bind(id, lc.cid, lc.teacher.id, JSON.stringify({ activity_id: crypto.randomUUID() }))
      .run();
    expect(await processExport(env, id, 1)).toBe('done');
    expect(await job(id)).toMatchObject({ status: 'failed', error_code: 'export.errNotReady' });
  });

  it('claims only queued jobs: a running one (another consumer, or a crashed one) is skipped, not run twice', async () => {
    const lc = await liveCourse(0);
    const id = crypto.randomUUID();
    await d1
      .prepare(
        `INSERT INTO export_jobs (id, course_id, requested_by, kind, format, status, attempts, created_at) VALUES (?, ?, ?, 'grade_summary', 'csv', 'running', 1, ?)`,
      )
      .bind(id, lc.cid, lc.teacher.id, Date.now())
      .run();
    expect(await processExport(env, id, 1)).toBe('skip');
    expect(await d1.prepare(`SELECT status, attempts FROM export_jobs WHERE id = ?`).bind(id).first()).toEqual({
      status: 'running',
      attempts: 1,
    });
    // The queued one is claimed exactly once.
    await d1.prepare(`UPDATE export_jobs SET status = 'queued' WHERE id = ?`).bind(id).run();
    expect(await processExport(env, id, 1)).toBe('done');
    expect((await job(id))?.status).toBe('done');
    expect(await processExport(env, id, 2)).toBe('skip');
  });

  it('acks malformed messages instead of processing or retrying them', async () => {
    for (const body of [
      null,
      'x',
      { type: 'other' },
      { type: 'export' },
      { type: 'export', job_id: 5 },
      { type: 'stats_warm', routeId: 'r' },
    ]) {
      const result = await deliver(body);
      expect(result.explicitAcks).toHaveLength(1);
      expect(result.retryMessages).toHaveLength(0);
    }
  });
});
