import { d1 } from '../pg';
import { env } from 'cloudflare:workers';
import { describe, expect, it, vi } from 'vitest';
import { queueFamily } from '../../src/queues';
import { handleUniAuthDeadLetters, handleUniAuthEvents, type UniAuthEvent, type UniAuthEventMessage } from '../../src/queues/uniauthEvents';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { testEnv } from '../helpers/app';
import { addMember, createCourse, createUser } from '../helpers/fixtures';

function batch(...bodies: UniAuthEventMessage[]) {
  const acked: string[] = [];
  const retried: string[] = [];
  const delays: (number | undefined)[] = [];
  const messages = bodies.map((body) => ({
    body,
    id: `m-${body.eventId}`,
    attempts: 2,
    ack: () => acked.push(body.eventId),
    retry: (o?: { delaySeconds?: number }) => {
      retried.push(body.eventId);
      delays.push(o?.delaySeconds);
    },
  }));
  return { b: { queue: 'uniauth-events-unicou', messages } as unknown as MessageBatch, acked, retried, delays };
}
const ev = (e: UniAuthEvent): UniAuthEventMessage => ({ ...e, eventId: crypto.randomUUID(), at: Date.now() });

describe('UniAuth events', () => {
  it('is dispatched by queue name; its DLQ has its own consumer', () => {
    expect(queueFamily('uniauth-events-unicou')).toBe('events');
    expect(queueFamily('uniauth-events-unicou-dlq')).toBe('events-dlq');
  });

  it('account.locked bumps the token version so every session ends, and the devices get no more pushes', async () => {
    const u = await createUser();
    await d1
      .prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'android', 1, 1)`)
      .bind(`dev-${u.id}`, u.id)
      .run();
    const { b, acked } = batch(ev({ type: 'account.locked', userId: u.id }));
    await handleUniAuthEvents(b, env);
    expect(acked).toHaveLength(1);
    expect(await d1.prepare('SELECT token_version FROM users WHERE id = ?').bind(u.id).first()).toEqual({ token_version: 1 });
    expect(await d1.prepare('SELECT 1 FROM device_tokens WHERE user_id = ?').bind(u.id).first()).toBeNull();
  });

  it('profile.changed copies who sees the picture at once, and is tried again while UniAuth gives no answer', async () => {
    const u = await createUser();
    const picture = 'https://lh3.googleusercontent.com/a/x';
    await d1.prepare("UPDATE users SET avatar_url = ?, avatar_visibility = 'everyone' WHERE id = ?").bind(picture, u.id).run();
    const visibility = async () =>
      (await d1.prepare('SELECT avatar_visibility AS v FROM users WHERE id = ?').bind(u.id).first<{ v: string }>())?.v;
    const checkSession = vi.fn();
    const uniauth = testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: { checkSession } as unknown as UniAuthRpc });
    const event = ev({ type: 'profile.changed', userId: u.id });

    checkSession.mockResolvedValue({ ok: false, code: 'common.errUnavailable' });
    const first = batch(event);
    await handleUniAuthEvents(first.b, uniauth);
    expect(first.retried).toHaveLength(1);
    expect(await visibility()).toBe('everyone');

    const user = {
      id: u.id,
      email: u.email,
      displayName: 'P',
      username: null,
      avatarUrl: null,
      picture,
      avatarVisibility: 'self',
      locale: 'en',
    };
    checkSession.mockResolvedValue({ ok: true, data: { status: 'ok', tokenVersion: 0, consentsOutdated: false, user } });
    const again = batch(event, ev({ type: 'profile.changed', userId: 'nobody-here' }));
    await handleUniAuthEvents(again.b, uniauth);
    expect(again.acked).toHaveLength(2);
    expect(await visibility()).toBe('self');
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
    expect(await d1.prepare('SELECT deleted_at FROM users WHERE id = ?').bind(u.id).first<{ deleted_at: number | null }>()).not.toEqual({
      deleted_at: null,
    });
  });

  it('account.merged moves the data like the in-app merge and acknowledges', async () => {
    const from = await createUser({ role: 'teacher' });
    const to = await createUser({ role: 'teacher' });
    const cid = await createCourse(from, { joinCode: null });
    await d1.prepare("UPDATE users SET avatar_url = 'https://lh3.googleusercontent.com/a/x' WHERE id = ?").bind(from.id).run();
    const ackMerge = vi.fn().mockResolvedValue({ ok: true, data: { status: 'done' } });
    const { b, acked } = batch(ev({ type: 'account.merged', requestId: 'r1', fromUserId: from.id, toUserId: to.id }));
    await handleUniAuthEvents(b, testEnv({ UNICOU_AUTH: { ackMerge } as unknown as UniAuthRpc }));
    expect(ackMerge).toHaveBeenCalledWith({ requestId: 'r1', ok: true });
    expect(acked).toHaveLength(1);
    expect(await d1.prepare('SELECT owner_id FROM courses WHERE id = ?').bind(cid).first()).toEqual({ owner_id: to.id });
    expect(await d1.prepare('SELECT avatar_url FROM users WHERE id = ?').bind(from.id).first()).toEqual({ avatar_url: null });
    expect(await d1.prepare('SELECT deleted_at FROM users WHERE id = ?').bind(from.id).first<{ deleted_at: number | null }>()).not.toEqual({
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

  it('a failing event retries with the push backoff for its attempt number', async () => {
    const x = await createUser();
    const down = vi.fn().mockRejectedValue(new Error('down'));
    const { b, retried, delays } = batch(ev({ type: 'account.merged', requestId: 'r9', fromUserId: x.id, toUserId: x.id }));
    await handleUniAuthEvents(b, testEnv({ UNICOU_AUTH: { ackMerge: down } as unknown as UniAuthRpc }));
    expect(retried).toHaveLength(1);
    expect(delays).toEqual([120]);
  });

  it('an unknown type is warned about and acked; a known-but-unused one is acked quietly', async () => {
    const warn = vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    const mk = (type: string) => ({ type, eventId: crypto.randomUUID(), at: 1 }) as unknown as UniAuthEventMessage;
    const unknown = batch(mk('something.new'));
    await handleUniAuthEvents(unknown.b, env);
    expect(unknown.acked).toHaveLength(1);
    expect(warn).toHaveBeenCalledWith(expect.stringContaining('unknown type'));
    warn.mockClear();
    const ignored = batch(mk('sanction.created'));
    await handleUniAuthEvents(ignored.b, env);
    expect(ignored.acked).toHaveLength(1);
    expect(warn).not.toHaveBeenCalled();
    warn.mockRestore();
  });

  it('a body of a handled type that fails validation is logged and acked, not retried or applied', async () => {
    const err = vi.spyOn(console, 'error').mockImplementation(() => undefined);
    const bad = { type: 'account.locked', eventId: crypto.randomUUID(), at: 1 } as unknown as UniAuthEventMessage;
    const { b, acked, retried } = batch(bad);
    await handleUniAuthEvents(b, env);
    expect(acked).toHaveLength(1);
    expect(retried).toHaveLength(0);
    expect(err).toHaveBeenCalledWith(expect.stringContaining('uniauth event invalid'));
    err.mockRestore();
  });

  it('an unexpected extra field (a standing snapshot) is accepted', async () => {
    const u = await createUser();
    const e = { ...ev({ type: 'account.locked', userId: u.id }), standing: { version: 7 } } as unknown as UniAuthEventMessage;
    const { b, acked } = batch(e);
    await handleUniAuthEvents(b, env);
    expect(acked).toHaveLength(1);
    expect(await d1.prepare('SELECT token_version FROM users WHERE id = ?').bind(u.id).first()).toEqual({ token_version: 1 });
  });

  it('a standing snapshot is applied only when its version is larger than the stored one; one without a version always applies', async () => {
    const u = await createUser();
    const withVersion = (version: number) =>
      ({ ...ev({ type: 'account.locked', userId: u.id }), standing: { version } }) as unknown as UniAuthEventMessage;
    const state = () =>
      d1.prepare('SELECT token_version, uniauth_standing_version FROM users WHERE id = ?').bind(u.id).first<{
        token_version: number;
        uniauth_standing_version: number | null;
      }>();
    await handleUniAuthEvents(batch(withVersion(5)).b, env);
    expect(await state()).toEqual({ token_version: 1, uniauth_standing_version: 5 });
    // A late (older) and a repeated (equal) snapshot are acknowledged and do nothing.
    const late = batch(withVersion(3));
    await handleUniAuthEvents(late.b, env);
    const same = batch(withVersion(5));
    await handleUniAuthEvents(same.b, env);
    expect(late.acked).toHaveLength(1);
    expect(same.acked).toHaveLength(1);
    expect(await state()).toEqual({ token_version: 1, uniauth_standing_version: 5 });
    await handleUniAuthEvents(batch(withVersion(6)).b, env);
    expect(await state()).toEqual({ token_version: 2, uniauth_standing_version: 6 });
    // No standing (UA_STANDING=legacy): applies, and the stored version stays.
    await handleUniAuthEvents(batch(ev({ type: 'account.locked', userId: u.id })).b, env);
    expect(await state()).toEqual({ token_version: 3, uniauth_standing_version: 6 });
  });

  /**
   * The whole message UniAuth sends after deleteAccount (its standingFor() + messageFor(), run on a deleted user row),
   * so a change of this consumer's schema that drops the real thing fails here.
   */
  const deletedMessage = (userId: string, version: number): UniAuthEventMessage => {
    const at = Date.now();
    const terms = { version: '2026-12-01', publishedAt: 1_764_547_200_000 };
    const message = {
      type: 'account.deleted',
      userId,
      standing: {
        userId,
        version,
        readAt: at,
        status: 'deleted',
        tokenVersion: 4,
        restriction: null,
        staff: { roles: [], permissions: {}, dormant: false },
        terms: { accepted: { cycleuni: null, unicou: null }, current: { cycleuni: terms, unicou: terms } },
        school: { promptedAt: null, declared: [], verifications: [] },
      },
      eventId: crypto.randomUUID(),
      at,
      v: 1,
    };
    return message as unknown as UniAuthEventMessage;
  };
  const account = (id: string) =>
    d1.prepare('SELECT email, username, avatar_url, display_name_kind, deleted_at FROM users WHERE id = ?').bind(id).first<{
      email: string;
      username: string | null;
      avatar_url: string | null;
      display_name_kind: string | null;
      deleted_at: number | null;
    }>();

  it("UniAuth's own account.deleted message clears the person here", async () => {
    const u = await createUser();
    await d1
      .prepare('UPDATE users SET username = ?, avatar_url = ? WHERE id = ?')
      .bind(`n${u.id.slice(-12)}`, 'https://lh3.googleusercontent.com/a/x', u.id)
      .run();
    const { b, acked, retried } = batch(deletedMessage(u.id, 7));
    await handleUniAuthEvents(b, env);
    expect(acked).toHaveLength(1);
    expect(retried).toHaveLength(0);
    const row = await account(u.id);
    expect(row).toMatchObject({ email: `deleted+${u.id}@invalid.unicou`, username: null, avatar_url: null, display_name_kind: 'deleted' });
    expect(row?.deleted_at).not.toBeNull();
  });

  it.each([
    ['the same', 7],
    ['a newer', 9],
  ])('account.deleted applies although a lock event already stored %s version', async (_n, stored) => {
    // UniAuth reads the snapshot when it sends: a lock event that waited in its outbox until after the deletion carries
    // the version of the deleted account too.
    const u = await createUser();
    const lock = { ...ev({ type: 'account.locked', userId: u.id }), standing: { version: stored } } as unknown as UniAuthEventMessage;
    await handleUniAuthEvents(batch(lock, deletedMessage(u.id, 7)).b, env);
    expect((await account(u.id))?.deleted_at).not.toBeNull();
  });

  it('the dead-letter consumer logs every message and acks the batch', () => {
    const err = vi.spyOn(console, 'error').mockImplementation(() => undefined);
    const ackAll = vi.fn();
    const messages = [{ id: 'a', attempts: 6, body: { type: 'account.deleted', eventId: 'e1' } }];
    handleUniAuthDeadLetters({ queue: 'uniauth-events-unicou-dlq', messages, ackAll } as unknown as MessageBatch, env);
    expect(ackAll).toHaveBeenCalled();
    expect(err).toHaveBeenCalledWith(expect.stringContaining('dead letter'));
    err.mockRestore();
  });
});
