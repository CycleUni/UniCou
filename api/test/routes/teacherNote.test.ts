/**
 * The marking reference of a question (SDD §22.56.1): written by staff or an import, carried by every copy, and never part of
 * anything a student or a public-play guest receives.
 */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer, createCourse, type TestUser } from '../helpers/fixtures';
import {
  answer,
  connect,
  connectGuest,
  createQuestion,
  drainAlarms,
  hello,
  liveCourse,
  opt,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

/** Searched for in every student-facing body, so a leak under any key name is caught. */
const SECRET = 'ZZ-答案是巴黎';
const noted = { teacher_note: SECRET };

type Staff = Question & { rev: number; items: { teacher_note?: string }[] };
const noteOfFirst = (a: { items: { teacher_note?: string }[] }) => a.items[0]?.teacher_note;

const get = async <T>(path: string, headers: Record<string, string>) => {
  const res = await call('GET', path, { headers });
  if (res.status !== 200) throw new Error(`${path} ${res.status} ${await res.text()}`);
  return res.json<T>();
};

async function close(lc: LiveCourse, q: { id: string }) {
  expect((await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders })).status).toBe(200);
  await drainAlarms(lc.stub);
}

async function reveal(lc: LiveCourse, q: { id: string }) {
  expect((await call('PATCH', `/activities/${q.id}/live`, { headers: lc.staffHeaders, body: { revealed: true } })).status).toBe(200);
}

