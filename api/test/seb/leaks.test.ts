/**
 * Every way a student could read an exam's questions without Safe Exam Browser (docs/05-seb-api.md §3, SDD §22.45).
 * The student here is a course member in an ordinary browser: signed in, no SEB keys.
 */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { API, call } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { launchKey } from '../helpers/seb';
import {
  connect,
  drainAlarms,
  failD1,
  healD1,
  hello,
  liveCourse,
  playQuestion,
  uploadFile,
  type LiveCourse,
  type Question,
  type TestSocket,
} from '../helpers/live';
import { requestHash } from '../../src/services/seb/keys';

const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48, 0x44, 0x52, 1, 2, 3, 4]);
const PROMPT = 'SECRET-PROMPT';
const OPTION = 'SECRET-OPTION';

interface Exam {
  lc: LiveCourse;
  aid: string;
  files: { item: string; option: string; explanation: string };
  ck: string;
  student: TestUser;
  other: TestUser;
}

const png = (lc: LiveCourse, purpose: string) => uploadFile(lc, lc.teacher, purpose, PNG, 'image/png', 'p.png');

async function putSeb(lc: LiveCourse, aid: string, settings: Record<string, unknown>): Promise<string> {
  const res = await call('PUT', `/activities/${aid}/seb/settings`, { body: settings, headers: lc.staffHeaders });
  expect(res.status).toBe(200);
  return (await res.json<{ config_key: string }>()).config_key;
}

/** A ready exam with a picture on the question, on an option and as the explanation; `settings` null = no SEB. */
async function readyExam(settings: Record<string, unknown> | null = { mode: 'required' }, over: Record<string, unknown> = {}) {
  const lc = await liveCourse(2);
  const files = { item: await png(lc, 'item_media'), option: await png(lc, 'option_media'), explanation: await png(lc, 'explanation') };
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: {
      kind: 'exam',
      title: 'Midterm',
      items: [
        {
          type: 'single',
          prompt: PROMPT,
          points: 1,
          media_file_id: files.item,
          explanation_file_id: files.explanation,
          options: [{ label: OPTION, is_correct: true, media_file_id: files.option }, { label: 'No' }],
        },
      ],
      ...over,
    },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  const aid = (await res.json<{ id: string }>()).id;
  const ck = settings === null ? '' : await putSeb(lc, aid, settings);
  return { lc, aid, files, ck, student: lc.students[0] as TestUser, other: lc.students[1] as TestUser } satisfies Exam;
}

const open = (x: Exam) => playQuestion(x.lc, { id: x.aid } as Question);

async function openExam(settings?: Record<string, unknown> | null): Promise<Exam> {
  const x = await readyExam(settings);
  await open(x);
  return x;
}

async function exempt(x: Exam, user: TestUser, on = true): Promise<void> {
  const res = await call('PUT', `/activities/${x.aid}/seb/exempt/${user.id}`, { headers: x.lc.staffHeaders, body: { exempt: on } });
  expect(res.status).toBe(200);
}

/** Live data shows an exam's questions only to a student with a paper (SDD §22.28). */
const startPaper = async (x: Exam, user: TestUser) => {
  expect((await call('GET', `/activities/${x.aid}`, { headers: await bearer(user) })).status).toBe(200);
};

const snapshotText = async (x: Exam, user: TestUser) => {
  const res = await call('GET', `/courses/${x.lc.cid}/live`, { headers: await bearer(user) });
  expect(res.status).toBe(200);
  return res.text();
};

function expectNoContent(x: Exam, text: string) {
  expect(text).not.toContain(PROMPT);
  expect(text).not.toContain(OPTION);
  expect(text).not.toContain(x.files.item);
  expect(text).not.toContain(x.files.option);
}

async function socketOf(x: Exam, user: TestUser): Promise<TestSocket> {
  const { socket } = await connect(x.lc, user);
  expect(socket).not.toBeNull();
  return socket as TestSocket;
}

