/**
 * Lock-screen "question open" pilot: the App tells the server which device shows an open question (iOS Live Activity /
 * Android Live Update) and closing the question ends it there through FCM. FCM and Google OAuth are always mocked.
 */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch, getQueueResult } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it } from 'vitest';
import worker from '../../src/index';
import type { Env } from '../../src/env';
import { FCM_SEND_BASE, FCM_TOKEN_KV_KEY, GOOGLE_TOKEN_URI } from '../../src/services/notify/fcm';
import { enqueueLiveEnd, liveEndFcmMessage } from '../../src/services/notify/liveActivities';
import { PUSH_SENDS_PER_INVOCATION } from '../../src/services/notify/push';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, createUser, type TestUser } from '../helpers/fixtures';
import { createQuestion, liveCourse, playQuestion, type LiveCourse } from '../helpers/live';
import { mockOutbound } from '../helpers/outbound';

const PROJECT = 'unicou-test';
const APNS = 'a1'.repeat(32);
let saJson = '';
let restore: () => void = () => undefined;

beforeEach(async () => {
  const keys = (await crypto.subtle.generateKey(
    { name: 'RSASSA-PKCS1-v1_5', modulusLength: 2048, publicExponent: new Uint8Array([1, 0, 1]), hash: 'SHA-256' },
    true,
    ['sign', 'verify'],
  )) as CryptoKeyPair;
  const pkcs8 = new Uint8Array((await crypto.subtle.exportKey('pkcs8', keys.privateKey)) as ArrayBuffer);
  const b64 = btoa(String.fromCharCode(...pkcs8));
  const pem = `-----BEGIN PRIVATE KEY-----\n${(b64.match(/.{1,64}/g) ?? []).join('\n')}\n-----END PRIVATE KEY-----\n`;
  saJson = JSON.stringify({ client_email: 'push@unicou-test.iam.gserviceaccount.com', private_key: pem });
  await env.UNICOU_KV.delete(FCM_TOKEN_KV_KEY);
});
afterEach(() => {
  restore();
  restore = () => undefined;
});

const configured = (over: Partial<Env> = {}): Env => testEnv({ FCM_SERVICE_ACCOUNT: saJson, FCM_PROJECT_ID: PROJECT, ...over });

