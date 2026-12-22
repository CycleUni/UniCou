import { d1 } from '../pg';
/** T-LIVE-01～03, 07, 08 and SDD §10.3.2 triggers for activities. */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import {
  advance,
  answer,
  clock,
  connect,
  createQuestion,
  d1Activity,
  drainAlarms,
  liveCourse,
  opt,
  playQuestion,
  unitPhase,
} from '../helpers/live';

describe('play', () => {
  it('opens: D1 open with hard_close_at, today’s auto folder, current class session; students are told', async () => {
    const lc = await liveCourse(1);
    const student = (await connect(lc, lc.students[0] ?? lc.teacher)).socket;
    student?.send('hello', {});
    await student?.next('snapshot');
    const q = await createQuestion(lc);
    const state = await playQuestion(lc, q, { duration_sec: 60 });
    expect(state).toMatchObject({ phase: 'open', run_no: 1, ends_at: clock() + 60_000 });
    const row = await d1Activity(q.id);
    expect(row).toMatchObject({ status: 'open', hard_close_at: clock() + POLICY.LIVE_IDLE_CLOSE });
    expect(row?.folder_id).not.toBeNull();
    expect(row?.class_session_id).not.toBeNull();
    const folder = await d1
      .prepare(`SELECT auto_date FROM folders WHERE id = ?`)
      .bind(row?.folder_id ?? '')
      .first<{ auto_date: string }>();
    expect(folder?.auto_date).toMatch(/^\d{4}-\d{2}-\d{2}$/);
    const opened = await student?.next('activity.opened');
    expect(opened?.data).toMatchObject({ activity_id: q.id, ends_at: state.ends_at });
    const items = opened?.data.items as { options: Record<string, unknown>[] }[];
    expect(items[0]?.options.every((o) => !('is_correct' in o))).toBe(true); // key stays hidden
    // open is idempotent
    expect((await call('POST', `/activities/${q.id}/open`, { headers: lc.staffHeaders })).status).toBe(200);
  });

  it('drafts cannot be played', async () => {
    const lc = await liveCourse(0);
    const d = await createQuestion(lc, { status: 'draft' });
    expect(await errCode(await call('POST', `/activities/${d.id}/open`, { headers: lc.staffHeaders }))).toBe('live.errNotOpenable');
  });
});

describe('stop triggers', () => {
  it('timer: closes at ends_at (reason timer) and settles', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q, { duration_sec: 30 });
    await answer(lc.students[0] ?? lc.teacher, q, { options: [opt(q, 'B')] });
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', close_reason: 'timer', response_count: 1, submission_count: 1 });
  });

  it('untimed activities end after 12 h without an answer or a teacher action (hard_cap)', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await drainAlarms(lc.stub, { until: clock() + POLICY.LIVE_IDLE_CLOSE + 60_000 });
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', close_reason: 'hard_cap' });
  });

  it('an answer or a teacher action restarts the 12 h idle count', async () => {
    const lc = await liveCourse(2);
    const [s1, s2] = [lc.students[0] ?? lc.teacher, lc.students[1] ?? lc.teacher];
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    // 11 h in, a student answers: the question stays open past the first 12 h.
    advance(POLICY.LIVE_IDLE_CLOSE - 60 * 60_000);
    expect((await answer(s1, q, { options: [opt(q, 'A')] })).status).toBe(200);
    await drainAlarms(lc.stub, { until: clock() + 2 * 60 * 60_000 });
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    // Another 11 h, the teacher reveals: open again past that answer's 12 h.
    advance(9 * 60 * 60_000);
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true }, headers: await bearer(lc.teacher) });
    await drainAlarms(lc.stub, { until: clock() + 2 * 60 * 60_000 });
    expect(await unitPhase(lc.stub, q.id)).toBe('open');
    // A late answer still counts; then 12 h of silence end it.
    expect((await answer(s2, q, { options: [opt(q, 'B')] })).status).toBe(200);
    await drainAlarms(lc.stub, { until: clock() + POLICY.LIVE_IDLE_CLOSE + 60_000 });
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', close_reason: 'hard_cap', response_count: 2 });
  });

  it('ending the class session closes its question activities (session_end)', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const res = await (
      await call('POST', `/courses/${lc.cid}/class-sessions/current/end`, { headers: lc.staffHeaders })
    ).json<{ closed: string[] }>();
    expect(res.closed).toEqual([q.id]);
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', close_reason: 'session_end' });
    expect(await (await call('POST', `/courses/${lc.cid}/class-sessions/current/end`, { headers: lc.staffHeaders })).json()).toEqual({
      class_session_id: null,
      closed: [],
    });
  });

  it('settling refuses re-open and edits with live.errSettling (delete/reset are intents, see settle.flush)', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const closed = await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    expect(await closed.json()).toMatchObject({ status: 'closing' });
    expect(await unitPhase(lc.stub, q.id)).toBe('closing');
    expect(await errCode(await call('POST', `/activities/${q.id}/open`, { headers: lc.staffHeaders }))).toBe('live.errSettling');
    expect(await errCode(await call('PUT', `/activities/${q.id}`, { body: { rev: 0, title: 'x' }, headers: lc.staffHeaders }))).toBe(
      'live.errSettling',
    );
  });
});

