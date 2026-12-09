import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { API, call, errCode, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';
import { requestHash } from '../../src/services/seb/keys';
import { readSebFile, writeSebFile } from '../../src/services/seb/file';
import { configKeyOf } from '../../src/services/seb/keys';
import { parsePlist } from '../../src/services/seb/plist';

const ITEMS = [{ type: 'single', prompt: 'Capital?', points: 1, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] }];
const BEK = 'b'.repeat(64);
const b64 = (b: Uint8Array) => btoa(String.fromCharCode(...b));

interface Ctx {
  lc: LiveCourse;
  aid: string;
  url: string;
  staff: Record<string, string>;
  student: Record<string, string>;
  ck: string;
}

async function setup(settings: Record<string, unknown> = { mode: 'required' }): Promise<Ctx> {
  const lc = await liveCourse(2);
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'Midterm', items: ITEMS },
    headers: lc.staffHeaders,
  });
  const aid = (await res.json<{ id: string }>()).id;
  await playQuestion(lc, { id: aid } as Question);
  const put = await call('PUT', `/activities/${aid}/seb/settings`, { body: settings, headers: lc.staffHeaders });
  expect(put.status).toBe(200);
  const j = await put.json<{ config_key: string }>();
  return {
    lc,
    aid,
    url: `${API}/api/v1/activities/${aid}`,
    staff: lc.staffHeaders,
    student: await bearer(lc.students[0] as { id: string }),
    ck: j.config_key,
  };
}

const reason = async (res: Response) => (await res.clone().json<{ error: { extra?: { reason?: string }; reason?: string } }>()).error;

