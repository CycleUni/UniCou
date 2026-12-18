import { d1 } from '../pg';
/** Idempotency-Key on the REST create endpoints (middleware/idempotentCreate.ts). */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { liveCourse } from '../helpers/live';

const count = async (cid: string) =>
  (await d1.prepare('SELECT COUNT(*) AS n FROM assignments WHERE course_id = ?').bind(cid).first<{ n: number }>())?.n;

describe('Idempotency-Key on create endpoints', () => {
  it('a repeat with the same key and body returns the first answer and creates nothing more', async () => {
    const lc = await liveCourse(0);
    const headers = { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() };
    const first = await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'HW' }, headers });
    expect(first.status).toBe(201);
    expect(first.headers.get('Idempotent-Replayed')).toBeNull();
    const firstBody = await first.json<{ id: string }>();
    const again = await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'HW' }, headers });
    expect(again.status).toBe(201);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect((await again.json<{ id: string }>()).id).toBe(firstBody.id);
    expect(await count(lc.cid)).toBe(1);
  });

  it('the same key with another body is refused (422) and creates nothing', async () => {
    const lc = await liveCourse(0);
    const headers = { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() };
    await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'A' }, headers });
    const other = await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'B' }, headers });
    expect(other.status).toBe(422);
    expect(await errCode(other)).toBe('common.errIdempotencyMismatch');
    expect(await count(lc.cid)).toBe(1);
  });

  it('without the header every call creates; a malformed key is a validation error', async () => {
    const lc = await liveCourse(0);
    await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'A' }, headers: lc.staffHeaders });
    await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'A' }, headers: lc.staffHeaders });
    expect(await count(lc.cid)).toBe(2);
    const bad = await call('POST', `/courses/${lc.cid}/assignments`, {
      body: { title: 'A' },
      headers: { ...lc.staffHeaders, 'Idempotency-Key': 'nope' },
    });
    expect(bad.status).toBe(400);
  });

  it('a failed request releases the key, so the corrected retry with the same key goes through', async () => {
    const lc = await liveCourse(0);
    const headers = { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() };
    // Same body twice: a body the service refuses (unknown attachment) answers an error and keeps nothing.
    const bad = await call('POST', `/courses/${lc.cid}/assignments`, {
      body: { title: 'X', attachment_ids: [crypto.randomUUID()] },
      headers,
    });
    expect(bad.status).toBeGreaterThanOrEqual(400);
    const row = await d1.prepare('SELECT COUNT(*) AS n FROM idempotency_keys WHERE user_id = ?').bind(lc.teacher.id).first<{ n: number }>();
    expect(row?.n).toBe(0);
    const ok = await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'X' }, headers });
    expect(ok.status).toBe(201);
  });

  it('a key is private to its user, and a request still running answers 409', async () => {
    const lc = await liveCourse(0);
    const key = crypto.randomUUID();
    await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'A' }, headers: { ...lc.staffHeaders, 'Idempotency-Key': key } });
    // The same key from a different staff member is its own claim.
    const other = await createUser({ role: 'teacher' });
    const denied = await call('POST', `/courses/${lc.cid}/assignments`, {
      body: { title: 'A' },
      headers: { ...(await bearer(other)), 'Idempotency-Key': key },
    });
    expect(denied.status).toBe(404);
    // An unfinished claim (status NULL) of the same user and body: 409 until it finishes or goes stale.
    const k2 = crypto.randomUUID();
    const body = { title: 'Running' };
    const done = await call('POST', `/courses/${lc.cid}/assignments`, { body, headers: { ...lc.staffHeaders, 'Idempotency-Key': k2 } });
    expect(done.status).toBe(201);
    await d1.prepare('UPDATE idempotency_keys SET status = NULL, response = NULL WHERE key = ?').bind(k2).run();
    const running = await call('POST', `/courses/${lc.cid}/assignments`, { body, headers: { ...lc.staffHeaders, 'Idempotency-Key': k2 } });
    expect(running.status).toBe(409);
    // A dead claim (older than a minute) is taken over.
    await d1.prepare(`UPDATE idempotency_keys SET created_at = now() - interval '5 minutes' WHERE key = ?`).bind(k2).run();
    const retaken = await call('POST', `/courses/${lc.cid}/assignments`, { body, headers: { ...lc.staffHeaders, 'Idempotency-Key': k2 } });
    expect(retaken.status).toBe(201);
  });
});
