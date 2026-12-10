/** GET /activities/{aid}/answer-patterns (SDD §22.55) on a really played exam: staff only, and it changes nothing. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

const POSITIONS = 4;

async function exam(lc: LiveCourse, settings: Record<string, unknown> = {}) {
  const created = await call('POST', `/courses/${lc.cid}/activities`, {
    headers: lc.staffHeaders,
    body: {
      kind: 'exam',
      title: 'Quiz',
      settings,
      // The key moves with the question number, so staying on one position is mostly wrong.
      items: Array.from({ length: 10 }, (_, k) => ({
        type: 'single',
        prompt: `Q${k}`,
        points: 1,
        options: Array.from({ length: POSITIONS }, (_, o) => ({ label: `o${o}`, is_correct: o === k % POSITIONS })),
      })),
    },
  });
  expect(created.status).toBe(201);
  return created.json<Question>();
}

/** Opens the paper (so the order is the student's own), then hands in [pick]'s choice for each question as shown. */
async function sit(q: Question, s: TestUser, pick: (item: Question['items'][number], shownAt: number) => string | undefined) {
  const headers = await bearer(s);
  const paper = await (await call('GET', `/activities/${q.id}`, { headers })).json<Question>();
  const answers = paper.items.map((i, n) => ({ item_id: i.id, answer: { options: [pick(i, n)] } }));
  const res = await call('POST', `/activities/${q.id}/submission`, {
    body: { answers },
    headers: { ...headers, 'Idempotency-Key': crypto.randomUUID() },
  });
  expect(res.status).toBe(200);
}

async function settle(lc: LiveCourse, q: Question) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

const get = (q: Question, headers: Record<string, string>) => call('GET', `/activities/${q.id}/answer-patterns`, { headers });
const marks = async (q: Question) =>
  JSON.stringify(
    await env.UNICOU_DB.batch([
      env.UNICOU_DB.prepare('SELECT * FROM submissions WHERE activity_id = ? ORDER BY id').bind(q.id),
      env.UNICOU_DB.prepare('SELECT * FROM responses WHERE activity_id = ? ORDER BY id').bind(q.id),
      env.UNICOU_DB.prepare('SELECT * FROM activities WHERE id = ?').bind(q.id),
    ]).then((rs) => rs.map((r) => r.results)),
  );

interface Patterns {
  status: string;
  paper_count: number;
  students: { user_id: string; reasons: { code: string; position?: number; run_length?: number }[] }[];
}

describe('answer patterns', () => {
  it('finds a straight-liner through shuffled options, for staff only, without touching a mark', async () => {
    const lc = await liveCourse(12);
    const q = await exam(lc, { shuffle_items: true, shuffle_options: true });
    expect(await errCode(await get(q, lc.staffHeaders))).toBe('live.errNotClosed');
    await playQuestion(lc, q);
    expect(await errCode(await get(q, lc.staffHeaders))).toBe('live.errStillOpen');

    const [liner, ...rest] = lc.students as [TestUser, TestUser, ...TestUser[]];
    // Everybody else answers correctly, whatever the order; the first student always taps the third option shown.
    const right = new Map(q.items.map((i) => [i.id, i.options.find((o) => o.is_correct)?.id]));
    const shown = await (await call('GET', `/activities/${q.id}`, { headers: await bearer(liner) })).json<Question>();
    const third = new Map(shown.items.map((i) => [i.id, i.options[2]?.id]));
    await sit(q, liner, (i) => third.get(i.id));
    for (const s of rest) await sit(q, s, (i) => right.get(i.id));
    // A real hand-in takes minutes; here only the order matters, so give every paper a believable time.
    await settle(lc, q);
    await env.UNICOU_DB.prepare('UPDATE submissions SET started_at = submitted_at - 600000 WHERE activity_id = ?').bind(q.id).run();

    const before = await marks(q);
    const res = await get(q, lc.staffHeaders);
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const body = await res.json<Patterns>();
    expect(body).toMatchObject({ status: 'ok', paper_count: 12 });
    expect(body.students.map((s) => s.user_id)).toEqual([liner.id]);
    expect(body.students[0]?.reasons).toEqual([expect.objectContaining({ code: 'same_position', position: 3 })]);
    expect(body.students[0]?.reasons[0]?.run_length).toBe(10);
    expect(await marks(q)).toBe(before);

    expect((await get(q, await bearer(liner))).status).toBe(403);
    expect((await get(q, await bearer(rest[0]))).status).toBe(403);
  });

  it('does not apply to anything but an exam', async () => {
    const lc = await liveCourse(1);
    const created = await call('POST', `/courses/${lc.cid}/activities`, {
      headers: lc.staffHeaders,
      body: {
        kind: 'question',
        title: 'Q',
        anonymous: true,
        items: [{ type: 'single', prompt: 'Q', options: [{ label: 'a', is_correct: true }, { label: 'b' }] }],
      },
    });
    expect(created.status).toBe(201);
    expect(await errCode(await get(await created.json<Question>(), lc.staffHeaders))).toBe('exam.errNotExam');
  });
});
