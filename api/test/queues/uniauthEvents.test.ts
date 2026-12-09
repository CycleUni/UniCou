import { env } from 'cloudflare:workers';
import { describe, expect, it, vi } from 'vitest';
import { queueFamily } from '../../src/queues';
import { handleUniAuthEvents, type UniAuthEvent, type UniAuthEventMessage } from '../../src/queues/uniauthEvents';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { testEnv } from '../helpers/app';
import { createUser } from '../helpers/fixtures';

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

  it('account.locked bumps the token version so every session ends', async () => {
    const u = await createUser();
    const { b, acked } = batch(ev({ type: 'account.locked', userId: u.id }));
    await handleUniAuthEvents(b, env);
    expect(acked).toHaveLength(1);
    expect(await env.UNICOU_DB.prepare('SELECT token_version FROM users WHERE id = ?').bind(u.id).first()).toEqual({ token_version: 1 });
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

  it('account.merged is answered "not supported"; a failing handler retries', async () => {
    const ackMerge = vi.fn().mockResolvedValue({ ok: true, data: { status: 'failed' } });
    const ok = batch(ev({ type: 'account.merged', requestId: 'r1', fromUserId: 'a', toUserId: 'b' }));
    await handleUniAuthEvents(ok.b, testEnv({ UNICOU_AUTH: { ackMerge } as unknown as UniAuthRpc }));
    expect(ackMerge).toHaveBeenCalledWith(expect.objectContaining({ requestId: 'r1', ok: false }));
    expect(ok.acked).toHaveLength(1);

    const down = vi.fn().mockRejectedValue(new Error('down'));
    const bad = batch(ev({ type: 'account.merged', requestId: 'r2', fromUserId: 'a', toUserId: 'b' }));
    await handleUniAuthEvents(bad.b, testEnv({ UNICOU_AUTH: { ackMerge: down } as unknown as UniAuthRpc }));
    expect(bad.retried).toHaveLength(1);
  });
});
