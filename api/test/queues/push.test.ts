import { DOWN } from '../pg';
import { d1 } from '../pg';
/** UNICOU_PUSH_QUEUE consumer (SDD §14.2, §14.3; C-FBK-01, D-18; runbook-push §7). FCM and Google OAuth are always mocked. */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch, getQueueResult } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import worker from '../../src/index';
import type { Env } from '../../src/env';
import { fromBase64Url, sha256Hex, toBase64Url } from '../../src/lib/crypto';
import { createDb, runBatch } from '../../src/db';
import { alreadyProcessed } from '../../src/queues/dedupe';
import { fanoutRecipients } from '../../src/queues/push';
import { revokeAllForUser } from '../../src/services/accounts/sessions';
import {
  classifyFcmError,
  fcmMessage,
  FCM_SEND_BASE,
  FCM_TOKEN_KV_KEY,
  forgetMemoryToken,
  GOOGLE_TOKEN_URI,
} from '../../src/services/notify/fcm';
import {
  backoffSeconds,
  deliverChunks,
  PUSH_CHUNK,
  PUSH_SENDS_PER_INVOCATION,
  pushAllowed,
  sendPushMessages,
  type DeliverItem,
  type DeliverMessage,
  type FanoutMessage,
} from '../../src/services/notify/push';
import { testEnv } from '../helpers/app';
import { addMember, createUser } from '../helpers/fixtures';
import { clock, connect, liveCourse } from '../helpers/live';
import { mockOutbound, type Recorded } from '../helpers/outbound';

const PROJECT = 'unicou-test';
let keys: CryptoKeyPair | undefined;
let saJson = '';
let restore: () => void = () => undefined;

beforeEach(async () => {
  keys ??= (await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  )) as CryptoKeyPair;
  const pkcs8 = new Uint8Array((await crypto.subtle.exportKey('pkcs8', keys.privateKey)) as ArrayBuffer);
  const b64 = btoa(String.fromCharCode(...pkcs8));
  const pem = `-----BEGIN PRIVATE KEY-----\n${(b64.match(/.{1,64}/g) ?? []).join('\n')}\n-----END PRIVATE KEY-----\n`;
  saJson = JSON.stringify({
    type: 'service_account',
    client_email: 'push@unicou-test.iam.gserviceaccount.com',
    private_key: pem,
    private_key_id: 'kid1',
  });
  await env.UNICOU_KV.delete(FCM_TOKEN_KV_KEY);
  forgetMemoryToken();
});
afterEach(() => {
  restore();
  restore = () => undefined;
});

/** Records what the consumer queues next, with each message's delay. */
function fakeQueue() {
  const sent: unknown[] = [];
  const delays: (number | undefined)[] = [];
  const queue = {
    send: (b: unknown, o?: { delaySeconds?: number }) => {
      sent.push(b);
      delays.push(o?.delaySeconds);
      return Promise.resolve();
    },
    sendBatch: (msgs: Iterable<{ body: unknown; delaySeconds?: number }>) => {
      for (const m of msgs) {
        sent.push(m.body);
        delays.push(m.delaySeconds);
      }
      return Promise.resolve();
    },
  } as unknown as Queue;
  return { sent: sent as DeliverMessage[], delays, queue };
}

const configured = (over: Partial<Env> = {}): Env => testEnv({ FCM_SERVICE_ACCOUNT: saJson, FCM_PROJECT_ID: PROJECT, ...over });

async function deliver(e: Env, body: unknown, attempts = 1, id = crypto.randomUUID(), queueName = 'unicou-push') {
  const batch = createMessageBatch(queueName, [{ id, timestamp: new Date(), attempts, body }]);
  const ctx = createExecutionContext();
  await worker.queue(batch, e, ctx);
  return getQueueResult(batch, ctx);
}

const SEND_URL = `${FCM_SEND_BASE}/${PROJECT}/messages:send`;

/** OAuth + FCM mock. `fcm(token)` decides the FCM answer per device token. */
function google(fcm: (token: string) => Response = () => Response.json({ name: 'projects/x/messages/1' })) {
  const oauth: Recorded[] = [];
  const sends: { token: string; body: Record<string, unknown>; auth: string }[] = [];
  const m = mockOutbound({
    [GOOGLE_TOKEN_URI]: (r) => {
      oauth.push(r);
      return Response.json({ access_token: `ya29.${oauth.length}`, expires_in: 3599, token_type: 'Bearer' });
    },
    [SEND_URL]: (r) => {
      const body = JSON.parse(r.init?.body as string) as { message: { token: string } };
      sends.push({ token: body.message.token, body: body.message, auth: new Headers(r.init?.headers).get('Authorization') ?? '' });
      return fcm(body.message.token);
    },
  });
  restore = m.restore;
  return { oauth, sends };
}

