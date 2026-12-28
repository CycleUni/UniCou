/** T-HW-03 assignment grading / S-HW-02 viewing assignment grades (SDD §22.26) and their effect on the weighted course grade (T-GRD-08, §22.19). */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch } from 'cloudflare:test';
import { describe, expect, it, vi } from 'vitest';
import { createDb } from '../../src/db';
import { runRead } from '../../src/db/read';
import type { Env } from '../../src/env';
import worker from '../../src/index';
import { gradeRead, gradeSubmission } from '../../src/services/assignments/assignments';
import { countsInGrade, homeworkFraction } from '../../src/services/grades/grades';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, clock, liveCourse, type LiveCourse, uploadFile } from '../helpers/live';
import { d1 } from '../pg';

interface Hw {
  id: string;
  rev: number;
  max_score: number | null;
  scores_released: boolean;
  my_submission?: { version: number; grade: { score: number | null; feedback: string; graded_at: number } | null } | null;
}

async function create(lc: LiveCourse, body: Record<string, unknown>): Promise<Hw> {
  const res = await call('POST', `/courses/${lc.cid}/assignments`, {
    body: { title: 'HW', status: 'published', ...body },
    headers: lc.staffHeaders,
  });
  expect(res.status).toBe(201);
  return res.json<Hw>();
}

async function submit(lc: LiveCourse, hid: string, i: number): Promise<void> {
  const st = lc.students[i] ?? lc.teacher;
  const f = await uploadFile(lc, st, 'assignment_submission');
  expect((await call('PUT', `/assignments/${hid}/my-submission`, { body: { file_ids: [f] }, headers: await bearer(st) })).status).toBe(200);
}

const grade = (lc: LiveCourse, hid: string, i: number, body: Record<string, unknown>, headers = lc.staffHeaders) =>
  call('PUT', `/assignments/${hid}/submissions/${lc.students[i]?.id ?? ''}/grade`, { body, headers });

async function mine(lc: LiveCourse, i: number): Promise<Hw[]> {
  return (
    await (
      await call('GET', `/courses/${lc.cid}/assignments`, { headers: await bearer(lc.students[i] ?? lc.teacher) })
    ).json<{ results: Hw[] }>()
  ).results;
}

describe('pure homework scoring', () => {
  it('scored = score / full marks (no score = 0); unscored = submitted; scored counts only once released', () => {
    expect(homeworkFraction({ max_score: 20 }, { submitted: true, score: 15 })).toBe(0.75);
    expect(homeworkFraction({ max_score: 20 }, { submitted: true, score: null })).toBe(0);
    expect(homeworkFraction({ max_score: 20 }, { submitted: false, score: null })).toBe(0);
    expect(homeworkFraction({ max_score: null }, { submitted: true, score: null })).toBe(1);
    expect(homeworkFraction({ max_score: null }, { submitted: false, score: null })).toBe(0);
    const at = 1_000;
    const live = { status: 'published', due_at: null } as const;
    expect(countsInGrade({ ...live, max_score: 10, scores_released: false }, at)).toBe(false);
    expect(countsInGrade({ ...live, max_score: 10, scores_released: true }, at)).toBe(true);
    // Scored: release decides, before or after the due date.
    expect(countsInGrade({ status: 'published', due_at: at + 1, max_score: 10, scores_released: true }, at)).toBe(true);
    // Unscored: only once over (past due or closed); no due date = as soon as published.
    expect(countsInGrade({ ...live, max_score: null, scores_released: false }, at)).toBe(true);
    expect(countsInGrade({ status: 'published', due_at: at + 1, max_score: null, scores_released: false }, at)).toBe(false);
    expect(countsInGrade({ status: 'published', due_at: at, max_score: null, scores_released: false }, at)).toBe(true);
    expect(countsInGrade({ status: 'closed', due_at: at + 1, max_score: null, scores_released: false }, at)).toBe(true);
  });
});

