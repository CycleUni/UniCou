import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { POLICY } from '../../src/lib/policy';
import { createCourse, createUser } from '../helpers/fixtures';

async function file(owner: string, cid: string, status: string, createdAt: number) {
  const id = crypto.randomUUID();
  const key = `c/${cid}/answer_image/${id}`;
  await env.UNICOU_DB.prepare(
    `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at) VALUES (?, ?, ?, 'answer_image', ?, 'image/png', 1, ?, ?, ?)`,
  )
    .bind(id, owner, cid, key, status, createdAt, status === 'pending' ? null : createdAt)
    .run();
  await env.UNICOU_R2_FILES.put(key, new Uint8Array([1]));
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
      await env.UNICOU_DB.prepare(`SELECT id FROM files WHERE id IN (?, ?, ?, ?)`)
        .bind(stale.id, fresh.id, orphan.id, kept.id)
        .all<{ id: string }>()
    ).results.map((r) => r.id);
    expect(ids.sort()).toEqual([fresh.id, kept.id].sort());
    expect(await env.UNICOU_R2_FILES.head(stale.key)).toBeNull();
    expect(await env.UNICOU_R2_FILES.head(orphan.key)).toBeNull();
    expect(await env.UNICOU_R2_FILES.head(kept.key)).not.toBeNull();
  });
});

describe('cleanup cron: expired rows', () => {
  it('deletes expired refresh / one-time tokens, stale roster previews and audit past retention; keeps live ones', async () => {
    const u = await createUser({ role: 'teacher' });
    const cid = await createCourse(u);
    const t = Date.now();
    const id = () => crypto.randomUUID();
    const [rtOld, rtLive, ottOld, ottLive, riOld, riRecent, auOld, auLive] = [id(), id(), id(), id(), id(), id(), id(), id()];
    const rt = (jti: string, exp: number) =>
      env.UNICOU_DB.prepare(
        `INSERT INTO refresh_tokens (jti, user_id, family_id, client_kind, issued_at, expires_at, revoked_at) VALUES (?, ?, ?, 'native', ?, ?, ?)`,
      ).bind(jti, u.id, id(), t - 1000, exp, t - 500);
    const ott = (oid: string, exp: number) =>
      env.UNICOU_DB.prepare(
        `INSERT INTO one_time_tokens (id, user_id, purpose, token_hash, expires_at, created_at) VALUES (?, ?, 'reset_password', ?, ?, ?)`,
      ).bind(oid, u.id, id(), exp, t - 1000);
    const ri = (rid: string, exp: number) =>
      env.UNICOU_DB.prepare(
        `INSERT INTO roster_imports (id, course_id, created_by, rows_json, summary_json, status, expires_at, created_at) VALUES (?, ?, ?, '[]', '{}', 'preview', ?, ?)`,
      ).bind(rid, cid, u.id, exp, exp - 1000);
    const au = (aid: string, at: number) =>
      env.UNICOU_DB.prepare(`INSERT INTO audit_events (id, actor_id, action, created_at) VALUES (?, ?, 'test.cleanup', ?)`).bind(
        aid,
        u.id,
        at,
      );
    const retention = POLICY.AUDIT_RETENTION_DAYS * 24 * 60 * 60 * 1000;
    await env.UNICOU_DB.batch([
      rt(rtOld, t - 1),
      rt(rtLive, t + 60_000),
      ott(ottOld, t - 1),
      ott(ottLive, t + 60_000),
      ri(riOld, t - POLICY.ROSTER_IMPORT_RETENTION - 1),
      ri(riRecent, t - 1),
      au(auOld, t - retention - 1),
      au(auLive, t - retention + 60_000),
    ]);
    const report = await cleanup(env);
    expect(report).toMatchObject({ backlog: false });
    const left = async (table: string, col: string, ids: string[]) =>
      (
        await env.UNICOU_DB.prepare(`SELECT ${col} AS id FROM ${table} WHERE ${col} IN (${ids.map(() => '?').join(',')})`)
          .bind(...ids)
          .all<{ id: string }>()
      ).results.map((r) => r.id);
    expect(await left('refresh_tokens', 'jti', [rtOld, rtLive])).toEqual([rtLive]);
    expect(await left('one_time_tokens', 'id', [ottOld, ottLive])).toEqual([ottLive]);
    expect(await left('roster_imports', 'id', [riOld, riRecent])).toEqual([riRecent]);
    expect(await left('audit_events', 'id', [auOld, auLive])).toEqual([auLive]);
  });
});
