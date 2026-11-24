import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch, getQueueResult } from 'cloudflare:test';
import { afterEach, describe, expect, it } from 'vitest';
import worker from '../../src/index';
import { appLink } from '../../src/queues/email';
import { alreadyProcessed } from '../../src/queues/dedupe';
import { consumeOneTimeToken } from '../../src/services/accounts/oneTimeTokens';
import type { Env } from '../../src/env';
import { testEnv } from '../helpers/app';
import { createUser } from '../helpers/fixtures';
import { mockOutbound } from '../helpers/outbound';
import { MAILJET_URL } from '../../src/services/notify/mailjet';

let restore: () => void = () => undefined;
afterEach(() => {
  restore();
});

const configured = (): Env =>
  testEnv({
    EMAIL_API_KEY: 'key',
    EMAIL_API_SECRET: 'secret',
    EMAIL_PROVIDER: 'mailjet',
    EMAIL_SANDBOX: '0',
    APP_URL: 'https://app.example/app',
  });

async function deliver(e: Env, body: Record<string, unknown>, id = crypto.randomUUID()) {
  const batch = createMessageBatch('unicou-email', [{ id, timestamp: new Date(), attempts: 1, body }]);
  const ctx = createExecutionContext();
  await worker.queue(batch, e, ctx);
  return getQueueResult(batch, ctx);
}
const msg = (template: string, userId: string, key = `mail:${template}:${userId}:${crypto.randomUUID()}`) => ({
  dedupe_key: key,
  template,
  to_user_id: userId,
  params: {},
});

describe('EMAIL_QUEUE consumer (SDD §14.1)', () => {
  it('sends an activation link minted at send time, then records the dedupe key', async () => {
    const sent: { body: { Messages: { To: { Email: string }[]; TextPart: string }[]; SandboxMode: boolean }; auth: string }[] = [];
    const m = mockOutbound({
      [MAILJET_URL]: ({ init }) => {
        sent.push({ body: JSON.parse(init?.body as string) as never, auth: new Headers(init?.headers).get('Authorization') ?? '' });
        return Response.json({ Messages: [{ Status: 'success' }] });
      },
    });
    restore = m.restore;
    const u = await createUser({ activated: false });
    const message = msg('activate', u.id);
    const result = await deliver(configured(), message);
    expect(result.explicitAcks).toHaveLength(1);
    expect(sent).toHaveLength(1);
    expect(sent[0]?.auth).toBe(`Basic ${btoa('key:secret')}`);
    expect(sent[0]?.body.SandboxMode).toBe(false);
    expect(sent[0]?.body.Messages[0]?.To[0]?.Email).toBe(u.email);
    const text = sent[0]?.body.Messages[0]?.TextPart ?? '';
    const token = /#token=([A-Za-z0-9_-]+)/.exec(text)?.[1] ?? '';
    expect(text).toContain('https://app.example/app/activate#token=');
    expect(await consumeOneTimeToken(env, token, 'activate')).toBe(u.id); // the mailed link works
    expect(await alreadyProcessed(env, message.dedupe_key)).toBe(true);

    // redelivery of the same message is a no-op
    await deliver(configured(), message);
    expect(sent).toHaveLength(1);
  });

  it.each([
    [500, 'retry'],
    [429, 'retry'],
    [401, 'retry'],
    [403, 'retry'],
    [408, 'retry'],
    [400, 'ack'],
    [422, 'ack'],
  ] as const)('provider status %i → %s', async (status, outcome) => {
    const m = mockOutbound({ [MAILJET_URL]: () => new Response('{"ErrorMessage":"echoes victim@example.edu"}', { status }) });
    restore = m.restore;
    const u = await createUser({ activated: false });
    const message = msg('activate', u.id);
    const result = await deliver(configured(), message);
    if (outcome === 'retry') {
      expect(result.retryMessages).toHaveLength(1);
      expect(await alreadyProcessed(env, message.dedupe_key)).toBe(false);
    } else {
      expect(result.explicitAcks).toHaveLength(1);
      const a = await env.DB.prepare(`SELECT details_json FROM audit_events WHERE action = 'mail.rejected' AND target_id = ?`)
        .bind(u.id)
        .first<{ details_json: string }>();
      expect(JSON.parse(a?.details_json ?? '{}')).toEqual({ template: 'activate', status });
      expect(a?.details_json).not.toContain('@');
    }
  });

  it('retries on timeout / network failure', async () => {
    const m = mockOutbound({ [MAILJET_URL]: () => Promise.reject(new DOMException('timed out', 'TimeoutError')) });
    restore = m.restore;
    const u = await createUser({ activated: false });
    expect((await deliver(configured(), msg('activate', u.id))).retryMessages).toHaveLength(1);
  });

  it('skips already-activated, banned and missing recipients without sending', async () => {
    const m = mockOutbound({});
    restore = m.restore;
    const active = await createUser();
    const banned = await createUser({ activated: false, banned: true });
    for (const id of [active.id, banned.id, '0190f5c4-8a2b-7c3d-9e4f-0123456789ab']) {
      expect((await deliver(configured(), msg('activate', id))).explicitAcks).toHaveLength(1);
    }
    expect(m.calls).toEqual([]);
  });

  it('acks without sending when the provider is not configured (local)', async () => {
    const m = mockOutbound({});
    restore = m.restore;
    const u = await createUser({ activated: false });
    expect((await deliver(testEnv(), msg('activate', u.id))).explicitAcks).toHaveLength(1);
    expect(m.calls).toEqual([]);
  });

  it('acks malformed messages (they can never succeed)', async () => {
    expect((await deliver(configured(), { nope: true })).explicitAcks).toHaveLength(1);
  });

  it('sandbox mode is forwarded; teacher_approved links to the app', async () => {
    const bodies: { SandboxMode: boolean; Messages: { TextPart: string }[] }[] = [];
    const m = mockOutbound({ [MAILJET_URL]: ({ init }) => (bodies.push(JSON.parse(init?.body as string) as never), Response.json({})) });
    restore = m.restore;
    const u = await createUser({ role: 'teacher' });
    await deliver(testEnv({ ...configured(), EMAIL_SANDBOX: '1' }), msg('teacher_approved', u.id));
    expect(bodies[0]?.SandboxMode).toBe(true);
    expect(bodies[0]?.Messages[0]?.TextPart).toContain(appLink(configured(), '/courses'));
  });
});