async function helloSnapshot(x: Exam, user: TestUser): Promise<string> {
  const s = await socketOf(x, user);
  s.send('hello', {});
  const m = await s.next('snapshot');
  s.ws.close();
  return JSON.stringify(m);
}

const downloadUrl = async (user: TestUser, fid: string, headers: Record<string, string> = {}) =>
  call('POST', `/uploads/${fid}/download-url`, { headers: { ...(await bearer(user)), ...headers } });

const sebHeader = async (fid: string, key: string) => ({
  'X-SafeExamBrowser-ConfigKeyHash': await requestHash(`${API}/api/v1/uploads/${fid}/download-url`, key),
});

describe('live snapshot (GET /courses/{cid}/live)', () => {
  it('has no question content for a student of a SEB exam', async () => {
    const x = await openExam();
    const text = await snapshotText(x, x.student);
    expectNoContent(x, text);
    expect(JSON.parse(text)).toMatchObject({ activities: [{ activity_id: x.aid, phase: 'open', items: [], seb_locked: true }] });
  });

  it('is withheld too when SEB is turned on after the exam opened, and comes back when turned off', async () => {
    const x = await openExam(null);
    await startPaper(x, x.student);
    expect(await snapshotText(x, x.student)).toContain(PROMPT);
    await putSeb(x.lc, x.aid, { mode: 'required' });
    expectNoContent(x, await snapshotText(x, x.student));
    await putSeb(x.lc, x.aid, { mode: 'off' });
    expect(await snapshotText(x, x.student)).toContain(PROMPT);
  });

  it('is withheld when only Take a Test is required', async () => {
    const x = await openExam({ mode: 'off', take_a_test: { mode: 'required' } });
    expectNoContent(x, await snapshotText(x, x.student));
  });

  it('keeps the content for staff, for an exempt student, and in record mode', async () => {
    const x = await openExam();
    expect(await (await call('GET', `/courses/${x.lc.cid}/live`, { headers: x.lc.staffHeaders })).text()).toContain(PROMPT);
    await exempt(x, x.student);
    await startPaper(x, x.student);
    expect(await snapshotText(x, x.student)).toContain(PROMPT);
    expectNoContent(x, await snapshotText(x, x.other));
    await exempt(x, x.student, false);
    expectNoContent(x, await snapshotText(x, x.student));

    const record = await openExam({ mode: 'record' });
    await startPaper(record, record.student);
    expect(await snapshotText(record, record.student)).toContain(PROMPT);
  });

  it('a save that cannot reach the live channel fails visibly, and the channel withholds until it reads the lock again', async () => {
    const x = await openExam(null);
    await startPaper(x, x.student);
    expect(await snapshotText(x, x.student)).toContain(PROMPT);
    failD1((_op, sql) => /seb_exemptions/i.test(sql)); // the live channel's read of the new lock
    const res = await call('PUT', `/activities/${x.aid}/seb/settings`, { body: { mode: 'required' }, headers: x.lc.staffHeaders });
    expect(res.status).toBe(503);
    expect(await res.text()).toContain('seb.liveSync');
    expectNoContent(x, await snapshotText(x, x.student));
    healD1();
    expectNoContent(x, await snapshotText(x, x.student));
    await putSeb(x.lc, x.aid, { mode: 'off' });
    expect(await snapshotText(x, x.student)).toContain(PROMPT);
  });

  it('stays withheld for a unit opened before the object knew about SEB (deploy during an exam)', async () => {
    const x = await openExam();
    await runInDurableObject(x.lc.stub, (_i, state) => {
      state.storage.sql.exec(`DELETE FROM meta WHERE k LIKE 'seb:%'`);
    });
    expectNoContent(x, await snapshotText(x, x.student));
  });
});

