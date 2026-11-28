/** SDD §10.3.7: re-opening a closed run hydrates from D1; unchanged answers keep grades, changed ones lose them. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { answer, createQuestion, d1Activity, drainAlarms, liveCourse, opt, playQuestion } from '../helpers/live';

describe('re-open a closed activity', () => {
  it('keeps unchanged answers (and their grades), replaces changed ones, and re-verifies', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    const q = await createQuestion(lc, { allow_revise: true });
    await playQuestion(lc, q);
    await answer(a ?? lc.teacher, q, { options: [opt(q, 'A')] });
    await answer(b ?? lc.teacher, q, { options: [opt(q, 'B')] });
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 2 });

    // Staff graded both in D1 meanwhile (manual grading arrives in v1.1; simulate it).
    await env.UNICOU_DB.prepare(`UPDATE responses SET score = 1, graded_by = ?, graded_at = 1 WHERE activity_id = ?`)
      .bind(lc.teacher.id, q.id)
      .run();
    const statsBefore =
      (await env.UNICOU_DB.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(lc.cid).first<{ stats_rev: number }>())?.stats_rev ??
      0;

    await playQuestion(lc, q); // closed → open (same run_no)
    expect(await d1Activity(q.id)).toMatchObject({ status: 'open', run_no: 1, response_count: null, flushed_at: null });
    const statsAfterOpen =
      (await env.UNICOU_DB.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(lc.cid).first<{ stats_rev: number }>())?.stats_rev ??
      0;
    expect(statsAfterOpen).toBe(statsBefore + 1);

    // the DO knows the earlier answers: B is "already answered" → revise allowed → rev 2
    const re = await (await answer(b ?? lc.teacher, q, { options: [opt(q, 'C')] })).json<{ rev: number }>();
    expect(re.rev).toBe(2);
    await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
    await drainAlarms(lc.stub);

    const rows = new Map(
      (
        await env.UNICOU_DB.prepare(`SELECT user_id, rev, score, graded_by FROM responses WHERE activity_id = ?`)
          .bind(q.id)
          .all<{ user_id: string; rev: number; score: number | null; graded_by: string | null }>()
      ).results.map((r) => [r.user_id, r]),
    );
    expect(rows.get(a?.id ?? '')).toMatchObject({ rev: 1, score: 1 }); // untouched → grade kept
    expect(rows.get(b?.id ?? '')).toMatchObject({ rev: 2, score: null, graded_by: null }); // changed → grade cleared
    expect(await d1Activity(q.id)).toMatchObject({ status: 'closed', response_count: 2, submission_count: 2 });
  });
});