describe('the SEB gate on exam content', () => {
  it('lets everyone in while SEB is off', async () => {
    const lc = await liveCourse(1);
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'exam', title: 'T', items: ITEMS },
      headers: lc.staffHeaders,
    });
    const aid = (await res.json<{ id: string }>()).id;
    await playQuestion(lc, { id: aid } as Question);
    expect((await call('GET', `/activities/${aid}`, { headers: await bearer(lc.students[0] as { id: string }) })).status).toBe(200);
  });

  it('refuses a student without SEB keys, and says why', async () => {
    const x = await setup();
    const res = await call('GET', `/activities/${x.aid}`, { headers: x.student });
    expect(res.status).toBe(403);
    expect(await errCode(res)).toBe('common.errForbidden');
    expect(JSON.stringify(await reason(res))).toContain('seb.required');
  });

  it('accepts the Config Key hash in SEB’s header', async () => {
    const x = await setup();
    const ok = await call('GET', `/activities/${x.aid}`, {
      headers: { ...x.student, 'X-SafeExamBrowser-ConfigKeyHash': await requestHash(x.url, x.ck) },
    });
    expect(ok.status).toBe(200);
  });

  it('refuses a hash made for another page or another key', async () => {
    const x = await setup();
    const wrongUrl = await call('GET', `/activities/${x.aid}`, {
      headers: { ...x.student, 'X-SafeExamBrowser-ConfigKeyHash': await requestHash(`${x.url}/other`, x.ck) },
    });
    expect(wrongUrl.status).toBe(403);
    expect(JSON.stringify(await reason(wrongUrl))).toContain('seb.invalid');
    const wrongKey = await call('GET', `/activities/${x.aid}`, {
      headers: { ...x.student, 'X-SafeExamBrowser-ConfigKeyHash': await requestHash(x.url, 'c'.repeat(64)) },
    });
    expect(wrongKey.status).toBe(403);
  });

  it('accepts the values the web app reads from SEB’s JavaScript API, for a page on this site', async () => {
    const x = await setup();
    const page = `${API}/courses/${x.lc.cid}/exam/${x.aid}`;
    const ok = await call('GET', `/activities/${x.aid}`, {
      headers: { ...x.student, 'X-UniCou-Seb-Page': page, 'X-UniCou-Seb-Config-Key': await requestHash(page, x.ck) },
    });
    expect(ok.status).toBe(200);
    const foreign = 'https://evil.example/exam';
    const bad = await call('GET', `/activities/${x.aid}`, {
      headers: { ...x.student, 'X-UniCou-Seb-Page': foreign, 'X-UniCou-Seb-Config-Key': await requestHash(foreign, x.ck) },
    });
    expect(bad.status).toBe(403);
  });

  it('does not stop the teacher', async () => {
    const x = await setup();
    expect((await call('GET', `/activities/${x.aid}`, { headers: x.staff })).status).toBe(200);
  });

  it('guards answering too', async () => {
    const x = await setup();
    const res = await call('POST', `/activities/${x.aid}/submission`, {
      headers: { ...x.student, 'Idempotency-Key': crypto.randomUUID() },
      body: { answers: [] },
    });
    expect(res.status).toBe(403);
    expect((await call('GET', `/activities/${x.aid}/my-response`, { headers: x.student })).status).toBe(403);
  });

  it('record mode lets the student in and leaves a note for the teacher', async () => {
    const x = await setup({ mode: 'record' });
    expect((await call('GET', `/activities/${x.aid}`, { headers: x.student })).status).toBe(200);
    const ev = await (
      await call('GET', `/activities/${x.aid}/seb/events`, { headers: x.staff })
    ).json<{ results: { reason: string; enforced: boolean }[] }>();
    expect(ev.results).toMatchObject([{ reason: 'seb.required', enforced: false, display_name: expect.any(String) as string }]);
  });

  it('lists blocked attempts once a minute at most', async () => {
    const x = await setup();
    for (let i = 0; i < 3; i++) await call('GET', `/activities/${x.aid}`, { headers: x.student });
    const ev = await (
      await call('GET', `/activities/${x.aid}/seb/events`, { headers: x.staff })
    ).json<{ results: { enforced: boolean }[] }>();
    expect(ev.results).toHaveLength(1);
    expect(ev.results[0]?.enforced).toBe(true);
  });

  it('an exempt student does not need SEB, and the exemption can be lifted', async () => {
    const x = await setup();
    const uid = (x.lc.students[0] as { id: string }).id;
    expect((await call('PUT', `/activities/${x.aid}/seb/exempt/${uid}`, { headers: x.staff, body: { exempt: true } })).status).toBe(200);
    const listed = await (
      await call('GET', `/activities/${x.aid}/seb/settings`, { headers: x.staff })
    ).json<{ exempt: { user_id: string }[] }>();
    expect(listed.exempt.map((e) => e.user_id)).toEqual([uid]);
    expect((await call('GET', `/activities/${x.aid}`, { headers: x.student })).status).toBe(200);
    await call('PUT', `/activities/${x.aid}/seb/exempt/${uid}`, { headers: x.staff, body: { exempt: false } });
    expect((await call('GET', `/activities/${x.aid}`, { headers: x.student })).status).toBe(403);
  });

  it('uses the Browser Exam Key when asked to', async () => {
    const x = await setup({ mode: 'required', verify: 'browser_exam_key', bek: [BEK] });
    const ok = await call('GET', `/activities/${x.aid}`, {
      headers: { ...x.student, 'X-SafeExamBrowser-RequestHash': await requestHash(x.url, BEK) },
    });
    expect(ok.status).toBe(200);
    const ckOnly = await call('GET', `/activities/${x.aid}`, {
      headers: { ...x.student, 'X-SafeExamBrowser-ConfigKeyHash': await requestHash(x.url, x.ck) },
    });
    expect(ckOnly.status).toBe(403);
  });

  it('“both” needs both hashes and “either” one of them', async () => {
    const both = await setup({ mode: 'required', verify: 'both', bek: [BEK] });
    const h = async (x: Ctx) => ({
      'X-SafeExamBrowser-ConfigKeyHash': await requestHash(x.url, x.ck),
      'X-SafeExamBrowser-RequestHash': await requestHash(x.url, BEK),
    });
    expect((await call('GET', `/activities/${both.aid}`, { headers: { ...both.student, ...(await h(both)) } })).status).toBe(200);
    expect(
      (
        await call('GET', `/activities/${both.aid}`, {
          headers: { ...both.student, 'X-SafeExamBrowser-ConfigKeyHash': await requestHash(both.url, both.ck) },
        })
      ).status,
    ).toBe(403);
    const either = await setup({ mode: 'required', verify: 'either', bek: [BEK] });
    expect(
      (
        await call('GET', `/activities/${either.aid}`, {
          headers: { ...either.student, 'X-SafeExamBrowser-RequestHash': await requestHash(either.url, BEK) },
        })
      ).status,
    ).toBe(200);
  });

  it('refuses a key mode with no key to check', async () => {
    const lc = await liveCourse(1);
    const aid = (
      await (
        await call('POST', `/courses/${lc.cid}/activities`, { body: { kind: 'exam', title: 'T', items: ITEMS }, headers: lc.staffHeaders })
      ).json<{ id: string }>()
    ).id;
    const res = await call('PUT', `/activities/${aid}/seb/settings`, {
      headers: lc.staffHeaders,
      body: { mode: 'required', verify: 'both', bek: [] },
    });
    expect(res.status).toBe(400);
  });

  it('status tells the page whether this request is good', async () => {
    const x = await setup();
    expect(await (await call('GET', `/activities/${x.aid}/seb/status`, { headers: x.student })).json()).toMatchObject({
      mode: 'required',
      required: true,
      satisfied: false,
    });
    const ok = await call('GET', `/activities/${x.aid}/seb/status`, {
      headers: { ...x.student, 'X-SafeExamBrowser-ConfigKeyHash': await requestHash(`${API}/api/v1/activities/${x.aid}/seb/status`, x.ck) },
    });
    expect(await ok.json()).toMatchObject({ satisfied: true });
  });
});

