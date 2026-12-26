import { d1 } from '../pg';
import { describe, expect, it } from 'vitest';
import { API, call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';
import { readSebFile } from '../../src/services/seb/file';
import { configKeyOf, requestHash } from '../../src/services/seb/keys';
import { POLICY } from '../../src/lib/policy';
import { withOtherSignature } from '../helpers/forge';

const ITEMS = [{ type: 'single', prompt: 'Capital?', points: 1, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] }];

interface Ctx {
  lc: LiveCourse;
  aid: string;
  student: Record<string, string>;
  other: Record<string, string>;
}

async function setup(settings: Record<string, unknown> = { mode: 'required' }): Promise<Ctx> {
  const lc = await liveCourse(2);
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Midterm', items: ITEMS },
    headers: lc.staffHeaders,
  });
  const aid = (await res.json<{ id: string }>()).id;
  await playQuestion(lc, { id: aid } as Question);
  expect((await call('PUT', `/activities/${aid}/seb/settings`, { body: settings, headers: lc.staffHeaders })).status).toBe(200);
  return {
    lc,
    aid,
    student: await bearer(lc.students[0] as { id: string }),
    other: await bearer(lc.students[1] as { id: string }),
  };
}

/** What the student's SEB gets: the settings file behind the launch link, its start URL's code and its Config Key. */
async function launch(x: Ctx, headers = x.student) {
  const l = await (await call('POST', `/activities/${x.aid}/seb/launch`, { headers })).json<{ download_url: string }>();
  const file = await call('GET', `/seb/config/${l.download_url.split('/').pop() as string}`, { browser: false });
  const { settings } = await readSebFile(new Uint8Array(await file.arrayBuffer()));
  const start = new URL(settings.startURL as string);
  return { code: start.searchParams.get('exam_login'), key: await configKeyOf(settings) };
}

const exchange = (code: string, client = 'native') => call('POST', '/seb/login', { body: { code, client } });
const page = (x: Ctx) => `${API}/api/v1/activities/${x.aid}`;
const withKey = async (x: Ctx, headers: Record<string, string>, key: string) => ({
  ...headers,
  'X-SafeExamBrowser-ConfigKeyHash': await requestHash(page(x), key),
});

