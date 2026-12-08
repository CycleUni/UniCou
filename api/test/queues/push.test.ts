/** UNICOU_PUSH_QUEUE consumer (SDD §14.2, §14.3; C-FBK-01, D-18). FCM and Google OAuth are always mocked. */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch, getQueueResult } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import worker from '../../src/index';
import type { Env } from '../../src/env';
import { fromBase64Url, toBase64Url } from '../../src/lib/crypto';
import { alreadyProcessed } from '../../src/queues/dedupe';
import { fanoutRecipients } from '../../src/queues/push';
import { classifyFcmError, FCM_SEND_BASE, FCM_TOKEN_KV_KEY, GOOGLE_TOKEN_URI } from '../../src/services/notify/fcm';
import { pushAllowed, type DeliverMessage } from '../../src/services/notify/push';
import { testEnv } from '../helpers/app';
import { addMember, createUser } from '../helpers/fixtures';
import { connect, liveCourse } from '../helpers/live';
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
});
afterEach(() => {
  restore();
  restore = () => undefined;
});

function fakeQueue() {
  const sent: unknown[] = [];
  const queue = {
    send: (b: unknown) => {
      sent.push(b);
      return Promise.resolve();
    },
    sendBatch: (msgs: Iterable<{ body: unknown }>) => {
      for (const m of msgs) sent.push(m.body);
      return Promise.resolve();
    },
  } as unknown as Queue;
  return { sent, queue };
}

const configured = (over: Partial<Env> = {}): Env => testEnv({ FCM_SERVICE_ACCOUNT: saJson, FCM_PROJECT_ID: PROJECT, ...over });