describe('assignment grading', () => {
  it('a submission may hold several files; the set is replaced as a whole', async () => {
    const lc = await liveCourse(1);
    const hw = await create(lc, {});
    const st = lc.students[0] ?? lc.teacher;
    const [a, b, c2] = [
      await uploadFile(lc, st, 'assignment_submission'),
      await uploadFile(lc, st, 'assignment_submission'),
      await uploadFile(lc, st, 'assignment_submission'),
    ];
    const put = async (ids: string[]) =>
      call('PUT', `/assignments/${hw.id}/my-submission`, { body: { file_ids: ids }, headers: await bearer(st) });
    const first = await (await put([a, b])).json<{ file_ids: string[]; version: number; replaced: boolean }>();
    expect(first).toMatchObject({ file_ids: [a, b], version: 1, replaced: false });
    const same = await (await put([a, b])).json<{ version: number; replaced: boolean }>();
    expect(same).toMatchObject({ version: 1, replaced: false });
    const next = await (await put([b, c2])).json<{ version: number; replaced: boolean }>();
    expect(next).toMatchObject({ version: 2, replaced: true });
    const sub = (await mine(lc, 0))[0]?.my_submission as { files?: { file_id: string }[] } | null | undefined;
    expect(sub?.files?.map((f) => f.file_id)).toEqual([b, c2]);
    const rows = await (
      await call('GET', `/assignments/${hw.id}/submissions`, { headers: lc.staffHeaders })
    ).json<{ results: { files?: { file_id: string }[] }[] }>();
    expect(rows.results.find((r) => r.files)?.files?.map((f) => f.file_id)).toEqual([b, c2]);
    expect((await put([])).status).toBe(400);
  });

  it('staff grade submissions with feedback; students see them only once released', async () => {
    const lc = await liveCourse(2);
    const hw = await create(lc, { max_score: 10 });
    expect(hw).toMatchObject({ max_score: 10, scores_released: false });
    await submit(lc, hw.id, 0);

    const graded = await grade(lc, hw.id, 0, { score: 8.555, feedback: ' Good work ' });
    expect(graded.status).toBe(200);
    expect(await graded.json()).toMatchObject({ user_id: lc.students[0]?.id, score: 8.56, feedback: 'Good work' });
    // can be changed
    expect((await grade(lc, hw.id, 0, { score: 9.5, feedback: 'Good work' })).status).toBe(200);

    // staff list carries the grade
    const subs = await (
      await call('GET', `/assignments/${hw.id}/submissions`, { headers: lc.staffHeaders })
    ).json<{ results: { user_id: string; submitted: boolean; score?: number | null; feedback?: string; graded_at?: number | null }[] }>();
    expect(subs.results.find((r) => r.user_id === lc.students[0]?.id)).toMatchObject({
      submitted: true,
      score: 9.5,
      feedback: 'Good work',
    });
    expect(subs.results.find((r) => r.user_id === lc.students[1]?.id)).toEqual(expect.objectContaining({ submitted: false }));

    // not released: the student sees no grade
    expect((await mine(lc, 0))[0]?.my_submission?.grade).toBeNull();
    const released = await (
      await call('PATCH', `/assignments/${hw.id}`, { body: { rev: hw.rev, scores_released: true }, headers: lc.staffHeaders })
    ).json<Hw>();
    expect(released.scores_released).toBe(true);
    expect((await mine(lc, 0))[0]?.my_submission?.grade).toMatchObject({ score: 9.5, feedback: 'Good work' });
    expect((await mine(lc, 1))[0]?.my_submission).toBeNull();

    // a resubmission keeps the grade
    await submit(lc, hw.id, 0);
    expect((await mine(lc, 0))[0]?.my_submission).toMatchObject({ version: 2, grade: { score: 9.5 } });
  });

  it('a grade given for a version that has been replaced is refused and leaves nothing behind', async () => {
    const lc = await liveCourse(1);
    const hw = await create(lc, { max_score: 10 });
    const uid = lc.students[0]?.id ?? '';
    const audits = async () =>
      (
        await d1
          .prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE action = 'assignment.grade' AND target_id = ?`)
          .bind(hw.id)
          .first<{ n: number }>()
      )?.n;
    const stored = () => d1.prepare(`SELECT score, version FROM assignment_submissions WHERE assignment_id = ?`).bind(hw.id).first();
    await submit(lc, hw.id, 0);
    expect((await grade(lc, hw.id, 0, { score: 5, version: 1 })).status).toBe(200);
    const db = createDb(env.UNICOU_DB);
    const read = await runRead(db, gradeRead(db, hw.id, uid));
    await submit(lc, hw.id, 0);

    const stale = await grade(lc, hw.id, 0, { score: 9, version: 1 });
    expect(stale.status).toBe(409);
    expect(await stale.json()).toMatchObject({ error: { code: 'common.errConflict', current_version: 2 } });
    // Replaced after the grade's own read: the write itself refuses.
    const notified = vi.fn();
    const quiet = testEnv({ UNICOU_COURSE_LIVE: { idFromName: notified } as unknown as Env['UNICOU_COURSE_LIVE'] });
    const input = { score: 9, feedback: '', version: 1 };
    await expect(gradeSubmission(quiet, hw.id, uid, read, lc.teacher.id, input, {})).rejects.toMatchObject({
      code: 'common.errConflict',
      extra: { current_version: 2 },
    });
    expect(notified).not.toHaveBeenCalled();
    expect(await stored()).toEqual({ score: 5, version: 2 });
    expect(await audits()).toBe(1);

    expect((await grade(lc, hw.id, 0, { score: 9, version: 2 })).status).toBe(200);
    // An older App and the MCP server send no version.
    expect((await grade(lc, hw.id, 0, { score: 8 })).status).toBe(200);
    expect(await stored()).toEqual({ score: 8, version: 2 });
    expect(await audits()).toBe(3);
    for (const version of [0, 1.5, '1']) expect((await grade(lc, hw.id, 0, { score: 8, version })).status).toBe(400);
  });

  it('validates scores, full marks and who can be graded', async () => {
    const lc = await liveCourse(2);
    const scored = await create(lc, { max_score: 10 });
    const plain = await create(lc, {});
    expect(plain.max_score).toBeNull();
    await submit(lc, scored.id, 0);
    await submit(lc, plain.id, 0);

    expect(await errCode(await grade(lc, scored.id, 0, { score: 10.5 }))).toBe('common.errValidation');
    expect(await errCode(await grade(lc, scored.id, 0, { score: -1 }))).toBe('common.errValidation');
    expect(await errCode(await grade(lc, scored.id, 1, { score: 5 }))).toBe('hw.errNotSubmitted');
    expect(await errCode(await grade(lc, plain.id, 0, { score: 5 }))).toBe('hw.errNoMaxScore');
    // feedback alone works without full marks
    expect((await grade(lc, plain.id, 0, { score: null, feedback: 'Nice' })).status).toBe(200);
    // students cannot grade
    expect((await grade(lc, scored.id, 0, { score: 5 }, await bearer(lc.students[1] ?? lc.teacher))).status).toBe(403);
    // invalid full marks
    expect(
      await errCode(await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'x', max_score: 0 }, headers: lc.staffHeaders })),
    ).toBe('common.errValidation');
    // full marks take at most two decimals
    const fine = await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'x', max_score: 12.5 }, headers: lc.staffHeaders });
    expect(fine.status).toBe(201);
    const precise = await call('POST', `/courses/${lc.cid}/assignments`, {
      body: { title: 'x', max_score: 10.125 },
      headers: lc.staffHeaders,
    });
    expect((await precise.json<{ error: { fields?: Record<string, string> } }>()).error.fields).toEqual({
      max_score: 'hw.validation.maxScoreRange',
    });

    // full marks cannot drop below a score already given; raising it or clearing it is fine
    expect((await grade(lc, scored.id, 0, { score: 9 })).status).toBe(200);
    const low = await call('PATCH', `/assignments/${scored.id}`, { body: { rev: scored.rev, max_score: 5 }, headers: lc.staffHeaders });
    expect(await errCode(low)).toBe('common.errValidation');
    const up = await (
      await call('PATCH', `/assignments/${scored.id}`, { body: { rev: scored.rev, max_score: 20 }, headers: lc.staffHeaders })
    ).json<Hw>();
    expect(up.max_score).toBe(20);
    const cleared = await (
      await call('PATCH', `/assignments/${scored.id}`, { body: { rev: up.rev, max_score: null }, headers: lc.staffHeaders })
    ).json<Hw>();
    expect(cleared.max_score).toBeNull();
  });

  it('an empty grade clears it; archived courses can still be graded; removed students cannot', async () => {
    const lc = await liveCourse(2);
    const hw = await create(lc, { max_score: 10 });
    await submit(lc, hw.id, 0);
    await submit(lc, hw.id, 1);
    expect((await grade(lc, hw.id, 0, { score: 7, feedback: 'ok' })).status).toBe(200);
    // neither a score nor feedback: back to not graded
    const cleared = await grade(lc, hw.id, 0, { score: null, feedback: '  ' });
    expect(await cleared.json()).toMatchObject({ score: null, feedback: '', graded_at: null });
    await call('PATCH', `/assignments/${hw.id}`, { body: { rev: hw.rev, scores_released: true }, headers: lc.staffHeaders });
    expect((await mine(lc, 0))[0]?.my_submission?.grade).toBeNull();

    // SDD §22.11: grading stays allowed once the course is archived
    expect((await call('POST', `/courses/${lc.cid}/archive`, { headers: lc.staffHeaders })).status).toBe(200);
    expect((await grade(lc, hw.id, 0, { score: 6 })).status).toBe(200);
    expect((await call('POST', `/courses/${lc.cid}/unarchive`, { headers: lc.staffHeaders })).status).toBe(200);

    // a removed student is off the list and cannot be graded
    expect((await call('DELETE', `/courses/${lc.cid}/members/${lc.students[1]?.id ?? ''}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect(await errCode(await grade(lc, hw.id, 1, { score: 5 }))).toBe('common.errNotFound');
  });

  it('the weighted course grade uses the score rate of released scored assignments and the submission rate of the others', async () => {
    const lc = await liveCourse(2);
    await call('PUT', `/courses/${lc.cid}/grade-scheme`, {
      body: {
        rev: 0,
        weights: { attendance: 0, answer_rate: 0, correct_rate: 0, exam: 0, homework: 100, peer: 0 },
        attendance: { late_credit: 100, leave_credit: 0 },
        visible_to_students: true,
      },
      headers: lc.staffHeaders,
    });
    const a1 = await create(lc, { title: 'A1', max_score: 10, due_at: clock() + 10_000 });
    const a2 = await create(lc, { title: 'A2', max_score: 20, due_at: clock() + 20_000 });
    await create(lc, { title: 'A3', due_at: clock() + 30_000 });
    const a3 = (await mine(lc, 0))[2] as Hw;
    await submit(lc, a1.id, 0);
    await submit(lc, a2.id, 0);
    await submit(lc, a3.id, 0);
    await submit(lc, a3.id, 1);
    await grade(lc, a1.id, 0, { score: 8 });
    await grade(lc, a2.id, 0, { score: 20 });
    await call('PATCH', `/assignments/${a1.id}`, { body: { rev: a1.rev, scores_released: true }, headers: lc.staffHeaders });

    type Row = {
      user_id: string;
      scores: { homework: number | null };
      homework: Record<string, { submitted: boolean; score: number | null }>;
      total: number | null;
    };
    const grades = async () =>
      (await call('GET', `/courses/${lc.cid}/grades`, { headers: lc.staffHeaders })).json<{
        assignments: { id: string; title: string }[];
        results: Row[];
      }>();
    // Before A3 (unscored) is due it does not count yet, A2 is not released: only A1.
    let g = await grades();
    expect(g.results.map((r) => r.scores.homework)).toEqual([0.8, 0]);
    advance(30_000);
    // A3 is past due now; A2 is still not released, so it is left out: s0 = (0.8 + 1) / 2, s1 = (0 + 1) / 2
    g = await grades();
    expect(g.assignments.map((a) => a.title)).toEqual(['A1', 'A2', 'A3']);
    expect(g.results.map((r) => r.scores.homework)).toEqual([0.9, 0.5]);
    expect(g.results[0]?.homework[a2.id]).toEqual({ submitted: true, score: 20 });
    expect(g.results[1]?.homework[a1.id]).toEqual({ submitted: false, score: null });

    await call('PATCH', `/assignments/${a2.id}`, { body: { rev: a2.rev, scores_released: true }, headers: lc.staffHeaders });
    g = await grades();
    expect(g.results.map((r) => r.scores.homework)).toEqual([0.9333, 0.3333]);
    expect(g.results.map((r) => r.total)).toEqual([93.33, 33.33]);
    const me = await (
      await call('GET', `/courses/${lc.cid}/me/grade`, { headers: await bearer(lc.students[1] ?? lc.teacher) })
    ).json<{
      scores: { homework: number };
    }>();
    expect(me.scores.homework).toBe(0.3333);

    // the weighted_grades export carries one column per assignment
    const created = await (
      await call('POST', `/courses/${lc.cid}/exports`, {
        body: { kind: 'weighted_grades' },
        headers: lc.staffHeaders,
        env: testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue }),
      })
    ).json<{ id: string }>();
    const batch = createMessageBatch('unicou-export', [
      { id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body: { type: 'export', job_id: created.id } },
    ]);
    await worker.queue(batch, env, createExecutionContext());
    const text = await (await call('GET', `/exports/${created.id}/download`, { headers: lc.staffHeaders })).text();
    expect(text).toContain('作業（100%）,平時成績,作業：A1（滿分 10）,作業：A2（滿分 20）,作業：A3（繳交）');
    expect(text).toMatch(/,93\.33,93\.33,8,20,已繳\r\n/);
    expect(text).toMatch(/,33\.33,33\.33,未繳,未繳,已繳\r\n/);
  });
});