describe('live socket', () => {
  it('activity.opened carries no content to a student; staff get it, and an exempt student with their paper', async () => {
    const x = await readyExam();
    await exempt(x, x.other);
    const student = await socketOf(x, x.student);
    const exempted = await socketOf(x, x.other);
    const staff = await socketOf(x, x.lc.teacher);
    for (const s of [student, exempted, staff]) await hello(s);
    await open(x);
    const locked = await student.next('activity.opened');
    expectNoContent(x, JSON.stringify(locked));
    expect(locked.data).toMatchObject({ activity_id: x.aid, items: [], seb_locked: true });
    const unlocked = await exempted.next('activity.opened');
    expectNoContent(x, JSON.stringify(unlocked));
    expect(unlocked.data).not.toHaveProperty('seb_locked');
    await startPaper(x, x.other);
    expect(await helloSnapshot(x, x.other)).toContain(PROMPT);
    expect(JSON.stringify(await staff.next('activity.opened'))).toContain(PROMPT);
    for (const s of [student, exempted, staff]) s.ws.close();
  });

  it('activity.updated (reveal) carries no content or key', async () => {
    const x = await openExam();
    const student = await socketOf(x, x.student);
    await hello(student);
    const res = await call('PATCH', `/activities/${x.aid}/live`, { body: { revealed: true }, headers: x.lc.staffHeaders });
    expect(res.status).toBe(200);
    const m = await student.next('activity.updated');
    expectNoContent(x, JSON.stringify(m));
    expect(JSON.stringify(m)).not.toContain('is_correct');
    student.ws.close();
  });

  it('the snapshot sent on hello has no content', async () => {
    const x = await openExam();
    expectNoContent(x, await helloSnapshot(x, x.student));
  });

  it('replaying missed events (hello with last_seq) has no content', async () => {
    const x = await openExam();
    const s = await socketOf(x, x.student);
    s.send('hello', { last_seq: 0 });
    expectNoContent(x, JSON.stringify(await s.next('activity.opened')));
    s.ws.close();
  });
});

describe('pictures (POST /uploads/{fid}/download-url)', () => {
  it('refuses question, option and explanation pictures of a running SEB exam without SEB, and says why', async () => {
    const x = await openExam();
    for (const fid of Object.values(x.files)) {
      const res = await downloadUrl(x.student, fid);
      expect(res.status).toBe(403);
      expect(await res.text()).toContain('seb.required');
    }
  });

  it('gives them inside SEB, by SEB’s header or by the JavaScript API, and the signed URL then loads', async () => {
    const x = await openExam();
    const { key } = await launchKey(x.aid, await bearer(x.student));
    for (const fid of Object.values(x.files)) expect((await downloadUrl(x.student, fid, await sebHeader(fid, key))).status).toBe(200);
    const page = `${API}/courses/${x.lc.cid}/exam/${x.aid}`;
    const res = await downloadUrl(x.student, x.files.item, {
      'X-UniCou-Seb-Page': page,
      'X-UniCou-Seb-Config-Key': await requestHash(page, key),
    });
    expect(res.status).toBe(200);
    // The image loader sends no SEB keys: the signed URL alone is enough (a documented limit, 5 minutes).
    const { url } = await res.json<{ url: string }>();
    expect((await call('GET', url.replace('/api/v1', ''))).status).toBe(200);
  });

  it('with strict_nonce, asks for the exam’s current token under the hash', async () => {
    const x = await openExam({ mode: 'required', strict_nonce: true });
    const student = await bearer(x.student);
    const { key } = await launchKey(x.aid, student);
    expect((await downloadUrl(x.student, x.files.item, await sebHeader(x.files.item, key))).status).toBe(403);
    const nonce = (await call('GET', `/activities/${x.aid}/seb/status`, { headers: student })).headers.get('X-UniCou-Seb-Nonce') as string;
    const url = `${API}/api/v1/uploads/${x.files.item}/download-url?seb_nonce=${nonce}`;
    const res = await call('POST', `/uploads/${x.files.item}/download-url?seb_nonce=${nonce}`, {
      headers: { ...student, 'X-SafeExamBrowser-ConfigKeyHash': await requestHash(url, key) },
    });
    expect(res.status).toBe(200);
  });

  it('keeps working for staff, an exempt student, record mode, SEB off and a closed exam', async () => {
    const x = await openExam();
    expect((await downloadUrl(x.lc.teacher, x.files.item)).status).toBe(200);
    await exempt(x, x.student);
    expect((await downloadUrl(x.student, x.files.item)).status).toBe(200);

    const record = await openExam({ mode: 'record' });
    expect((await downloadUrl(record.student, record.files.item)).status).toBe(200);
    const events = await (
      await call('GET', `/activities/${record.aid}/seb/events`, { headers: record.lc.staffHeaders })
    ).json<{ results: { reason: string; enforced: boolean }[] }>();
    expect(events.results).toMatchObject([{ reason: 'seb.required', enforced: false }]);

    const off = await openExam(null);
    expect((await downloadUrl(off.student, off.files.item)).status).toBe(200);

    const closed = await openExam();
    expect((await call('POST', `/activities/${closed.aid}/close`, { headers: closed.lc.staffHeaders })).status).toBe(200);
    await drainAlarms(closed.lc.stub);
    expect((await downloadUrl(closed.student, closed.files.item)).status).toBe(200);
  });

  it('a picture shared with a running activity that does not need SEB is no way around it', async () => {
    const x = await openExam();
    const res = await call('POST', `/courses/${x.lc.cid}/activities`, {
      body: { title: 'Practice', items: [{ type: 'text', prompt: 'p', media_file_id: x.files.item }] },
      headers: x.lc.staffHeaders,
    });
    const practice = (await res.json<{ id: string }>()).id;
    await playQuestion(x.lc, { id: practice } as Question);
    expect((await downloadUrl(x.student, x.files.item)).status).toBe(403);
  });
});

