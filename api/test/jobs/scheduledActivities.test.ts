/** T-LIVE-14: scheduled play — ready ⇄ scheduled, and the per-minute cron opens due activities (SDD §10.3). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { CRON_JOBS } from '../../src/jobs';
import { POLICY } from '../../src/lib/policy';
import { scheduledActivityPlay } from '../../src/jobs/scheduledActivities';
import { call, errCode } from '../helpers/app';
import { advance, clock, createQuestion, d1Activity, drainAlarms, liveCourse, unitPhase, type LiveCourse } from '../helpers/live';

const put = (lc: LiveCourse, id: string, body: Record<string, unknown>) =>
  call('PUT', `/activities/${id}/schedule`, { body, headers: lc.staffHeaders });

describe('scheduled activity play', () => {
  it('is registered on the per-minute cron', () => {
    expect(CRON_JOBS['* * * * *']?.map((j) => j.name)).toContain('scheduled-activities');
  });

  it('schedules a ready activity, cancels it, and rejects bad times', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const at = clock() + 5 * 60_000;

    expect((await put(lc, q.id, { open_at: clock() - 1000 })).status).toBe(400);
    expect((await put(lc, q.id, { open_at: at, close_at: at - 1 })).status).toBe(400);
    expect((await put(lc, q.id, { open_at: at, close_at: at + 4 * 3_600_000 })).status).toBe(400);

    const ok = await put(lc, q.id, { open_at: at, close_at: at + 60_000 });
    expect(ok.status).toBe(200);
    expect(await ok.json()).toMatchObject({ status: 'scheduled', scheduled_open_at: at, scheduled_close_at: at + 60_000 });
    expect((await d1Activity(q.id))?.status).toBe('scheduled');

    const back = await call('DELETE', `/activities/${q.id}/schedule`, { headers: lc.staffHeaders });
    expect(back.status).toBe(200);
    expect(await back.json()).toMatchObject({ status: 'ready', scheduled_open_at: null });
    expect((await d1Activity(q.id))?.status).toBe('ready');
  });

  it('refuses to schedule a draft or an open activity, and students cannot schedule', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await call('POST', `/activities/${q.id}/open`, { headers: lc.staffHeaders });
    const open = await put(lc, q.id, { open_at: clock() + 60_000 });
    expect(open.status).toBe(409);
    expect(await errCode(open)).toBe('live.errNotSchedulable');
    const { bearer } = await import('../helpers/fixtures');
    const s = lc.students[0];
    if (!s) throw new Error('no student');
    const res = await call('PUT', `/activities/${q.id}/schedule`, { body: { open_at: clock() + 60_000 }, headers: await bearer(s) });
    expect(res.status).toBe(403);
  });

  it('leaves it alone until due, then plays it with the remaining time as the countdown', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const at = clock() + 5 * 60_000;
    await put(lc, q.id, { open_at: at, close_at: at + 120_000 });

    expect(await scheduledActivityPlay(env)).toMatchObject({ due: 0, opened: 0 });
    advance(5 * 60_000 + 30_000); // cron fires 30 s late
    expect(await scheduledActivityPlay(env)).toMatchObject({ due: 1, opened: 1 });

    const row = await d1Activity(q.id);
    expect(row?.status).toBe('open');
    expect(row?.ends_at).toBe(at + 120_000);
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    // a second run does not open it again
    expect(await scheduledActivityPlay(env)).toMatchObject({ due: 0 });

    advance(100_000);
    await drainAlarms(lc.stub);
    expect((await d1Activity(q.id))?.status).toBe('closed');
  });

  it('a window that already passed is missed: back to ready, never opened', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const at = clock() + 60_000;
    await put(lc, q.id, { open_at: at, close_at: at + 60_000 });
    advance(3 * 60_000);
    expect(await scheduledActivityPlay(env)).toMatchObject({ due: 1, opened: 0, missed: 1 });
    expect((await d1Activity(q.id))?.status).toBe('ready');
  });

  it('a run that died between the claim and the open is picked up again once the claim is stale', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const at = clock() + 60_000;
    await put(lc, q.id, { open_at: at, close_at: at + 30 * 60_000 });
    advance(90_000);
    // What the claim does before openActivity(): scheduled → ready, schedule kept. Then the run "crashes".
    await env.UNICOU_DB.prepare(`UPDATE activities SET status = 'ready', status_changed_at = ? WHERE id = ?`).bind(clock(), q.id).run();

    // A claim that may still be in flight is left alone.
    expect(await scheduledActivityPlay(env)).toMatchObject({ due: 0, reclaimed: 0 });
    expect((await d1Activity(q.id))?.status).toBe('ready');

    advance(POLICY.ACTIVITY_SCHEDULE_CLAIM_STALE + 1000);
    expect(await scheduledActivityPlay(env)).toMatchObject({ due: 1, reclaimed: 1, opened: 1 });
    const row = await d1Activity(q.id);
    expect(row?.status).toBe('open');
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    // Idempotent: nothing is reclaimed or opened again, and the schedule is cleared.
    expect(await scheduledActivityPlay(env)).toMatchObject({ due: 0, reclaimed: 0, opened: 0 });
    expect(await env.UNICOU_DB.prepare(`SELECT scheduled_open_at FROM activities WHERE id = ?`).bind(q.id).first()).toEqual({
      scheduled_open_at: null,
    });
  });

  it('a stale claim whose window has passed is given up as missed (ready, schedule cleared), not opened', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const at = clock() + 60_000;
    await put(lc, q.id, { open_at: at, close_at: at + 60_000 });
    advance(90_000);
    await env.UNICOU_DB.prepare(`UPDATE activities SET status = 'ready', status_changed_at = ? WHERE id = ?`).bind(clock(), q.id).run();
    advance(POLICY.ACTIVITY_SCHEDULE_CLAIM_STALE + 1000);
    expect(await scheduledActivityPlay(env)).toMatchObject({ reclaimed: 1, opened: 0, missed: 1 });
    expect(await d1Activity(q.id)).toMatchObject({ status: 'ready' });
    expect(await scheduledActivityPlay(env)).toMatchObject({ due: 0, reclaimed: 0 });
  });

  it('a cancelled schedule is not opened', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await put(lc, q.id, { open_at: clock() + 60_000 });
    await call('DELETE', `/activities/${q.id}/schedule`, { headers: lc.staffHeaders });
    advance(2 * 60_000);
    expect(await scheduledActivityPlay(env)).toMatchObject({ due: 0, opened: 0 });
    expect((await d1Activity(q.id))?.status).toBe('ready');
  });
});

describe('scheduled play: staff view', () => {
  it('GET /activities/:aid shows the schedule to staff while scheduled', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const at = clock() + 5 * 60_000;
    await put(lc, q.id, { open_at: at, close_at: at + 60_000 });
    const got = await (await call('GET', `/activities/${q.id}`, { headers: lc.staffHeaders })).json();
    expect(got).toMatchObject({ status: 'scheduled', scheduled_open_at: at, scheduled_close_at: at + 60_000 });
  });
});