describe('the marking reference of a question', () => {
  it('is saved trimmed (blank = none), returned to staff, replaced by an edit and validated', async () => {
    const lc = await liveCourse(0);
    const q = (await createQuestion(lc, {}, { teacher_note: `  ${SECRET}\n第二行  ` })) as Staff;
    expect(noteOfFirst(q)).toBe(`${SECRET}\n第二行`);
    expect(noteOfFirst(await get<Staff>(`/activities/${q.id}`, lc.staffHeaders))).toBe(`${SECRET}\n第二行`);

    const put = async (rev: number, teacher_note: unknown) =>
      call('PUT', `/activities/${q.id}`, { headers: lc.staffHeaders, body: { rev, items: [{ type: 'text', prompt: 'p', teacher_note }] } });
    const edited = await put(q.rev, 'x');
    expect(edited.status).toBe(200);
    const after = await edited.json<Staff>();
    expect(noteOfFirst(after)).toBe('x');
    const blank = await put(after.rev, '  \n ');
    expect(blank.status).toBe(200);
    const none = await blank.json<Staff>();
    expect(none.items[0]).not.toHaveProperty('teacher_note');

    for (const [bad, message] of [
      ['長'.repeat(2001), 'activities.validation.teacherNoteTooLong'],
      ['a\u0000b', 'activities.validation.teacherNoteInvalid'],
      ['a\ud83d', 'activities.validation.teacherNoteInvalid'],
      [7, 'activities.validation.teacherNoteInvalid'],
    ] as const) {
      const res = await put(none.rev, bad);
      expect(res.status).toBe(400);
      expect(await res.text()).toContain(message);
    }
    expect((await put(none.rev, '長'.repeat(2000))).status).toBe(200);
  });

  it('travels with a duplicate, copied activities, picked questions and a whole-course copy', async () => {
    const lc = await liveCourse(0);
    const h = lc.staffHeaders;
    const q = await createQuestion(lc, {}, noted);

    const dup = await call('POST', `/activities/${q.id}/duplicate`, { headers: h });
    expect(dup.status).toBe(201);
    expect(noteOfFirst(await dup.json<Staff>())).toBe(SECRET);

    const dst = await createCourse(lc.teacher);
    const copied = await call('POST', `/courses/${dst}/copy-activities`, {
      headers: h,
      body: { source_course_id: lc.cid, activity_ids: [q.id] },
    });
    expect(copied.status).toBe(201);
    const { results } = await copied.json<{ results: { id: string }[] }>();
    expect(noteOfFirst(await get<Staff>(`/activities/${results[0]?.id}`, h))).toBe(SECRET);

    const picked = await call('POST', `/courses/${dst}/question-picks`, {
      headers: h,
      body: { source_course_id: lc.cid, item_ids: [q.items[0]?.id] },
    });
    expect(picked.status).toBe(200);
    expect(noteOfFirst(await picked.json<Staff>())).toBe(SECRET);

    const whole = await call('POST', `/courses/${lc.cid}/copy`, {
      headers: { ...h, 'Idempotency-Key': crypto.randomUUID() },
      body: { title: 'Next term' },
    });
    expect(whole.status).toBe(201);
    const { course } = await whole.json<{ course: { id: string } }>();
    const list = await get<{ results: { id: string }[] }>(`/courses/${course.id}/activities`, h);
    expect(list.results.length).toBeGreaterThan(0);
    for (const a of list.results) expect(noteOfFirst(await get<Staff>(`/activities/${a.id}`, h))).toBe(SECRET);
  });

  it('never reaches a student: live question, socket, reveal, history, own data; nor the live store', async () => {
    const lc = await liveCourse(1);
    const s = lc.students[0] as TestUser;
    const sh = await bearer(s);
    const q = await createQuestion(lc, {}, noted);
    const { socket } = await connect(lc, s);
    await hello(socket);
    if (!socket) throw new Error('no socket');

    const seen: string[] = [];
    const everything = async () => {
      for (const path of [
        `/activities/${q.id}`,
        `/courses/${lc.cid}/activities`,
        `/activities/${q.id}/my-response`,
        `/activities/${q.id}/stats`,
        `/activities/${q.id}/item-analysis`,
        `/courses/${lc.cid}/live`,
        `/courses/${lc.cid}/me/stats`,
        '/me/review/queue',
        '/me/review/book',
      ])
        seen.push(await (await call('GET', path, { headers: sh })).text());
    };
    await playQuestion(lc, q);
    await everything();
    // Rebuilt from the database or not, the store of the open question has no use for it.
    const stored = await runInDurableObject(lc.stub, (_do, state) => {
      const tables = [
        ...state.storage.sql.exec<{ name: string }>(
          `SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE '\\_cf%' ESCAPE '\\'`,
        ),
      ];
      return JSON.stringify(tables.map((t) => [...state.storage.sql.exec(`SELECT * FROM "${t.name}"`)]));
    });
    expect(stored).toContain(q.id);
    expect(stored).not.toContain('ZZ-');

    expect((await answer(s, q, { options: [opt(q, 'A')] })).status).toBe(200);
    await everything();
    await reveal(lc, q);
    await everything();
    await close(lc, q);
    await everything();
    // A new socket gets the snapshot again.
    const again = await connect(lc, s);
    await again.socket?.next('snapshot').catch(() => null);

    const messages = [...socket.messages, ...(again.socket?.messages ?? [])];
    expect(messages.length).toBeGreaterThan(0);
    const all = seen.join('\n') + JSON.stringify(messages);
    // The probe is real: the student did see the question and, after reveal, its key.
    expect(all).toContain('"is_correct":true');
    expect(all).not.toContain('ZZ-');
    expect(all).not.toContain('teacher_note');
    socket.ws.close();
    again.socket?.ws.close();
  });

  it('never reaches a student of an exam, before or after the answers are published', async () => {
    const lc = await liveCourse(1);
    const sh = await bearer(lc.students[0] as TestUser);
    const created = await call('POST', `/courses/${lc.cid}/activities`, {
      headers: lc.staffHeaders,
      body: {
        kind: 'exam',
        title: 'E',
        exam: { review: 'full' },
        items: [
          { type: 'single', prompt: 'p', points: 1, options: [{ label: 'A' }, { label: 'B', is_correct: true }], ...noted },
          { type: 'text', prompt: 't', points: 1, correct_text: 'Paris', ...noted },
        ],
      },
    });
    expect(created.status).toBe(201);
    const q = await created.json<Question & { items: { teacher_note?: string }[] }>();
    expect(q.items.map((i) => (i as { teacher_note?: string }).teacher_note)).toEqual([SECRET, SECRET]);
    await playQuestion(lc, q);
    const seen: string[] = [];
    const look = async () => {
      for (const path of [
        `/activities/${q.id}/exam-entry`,
        `/activities/${q.id}`,
        `/activities/${q.id}/submission`,
        `/activities/${q.id}/my-response`,
        `/activities/${q.id}/stats`,
        `/courses/${lc.cid}/live`,
      ])
        seen.push(await (await call('GET', path, { headers: sh })).text());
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
    await reveal(lc, q);
    await look();
    const all = seen.join('\n');
    expect(all).toContain('"correct_text":"Paris"');
    expect(all).not.toContain('ZZ-');
    expect(all).not.toContain('teacher_note');
  });

  it('never reaches a public-play guest', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc, {}, noted);
    await playQuestion(lc, q);
    const on = await call('PATCH', `/activities/${q.id}/public`, { headers: lc.staffHeaders, body: { enabled: true } });
    expect(on.status).toBe(200);
    const { public_code } = await on.json<{ public_code: string }>();
    const joinText = await (await call('POST', '/public/join', { body: { code: public_code } })).text();
    const { guest_token } = JSON.parse(joinText) as { guest_token: string };
    const seen = [joinText];
    const { socket } = await connectGuest(q.id, guest_token);
    await hello(socket);
    const view = async () =>
      seen.push(await (await call('GET', `/public/activities/${q.id}`, { headers: { 'X-Guest-Token': guest_token } })).text());
    await view();
    await reveal(lc, q);
    await view();
    await close(lc, q);
    await view();
    const all = seen.join('\n') + JSON.stringify(socket?.messages ?? []);
    expect(all).toContain('1 + 1 = ?');
    expect(all).not.toContain('ZZ-');
    expect(all).not.toContain('teacher_note');
    socket?.ws.close();
  });
});