describe('public play', () => {
  it('a guest cannot read a question that requires SEB', async () => {
    const lc = await liveCourse(0);
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { title: 'Q', items: [{ type: 'single', prompt: PROMPT, options: [{ label: OPTION }, { label: 'b' }] }] },
      headers: lc.staffHeaders,
    });
    const aid = (await res.json<{ id: string }>()).id;
    await playQuestion(lc, { id: aid } as Question);
    const on = await call('PATCH', `/activities/${aid}/public`, { body: { enabled: true }, headers: lc.staffHeaders });
    const { public_code: code } = await on.json<{ public_code: string }>();
    await putSeb(lc, aid, { mode: 'required' });
    const joined = await (await call('POST', '/public/join', { body: { code } })).json<{ guest_token: string }>();
    const view = await call('GET', `/public/activities/${aid}`, { headers: { 'X-Guest-Token': joined.guest_token } });
    expect(view.status).toBe(403);
    expect(await view.text()).not.toContain(PROMPT);
  });
});

/** Paths that were checked and never handed the questions over. */
describe('paths that carry no question content', () => {
  it('activity list, home and own statistics', async () => {
    const x = await openExam();
    const headers = await bearer(x.student);
    for (const path of [`/courses/${x.lc.cid}/activities`, '/me/home', `/courses/${x.lc.cid}/me/stats`, `/courses/${x.lc.cid}/me/grade`]) {
      const res = await call('GET', path, { headers });
      expectNoContent(x, await res.text());
    }
  });

  it('statistics, review, answers and settings are closed to a student', async () => {
    const x = await openExam();
    const headers = await bearer(x.student);
    for (const path of ['stats', 'review', 'responses', 'item-analysis', 'exam-stats', 'seb/settings', 'monitor']) {
      const res = await call('GET', `/activities/${x.aid}/${path}`, { headers });
      expect(res.status, path).toBeGreaterThanOrEqual(400);
      expectNoContent(x, await res.text());
    }
  });
});