async function addToken(userId: string, token = `tok-${crypto.randomUUID()}`, platform = 'android'): Promise<string> {
  await d1
    .prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, ?, ?, ?)`)
    .bind(token, userId, platform, Date.now(), Date.now())
    .run();
  return token;
}
const tokenExists = async (t: string) => (await d1.prepare(`SELECT 1 AS x FROM device_tokens WHERE token = ?`).bind(t).first()) !== null;

function item(userId: string, over: Partial<DeliverItem> = {}): DeliverItem {
  const ref = crypto.randomUUID();
  return {
    dedupe_key: `push:announcement:${ref}:${userId}`,
    event: 'announcement',
    user_id: userId,
    course_id: 'c1',
    ref_id: ref,
    locale: 'zh-TW',
    course_title: 'Physics',
    ref_title: 'Midterm',
    ...over,
  };
}
function deliverMsg(items: DeliverItem[], over: Partial<DeliverMessage> = {}): DeliverMessage {
  return { v: 1, kind: 'deliver', at: clock(), attempt: 1, items, ...over };
}
const hash = async (t: string) => (await sha256Hex(t)).slice(0, 16);
const unavailable = (retryAfter?: string) =>
  new Response('unavailable', { status: 503, headers: retryAfter === undefined ? {} : { 'Retry-After': retryAfter } });

describe('web push payload', () => {
  it('carries the TTL, urgency and a Topic of at most 32 URL-safe characters', () => {
    const content = {
      title: 't',
      body: 'b',
      data: { route: '/courses/c1/live' },
      collapseKey: 'activity:01HZ/very long key with spaces_and more',
    };
    const delivery = { expiresAt: 1_700_000_600_000, urgent: true, level: 'time-sensitive' as const, threadId: 'c1', label: 'activity' };
    const { webpush } = fcmMessage('tok', content, delivery, 1_700_000_000_000).message;
    expect(webpush.headers.TTL).toBe('600');
    expect(webpush.headers.Urgency).toBe('high');
    expect(webpush.headers.Topic).toMatch(/^[A-Za-z0-9_-]{1,32}$/);
    expect(fcmMessage('tok', content, { ...delivery, urgent: false }, 1_700_000_000_000).message.webpush.headers.Urgency).toBe('normal');
  });
});

describe('deliver → FCM HTTP v1', () => {
  it('signs an RS256 service-account JWT, caches the access token, sends one request per device', async () => {
    const g = google();
    const u = await createUser();
    const [t1, t2] = [await addToken(u.id), await addToken(u.id, undefined, 'ios')];
    const it1 = item(u.id);
    const r = await deliver(configured(), deliverMsg([it1], { key: 'push:test:1' }));
    expect(r.explicitAcks).toHaveLength(1);
    expect(g.oauth).toHaveLength(1);

    // the assertion: RS256 over header.claims, verifiable with the service account's public key
    const form = new URLSearchParams(g.oauth[0]?.init?.body as string);
    expect(form.get('grant_type')).toBe('urn:ietf:params:oauth:grant-type:jwt-bearer');
    const [h, c, sig] = (form.get('assertion') ?? '').split('.') as [string, string, string];
    expect(JSON.parse(new TextDecoder().decode(fromBase64Url(h)))).toEqual({ alg: 'RS256', typ: 'JWT', kid: 'kid1' });
    const claims = JSON.parse(new TextDecoder().decode(fromBase64Url(c))) as Record<string, unknown>;
    expect(claims).toMatchObject({
      iss: 'push@unicou-test.iam.gserviceaccount.com',
      scope: 'https://www.googleapis.com/auth/firebase.messaging',
      aud: GOOGLE_TOKEN_URI,
    });
    expect((claims.exp as number) - (claims.iat as number)).toBe(3600);
    expect(
      await crypto.subtle.verify(
        'RSASSA-PKCS1-v1_5',
        (keys as CryptoKeyPair).publicKey,
        fromBase64Url(sig),
        new TextEncoder().encode(`${h}.${c}`),
      ),
    ).toBe(true);
    expect(toBase64Url(fromBase64Url(sig))).toBe(sig);

    expect(g.sends.map((s) => s.token).sort()).toEqual([t1, t2].sort());
    expect(g.sends[0]?.auth).toBe('Bearer ya29.1');
    expect(g.sends[0]?.body).toMatchObject({
      notification: { title: 'Physics', body: '新公告：Midterm' },
      data: { v: '1', type: 'announcement', course_id: 'c1', announcement_id: it1.ref_id, route: '/courses/c1/announcements' },
      fcm_options: { analytics_label: 'unicou-announcement' },
      android: { priority: 'HIGH', notification: { channel_id: 'course_updates' } },
      apns: {
        headers: { 'apns-push-type': 'alert', 'apns-priority': '10' },
        payload: { aps: { 'thread-id': 'c1', 'interruption-level': 'active', sound: 'default' } },
      },
    });
    expect(await alreadyProcessed(env, it1.dedupe_key ?? '')).toBe(true);
    expect(await alreadyProcessed(env, 'push:test:1')).toBe(true);

    // redelivery is a no-op; a new message reuses the cached access token (memory first, then KV)
    await deliver(configured(), deliverMsg([it1], { key: 'push:test:1' }));
    expect(g.sends).toHaveLength(2);
    await deliver(configured(), deliverMsg([item(u.id, { locale: 'en', event: 'activity' })]));
    forgetMemoryToken();
    await deliver(configured(), deliverMsg([item(u.id)]));
    expect(g.oauth).toHaveLength(1);
    expect(g.sends[2]?.body).toMatchObject({
      notification: { body: 'Question open: Midterm' },
      data: { type: 'activity' },
      apns: { payload: { aps: { 'interruption-level': 'time-sensitive' } } },
    });
  });

  it('each kind carries its TTL, priority and interruption level', async () => {
    const g = google();
    const u = await createUser();
    await addToken(u.id);
    await d1
      .prepare(`UPDATE users SET notify_prefs_json = ? WHERE id = ?`)
      .bind(JSON.stringify({ study_reminder: true }), u.id)
      .run();
    const at = clock();
    await deliver(configured(), deliverMsg([item(u.id, { event: 'activity' })], { at }));
    await deliver(configured(), deliverMsg([item(u.id, { event: 'study', course_id: undefined, count: 3 })], { at }));
    const [question, study] = g.sends.map((s) => s.body) as [
      { android: { ttl: string; priority: string }; apns: { headers: Record<string, string>; payload: { aps: Record<string, unknown> } } },
      { android: { ttl: string; priority: string }; apns: { headers: Record<string, string>; payload: { aps: Record<string, unknown> } } },
    ];
    // a question lives 15 minutes and wakes the phone; a study reminder waits quietly for half a day
    expect(Number(question.android.ttl.replace('s', ''))).toBeGreaterThan(880);
    expect(Number(question.android.ttl.replace('s', ''))).toBeLessThanOrEqual(900);
    expect(question.android.priority).toBe('HIGH');
    expect(question.apns.headers['apns-expiration']).toBe(String(Math.floor((at + 15 * 60_000) / 1000)));
    expect(study.android.priority).toBe('NORMAL');
    expect(study.apns.headers['apns-priority']).toBe('5');
    expect(study.apns.payload.aps).toEqual({ 'thread-id': 'study', 'interruption-level': 'passive' });
  });

  it('dead tokens go in one statement; token-specific INVALID_ARGUMENT counts, other INVALID_ARGUMENT keeps it', async () => {
    const u = await createUser();
    const [dead, bad, ok, payload] = [
      await addToken(u.id, 'dead-token-xxxxxxxxxxxxxxxxx'),
      await addToken(u.id, 'bad-token-xxxxxxxxxxxxxxxxxx'),
      await addToken(u.id, 'ok-token-xxxxxxxxxxxxxxxxxxx'),
      await addToken(u.id, 'payload-token-xxxxxxxxxxxxxx'),
    ];
    google((t) => {
      if (t === dead)
        return Response.json(
          {
            error: {
              code: 404,
              status: 'NOT_FOUND',
              details: [{ '@type': 'type.googleapis.com/google.firebase.fcm.v1.FcmError', errorCode: 'UNREGISTERED' }],
            },
          },
          { status: 404 },
        );
      if (t === bad)
        return Response.json(
          {
            error: {
              code: 400,
              status: 'INVALID_ARGUMENT',
              message: 'The registration token is not a valid FCM registration token',
              details: [{ errorCode: 'INVALID_ARGUMENT' }, { fieldViolations: [{ field: 'message.token' }] }],
            },
          },
          { status: 400 },
        );
      if (t === payload)
        return Response.json(
          {
            error: { code: 400, status: 'INVALID_ARGUMENT', message: 'Invalid JSON payload', details: [{ errorCode: 'INVALID_ARGUMENT' }] },
          },
          { status: 400 },
        );
      return Response.json({ name: 'ok' });
    });
    const it1 = item(u.id);
    const r = await deliver(configured(), deliverMsg([it1]));
    expect(r.explicitAcks).toHaveLength(1);
    expect(await tokenExists(dead)).toBe(false);
    expect(await tokenExists(bad)).toBe(false);
    expect(await tokenExists(ok)).toBe(true);
    expect(await tokenExists(payload)).toBe(true);
    expect(await alreadyProcessed(env, it1.dedupe_key ?? '')).toBe(true);
  });

  it('a busy FCM: the message is acked and a retry for just those devices waits (backoff, or Retry-After when longer)', async () => {
    const u = await createUser();
    const [a, b] = [await addToken(u.id, 'aaaa-token-xxxxxxxxxxxxxxxx'), await addToken(u.id, 'bbbb-token-xxxxxxxxxxxxxxxx')];
    let failB = true;
    const g = google((t) => (t === b && failB ? unavailable('90') : Response.json({})));
    const q = fakeQueue();
    const e = configured({ UNICOU_PUSH_QUEUE: q.queue });
    const it1 = item(u.id);
    const r1 = await deliver(e, deliverMsg([it1]));
    expect(r1.explicitAcks).toHaveLength(1);
    expect(r1.retryMessages).toHaveLength(0);
    expect(await alreadyProcessed(env, it1.dedupe_key ?? '')).toBe(false);
    expect(q.sent).toHaveLength(1);
    const retry = q.sent[0] as DeliverMessage;
    expect(retry).toMatchObject({ kind: 'deliver', attempt: 2, items: [{ ...it1, only: [await hash(b)] }] });
    expect(JSON.stringify(retry)).not.toContain(b); // never the token itself
    expect(q.delays).toEqual([90]);

    failB = false;
    expect((await deliver(e, retry)).explicitAcks).toHaveLength(1);
    expect(g.sends.filter((s) => s.token === a)).toHaveLength(1);
    expect(g.sends.filter((s) => s.token === b)).toHaveLength(2);
    expect(await alreadyProcessed(env, it1.dedupe_key ?? '')).toBe(true);
    expect(q.sent).toHaveLength(1);
  });

  it('backoff grows per attempt; the last attempt, or a TTL that would pass, gives up', async () => {
    expect([1, 2, 3, 4, 5].map(backoffSeconds)).toEqual([30, 120, 600, 1800, 1800]);
    const u = await createUser();
    await addToken(u.id);
    google(() => unavailable());
    const q = fakeQueue();
    const e = configured({ UNICOU_PUSH_QUEUE: q.queue });
    await deliver(e, deliverMsg([item(u.id)], { attempt: 3 }));
    expect(q.delays).toEqual([600]);
    expect((q.sent[0] as DeliverMessage).attempt).toBe(4);
    const last = item(u.id);
    await deliver(e, deliverMsg([last], { attempt: 5 }));
    expect(q.sent).toHaveLength(1);
    expect(await alreadyProcessed(env, last.dedupe_key ?? '')).toBe(true);
    // a question opened 14 minutes ago: waiting 2 more would outlive its 15 minutes
    await deliver(e, deliverMsg([item(u.id, { event: 'activity' })], { attempt: 2, at: clock() - 14 * 60_000 }));
    expect(q.sent).toHaveLength(1);
  });

  it('an expired push is not sent at all', async () => {
    const g = google();
    const u = await createUser();
    await addToken(u.id);
    const r = await deliver(configured(), deliverMsg([item(u.id, { event: 'activity' })], { at: clock() - 20 * 60_000 }));
    expect(r.explicitAcks).toHaveLength(1);
    expect(g.sends).toHaveLength(0);
  });

  it('401 mints the access token again once and resends in the same run', async () => {
    const u = await createUser();
    await addToken(u.id);
    const g = google();
    restore();
    let first = true;
    const oauth: Recorded[] = [];
    const m = mockOutbound({
      [GOOGLE_TOKEN_URI]: (r) => {
        oauth.push(r);
        return Response.json({ access_token: `ya29.${oauth.length}`, expires_in: 3599 });
      },
      [SEND_URL]: () => {
        if (first) {
          first = false;
          return new Response('{}', { status: 401 });
        }
        return Response.json({});
      },
    });
    restore = m.restore;
    const it1 = item(u.id);
    const r = await deliver(configured(), deliverMsg([it1]));
    expect(r.explicitAcks).toHaveLength(1);
    expect(oauth).toHaveLength(2);
    expect(await alreadyProcessed(env, it1.dedupe_key ?? '')).toBe(true);
    expect(g.sends).toHaveLength(0);

    // still 401 after the fresh token: waits like a retry, without minting a third time
    restore();
    const g2 = google(() => new Response('{}', { status: 401 }));
    const q = fakeQueue();
    forgetMemoryToken();
    await env.UNICOU_KV.delete(FCM_TOKEN_KV_KEY);
    await deliver(configured({ UNICOU_PUSH_QUEUE: q.queue }), deliverMsg([item(u.id)]));
    expect(g2.oauth).toHaveLength(2);
    expect(q.sent).toHaveLength(1);
  });

  it('OAuth failure waits like a retry; not configured acks everything without any outbound call', async () => {
    const u = await createUser();
    await addToken(u.id);
    const m = mockOutbound({ [GOOGLE_TOKEN_URI]: () => new Response('{"error":"invalid_grant"}', { status: 400 }) });
    restore = m.restore;
    const q = fakeQueue();
    expect((await deliver(configured({ UNICOU_PUSH_QUEUE: q.queue }), deliverMsg([item(u.id)]))).explicitAcks).toHaveLength(1);
    expect(q.sent).toHaveLength(1);
    expect(q.delays).toEqual([30]);
    const r = await deliver(testEnv({ FCM_SERVICE_ACCOUNT: undefined }), deliverMsg([item(u.id)]));
    expect(r.explicitAcks).toHaveLength(0);
    expect(r.ackAll).toBe(true);
    expect(m.calls).toHaveLength(1);
  });

  it(`at most ${PUSH_SENDS_PER_INVOCATION} FCM requests per run; the rest go on at once`, async () => {
    const g = google();
    const q = fakeQueue();
    const users = await Promise.all(Array.from({ length: 5 }, () => createUser()));
    for (const u of users) for (let i = 0; i < 9; i++) await addToken(u.id);
    const items = users.map((u) => item(u.id));
    await deliver(configured({ UNICOU_PUSH_QUEUE: q.queue }), deliverMsg(items));
    expect(g.sends).toHaveLength(PUSH_SENDS_PER_INVOCATION);
    expect(q.sent).toHaveLength(1);
    expect(q.delays).toEqual([undefined]);
    const rest = q.sent[0] as DeliverMessage;
    expect(rest.attempt).toBe(1);
    expect(rest.items.flatMap((i) => i.only ?? [])).toHaveLength(45 - PUSH_SENDS_PER_INVOCATION);
    await deliver(configured({ UNICOU_PUSH_QUEUE: q.queue }), rest);
    expect(new Set(g.sends.map((s) => s.token)).size).toBe(45);
    for (const i of items) expect(await alreadyProcessed(env, i.dedupe_key ?? '')).toBe(true);
  });

  it('account state and switches are checked again at send time', async () => {
    const g = google();
    const [banned, off, ok] = [await createUser(), await createUser(), await createUser()];
    for (const u of [banned, off, ok]) await addToken(u.id);
    await d1.prepare(`UPDATE users SET is_banned = 1 WHERE id = ?`).bind(banned.id).run();
    await d1
      .prepare(`UPDATE users SET notify_prefs_json = ? WHERE id = ?`)
      .bind(JSON.stringify({ announcement: false }), off.id)
      .run();
    await deliver(configured(), deliverMsg([item(banned.id), item(off.id), item(ok.id), item(ok.id, { event: 'care' })]));
    expect(g.sends).toHaveLength(2); // ok's announcement and care (which has no switch)
  });

  it('a user without devices or a malformed message is acked', async () => {
    const g = google();
    const u = await createUser();
    expect((await deliver(configured(), deliverMsg([item(u.id)]))).explicitAcks).toHaveLength(1);
    expect((await deliver(configured(), { kind: 'nope' })).explicitAcks).toHaveLength(1);
    expect(g.sends).toHaveLength(0);
  });

  it('a consumer that throws retries with backoff; the dead-letter queue logs and acks', async () => {
    const u = await createUser();
    await addToken(u.id);
    google();
    const broken = configured({
      UNICOU_DB: { connectionString: DOWN } as unknown as Hyperdrive,
    });
    expect((await deliver(broken, deliverMsg([item(u.id)]), 2)).retryMessages).toHaveLength(1);
    const dead = await deliver(configured(), deliverMsg([item(u.id)]), 1, crypto.randomUUID(), 'unicou-push-dlq');
    expect(dead.ackAll).toBe(true);
  });
});

describe('fanout', () => {
  it('announcement: students with a device and push enabled, excluding the author, in chunks; dedupes the event', async () => {
    google();
    const lc = await liveCourse(4);
    const [s1, s2, s3, s4] = lc.students as unknown as [{ id: string }, { id: string }, { id: string }, { id: string }];
    await addToken(s1.id);
    await addToken(s2.id);
    await addToken(s4.id);
    await addToken(lc.teacher.id);
    await d1
      .prepare(`UPDATE users SET notify_prefs_json = ?, locale = 'en' WHERE id = ?`)
      .bind(JSON.stringify({ announcement: false }), s2.id)
      .run();
    await d1.prepare(`UPDATE users SET locale = 'en' WHERE id = ?`).bind(s4.id).run();
    const ta = await createUser();
    await addMember(lc.cid, ta, 'ta');
    await addToken(ta.id);
    const nid = crypto.randomUUID();
    await d1
      .prepare(
        `INSERT INTO announcements (id, course_id, title, body, author_id, published_at, updated_at) VALUES (?, ?, 'Midterm', '', ?, ?, ?)`,
      )
      .bind(nid, lc.cid, lc.teacher.id, Date.now(), Date.now())
      .run();
    const q = fakeQueue();
    const e = configured({ UNICOU_PUSH_QUEUE: q.queue });
    const at = clock() - 1000;
    const msg = { v: 1, kind: 'fanout', event: 'announcement', course_id: lc.cid, ref_id: nid, actor_id: lc.teacher.id, at };
    const r = await deliver(e, msg);
    expect(r.explicitAcks).toHaveLength(1);
    expect(q.sent).toHaveLength(1);
    const out = q.sent[0] as DeliverMessage;
    expect(out).toMatchObject({ kind: 'deliver', key: `push:announcement:${nid}#0`, at, attempt: 1 });
    expect(out.items.map((d) => d.user_id).sort()).toEqual([s1.id, s4.id].sort());
    expect(out.items.find((d) => d.user_id === s4.id)).toEqual({
      event: 'announcement',
      user_id: s4.id,
      course_id: lc.cid,
      ref_id: nid,
      locale: 'en',
      course_title: 'Course',
      ref_title: 'Midterm',
    });
    expect(s3).toBeDefined();
    await deliver(e, msg); // same event again → no second fanout
    expect(q.sent).toHaveLength(1);
  });

  it(`${PUSH_CHUNK} recipients per deliver message`, () => {
    const items = Array.from({ length: 2 * PUSH_CHUNK + 1 }, (_, i) => item(`u${i}`));
    const chunks = deliverChunks(items, { at: 1, keyOf: (i) => `k#${i}` });
    expect(chunks.map((c) => [c.key, c.items.length])).toEqual([
      ['k#0', PUSH_CHUNK],
      ['k#1', PUSH_CHUNK],
      ['k#2', 1],
    ]);
  });

  it('live events skip students connected to the course WebSocket', async () => {
    const lc = await liveCourse(2);
    const [online, offline] = lc.students as unknown as [{ id: string }, { id: string }];
    await addToken(online.id);
    await addToken(offline.id);
    const { socket } = await connect(lc, online);
    socket?.send('hello', {});
    await socket?.next('snapshot');
    const aid = crypto.randomUUID();
    await d1
      .prepare(
        `INSERT INTO activities (id, course_id, kind, title, status, status_changed_at, created_by, created_at, updated_at)
       VALUES (?, ?, 'question', 'Q1', 'ready', 1, ?, 1, 1)`,
      )
      .bind(aid, lc.cid, lc.teacher.id)
      .run();
    const fanout: FanoutMessage = { v: 1, kind: 'fanout', event: 'activity', course_id: lc.cid, ref_id: aid, run: 1, at: 1 };
    const live = await fanoutRecipients(env, fanout);
    expect(live.map((d) => d.user_id)).toEqual([offline.id]);
    socket?.ws.close(1000);
  });

  it('hidden course or deleted reference → nobody', async () => {
    const lc = await liveCourse(1);
    await addToken(lc.students[0]?.id ?? '');
    const missing = await fanoutRecipients(env, {
      v: 1,
      kind: 'fanout',
      event: 'announcement',
      course_id: lc.cid,
      ref_id: crypto.randomUUID(),
      at: 1,
    });
    expect(missing).toEqual([]);
    await d1.prepare(`UPDATE courses SET visible_to_students = 0 WHERE id = ?`).bind(lc.cid).run();
    const nid = crypto.randomUUID();
    await d1
      .prepare(`INSERT INTO announcements (id, course_id, title, author_id, published_at, updated_at) VALUES (?, ?, 'x', ?, 1, 1)`)
      .bind(nid, lc.cid, lc.teacher.id)
      .run();
    expect(await fanoutRecipients(env, { v: 1, kind: 'fanout', event: 'announcement', course_id: lc.cid, ref_id: nid, at: 1 })).toEqual([]);
  });
});

