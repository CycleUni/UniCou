import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { liveCourse, playQuestion, type Question } from '../helpers/live';
import { BROWSER_DEFAULTS, wants } from '../../src/services/seb/browser';

const ITEMS = [{ type: 'single', prompt: 'Capital?', points: 1, options: [{ label: 'Taipei', is_correct: true }, { label: 'Tainan' }] }];

describe('browser checks', () => {
  it('want only what the teacher turned on', () => {
    expect(wants(BROWSER_DEFAULTS, 'tab_switch')).toBe(false);
    const on = { ...BROWSER_DEFAULTS, enabled: true };
    expect(wants(on, 'tab_switch')).toBe(true);
    expect(wants(on, 'fullscreen_exit')).toBe(false);
    expect(wants({ ...on, fullscreen: true }, 'fullscreen_exit')).toBe(true);
  });

  async function setup(browser: Record<string, unknown>) {
    const lc = await liveCourse(2);
    const res = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'exam', title: 'T', items: ITEMS },
      headers: lc.staffHeaders,
    });
    const aid = (await res.json<{ id: string }>()).id;
    // Before the exam is played: the browser checks are its monitor switch (migration 0146), frozen once it opens.
    const put = await call('PUT', `/activities/${aid}/seb/settings`, {
      body: { mode: 'off', browser_checks: browser },
      headers: lc.staffHeaders,
    });
    expect(put.status).toBe(200);
    await playQuestion(lc, { id: aid } as Question);
    return {
      lc,
      aid,
      put: await put.json<{ browser_checks: Record<string, boolean> }>(),
      student: await bearer(lc.students[0] as { id: string }),
    };
  }
  const events = async (x: Awaited<ReturnType<typeof setup>>) =>
    (
      await (
        await call('GET', `/activities/${x.aid}/seb/events`, { headers: x.lc.staffHeaders })
      ).json<{ results: { reason: string; enforced: boolean }[] }>()
    ).results;

  it('stores the settings, tells the page what to watch and never blocks the student', async () => {
    const x = await setup({ enabled: true, clipboard: false });
    expect(x.put.browser_checks).toMatchObject({ enabled: true, tab_switch: true, clipboard: false, fullscreen: false });
    const st = await call('GET', `/activities/${x.aid}/seb/status`, { headers: x.student });
    expect(await st.json<{ browser_checks: { enabled: boolean }; satisfied: boolean }>()).toMatchObject({
      browser_checks: { enabled: true },
      satisfied: true,
    });
    expect((await call('GET', `/activities/${x.aid}`, { headers: x.student })).status).toBe(200);
  });

  it('records a report the teacher asked for, once per ten seconds, as not enforced; a tab switch is the monitor’s', async () => {
    const x = await setup({ enabled: true });
    const post = (kind: string) => call('POST', `/activities/${x.aid}/seb/browser-events`, { body: { kind }, headers: x.student });
    expect(await (await post('clipboard')).json()).toEqual({ recorded: true });
    await post('clipboard');
    expect(await (await post('tab_switch')).json()).toEqual({ recorded: false });
    expect(await events(x)).toEqual([expect.objectContaining({ reason: 'browser.clipboard', enforced: false })]);
  });

  it('ignores a report that was not asked for, and any report when the checks are off', async () => {
    const x = await setup({ enabled: true });
    const res = await call('POST', `/activities/${x.aid}/seb/browser-events`, { body: { kind: 'fullscreen_exit' }, headers: x.student });
    expect(await res.json()).toEqual({ recorded: false });
    const off = await setup({ enabled: false });
    const r2 = await call('POST', `/activities/${off.aid}/seb/browser-events`, { body: { kind: 'clipboard' }, headers: off.student });
    expect(await r2.json()).toEqual({ recorded: false });
    expect(await events(off)).toEqual([]);
  });

  it('refuses an unknown kind', async () => {
    const x = await setup({ enabled: true });
    const res = await call('POST', `/activities/${x.aid}/seb/browser-events`, { body: { kind: 'nope' }, headers: x.student });
    expect(res.status).toBe(400);
  });
});