async function addToken(userId: string, platform: 'ios' | 'android'): Promise<string> {
  const token = `tok-${crypto.randomUUID()}`;
  await env.UNICOU_DB.prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, ?, ?, ?)`)
    .bind(token, userId, platform, Date.now(), Date.now())
    .run();
  return token;
}

const rows = async (aid: string) =>
  (
    await env.UNICOU_DB.prepare(
      `SELECT device_token, run_no, apns_token FROM live_activity_devices WHERE activity_id = ? ORDER BY device_token`,
    )
      .bind(aid)
      .all<{ device_token: string; run_no: number; apns_token: string | null }>()
  ).results;

async function register(s: TestUser, aid: string, token: string, body: Record<string, unknown>) {
  return call('PUT', `/activities/${aid}/live-activity/${token}`, { body, headers: await bearer(s) });
}

async function openQuestion(): Promise<{ lc: LiveCourse; aid: string; run: number }> {
  const lc = await liveCourse(2);
  const q = await createQuestion(lc);
  const st = await playQuestion(lc, q);
  return { lc, aid: q.id, run: st.run_no };
}

describe('PUT/DELETE /activities/{aid}/live-activity/{device_token}', () => {
  it('a student records the device showing the open question; iOS keeps the Live Activity token', async () => {
    const { lc, aid, run } = await openQuestion();
    const s = lc.students[0] as TestUser;
    const ios = await addToken(s.id, 'ios');
    const android = await addToken(s.id, 'android');
    expect((await register(s, aid, ios, { run_no: run, apns_token: APNS })).status).toBe(200);
    // Android has no ActivityKit token: one sent anyway is not kept.
    expect((await register(s, aid, android, { run_no: run, apns_token: APNS })).status).toBe(200);
    const got = await rows(aid);
    expect(got).toHaveLength(2);
    expect(got.find((r) => r.device_token === ios)?.apns_token).toBe(APNS);
    expect(got.find((r) => r.device_token === android)?.apns_token).toBeNull();

    // Answered on the device: it ends there and the row goes; removing twice is fine.
    const del = () => call('DELETE', `/activities/${aid}/live-activity/${ios}`, { headers: {} });
    expect((await call('DELETE', `/activities/${aid}/live-activity/${ios}`, { headers: await bearer(s) })).status).toBe(204);
    expect((await call('DELETE', `/activities/${aid}/live-activity/${ios}`, { headers: await bearer(s) })).status).toBe(204);
    expect((await del()).status).toBe(401);
    expect((await rows(aid)).map((r) => r.device_token)).toEqual([android]);
  });

  it('a repeat without a token (the App restarted) keeps the iOS token of the same run, not of an older one', async () => {
    const { lc, aid, run } = await openQuestion();
    const s = lc.students[0] as TestUser;
    const ios = await addToken(s.id, 'ios');
    await register(s, aid, ios, { run_no: run, apns_token: APNS });
    expect((await register(s, aid, ios, { run_no: run })).status).toBe(200);
    expect((await rows(aid))[0]?.apns_token).toBe(APNS);
    // A row left from an older run: its Live Activity is gone, and so is its token.
    await env.UNICOU_DB.prepare(`UPDATE live_activity_devices SET run_no = ? WHERE activity_id = ?`)
      .bind(run - 1, aid)
      .run();
    expect((await register(s, aid, ios, { run_no: run })).status).toBe(200);
    expect(await rows(aid)).toEqual([{ device_token: ios, run_no: run, apns_token: null }]);
  });

  it("only the student's own device, only for the open run, only students of the course", async () => {
    const { lc, aid, run } = await openQuestion();
    const [s, other] = lc.students as [TestUser, TestUser];
    const others = await addToken(other.id, 'android');
    expect(await errCode(await register(s, aid, others, { run_no: run }))).toBe('common.errNotFound');
    const mine = await addToken(s.id, 'android');
    expect(await errCode(await register(s, aid, mine, { run_no: run + 1 }))).toBe('live.errClosed');
    const outsider = await createUser();
    const theirs = await addToken(outsider.id, 'android');
    expect((await register(outsider, aid, theirs, { run_no: run })).status).toBe(404); // not a member: the course is not there
    expect(
      (await call('PUT', `/activities/${aid}/live-activity/${mine}`, { body: { run_no: run }, headers: lc.staffHeaders })).status,
    ).toBe(403);
    expect((await register(s, aid, mine, { run_no: run, apns_token: 'not-hex' })).status).toBe(400);
    expect(await rows(aid)).toEqual([]);
  });

  it('exams and peer reviews are not shown on the lock screen, so they cannot be added', async () => {
    const { lc, aid, run } = await openQuestion();
    const s = lc.students[0] as TestUser;
    const mine = await addToken(s.id, 'android');
    for (const kind of ['exam', 'peer']) {
      await env.UNICOU_DB.prepare(`UPDATE activities SET kind = ? WHERE id = ?`).bind(kind, aid).run();
      expect(await errCode(await register(s, aid, mine, { run_no: run }))).toBe('live.errClosed');
    }
    expect(await rows(aid)).toEqual([]);
  });

  it('a closed question cannot be added', async () => {
    const { lc, aid, run } = await openQuestion();
    const s = lc.students[0] as TestUser;
    const mine = await addToken(s.id, 'ios');
    expect((await call('POST', `/activities/${aid}/close`, { body: {}, headers: lc.staffHeaders })).status).toBe(200);
    expect(await errCode(await register(s, aid, mine, { run_no: run, apns_token: APNS }))).toBe('live.errClosed');
  });

  it('deleting the device token removes what it showed', async () => {
    const { lc, aid, run } = await openQuestion();
    const s = lc.students[0] as TestUser;
    const mine = await addToken(s.id, 'android');
    await register(s, aid, mine, { run_no: run });
    expect((await call('DELETE', `/me/push-tokens/${mine}`, { headers: await bearer(s) })).status).toBe(204);
    expect(await rows(aid)).toEqual([]);
  });
});

describe('live_end → FCM', () => {
  const SEND_URL = `${FCM_SEND_BASE}/${PROJECT}/messages:send`;
  function google(fcm: (token: string) => Response | Promise<Response> = () => Response.json({ name: 'projects/x/messages/1' })) {
    const sends: Record<string, unknown>[] = [];
    const m = mockOutbound({
      [GOOGLE_TOKEN_URI]: () => Response.json({ access_token: 'ya29.x', expires_in: 3599 }),
      [SEND_URL]: (r) => {
        const body = JSON.parse(r.init?.body as string) as { message: Record<string, unknown> & { token: string } };
        sends.push(body.message);
        return fcm(body.message.token);
      },
    });
    restore = m.restore;
    return sends;
  }
  async function run(e: Env, body: unknown, attempts = 1) {
    const batch = createMessageBatch('unicou-push', [{ id: crypto.randomUUID(), timestamp: new Date(), attempts, body }]);
    const ctx = createExecutionContext();
    await worker.queue(batch, e, ctx);
    return getQueueResult(batch, ctx);
  }

  it('ends the iOS Live Activity by its token and the Android Live Update by a data message, then drops the rows', async () => {
    const { lc, aid, run: runNo } = await openQuestion();
    const [s1, s2] = lc.students as [TestUser, TestUser];
    const ios = await addToken(s1.id, 'ios');
    const android = await addToken(s2.id, 'android');
    const silentIos = await addToken(s2.id, 'ios');
    await register(s1, aid, ios, { run_no: runNo, apns_token: APNS });
    await register(s2, aid, android, { run_no: runNo });
    await register(s2, aid, silentIos, { run_no: runNo }); // never sent its Live Activity token
    const sends = google();
    const r = await run(configured(), { v: 1, kind: 'live_end', course_id: lc.cid, activity_id: aid, run: runNo });
    expect(r.explicitAcks).toHaveLength(1);
    expect(sends).toHaveLength(2);
    const toIos = sends.find((m) => m.token === ios) as { apns: Record<string, unknown> };
    expect(toIos.apns.live_activity_token).toBe(APNS);
    expect((toIos.apns.payload as { aps: Record<string, unknown> }).aps).toMatchObject({ event: 'end', 'content-state': {} });
    expect(sends.find((m) => m.token === android)).toMatchObject({ data: { type: 'activity_end', activity_id: aid } });
    expect(await rows(aid)).toEqual([]);
  });

  it('an older run is left alone; a busy FCM is tried again later and keeps the rows', async () => {
    const { lc, aid, run: runNo } = await openQuestion();
    const s = lc.students[0] as TestUser;
    const android = await addToken(s.id, 'android');
    await register(s, aid, android, { run_no: runNo });
    const sends = google(() => new Response('busy', { status: 503 }));
    expect(
      (await run(configured(), { v: 1, kind: 'live_end', course_id: lc.cid, activity_id: aid, run: runNo + 1 })).explicitAcks,
    ).toHaveLength(1);
    expect(sends).toHaveLength(0);
    const q = fakeQueue();
    const m = { v: 1, kind: 'live_end', course_id: lc.cid, activity_id: aid, run: runNo } as const;
    const r = await run(configured({ UNICOU_PUSH_QUEUE: q.queue }), m);
    // acked, and a follow-up after the backoff tries again; the row stays for it
    expect(r.explicitAcks).toHaveLength(1);
    expect(q.sent).toEqual([{ ...m, attempt: 2 }]);
    expect(await rows(aid)).toHaveLength(1);
    // the last attempt gives up
    const q2 = fakeQueue();
    await run(configured({ UNICOU_PUSH_QUEUE: q2.queue }), { ...m, attempt: 5 });
    expect(q2.sent).toEqual([]);
  });

  it("ends at most a run's budget of devices at once; the rest go on in a follow-up right away", async () => {
    const { lc, aid, run: runNo } = await openQuestion();
    const s = lc.students[0] as TestUser;
    const t = Date.now();
    for (let i = 0; i < 45; i++) {
      const token = await addToken(s.id, 'android');
      await env.UNICOU_DB.prepare(
        `INSERT INTO live_activity_devices (device_token, activity_id, run_no, user_id, apns_token, created_at) VALUES (?, ?, ?, ?, NULL, ?)`,
      )
        .bind(token, aid, runNo, s.id, t)
        .run();
    }
    const sends = google();
    const q = fakeQueue();
    const m = { v: 1, kind: 'live_end', course_id: lc.cid, activity_id: aid, run: runNo } as const;
    await run(configured({ UNICOU_PUSH_QUEUE: q.queue }), m);
    expect(sends).toHaveLength(PUSH_SENDS_PER_INVOCATION);
    expect(await rows(aid)).toHaveLength(45 - PUSH_SENDS_PER_INVOCATION);
    expect(q.sent).toEqual([{ ...m, attempt: 1 }]);
    await run(configured({ UNICOU_PUSH_QUEUE: q.queue }), q.sent[0]);
    expect(await rows(aid)).toEqual([]);
    expect(q.sent).toHaveLength(1);
  });

  it("a device that registers for the next run meanwhile keeps that run's row", async () => {
    const { lc, aid, run: runNo } = await openQuestion();
    const s = lc.students[0] as TestUser;
    const android = await addToken(s.id, 'android');
    await register(s, aid, android, { run_no: runNo });
    // While the end goes out, the question runs again and the device shows (and registers) the new run.
    google(async () => {
      await env.UNICOU_DB.prepare(`UPDATE live_activity_devices SET run_no = ? WHERE device_token = ?`)
        .bind(runNo + 1, android)
        .run();
      return Response.json({ name: 'projects/x/messages/1' });
    });
    await run(configured(), { v: 1, kind: 'live_end', course_id: lc.cid, activity_id: aid, run: runNo });
    expect(await rows(aid)).toEqual([{ device_token: android, run_no: runNo + 1, apns_token: null }]);
  });

  it('a dead device token goes, with its row', async () => {
    const { lc, aid, run: runNo } = await openQuestion();
    const s = lc.students[0] as TestUser;
    const android = await addToken(s.id, 'android');
    await register(s, aid, android, { run_no: runNo });
    google(() => Response.json({ error: { status: 'NOT_FOUND', details: [{ errorCode: 'UNREGISTERED' }] } }, { status: 404 }));
    await run(configured(), { v: 1, kind: 'live_end', course_id: lc.cid, activity_id: aid, run: runNo });
    expect(await rows(aid)).toEqual([]);
    expect(await env.UNICOU_DB.prepare(`SELECT 1 FROM device_tokens WHERE token = ?`).bind(android).first()).toBeNull();
  });

  it("a dead Live Activity token only drops the row: the device's push token stays", async () => {
    const { lc, aid, run: runNo } = await openQuestion();
    const s = lc.students[0] as TestUser;
    const ios = await addToken(s.id, 'ios');
    await register(s, aid, ios, { run_no: runNo, apns_token: APNS });
    google(() => Response.json({ error: { status: 'NOT_FOUND', details: [{ errorCode: 'UNREGISTERED' }] } }, { status: 404 }));
    await run(configured(), { v: 1, kind: 'live_end', course_id: lc.cid, activity_id: aid, run: runNo });
    expect(await rows(aid)).toEqual([]);
    expect(await env.UNICOU_DB.prepare(`SELECT 1 FROM device_tokens WHERE token = ?`).bind(ios).first()).not.toBeNull();
  });
});

describe('enqueueLiveEnd', () => {
  it('one message per closed run; nothing when push is not configured', async () => {
    const sent: { body: unknown; options: unknown }[] = [];
    const queue = { send: (body: unknown, options: unknown) => Promise.resolve(void sent.push({ body, options })) } as unknown as Queue;
    await enqueueLiveEnd(configured({ UNICOU_PUSH_QUEUE: queue }), { course_id: 'c', activity_id: 'a', run: 2 });
    // Delayed, so a device that registered just before the close (D1 still said open) is ended too.
    expect(sent).toEqual([
      { body: { v: 1, kind: 'live_end', course_id: 'c', activity_id: 'a', run: 2 }, options: { contentType: 'json', delaySeconds: 10 } },
    ]);
    const none = fakeQueue();
    await enqueueLiveEnd(testEnv({ UNICOU_PUSH_QUEUE: none.queue, FCM_SERVICE_ACCOUNT: '' }), { course_id: 'c', activity_id: 'a', run: 2 });
    expect(none.sent).toEqual([]);
  });

  it('the FCM end message never carries answers: ids only', () => {
    const m = liveEndFcmMessage({ deviceToken: 't', platform: 'android', apnsToken: null }, 'aid', 1_700_000_000_000);
    expect(m).toEqual({
      message: { token: 't', data: { v: '1', type: 'activity_end', activity_id: 'aid' }, android: { priority: 'HIGH' } },
    });
  });
});
