/** M4-B06: audit covers exports (request + download), uploads, grade-affecting overrides and roster imports. */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import worker from '../../src/index';
import { call, fakeEmailQueue, testEnv } from '../helpers/app';
import { checkIn, closeAndSettle, liveCourse, openSheet, uploadFile } from '../helpers/live';

async function actions(courseId: string): Promise<string[]> {
  return (
    await env.UNICOU_DB.prepare(`SELECT action, details_json FROM audit_events WHERE course_id = ? ORDER BY created_at, id`)
      .bind(courseId)
      .all<{ action: string }>()
  ).results.map((r) => r.action);
}

describe('audit coverage', () => {
  it('records exports, downloads, uploads, overrides and imports — without secrets or addresses', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const s = await openSheet(lc);
    await checkIn(lc, st, s.id);
    await closeAndSettle(lc, s.id);
    await call('PATCH', `/attendance/${s.id}/records/${st.id}`, {
      body: { rev: 1, status: 'leave', leave_type: '病假' },
      headers: lc.staffHeaders,
    });
    await uploadFile(lc, st, 'assignment_submission');
    const p = await (
      await call('POST', `/courses/${lc.cid}/roster-imports`, {
        body: { csv: `email\nau-${crypto.randomUUID()}@school.edu` },
        headers: lc.staffHeaders,
      })
    ).json<{ import_id: string }>();
    await call('POST', `/roster-imports/${p.import_id}/commit`, {
      headers: lc.staffHeaders,
      env: testEnv({ UNICOU_EMAIL_QUEUE: fakeEmailQueue().queue }),
    });
    const job = await (
      await call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'attendance' },
        headers: lc.staffHeaders,
        env: testEnv({ UNICOU_EXPORT_QUEUE: fakeEmailQueue().queue }),
      })
    ).json<{ id: string }>();
    const batch = createMessageBatch('unicou-export', [
      { id: 'm', timestamp: new Date(), attempts: 1, body: { type: 'export', job_id: job.id } },
    ]);
    await worker.queue(batch, env, createExecutionContext());
    await call('GET', `/exports/${job.id}/download`, { headers: lc.staffHeaders });

    const acts = await actions(lc.cid);
    for (const a of ['attendance.create', 'attendance.override', 'file.upload', 'roster.import', 'export.request', 'export.download'])
      expect(acts, a).toContain(a);
    const raw = JSON.stringify(
      (await env.UNICOU_DB.prepare(`SELECT details_json FROM audit_events WHERE course_id = ?`).bind(lc.cid).all()).results,
    );
    expect(raw).not.toMatch(/@school\.edu|password|token|lat|lng/i);
  });
});