describe('signing in inside SEB with the launch link', () => {
  it('trades the code once for a session of that student, who then passes the gate with the file’s own key', async () => {
    const x = await setup();
    const { code, key } = await launch(x);
    expect(code).toMatch(/^el1\./);
    const res = await exchange(code as string);
    expect(res.status).toBe(200);
    const j = await res.json<{ access_token: string; user: { id: string } }>();
    expect(j.user.id).toBe(x.lc.students[0]?.id);
    const signedIn = { Authorization: `Bearer ${j.access_token}` };
    expect((await call('GET', `/activities/${x.aid}`, { headers: await withKey(x, signedIn, key) })).status).toBe(200);

    // Once only.
    const again = await exchange(code as string);
    expect(again.status).toBe(401);
    expect(await errCode(again)).toBe('common.errUnauthorized');
  });

  it('a web client gets cookies, not tokens', async () => {
    const x = await setup();
    const { code } = await launch(x);
    const res = await exchange(code as string, 'web');
    expect(res.status).toBe(200);
    expect(res.headers.get('set-cookie')).toBeTruthy();
    expect(await res.json()).not.toHaveProperty('access_token');
  });

  it('the session is for the exam only: signing out everywhere is not one of its calls', async () => {
    const x = await setup();
    const { code } = await launch(x);
    const j = await (await exchange(code as string)).json<{ access_token: string }>();
    const res = await call('POST', '/auth/logout-all', { headers: { Authorization: `Bearer ${j.access_token}` } });
    expect(await errCode(res)).toBe('auth.errExamSessionScope');
  });

  it('refuses a forged or changed code', async () => {
    const x = await setup();
    const { code } = await launch(x);
    expect((await exchange(withOtherSignature(code as string))).status).toBe(401);
    expect((await exchange('el1.0190a0a0-0000-7000-8000-000000000000.aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa')).status).toBe(401);
  });

  it('refuses a code used too late', async () => {
    const x = await setup();
    const { code } = await launch(x);
    advance(POLICY.SEB_LOGIN_TTL + 1_000);
    expect((await exchange(code as string)).status).toBe(401);
  });

  it('refuses a student no longer in the course', async () => {
    const x = await setup();
    const { code } = await launch(x);
    await d1.prepare('DELETE FROM course_members WHERE course_id = ? AND user_id = ?').bind(x.lc.cid, x.lc.students[0]?.id).run();
    expect((await exchange(code as string)).status).toBe(401);
  });

  it('one student’s key does not let another student in', async () => {
    const x = await setup();
    const { key } = await launch(x);
    expect((await call('GET', `/activities/${x.aid}`, { headers: await withKey(x, x.other, key) })).status).toBe(403);
  });

  it('a key from before the settings changed no longer opens the exam', async () => {
    const x = await setup();
    const { key } = await launch(x);
    expect((await call('GET', `/activities/${x.aid}`, { headers: await withKey(x, x.student, key) })).status).toBe(200);
    expect(
      (
        await call('PUT', `/activities/${x.aid}/seb/settings`, {
          body: { mode: 'required', options: { allow_quit: false } },
          headers: x.lc.staffHeaders,
        })
      ).status,
    ).toBe(200);
    expect((await call('GET', `/activities/${x.aid}`, { headers: await withKey(x, x.student, key) })).status).toBe(403);
  });

  it('a save that does not change the file (mode, proctor password, saving again) keeps running students’ keys', async () => {
    const x = await setup();
    const { key } = await launch(x);
    const put = (body: Record<string, unknown>) => call('PUT', `/activities/${x.aid}/seb/settings`, { body, headers: x.lc.staffHeaders });
    const stamp = async () =>
      (await d1.prepare('SELECT updated_at AS t FROM seb_settings WHERE activity_id = ?').bind(x.aid).first<{ t: number }>())?.t;
    const before = await stamp();
    // Saving the same settings again (the retry after a seb.liveSync 503) only syncs: nothing is rewritten.
    expect((await put({ mode: 'required' })).status).toBe(200);
    expect(await stamp()).toBe(before);
    expect((await put({ mode: 'required', proctor_password: 'room-42' })).status).toBe(200);
    expect((await put({ mode: 'record', proctor_password: 'room-42' })).status).toBe(200);
    expect((await put({ mode: 'required' })).status).toBe(200);
    expect((await call('GET', `/activities/${x.aid}`, { headers: await withKey(x, x.student, key) })).status).toBe(200);
  });

  it('the key the page reports through SEB’s JavaScript works too', async () => {
    const x = await setup();
    const { key } = await launch(x);
    const pageUrl = `${API}/courses/${x.lc.cid}/exam/${x.aid}`;
    const res = await call('GET', `/activities/${x.aid}`, {
      headers: { ...x.student, 'X-UniCou-Seb-Page': pageUrl, 'X-UniCou-Seb-Config-Key': await requestHash(pageUrl, key) },
    });
    expect(res.status).toBe(200);
    const status = await (
      await call('GET', `/activities/${x.aid}/seb/status`, {
        headers: { ...x.student, 'X-UniCou-Seb-Page': pageUrl, 'X-UniCou-Seb-Config-Key': await requestHash(pageUrl, key) },
      })
    ).json();
    expect(status).toMatchObject({ satisfied: true });
  });

  it('no code when the Browser Exam Key must match: that list is made from one fixed file', async () => {
    const x = await setup({ mode: 'required', verify: 'browser_exam_key', bek: ['b'.repeat(64)] });
    expect((await launch(x)).code).toBeNull();
  });
});
