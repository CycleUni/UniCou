import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { POLICY } from '../../src/lib/policy';
import { createCourse, createUser } from '../helpers/fixtures';

async function file(owner: string, cid: string, status: string, createdAt: number) {
  const id = crypto.randomUUID();
  const key = `c/${cid}/answer_image/${id}`;
  await env.DB.prepare(
    `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at) VALUES (?, ?, ?, 'answer_image', ?, 'image/png', 1, ?, ?, ?)`,
  )
    .bind(id, owner, cid, key, status, createdAt, status === 'pending' ? null : createdAt)
    .run();
  await env.R2_FILES.put(key, new Uint8Array([1]));
  return { id, key };
}

describe('cleanup cron: files', () => {
  it('deletes pending uploads older than 24 h and orphaned files (row and object); keeps the rest', async () => {
    const u = await createUser({ role: 'teacher' });
    const cid = await createCourse(u);
    const t = Date.now();
    const stale = await file(u.id, cid, 'pending', t - POLICY.PENDING_UPLOAD_TTL - 1000);
    const fresh = await file(u.id, cid, 'pending', t);
    const orphan = await file(u.id, cid, 'orphaned', t);
    const kept = await file(u.id, cid, 'committed', t - 10 * POLICY.PENDING_UPLOAD_TTL);
    const report = await cleanup(env);
    expect(report.filesDeleted).toBeGreaterThanOrEqual(2);
    const ids = (
      await env.DB.prepare(`SELECT id FROM files WHERE id IN (?, ?, ?, ?)`)
        .bind(stale.id, fresh.id, orphan.id, kept.id)
        .all<{ id: string }>()
    ).results.map((r) => r.id);
    expect(ids.sort()).toEqual([fresh.id, kept.id].sort());
    expect(await env.R2_FILES.head(stale.key)).toBeNull();
    expect(await env.R2_FILES.head(orphan.key)).toBeNull();
    expect(await env.R2_FILES.head(kept.key)).not.toBeNull();
  });
});