describe('launch link and settings file', () => {
  it('hands the student a link whose file is what the gate expects', async () => {
    const x = await setup({
      mode: 'required',
      options: { allowed_hosts: ['accounts.google.com'], show_taskbar: false },
      quit_password: 'letmeout',
    });
    const launch = await (
      await call('POST', `/activities/${x.aid}/seb/launch`, { headers: x.student })
    ).json<{ launch_url: string; download_url: string; expires_in: number }>();
    expect(launch.launch_url).toMatch(/^seb:\/\/localhost:8787\/api\/v1\/seb\/config\/sc2\./);
    expect(launch.expires_in).toBe(600);
    const token = launch.download_url.split('/').pop() as string;
    const file = await call('GET', `/seb/config/${token}`, { browser: false });
    expect(file.status).toBe(200);
    expect(file.headers.get('content-type')).toBe('application/seb');
    expect(file.headers.get('content-disposition')).toContain('.seb');
    const { settings } = await readSebFile(new Uint8Array(await file.arrayBuffer()));
    expect(settings).toMatchObject({ sendBrowserExamKey: true, showTaskBar: false });
    expect(settings.startURL).toMatch(new RegExp(`^${API}/courses/${x.lc.cid}/exam/${x.aid}\\?exam_login=el1\\.`));
    expect(typeof settings.hashedQuitPassword).toBe('string');
    // The file carries this student's sign-in, so its Config Key is its own; the gate accepts it for this student.
    const own = await configKeyOf(settings);
    expect(own).not.toBe(x.ck);
    const page = `${API}/api/v1/activities/${x.aid}`;
    expect(
      (
        await call('GET', `/activities/${x.aid}`, {
          headers: { ...x.student, 'X-SafeExamBrowser-ConfigKeyHash': await requestHash(page, own) },
        })
      ).status,
    ).toBe(200);
    // The same link fetched again is the same file.
    const again = await call('GET', `/seb/config/${token}`, { browser: false });
    expect(await configKeyOf((await readSebFile(new Uint8Array(await again.arrayBuffer()))).settings)).toBe(own);
  });

  it('refuses a bad token and does not hand out a file for an exam without SEB', async () => {
    expect((await call('GET', '/seb/config/sc2.a.b.-.1.c-aaaaaaaaaaaaaaaa', { browser: false })).status).toBe(401);
    const lc = await liveCourse(1);
    const aid = (
      await (
        await call('POST', `/courses/${lc.cid}/activities`, { body: { kind: 'exam', title: 'T', items: ITEMS }, headers: lc.staffHeaders })
      ).json<{ id: string }>()
    ).id;
    expect((await call('POST', `/activities/${aid}/seb/launch`, { headers: await bearer(lc.students[0] as { id: string }) })).status).toBe(
      409,
    );
  });

  it('never shows the quit password back', async () => {
    const x = await setup({ mode: 'required', quit_password: 'letmeout' });
    const s = await (await call('GET', `/activities/${x.aid}/seb/settings`, { headers: x.staff })).text();
    expect(s).not.toContain('letmeout');
    expect(JSON.parse(s)).toMatchObject({ has_quit_password: true });
  });
});