async function deliver(e: Env, body: unknown, attempts = 1, id = crypto.randomUUID()) {
  const batch = createMessageBatch('unicou-push', [{ id, timestamp: new Date(), attempts, body }]);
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
  await env.UNICOU_DB.prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, ?, ?, ?)`)
    .bind(token, userId, platform, Date.now(), Date.now())
    .run();
  return token;
}
const tokenExists = async (t: string) =>
  (await env.UNICOU_DB.prepare(`SELECT 1 AS x FROM device_tokens WHERE token = ?`).bind(t).first()) !== null;

function deliverMsg(userId: string, over: Partial<DeliverMessage> = {}): DeliverMessage {
  const ref = crypto.randomUUID();
  return {
    v: 1,
    kind: 'deliver',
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

describe('deliver → FCM HTTP v1', () => {
  it('signs an RS256 service-account JWT, caches the OAuth token in KV, sends one request per device', async () => {
    const g = google();
    const u = await createUser();
    const [t1, t2] = [await addToken(u.id), await addToken(u.id, undefined, 'ios')];
    const m = deliverMsg(u.id);
    const r = await deliver(configured(), m);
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
      data: { v: '1', type: 'announcement', course_id: 'c1', announcement_id: m.ref_id, route: '/courses/c1/announcements' },
      android: { priority: 'HIGH', notification: { channel_id: 'course_updates' } },
    });
    expect(await alreadyProcessed(env, m.dedupe_key)).toBe(true);

    // redelivery is a no-op; a new message reuses the KV-cached access token
    await deliver(configured(), m);
    expect(g.sends).toHaveLength(2);
    await deliver(configured(), deliverMsg(u.id, { locale: 'en', event: 'activity' }));
    expect(g.oauth).toHaveLength(1);
    expect(g.sends.at(-1)?.body).toMatchObject({ notification: { body: 'Question open: Midterm' }, data: { type: 'activity' } });
  });

  it('UNREGISTERED and token-specific INVALID_ARGUMENT delete the token; other INVALID_ARGUMENT keeps it', async () => {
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
    const r = await deliver(configured(), deliverMsg(u.id));
    expect(r.explicitAcks).toHaveLength(1);
    expect(await tokenExists(dead)).toBe(false);
    expect(await tokenExists(bad)).toBe(false);
    expect(await tokenExists(ok)).toBe(true);
    expect(await tokenExists(payload)).toBe(true);
  });

  it('5xx retries; the retry does not resend to devices that already got it', async () => {
    const u = await createUser();
    const [a, b] = [await addToken(u.id, 'aaaa-token-xxxxxxxxxxxxxxxx'), await addToken(u.id, 'bbbb-token-xxxxxxxxxxxxxxxx')];
    let failB = true;
    const g = google((t) =>
      t === b && failB ? new Response('unavailable', { status: 503, headers: { 'Retry-After': '30' } }) : Response.json({}),
    );
    const m = deliverMsg(u.id);
    const r1 = await deliver(configured(), m, 1);
    expect(r1.retryMessages).toHaveLength(1); // honours Retry-After (delaySeconds) — not observable via getQueueResult
    expect(r1.explicitAcks).toHaveLength(0);
    expect(await alreadyProcessed(env, m.dedupe_key)).toBe(false);
    failB = false;
    const r2 = await deliver(configured(), m, 2);
    expect(r2.explicitAcks).toHaveLength(1);
    expect(g.sends.filter((s) => s.token === a)).toHaveLength(1);
    expect(g.sends.filter((s) => s.token === b)).toHaveLength(2);
  });

  it('401 drops the cached access token and retries', async () => {
    const u = await createUser();
    await addToken(u.id);
    const g = google(() => new Response('{}', { status: 401 }));
    const r = await deliver(configured(), deliverMsg(u.id));
    expect(r.retryMessages).toHaveLength(1);
    expect(await env.UNICOU_KV.get(FCM_TOKEN_KV_KEY)).toBeNull();
    expect(g.oauth).toHaveLength(1);
  });

  it('OAuth failure retries; not configured acks everything without any outbound call', async () => {
    const u = await createUser();
    await addToken(u.id);
    const m = mockOutbound({ [GOOGLE_TOKEN_URI]: () => new Response('{"error":"invalid_grant"}', { status: 400 }) });
    restore = m.restore;
    expect((await deliver(configured(), deliverMsg(u.id))).retryMessages).toHaveLength(1);
    const r = await deliver(testEnv({ FCM_SERVICE_ACCOUNT: undefined }), deliverMsg(u.id));
    expect(r.explicitAcks).toHaveLength(0);
    expect(r.ackAll).toBe(true);
    expect(m.calls).toHaveLength(1);
  });

  it('a user without devices or a malformed message is acked', async () => {
    const g = google();
    const u = await createUser();
    expect((await deliver(configured(), deliverMsg(u.id))).explicitAcks).toHaveLength(1);
    expect((await deliver(configured(), { kind: 'nope' })).explicitAcks).toHaveLength(1);
    expect(g.sends).toHaveLength(0);
  });
});

describe('fanout', () => {
  it('announcement: students with a device and push enabled, excluding the author; dedupes the event', async () => {
    google();
    const lc = await liveCourse(4);
    const [s1, s2, s3, s4] = lc.students as unknown as [{ id: string }, { id: string }, { id: string }, { id: string }];
    await addToken(s1.id);
    await addToken(s2.id);
    await addToken(s4.id);
    await addToken(lc.teacher.id);
    await env.UNICOU_DB.prepare(`UPDATE users SET notify_prefs_json = ?, locale = 'en' WHERE id = ?`)
      .bind(JSON.stringify({ announcement: false }), s2.id)
      .run();
    await env.UNICOU_DB.prepare(`UPDATE users SET locale = 'en' WHERE id = ?`).bind(s4.id).run();
    const ta = await createUser();
    await addMember(lc.cid, ta, 'ta');
    await addToken(ta.id);
    const nid = crypto.randomUUID();
    await env.UNICOU_DB.prepare(
      `INSERT INTO announcements (id, course_id, title, body, author_id, published_at, updated_at) VALUES (?, ?, 'Midterm', '', ?, ?, ?)`,
    )
      .bind(nid, lc.cid, lc.teacher.id, Date.now(), Date.now())
      .run();
    const q = fakeQueue();
    const e = configured({ UNICOU_PUSH_QUEUE: q.queue });
    const msg = { v: 1, kind: 'fanout', event: 'announcement', course_id: lc.cid, ref_id: nid, actor_id: lc.teacher.id };
    const r = await deliver(e, msg);
    expect(r.explicitAcks).toHaveLength(1);
    const out = q.sent as DeliverMessage[];
    expect(out.map((d) => d.user_id).sort()).toEqual([s1.id, s4.id].sort());
    expect(out.find((d) => d.user_id === s4.id)).toMatchObject({
      kind: 'deliver',
      dedupe_key: `push:announcement:${nid}:${s4.id}`,
      locale: 'en',
      course_title: 'Course',
      ref_title: 'Midterm',
    });
    expect(s3).toBeDefined();
    await deliver(e, msg); // same event again → no second fanout
    expect(q.sent).toHaveLength(2);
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
    await env.UNICOU_DB.prepare(
      `INSERT INTO activities (id, course_id, kind, title, status, status_changed_at, created_by, created_at, updated_at)
       VALUES (?, ?, 'question', 'Q1', 'ready', 1, ?, 1, 1)`,
    )
      .bind(aid, lc.cid, lc.teacher.id)
      .run();
    const live = await fanoutRecipients(env, { v: 1, kind: 'fanout', event: 'activity', course_id: lc.cid, ref_id: aid, run: 1 });
    expect(live.map((d) => d.user_id)).toEqual([offline.id]);
    expect(live[0]?.dedupe_key).toBe(`push:activity:${aid}:1:${offline.id}`);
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
    });
    expect(missing).toEqual([]);
    await env.UNICOU_DB.prepare(`UPDATE courses SET visible_to_students = 0 WHERE id = ?`).bind(lc.cid).run();
    const nid = crypto.randomUUID();
    await env.UNICOU_DB.prepare(
      `INSERT INTO announcements (id, course_id, title, author_id, published_at, updated_at) VALUES (?, ?, 'x', ?, 1, 1)`,
    )
      .bind(nid, lc.cid, lc.teacher.id)
      .run();
    expect(await fanoutRecipients(env, { v: 1, kind: 'fanout', event: 'announcement', course_id: lc.cid, ref_id: nid })).toEqual([]);
  });
});

describe('helpers', () => {
  it('pushAllowed reads the S-AUTH-02 preferences (PATCH /me notify_prefs), default on', () => {
    expect(pushAllowed(null, 'announcement')).toBe(true);
    expect(pushAllowed('garbage', 'announcement')).toBe(true);
    expect(pushAllowed('{}', 'activity')).toBe(true);
    expect(pushAllowed('{"activity_open":false}', 'activity')).toBe(false);
    // The old attendance switch (D-18: attendance never pushes) no longer affects anything.
    expect(pushAllowed('{"attendance_open":false}', 'announcement')).toBe(true);
    expect(pushAllowed('{"attendance_open":false}', 'activity')).toBe(true);
    expect(pushAllowed('{"announcement":false}', 'announcement')).toBe(false);
  });

  it('classifyFcmError', () => {
    expect(classifyFcmError(404, { error: { status: 'NOT_FOUND' } }, null)).toEqual({ kind: 'drop', status: 404 });
    expect(classifyFcmError(403, { error: { details: [{ errorCode: 'SENDER_ID_MISMATCH' }] } }, null).kind).toBe('invalid_token');
    expect(classifyFcmError(429, null, '12')).toEqual({ kind: 'retry', status: 429, retryAfterSec: 12 });
    expect(classifyFcmError(500, null, null)).toEqual({ kind: 'retry', status: 500 });
  });
});