describe('live controls (PATCH /activities/{aid}/live)', () => {
  it('extends within the idle deadline, refuses beyond (live.errExtendBeyondCap)', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    const st = await playQuestion(lc, q, { duration_sec: 60 });
    const ext = await (
      await call('PATCH', `/activities/${q.id}/live`, { body: { extend_sec: 30 }, headers: lc.staffHeaders })
    ).json<{ ends_at: number }>();
    expect(ext.ends_at).toBe((st.ends_at ?? 0) + 30_000);

    const untimed = await liveCourse(0);
    const u = await createQuestion(untimed);
    await playQuestion(untimed, u);
    advance(POLICY.LIVE_IDLE_CLOSE - 60 * 60_000); // 1 h left before going idle
    const h = await bearer(untimed.teacher);
    // Extending is activity too: the deadline moves to now + 12 h, so 3 h (the most per extension) fits.
    expect((await call('PATCH', `/activities/${u.id}/live`, { body: { extend_sec: 3 * 3600 }, headers: h })).status).toBe(200);
    // Stacked extensions cannot pass the idle deadline (now + 12 h).
    for (let i = 0; i < 3; i++) await call('PATCH', `/activities/${u.id}/live`, { body: { extend_sec: 3 * 3600 }, headers: h });
    const res = await call('PATCH', `/activities/${u.id}/live`, { body: { extend_sec: 3 * 3600 }, headers: h });
    expect(res.status).toBe(422);
    expect(await errCode(res)).toBe('live.errExtendBeyondCap');
  });

  it('allow_revise lets students overwrite their answer (T-LIVE-08)', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await answer(st, q, { options: [opt(q, 'A')] });
    expect(await errCode(await answer(st, q, { options: [opt(q, 'B')] }))).toBe('live.errAlreadyAnswered');
    await call('PATCH', `/activities/${q.id}/live`, { body: { allow_revise: true }, headers: lc.staffHeaders });
    const re = await (await answer(st, q, { options: [opt(q, 'B')] })).json<{ rev: number; revise_allowed: boolean }>();
    expect(re).toMatchObject({ rev: 2, revise_allowed: true });
  });

  it('reveal pushes the key and the distribution to students; final flags land in D1', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const sock = (await connect(lc, st)).socket;
    sock?.send('hello', {});
    await sock?.next('snapshot');
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    await answer(st, q, { options: [opt(q, 'B')] });
    await call('PATCH', `/activities/${q.id}/live`, { body: { revealed: true, show_names: true }, headers: lc.staffHeaders });
    const upd = await sock?.next('activity.updated');
    expect(upd?.data).toMatchObject({ revealed: true });
    expect(((upd?.data.items as { options: { is_correct?: boolean }[] }[])[0]?.options ?? []).some((o) => o.is_correct)).toBe(true);
    await drainAlarms(lc.stub, { max: 1 });
    const stats = await sock?.next('stats.update');
    expect(stats?.data).not.toHaveProperty('items.0.answered_user_ids');
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', revealed: 1 });
  });
});
