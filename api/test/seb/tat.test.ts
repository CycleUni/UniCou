import { describe, expect, it } from 'vitest';
import { API, call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { launchKey } from '../helpers/seb';
import { liveCourse, playQuestion, type Question } from '../helpers/live';
import { requestHash } from '../../src/services/seb/keys';
import { TAT_DEFAULTS, tatLaunchUrl, tatOptions, verifyTat } from '../../src/services/seb/tat';

const ITEMS = [{ type: 'single', prompt: 'Capital?', points: 1, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] }];

describe('Take a Test link and report', () => {
  const start = 'https://x.edu/courses/c/activities/a';

  it('builds the ms-edu-secureassessment link', () => {
    expect(tatLaunchUrl(start, TAT_DEFAULTS)).toBe(`ms-edu-secureassessment:${start}#enforceLockdown`);
    expect(tatLaunchUrl(start, { ...TAT_DEFAULTS, text_suggestions: true, printing: true, screen_capture: true })).toBe(
      `ms-edu-secureassessment:${start}#enforceLockdown&enableTextSuggestions&requirePrinting&enableScreenCapture`,
    );
  });

  it('always locks down, also for an older App or a stored setting that says not to', () => {
    const o = tatOptions.parse({ mode: 'record', enforce_lockdown: false });
    expect(o.enforce_lockdown).toBe(true);
    expect(tatLaunchUrl(start, o)).toBe(`ms-edu-secureassessment:${start}#enforceLockdown`);
  });

  it('reads what the page reports', () => {
    expect(verifyTat('secure')).toEqual({ ok: true });
    expect(verifyTat('insecure')).toEqual({ ok: false, reason: 'tat.insecure' });
    expect(verifyTat(undefined)).toEqual({ ok: false, reason: 'tat.required' });
    expect(verifyTat('whatever')).toEqual({ ok: false, reason: 'tat.required' });
  });
});

async function setup(settings: Record<string, unknown>) {
  const lc = await liveCourse(2);
  const res = await call('POST', `/courses/${lc.cid}/activities`, {
    body: { kind: 'exam', title: 'T', items: ITEMS },
    headers: lc.staffHeaders,
  });
  const aid = (await res.json<{ id: string }>()).id;
  await playQuestion(lc, { id: aid } as Question);
  const put = await call('PUT', `/activities/${aid}/seb/settings`, { body: settings, headers: lc.staffHeaders });
  expect(put.status).toBe(200);
  const j = await put.json<{ config_key: string; take_a_test: { mode: string }; take_a_test_url: string }>();
  return { lc, aid, put: j, student: await bearer(lc.students[0] as { id: string }), staff: lc.staffHeaders };
}
const reasonOf = async (res: Response) => JSON.stringify((await res.json<{ error: unknown }>()).error);

describe('the gate with Take a Test', () => {
  it('stores the settings and shows the link', async () => {
    const x = await setup({ mode: 'off', take_a_test: { mode: 'required', printing: true } });
    expect(x.put.take_a_test).toMatchObject({ mode: 'required', enforce_lockdown: true, printing: true, text_suggestions: false });
    expect(x.put.take_a_test_url).toBe(`ms-edu-secureassessment:${API}/courses/${x.lc.cid}/exam/${x.aid}#enforceLockdown&requirePrinting`);
  });

  it('refuses a student whose page does not report Take a Test, and one whose page reports it is not locked down', async () => {
    const x = await setup({ mode: 'off', take_a_test: { mode: 'required' } });
    const none = await call('GET', `/activities/${x.aid}`, { headers: x.student });
    expect(none.status).toBe(403);
    expect(await reasonOf(none)).toContain('tat.required');
    const bad = await call('GET', `/activities/${x.aid}`, { headers: { ...x.student, 'X-UniCou-Tat': 'insecure' } });
    expect(bad.status).toBe(403);
    expect(await reasonOf(bad)).toContain('tat.insecure');
  });

  it('lets in a page that reports a secure environment, and leaves the teacher alone', async () => {
    const x = await setup({ mode: 'off', take_a_test: { mode: 'required' } });
    expect((await call('GET', `/activities/${x.aid}`, { headers: { ...x.student, 'X-UniCou-Tat': 'secure' } })).status).toBe(200);
    expect((await call('GET', `/activities/${x.aid}`, { headers: x.staff })).status).toBe(200);
  });

  it('record mode lets the student in and writes the event', async () => {
    const x = await setup({ mode: 'off', take_a_test: { mode: 'record' } });
    expect((await call('GET', `/activities/${x.aid}`, { headers: x.student })).status).toBe(200);
    const ev = await (
      await call('GET', `/activities/${x.aid}/seb/events`, { headers: x.staff })
    ).json<{ results: { reason: string; enforced: boolean }[] }>();
    expect(ev.results).toMatchObject([{ reason: 'tat.required', enforced: false }]);
  });

  it('with both on, either way in is enough', async () => {
    const x = await setup({ mode: 'required', take_a_test: { mode: 'required' } });
    const url = `${API}/api/v1/activities/${x.aid}`;
    expect((await call('GET', `/activities/${x.aid}`, { headers: x.student })).status).toBe(403);
    expect((await call('GET', `/activities/${x.aid}`, { headers: { ...x.student, 'X-UniCou-Tat': 'secure' } })).status).toBe(200);
    const { key } = await launchKey(x.aid, x.student);
    const viaSeb = await call('GET', `/activities/${x.aid}`, {
      headers: { ...x.student, 'X-SafeExamBrowser-ConfigKeyHash': await requestHash(url, key) },
    });
    expect(viaSeb.status).toBe(200);
  });

  it('status lists the ways in that count, and the launch link is the student’s', async () => {
    // Take a Test only recorded next to a required SEB is no way in (docs/05-seb-api.md §8).
    const x = await setup({ mode: 'required', take_a_test: { mode: 'record' } });
    expect(await (await call('GET', `/activities/${x.aid}/seb/status`, { headers: x.student })).json()).toMatchObject({
      mode: 'required',
      required: true,
      satisfied: false,
      methods: { seb: true, take_a_test: false },
    });
    const launch = await call('POST', `/activities/${x.aid}/take-a-test/launch`, { headers: x.student });
    // Signed in inside Take a Test with a one-time code (it starts with no cookies).
    expect((await launch.json<{ launch_url: string }>()).launch_url).toMatch(
      new RegExp(`^ms-edu-secureassessment:${API}/courses/${x.lc.cid}/exam/${x.aid}\\?exam_login=el1\\.[^#]+#enforceLockdown$`),
    );
  });

  it('gives no launch link while Take a Test is off', async () => {
    const x = await setup({ mode: 'required', take_a_test: { mode: 'off' } });
    expect((await call('POST', `/activities/${x.aid}/take-a-test/launch`, { headers: x.student })).status).toBe(409);
  });

  it('an exempt student needs neither', async () => {
    const x = await setup({ mode: 'off', take_a_test: { mode: 'required' } });
    const uid = (x.lc.students[0] as { id: string }).id;
    await call('PUT', `/activities/${x.aid}/seb/exempt/${uid}`, { headers: x.staff, body: { exempt: true } });
    expect((await call('GET', `/activities/${x.aid}`, { headers: x.student })).status).toBe(200);
  });
});
