/** S-LIVE-02～05 over HTTP: Idempotency-Key, timing, roles, field errors. */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { advance, answer, createQuestion, drainAlarms, liveCourse, opt, playQuestion } from '../helpers/live';

describe('POST /activities/{aid}/responses', () => {
  it('requires Idempotency-Key; replays return the first result; mismatched bodies are 422', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const q = await createQuestion(lc);
    await playQuestion(lc, q, { duration_sec: 60 });
    const noKey = await call('POST', `/activities/${q.id}/responses`, {
      body: { item_id: q.items[0]?.id, answer: { options: [opt(q, 'B')] } },
      headers: await (await import('../helpers/fixtures')).bearer(st),
    });
    expect(await errCode(noKey)).toBe('common.errIdempotencyRequired');
    const key = crypto.randomUUID();
    const first = await answer(st, q, { options: [opt(q, 'B')] }, key);
    const body = await first.json<{ response_id: string; rev: number; ends_at: number }>();
    expect(body).toMatchObject({ rev: 1, revise_allowed: false });
    const again = await answer(st, q, { options: [opt(q, 'B')] }, key);
    expect(again.headers.get('Idempotent-Replayed')).toBe('true');
    expect(await again.json()).toEqual(body);
    expect(await errCode(await answer(st, q, { options: [opt(q, 'A')] }, key))).toBe('common.errIdempotencyMismatch');
  });

  it('a late retry of the first request replays it and leaves the changed answer alone', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const q = await createQuestion(lc, { allow_revise: true });
    await playQuestion(lc, q);
    const [k1, k2] = [crypto.randomUUID(), crypto.randomUUID()];
    const first = await (await answer(st, q, { options: [opt(q, 'A')] }, k1)).json();
    const second = await (await answer(st, q, { options: [opt(q, 'B')] }, k2)).json<{ rev: number }>();
    expect(second.rev).toBe(2);
    expect(await (await answer(st, q, { options: [opt(q, 'A')] }, k1)).json()).toEqual(first);
    expect(await (await answer(st, q, { options: [opt(q, 'B')] }, k2)).json()).toEqual(second);
    expect(await errCode(await answer(st, q, { options: [opt(q, 'C')] }, k1))).toBe('common.errIdempotencyMismatch');
    const res = await call('GET', `/activities/${q.id}/responses`, { headers: lc.staffHeaders });
    const { results } = await res.json<{ results: Record<string, unknown>[] }>();
    expect(results).toMatchObject([{ rev: 2, answer: { options: [opt(q, 'B')] } }]);
    expect(JSON.stringify(results)).not.toContain(k1);

    // Also once it is closed.
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect(await (await answer(st, q, { options: [opt(q, 'A')] }, k1)).json()).toEqual(first);
    expect(await errCode(await answer(st, q, { options: [opt(q, 'A')] }))).toBe('live.errClosed');
  });

  it("a group's answer is replayed only to the member who sent it", async () => {
    const lc = await liveCourse(2);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: [a.id, b.id] }, headers: lc.staffHeaders });
    const q = await createQuestion(lc, { answer_mode: 'group', allow_revise: true });
    await playQuestion(lc, q);
    const key = crypto.randomUUID();
    const first = await (await answer(a, q, { options: [opt(q, 'A')] }, key)).json();
    // The same key from another member is their own request: a new answer of the group.
    expect(await (await answer(b, q, { options: [opt(q, 'B')] }, key)).json()).toMatchObject({ rev: 2 });
    expect(await (await answer(a, q, { options: [opt(q, 'A')] }, key)).json()).toEqual(first);
  });

  it('time up after ends_at + grace; staff cannot answer; closed is live.errClosed', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const q = await createQuestion(lc);
    await playQuestion(lc, q, { duration_sec: 10 });
    advance(10_000 + POLICY.LIVE_SUBMIT_GRACE_MS + 1);
    expect(await errCode(await answer(st, q, { options: [opt(q, 'B')] }))).toBe('live.errTimeUp');
    expect((await answer(lc.teacher, q, { options: [opt(q, 'B')] })).status).toBe(403);
    const ready = await createQuestion(lc);
    expect(await errCode(await answer(st, ready, { options: [opt(ready, 'B')] }))).toBe('live.errClosed');
  });

  it('invalid answers report the field', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const res = await answer(lc.students[0] ?? lc.teacher, q, { options: [crypto.randomUUID()] });
    expect(await res.json()).toMatchObject({
      error: { code: 'live.errInvalidAnswer', fields: { 'answer.options': 'live.validation.invalidAnswer' } },
    });
  });
});