describe('device token cleanup', () => {
  it('signing out everywhere (or UniAuth locking the account) forgets the devices', async () => {
    const [u, other] = [await createUser(), await createUser()];
    const [mine, theirs] = [await addToken(u.id), await addToken(other.id)];
    const db = createDb(env.UNICOU_DB);
    await runBatch(db, revokeAllForUser(db, u.id));
    expect(await tokenExists(mine)).toBe(false);
    expect(await tokenExists(theirs)).toBe(true);
  });
});

describe('helpers', () => {
  it('pushAllowed reads the S-AUTH-02 preferences (PATCH /me notify_prefs), default on; staff alerts and care have no switch', () => {
    expect(pushAllowed(null, 'announcement')).toBe(true);
    expect(pushAllowed('garbage', 'announcement')).toBe(true);
    expect(pushAllowed('{}', 'activity')).toBe(true);
    expect(pushAllowed('{"activity_open":false}', 'activity')).toBe(false);
    // The old attendance switch (D-18: attendance never pushes) no longer affects anything.
    expect(pushAllowed('{"attendance_open":false}', 'announcement')).toBe(true);
    expect(pushAllowed('{"attendance_open":false}', 'activity')).toBe(true);
    expect(pushAllowed('{"announcement":false}', 'announcement')).toBe(false);
    expect(pushAllowed('{"score_change":false}', 'feedback')).toBe(false);
    expect(pushAllowed('{}', 'study')).toBe(false); // opt-in
    expect(pushAllowed('{"announcement":false}', 'alert')).toBe(true);
  });

  it('classifyFcmError', () => {
    expect(classifyFcmError(404, { error: { status: 'NOT_FOUND' } }, null)).toEqual({ kind: 'drop', status: 404 });
    expect(classifyFcmError(403, { error: { details: [{ errorCode: 'SENDER_ID_MISMATCH' }] } }, null).kind).toBe('invalid_token');
    expect(classifyFcmError(429, null, '12')).toEqual({ kind: 'retry', status: 429, retryAfterSec: 12 });
    expect(classifyFcmError(500, null, null)).toEqual({ kind: 'retry', status: 500 });
  });

  it('sendPushMessages splits into sendBatch calls of at most 100 messages', async () => {
    const calls: number[] = [];
    const queue = { sendBatch: (m: unknown[]) => Promise.resolve(void calls.push(m.length)) } as unknown as Queue;
    const bodies = deliverChunks(
      Array.from({ length: 205 * PUSH_CHUNK }, (_, i) => item(`u${i}`)),
      { at: 1 },
    );
    await sendPushMessages(queue, bodies);
    expect(calls.reduce((a, b) => a + b, 0)).toBe(205);
    expect(Math.max(...calls)).toBeLessThanOrEqual(100);
  });
});
