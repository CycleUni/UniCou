import { env } from 'cloudflare:workers';
import { describe, expect, it, vi } from 'vitest';
import { queueFamily } from '../../src/queues';
import { handleUniAuthEvents, type UniAuthEvent, type UniAuthEventMessage } from '../../src/queues/uniauthEvents';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { testEnv } from '../helpers/app';
import { addMember, createCourse, createUser } from '../helpers/fixtures';

function batch(...bodies: UniAuthEventMessage[]) {
  const acked: string[] = [];
  const retried: string[] = [];
  const messages = bodies.map((body) => ({ body, ack: () => acked.push(body.eventId), retry: () => retried.push(body.eventId) }));
  return { b: { queue: 'uniauth-events-unicou', messages } as unknown as MessageBatch, acked, retried };
}
const ev = (e: UniAuthEvent): UniAuthEventMessage => ({ ...e, eventId: crypto.randomUUID(), at: Date.now() });

describe('UniAuth events', () => {
  it('is dispatched by queue name, its DLQ is not consumed', () => {
    expect(queueFamily('uniauth-events-unicou')).toBe('events');
    expect(queueFamily('uniauth-events-unicou-dlq')).toBeNull();
  });

  it('account.locked bumps the token version so every session ends, and the devices get no more pushes', async () => {
    const u = await createUser();
    await env.UNICOU_DB.prepare(
      `INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'android', 1, 1)`,
    )
      .bind(`dev-${u.id}`, u.id)
      .run();
    const { b, acked } = batch(ev({ type: 'account.locked', userId: u.id }));
    await handleUniAuthEvents(b, env);
    expect(acked).toHaveLength(1);
    expect(await env.UNICOU_DB.prepare('SELECT token_version FROM users WHERE id = ?').bind(u.id).first()).toEqual({ token_version: 1 });
    expect(await env.UNICOU_DB.prepare('SELECT 1 FROM device_tokens WHERE user_id = ?').bind(u.id).first()).toBeNull();
  });

  it('account.deleted is handled once even when delivered twice', async () => {
    const u = await createUser();
    const e = ev({ type: 'account.deleted', userId: u.id });
    const first = batch(e);
    await handleUniAuthEvents(first.b, env);
    const again = batch(e);
    await handleUniAuthEvents(again.b, env);
    expect(first.acked).toHaveLength(1);
    expect(again.acked).toHaveLength(1);
    expect(
      await env.UNICOU_DB.prepare('SELECT deleted_at FROM users WHERE id = ?').bind(u.id).first<{ deleted_at: number | null }>(),
    ).not.toEqual({
      deleted_at: null,
    });
  });

  it('account.merged moves the data like the in-app merge and acknowledges', async () => {
    const from = await createUser({ role: 'teacher' });
    const to = await createUser({ role: 'teacher' });
    const cid = await createCourse(from, { joinCode: null });
    const ackMerge = vi.fn().mockResolvedValue({ ok: true, data: { status: 'done' } });
    const { b, acked } = batch(ev({ type: 'account.merged', requestId: 'r1', fromUserId: from.id, toUserId: to.id }));
    await handleUniAuthEvents(b, testEnv({ UNICOU_AUTH: { ackMerge } as unknown as UniAuthRpc }));
    expect(ackMerge).toHaveBeenCalledWith({ requestId: 'r1', ok: true });
    expect(acked).toHaveLength(1);
    expect(await env.UNICOU_DB.prepare('SELECT owner_id FROM courses WHERE id = ?').bind(cid).first()).toEqual({ owner_id: to.id });
    expect(
      await env.UNICOU_DB.prepare('SELECT deleted_at FROM users WHERE id = ?').bind(from.id).first<{ deleted_at: number | null }>(),
    ).not.toEqual({
      deleted_at: null,
    });
  });

  it('a merge the rules refuse (staff and student of one course) is acknowledged as failed with the reason; a down UniAuth retries', async () => {
    const a = await createUser({ role: 'teacher' });
    const b2 = await createUser({ role: 'teacher' });
    const cid = await createCourse(a, { joinCode: null });
    await addMember(cid, b2, 'student');
    const ackMerge = vi.fn().mockResolvedValue({ ok: true, data: { status: 'failed' } });
    const refused = batch(ev({ type: 'account.merged', requestId: 'r2', fromUserId: b2.id, toUserId: a.id }));
    await handleUniAuthEvents(refused.b, testEnv({ UNICOU_AUTH: { ackMerge } as unknown as UniAuthRpc }));
    expect(ackMerge).toHaveBeenCalledWith({ requestId: 'r2', ok: false, reason: 'auth.errMergeRoleConflict' });
    expect(refused.acked).toHaveLength(1);

    const down = vi.fn().mockRejectedValue(new Error('down'));
    const x = await createUser();
    const bad = batch(ev({ type: 'account.merged', requestId: 'r3', fromUserId: x.id, toUserId: a.id }));
    await handleUniAuthEvents(bad.b, testEnv({ UNICOU_AUTH: { ackMerge: down } as unknown as UniAuthRpc }));
    expect(bad.retried).toHaveLength(1);
  });
});
