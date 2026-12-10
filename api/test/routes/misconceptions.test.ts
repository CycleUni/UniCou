/**
 * Misconception tags on answer options (SDD §22.41.1): written by staff, carried by every copy, counted in item
 * analysis, and never part of anything a student or a public-play guest receives.
 */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch, waitOnExecutionContext } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import worker from '../../src/index';
import { call, API, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, createCourse, type TestUser } from '../helpers/fixtures';
import { turnstile } from '../helpers/outbound';
import {
  answer,
  connect,
  connectGuest,
  createQuestion,
  drainAlarms,
  liveCourse,
  opt,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

/** Searched for in every student-facing body, so a leak under any key name is caught. */
const SECRET = 'ZZ-混淆質量與重量';

const tagged = {
  options: [
    { label: 'A', misconception: SECRET },
    { label: 'B', is_correct: true },
    { label: 'C', misconception: `${SECRET}2` },
    { label: 'D' },
  ],
};

interface Opt {
  label: string;
  misconception?: string | null;
}
type Staff = Question & { items: { options: Opt[] }[] };

const tagsOfFirst = (a: { items: { options: Opt[] }[] }) => a.items[0]?.options.map((o) => o.misconception);
const WANT = [SECRET, null, `${SECRET}2`, null];

const get = async <T>(path: string, headers: Record<string, string>) => {
  const res = await call('GET', path, { headers });
  if (res.status !== 200) throw new Error(`${path} ${res.status} ${await res.text()}`);
  return res.json<T>();
};

async function csvPost(path: string, body: string, headers: Record<string, string>) {
  const ctx = createExecutionContext();
  const res = await app.request(
    `${API}/api/v1${path}`,
    { method: 'POST', headers: { ...headers, 'Content-Type': 'text/csv' }, body },
    testEnv(),
    ctx,
  );
  await waitOnExecutionContext(ctx);
  return res;
}

async function close(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

describe('misconception tags', () => {
  it('can still be written once the question has been answered, and nothing else changes with them', async () => {
    const lc = await liveCourse(1);
    const q = (await createQuestion(lc)) as Staff & { rev: number };
    await playQuestion(lc, q);
    expect((await answer(lc.students[0] as TestUser, q, { options: [opt(q, 'A')] })).status).toBe(200);
    const read = () => get<Staff & { rev: number }>(`/activities/${q.id}`, lc.staffHeaders);
    const put = (body: unknown, headers = lc.staffHeaders) => call('PUT', `/activities/${q.id}/misconceptions`, { body, headers });
    const paper = async () => {
      const a = await read();
      return a.items.map((i) => ({ ...i, options: i.options.map((o) => ({ ...o, misconception: undefined })) }));
    };

    // While it is open, then after it closed.
    let before = await paper();
    let res = await put({ rev: (await read()).rev, options: [{ option_id: opt(q, 'A'), misconception: `  ${SECRET}  ` }] });
    expect(res.status).toBe(200);
    expect(tagsOfFirst(await res.json<Staff>())).toEqual([SECRET, null, null, null]);
    expect(await paper()).toEqual(before);
    await close(lc, q);
    before = await paper();
    const { rev } = await read();
    res = await put({
      rev,
      options: [
        { option_id: opt(q, 'A'), misconception: null },
        { option_id: opt(q, 'C'), misconception: `${SECRET}2` },
      ],
    });
    expect(res.status).toBe(200);
    expect(tagsOfFirst(await read())).toEqual([null, null, `${SECRET}2`, null]);
    expect(await paper()).toEqual(before);

    // A stale rev changes nothing.
    expect(await errCode(await put({ rev, options: [{ option_id: opt(q, 'D'), misconception: 'late' }] }))).toBe('common.errConflict');
    // The body takes tags and nothing else.
    const now = (await read()).rev;
    for (const extra of [{ is_correct: true }, { label: 'new' }]) {
      expect((await put({ rev: now, options: [{ option_id: opt(q, 'A'), misconception: 'x', ...extra }] })).status).toBe(400);
    }
    expect((await put({ rev: now, options: [{ option_id: opt(q, 'A'), misconception: 'x' }], items: [] })).status).toBe(400);
    // An option of another question is not found.
    const other = await createQuestion(lc);
    expect((await put({ rev: now, options: [{ option_id: opt(other, 'A'), misconception: 'x' }] })).status).toBe(404);
    expect(
      (await put({ rev: now, options: [{ option_id: opt(q, 'A'), misconception: 'x' }] }, await bearer(lc.students[0] as TestUser))).status,
    ).toBe(403);
    expect(tagsOfFirst(await read())).toEqual([null, null, `${SECRET}2`, null]);
    expect(tagsOfFirst(await get<Staff>(`/activities/${other.id}`, lc.staffHeaders))).toEqual([null, null, null, null]);
  });

  it('are saved trimmed (blank = none), returned to staff, replaced by an edit and validated', async () => {
    const lc = await liveCourse(0);
    const q = (await createQuestion(
      lc,
      {},
      {
        options: [
          { label: 'A', misconception: `  ${SECRET}  ` },
          { label: 'B', is_correct: true, misconception: '   ' },
          { label: 'C', misconception: null },
        ],
      },
    )) as Staff;
    expect(tagsOfFirst(q)).toEqual([SECRET, null, null]);
    expect(tagsOfFirst(await get<Staff>(`/activities/${q.id}`, lc.staffHeaders))).toEqual([SECRET, null, null]);

    const edited = await call('PUT', `/activities/${q.id}`, {
      headers: lc.staffHeaders,
      body: {
        rev: q.rev,
        items: [{ type: 'single', prompt: 'p', options: [{ label: 'A' }, { label: 'B', is_correct: true, misconception: 'x' }] }],
      },
    });
    expect(edited.status).toBe(200);
    expect(tagsOfFirst(await edited.json<Staff>())).toEqual([null, 'x']);

    for (const [bad, message] of [
      ['長'.repeat(61), 'activities.validation.misconceptionTooLong'],
      ['a\nb', 'activities.validation.misconceptionInvalid'],
      [7, 'activities.validation.misconceptionInvalid'],
    ] as const) {
      const res = await call('POST', `/courses/${lc.cid}/activities`, {
        headers: lc.staffHeaders,
        body: { items: [{ type: 'single', prompt: 'p', options: [{ label: 'A', misconception: bad }, { label: 'B' }] }] },
      });
      expect(res.status).toBe(400);
      expect(await res.text()).toContain(message);
    }
  });

  it('travel with a duplicate, copied activities, picked questions and a whole-course copy', async () => {
    const lc = await liveCourse(0);
    const h = lc.staffHeaders;
    const q = await createQuestion(lc, {}, tagged);

    const dup = await call('POST', `/activities/${q.id}/duplicate`, { headers: h });
    expect(dup.status).toBe(201);
    expect(tagsOfFirst(await dup.json<Staff>())).toEqual(WANT);

    const dst = await createCourse(lc.teacher);
    const copied = await call('POST', `/courses/${dst}/copy-activities`, {
      headers: h,
      body: { source_course_id: lc.cid, activity_ids: [q.id] },
    });
    expect(copied.status).toBe(201);
    const { results } = await copied.json<{ results: { id: string }[] }>();
    expect(tagsOfFirst(await get<Staff>(`/activities/${results[0]?.id}`, h))).toEqual(WANT);

    const picked = await call('POST', `/courses/${dst}/question-picks`, {
      headers: h,
      body: { source_course_id: lc.cid, item_ids: [q.items[0]?.id] },
    });
    expect(picked.status).toBe(200);
    expect(tagsOfFirst(await picked.json<Staff>())).toEqual(WANT);

    const whole = await call('POST', `/courses/${lc.cid}/copy`, {
      headers: { ...h, 'Idempotency-Key': crypto.randomUUID() },
      body: { title: 'Next term' },
    });
    expect(whole.status).toBe(201);
    const { course } = await whole.json<{ course: { id: string } }>();
    const list = await get<{ results: { id: string }[] }>(`/courses/${course.id}/activities`, h);
    expect(list.results.length).toBeGreaterThan(0);
    for (const a of list.results) expect(tagsOfFirst(await get<Staff>(`/activities/${a.id}`, h))).toEqual(WANT);
  });

  it('import from the optional columns, paired by option number; files without them still import', async () => {
    const lc = await liveCourse(0);
    const h = lc.staffHeaders;
    const preview = async (csv: string) =>
      (await csvPost(`/courses/${lc.cid}/question-imports/preview`, csv, h)).json<{
        error_count: number;
        rows: { options: Opt[]; errors: { field: string; message: string }[] }[];
      }>();

    // Option 2 is blank: the tag of option 3 must stay with option 3.
    const csv = ['題型,題目,選項1,選項2,選項3,正解,迷思1,迷思2,迷思3', 'single,Q,x,,z,1,,,記反了'].join('\n');
    const p = await preview(csv);
    expect(p.error_count).toBe(0);
    expect(p.rows[0]?.options).toEqual([
      { label: 'x', is_correct: true, misconception: null },
      { label: 'z', is_correct: false, misconception: '記反了' },
    ]);
    expect((await csvPost(`/courses/${lc.cid}/question-imports`, csv, h)).status).toBe(201);
    const list = await get<{ results: { id: string }[] }>(`/courses/${lc.cid}/activities`, h);
    expect(tagsOfFirst(await get<Staff>(`/activities/${list.results[0]?.id}`, h))).toEqual([null, '記反了']);

    // The other header spellings.
    for (const head of ['misconception1,misconception2', '選項A迷思,選項B迷思', 'Option 1 misconception,Option 2 misconception']) {
      const r = await preview(`題型,題目,選項1,選項2,${head}\nsingle,Q,x,y,,t`);
      expect(r.rows[0]?.options.map((o) => o.misconception)).toEqual([null, 't']);
    }

    const bad = await preview(
      ['題型,題目,選項1,選項2,迷思1,迷思3', 'single,orphan,x,y,,t', `single,long,x,y,${'長'.repeat(61)},`].join('\n'),
    );
    expect(bad.rows.map((r) => r.errors.map((e) => e.message))).toEqual([
      ['qimport.validation.misconceptionNoOption'],
      ['qimport.validation.misconceptionTooLong'],
    ]);

    const old = await preview('題型,題目,選項1,選項2,正解\nsingle,Q,x,y,1');
    expect(old.error_count).toBe(0);
    expect(old.rows[0]?.options.map((o) => o.misconception)).toEqual([null, null]);
    expect((await csvPost(`/courses/${lc.cid}/question-imports`, '題型,題目,選項1,選項2\nsingle,Q,x,y', h)).status).toBe(201);
  });

  it('item analysis counts who fell for each misconception', async () => {
    const lc = await liveCourse(12);
    const q = await createQuestion(lc, {}, tagged);
    await playQuestion(lc, q);
    for (const [n, s] of lc.students.entries()) {
      expect((await answer(s, q, { options: [opt(q, n < 6 ? 'A' : n < 9 ? 'C' : 'B')] })).status).toBe(200);
    }
    await close(lc, q);
    const body = await get<{
      misconception_status: string;
      misconceptions: {
        label: string;
        count: number;
        respondent_count: number;
        share: number;
        items: { item_id: string; count: number }[];
      }[];
      items: { options: Opt[] }[];
    }>(`/activities/${q.id}/item-analysis`, lc.staffHeaders);
    expect(body.misconception_status).toBe('ok');
    expect(body.misconceptions.map((m) => [m.label, m.count, m.respondent_count, m.share])).toEqual([
      [SECRET, 6, 12, 0.5],
      [`${SECRET}2`, 3, 12, 0.25],
    ]);
    expect(body.misconceptions[0]?.items).toMatchObject([{ item_id: q.items[0]?.id, count: 6 }]);
    expect(tagsOfFirst(body)).toEqual(WANT);
  });

  it('never reach a student: live question, socket, reveal, history and item analysis', async () => {
    const lc = await liveCourse(2);
    const [s, other] = lc.students;
    if (!s || !other) throw new Error('no students');
    const sh = await bearer(s);
    const q = await createQuestion(lc, {}, tagged);
    const { socket } = await connect(lc, s);
    if (!socket) throw new Error('no socket');

    const seen: string[] = [];
    const look = async (path: string, headers = sh) => {
      const res = await call('GET', path, { headers });
      seen.push(`${path} ${res.status} ${await res.text()}`);
      return res.status;
    };
    const everything = async () => {
      expect(await look(`/activities/${q.id}`)).toBe(200);
      expect(await look(`/courses/${lc.cid}/activities`)).toBe(200);
      await look(`/activities/${q.id}/my-response`);
      await look(`/activities/${q.id}/stats`);
      await look(`/courses/${lc.cid}/live`);
      await look(`/courses/${lc.cid}/me/stats`);
      expect(await look(`/activities/${q.id}/item-analysis`)).toBe(403);
    };

    await playQuestion(lc, q);
    await everything();
    expect((await answer(s, q, { options: [opt(q, 'A')] })).status).toBe(200);
    expect((await answer(other, q, { options: [opt(q, 'C')] })).status).toBe(200);
    await everything();
    const revealed = await call('PATCH', `/activities/${q.id}/live`, { headers: lc.staffHeaders, body: { revealed: true } });
    expect(revealed.status).toBe(200);
    await everything();
    await close(lc, q);
    await everything();
    // A new socket gets the snapshot again.
    const again = await connect(lc, s);
    await again.socket?.next('snapshot').catch(() => null);

    const messages = [...socket.messages, ...(again.socket?.messages ?? [])];
    expect(messages.length).toBeGreaterThan(0);
    // The probe is real: the student did see the question and, after reveal, its key.
    expect(seen.join('\n')).toContain('"is_correct":true');
    expect(seen.join('\n') + JSON.stringify(messages)).not.toContain('ZZ-');
    expect(seen.join('\n') + JSON.stringify(messages)).not.toContain('misconception');
    socket.ws.close();
    again.socket?.ws.close();

    // Students cannot make an export (the only way to download results).
    const exp = await call('POST', `/courses/${lc.cid}/exports`, {
      headers: sh,
      body: { kind: 'activity_result', params: { activity_id: q.id } },
    });
    expect(exp.status).toBe(403);
  });

  it('never reach a student of an exam, before or after the answers are published', async () => {
    const lc = await liveCourse(1);
    const s = lc.students[0];
    if (!s) throw new Error('no student');
    const sh = await bearer(s);
    const created = await call('POST', `/courses/${lc.cid}/activities`, {
      headers: lc.staffHeaders,
      body: { kind: 'exam', title: 'E', items: [{ type: 'single', prompt: 'p', points: 1, ...tagged }] },
    });
    expect(created.status).toBe(201);
    const q = await created.json<Question>();
    await playQuestion(lc, q);
    const seen: string[] = [];
    const look = async () => {
      for (const path of [
        `/activities/${q.id}`,
        `/activities/${q.id}/submission`,
        `/activities/${q.id}/my-response`,
        `/activities/${q.id}/stats`,
        `/courses/${lc.cid}/live`,
        `/courses/${lc.cid}/me/stats`,
      ]) {
        seen.push(await (await call('GET', path, { headers: sh })).text());
      }
    };
    await look();
    const sent = await call('POST', `/activities/${q.id}/submission`, {
      headers: { ...sh, 'Idempotency-Key': crypto.randomUUID() },
      body: { answers: [{ item_id: q.items[0]?.id, answer: { options: [opt(q, 'A')] } }] },
    });
    expect(sent.status).toBe(200);
    seen.push(await sent.text());
    await close(lc, q);
    await look();
    expect((await call('PATCH', `/activities/${q.id}/live`, { headers: lc.staffHeaders, body: { revealed: true } })).status).toBe(200);
    await look();
    expect(seen.join('\n')).toContain('"is_correct":true');
    expect(seen.join('\n')).not.toContain('ZZ-');
    expect(seen.join('\n')).not.toContain('misconception');
  });

  it('never reach a public-play guest', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc, {}, tagged);
    await playQuestion(lc, q);
    const on = await call('PATCH', `/activities/${q.id}/public`, { headers: lc.staffHeaders, body: { enabled: true } });
    expect(on.status).toBe(200);
    const { public_code } = await on.json<{ public_code: string }>();
    const mock = turnstile();
    const joined = await call('POST', '/public/join', { body: { code: public_code, turnstile_token: 't' } });
    mock.restore();
    expect(joined.status).toBe(200);
    const joinText = await joined.text();
    const { guest_token } = JSON.parse(joinText) as { guest_token: string };
    const gh = { 'X-Guest-Token': guest_token };
    const seen = [joinText];
    const { socket } = await connectGuest(q.id, guest_token);
    const view = async () => seen.push(await (await call('GET', `/public/activities/${q.id}`, { headers: gh })).text());
    await view();
    const sent = await call('POST', `/public/activities/${q.id}/responses`, {
      headers: { ...gh, 'Idempotency-Key': crypto.randomUUID() },
      body: { item_id: q.items[0]?.id, answer: { options: [opt(q, 'A')] } },
    });
    expect(sent.status).toBe(200);
    seen.push(await sent.text());
    await call('PATCH', `/activities/${q.id}/live`, { headers: lc.staffHeaders, body: { revealed: true } });
    await view();
    await close(lc, q);
    await view();
    const all = seen.join('\n') + JSON.stringify(socket?.messages ?? []);
    expect(all).toContain('1 + 1 = ?');
    expect(all).not.toContain('ZZ-');
    expect(all).not.toContain('misconception');
    socket?.ws.close();
  });

  it('are not written into the exported results', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc, {}, tagged);
    await playQuestion(lc, q);
    const s = lc.students[0];
    if (!s) throw new Error('no student');
    expect((await answer(s, q, { options: [opt(q, 'A')] })).status).toBe(200);
    await close(lc, q);
    const made = await call('POST', `/courses/${lc.cid}/exports`, {
      headers: lc.staffHeaders,
      body: { kind: 'activity_result', format: 'csv', params: { activity_id: q.id } },
      env: testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue }),
    });
    expect(made.status).toBe(202);
    const { id } = await made.json<{ id: string }>();
    const batch = createMessageBatch('unicou-export', [
      { id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body: { type: 'export', job_id: id } },
    ]);
    await worker.queue(batch, env, createExecutionContext());
    const file = await call('GET', `/exports/${id}/download`, { headers: lc.staffHeaders });
    expect(file.status).toBe(200);
    const text = await file.text();
    expect(text).toContain('1 + 1 = ?');
    expect(text).not.toContain('ZZ-');
  });
});
