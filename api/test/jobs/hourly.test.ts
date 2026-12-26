/** The hourly cron asks the timer first (SDD §22.77): an hour with nothing to do sends nothing to the database. */
import { env } from 'cloudflare:workers';
import { runInDurableObject } from 'cloudflare:test';
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest';
import { setQueryProbe } from '../../src/db';
import { nextHourlyAt, runHourly } from '../../src/jobs/hourly';
import { jobAlarmStub, wakeHourly, wakeJobs } from '../../src/lib/jobAlarm';
import { POLICY } from '../../src/lib/policy';
import { API_PREFIX, createApp } from '../../src/app';
import { HOURLY_WORK_ROUTES } from '../../src/middleware/jobsWake';
import { d1 } from '../pg';
import { call, testEnv } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { advance, clock, liveCourse } from '../helpers/live';

const HOUR = 3_600_000;
const DAY = 24 * HOUR;

beforeEach(async () => {
  await runInDurableObject(jobAlarmStub(env), (_i, state) => state.storage.deleteAll());
  await env.UNICOU_KV.delete('jobs:wake-lost');
  await d1.prepare(`UPDATE assignments SET status = 'closed' WHERE status = 'published'`).run();
  await d1.prepare(`DELETE FROM study_reminders`).run();
});
afterEach(() => {
  setQueryProbe(undefined);
});

async function statements(run: () => Promise<unknown>): Promise<number> {
  let n = 0;
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: () => n++ });
  await run();
  setQueryProbe(undefined);
  return n;
}

const assignment = async (lc: Awaited<ReturnType<typeof liveCourse>>, due_at: number) => {
  const res = await call('POST', `/courses/${lc.cid}/assignments`, {
    headers: lc.staffHeaders,
    body: { title: 'HW', due_at, status: 'published' },
  });
  expect(res.status, await res.clone().text()).toBe(201);
};

describe('hourly cron', () => {
  it('runs the first time, then stays off the database until the idle limit', async () => {
    expect(await runHourly(env, false)).not.toBeNull();
    expect(
      await statements(async () => {
        expect(await runHourly(env, false)).toBeNull();
      }),
    ).toBe(0);
    advance(POLICY.HOURLY_IDLE_MAX);
    expect(await runHourly(env, false)).not.toBeNull();
  });

  it('always runs in the hours the daily jobs wake the database in', async () => {
    await runHourly(env, false);
    expect(await runHourly(env, true)).not.toBeNull();
  });

  it('new work makes the next hour run: reported, or its report lost', async () => {
    await runHourly(env, false);
    await wakeHourly(env);
    advance(1);
    expect(await runHourly(env, false)).not.toBeNull();
    expect(await runHourly(env, false)).toBeNull();

    const spy = vi.spyOn(console, 'warn').mockImplementation(() => undefined);
    const broken = { ...env, UNICOU_JOB_ALARM: undefined } as unknown as typeof env;
    await wakeJobs(broken);
    spy.mockRestore();
    expect(await runHourly(env, false)).not.toBeNull();
    expect(await runHourly(env, false)).toBeNull();
  });

  it('work reported while a run was reading is not forgotten', async () => {
    const stub = jobAlarmStub(env);
    await stub.hourlyWork(1_000);
    await stub.planHourly(9_000, 999);
    expect(await stub.hourlyAt()).toBe(0);
    await stub.planHourly(9_000, 1_001);
    expect(await stub.hourlyAt()).toBe(9_000);
  });

  it('knows when each job has work next', async () => {
    const lc = await liveCourse(1);
    const t = clock();
    const start = Math.floor(t / HOUR) * HOUR;
    expect(await nextHourlyAt(env, t)).toBe(start + POLICY.HOURLY_IDLE_MAX);

    await assignment(lc, t + DAY + 2 * HOUR);
    expect(await nextHourlyAt(env, t)).toBe(t + 2 * HOUR);

    // A reminder one hour from now (Taipei), first while it is off.
    const user = lc.students[0] ?? lc.teacher;
    const hour = new Date(t + 9 * HOUR).getUTCHours();
    const headers = await bearer(user);
    await call('PUT', '/me/study-reminder', { headers, body: { enabled: false, hour } });
    expect(await nextHourlyAt(env, t)).toBe(t + 2 * HOUR);
    await call('PUT', '/me/study-reminder', { headers, body: { enabled: true, hour } });
    expect(await nextHourlyAt(env, t)).toBe(start + HOUR);
  });

  it('PATCH /me makes work only when it touches the notification switches', async () => {
    const headers = await bearer(await createUser());
    const calls: number[] = [];
    const stub = { hourlyWork: (t: number) => (calls.push(t), Promise.resolve()) };
    const e = testEnv({ UNICOU_JOB_ALARM: { idFromName: () => 'id', get: () => stub } as unknown as typeof env.UNICOU_JOB_ALARM });
    const patch = async (body: unknown) => {
      expect((await call('PATCH', '/me', { headers, body, env: e })).status).toBe(200);
      return calls.splice(0).length;
    };
    expect(await patch({ dismiss_hint: 'a.b' })).toBe(0);
    expect(await patch({ locale: 'en' })).toBe(0);
    expect(await patch({ notify_prefs: { study_reminder: true } })).toBe(1);
    expect(await patch({ locale: 'zh-TW', notify_prefs: { announcement: false } })).toBe(1);
  });

  it('a deadline set after an idle run is still reminded of within the hour', async () => {
    const lc = await liveCourse(1);
    await runHourly(env, false);
    await assignment(lc, clock() + 5 * HOUR);
    await vi.waitFor(async () => {
      expect(await jobAlarmStub(env).hourlyAt()).toBe(0);
    });
    expect(await runHourly(env, false)).not.toBeNull();
    const n = await d1
      .prepare(`SELECT COUNT(*) AS n FROM notifications WHERE kind = 'assignment_due_soon' AND course_id = ?`)
      .bind(lc.cid)
      .first<{ n: number }>();
    expect(n?.n).toBe(1);
  });

  it('every route in HOURLY_WORK_ROUTES is a real route of the app', () => {
    const { routes } = createApp();
    for (const [method, path] of HOURLY_WORK_ROUTES)
      expect(routes.filter((r) => r.method === method && r.path === `${API_PREFIX}${path}`).length, path).toBeGreaterThanOrEqual(2);
  });
});