describe('templates', () => {
  it('takes a .seb exported from SEB as the base of the generated file', async () => {
    const x = await setup({ mode: 'required' });
    const before = x.ck;
    const tpl = parsePlist(
      '<plist><dict><key>allowSpellCheck</key><true/><key>newBrowserWindowByLinkPolicy</key><integer>2</integer></dict></plist>',
    );
    const up = await call('PUT', `/activities/${x.aid}/seb/template`, { headers: x.staff, body: { file: b64(await writeSebFile(tpl)) } });
    expect(up.status).toBe(200);
    const j = await up.json<{ template: { present: boolean }; config_key: string }>();
    expect(j.template.present).toBe(true);
    expect(j.config_key).not.toBe(before);
    const file = await call('GET', `/activities/${x.aid}/seb/config`, { headers: x.staff });
    const { settings } = await readSebFile(new Uint8Array(await file.arrayBuffer()));
    expect(settings).toMatchObject({ allowSpellCheck: true, newBrowserWindowByLinkPolicy: 2, sendBrowserExamKey: true });
    expect(await configKeyOf(settings)).toBe(j.config_key);
    const gone = await (await call('DELETE', `/activities/${x.aid}/seb/template`, { headers: x.staff })).json<{ config_key: string }>();
    expect(gone.config_key).toBe(before);
  });

  it('refuses a file that is not a SEB file', async () => {
    const x = await setup();
    const res = await call('PUT', `/activities/${x.aid}/seb/template`, { headers: x.staff, body: { file: btoa('hello') } });
    expect(res.status).toBe(400);
  });

  it('students cannot read or change settings', async () => {
    const x = await setup();
    expect((await call('GET', `/activities/${x.aid}/seb/settings`, { headers: x.student })).status).toBe(403);
    expect((await call('PUT', `/activities/${x.aid}/seb/settings`, { headers: x.student, body: { mode: 'off' } })).status).toBe(403);
  });
});

/**
 * Routes next to the gate (docs/05-seb-api.md §3 lists only content, answers, hand-in and my-response). Checked on
 * purpose, not by omission: neither of these lets a student outside SEB read the paper of a running exam.
 */
describe('routes outside the gate do not hand over the running paper', () => {
  it('/activities/{aid}/stats: a student gets nothing of an exam while it is open, SEB or not (the exam is not revealed)', async () => {
    const x = await setup();
    const res = await call('GET', `/activities/${x.aid}/stats`, { headers: x.student });
    expect(res.status).toBeGreaterThanOrEqual(400);
    expect(await errCode(res)).toBe('live.errNotRevealed');
  });

  it('/uploads/{fid}/download-url: picture bytes need a file id that only the gated paper (or staff) reveals', async () => {
    const lc = await liveCourse(1);
    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48, 0x44, 0x52, 1, 2, 3, 4]);
    const t = await (
      await call('POST', '/uploads', {
        body: { purpose: 'item_media', course_id: lc.cid, content_type: 'image/png', size: png.byteLength },
        headers: lc.staffHeaders,
      })
    ).json<{ file_id: string; upload_token: string }>();
    const up = await app.request(
      `${API}/api/v1/uploads/${t.file_id}`,
      {
        method: 'PUT',
        body: png,
        headers: { Authorization: `Upload ${t.upload_token}`, 'Content-Type': 'image/png', 'Content-Length': '20' },
      },
      testEnv(),
    );
    expect(up.status).toBe(201);
    const created = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'exam', title: 'Pic', items: [{ ...ITEMS[0], media_file_id: t.file_id }] },
      headers: lc.staffHeaders,
    });
    const aid = (await created.json<{ id: string }>()).id;
    await playQuestion(lc, { id: aid } as Question);
    await call('PUT', `/activities/${aid}/seb/settings`, { body: { mode: 'required' }, headers: lc.staffHeaders });
    const student = await bearer(lc.students[0] as { id: string });
    // The paper itself (where the file id lives) is gated…
    expect((await call('GET', `/activities/${aid}`, { headers: student })).status).toBe(403);
    // …and the id is not in the course's activity list either.
    const list = await call('GET', `/courses/${lc.cid}/activities`, { headers: student });
    expect(await list.text()).not.toContain(t.file_id);
    // Design: with the id known (e.g. seen inside SEB), a member's picture URL is not SEB-gated: the bytes are exactly what
    // a screenshot inside SEB gives, and the id is unguessable. Closing this would need the frontend to send SEB keys on image loads.
    expect((await call('POST', `/uploads/${t.file_id}/download-url`, { headers: student })).status).toBe(200);
    expect((await call('POST', `/uploads/${crypto.randomUUID()}/download-url`, { headers: student })).status).toBe(404);
  });
});
