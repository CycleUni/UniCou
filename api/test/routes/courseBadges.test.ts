/** Course tab counts: announcements unread, assignments to hand in, discussions new since looked. */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, clock, drainAlarms, liveCourse, openSocket, playQuestion, uploadFile, type Question } from '../helpers/live';

type Badges = { announcements: number; assignments: number | null; discussions: number };
type Opened = { id: string; badges: Badges; live_ticket: { ticket: string; expires_in: number; protocols: string[] } };

describe('GET /courses/{cid}/badges', () => {
  it('assignments: published and not handed in; discussions: others’ posts since the discussion board was opened', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('two students');
    const ah = await bearer(a);
    const bh = await bearer(b);
    const badges = async (h: Record<string, string>) => (await call('GET', `/courses/${lc.cid}/badges`, { headers: h })).json<Badges>();

    advance(1000);
    expect(await badges(ah)).toEqual({ announcements: 0, assignments: 0, discussions: 0, invites_expiring: null });

    const hw = await (
      await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'HW', status: 'published' }, headers: lc.staffHeaders })
    ).json<{ id: string }>();
    await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'Draft', status: 'draft' }, headers: lc.staffHeaders });
    const topic = await (
      await call('POST', `/courses/${lc.cid}/discussions`, { body: { title: 'Q&A' }, headers: lc.staffHeaders })
    ).json<{ id: string }>();
    await call('POST', `/discussions/${topic.id}/replies`, { headers: bh, body: { body: 'hi' } });
    await call('POST', `/discussions/${topic.id}/replies`, { headers: ah, body: { body: 'mine' } }); // own: not counted

    expect(await badges(ah)).toEqual({ announcements: 0, assignments: 1, discussions: 2, invites_expiring: null });
    // Staff: no assignment count.
    expect((await badges(lc.staffHeaders)).assignments).toBeNull();

    // Handing in clears it; opening the discussion board clears that.
    const f = await uploadFile(lc, a, 'assignment_submission');
    await call('PUT', `/assignments/${hw.id}/my-submission`, { body: { file_ids: [f] }, headers: ah });
    expect((await call('PUT', `/courses/${lc.cid}/discussions/seen`, { headers: ah })).status).toBe(204);
    expect(await badges(ah)).toEqual({ announcements: 0, assignments: 0, discussions: 0, invites_expiring: null });

    advance(1000);
    await call('POST', `/discussions/${topic.id}/replies`, { headers: bh, body: { body: 'again' } });
    expect((await badges(ah)).discussions).toBe(1);
  });
});

describe('GET /courses/{cid}?open=true', () => {
  it('brings the tab counts and a socket ticket along; without it, the detail alone', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students;
    if (!a) throw new Error('one student');
    const ah = await bearer(a);
    await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'HW', status: 'published' }, headers: lc.staffHeaders });

    const res = await call('GET', `/courses/${lc.cid}?open=true`, { headers: ah });
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const opened = await res.json<Opened>();
    expect(opened.id).toBe(lc.cid);
    expect(opened.badges).toEqual(await (await call('GET', `/courses/${lc.cid}/badges`, { headers: ah })).json<Badges>());
    expect(opened.badges.assignments).toBe(1);
    expect(opened.live_ticket.protocols).toEqual(['unicou.v1', `ticket.${opened.live_ticket.ticket}`]);

    // The ticket opens this course's socket.
    const { socket } = await openSocket(`/courses/${lc.cid}/live/ws`, opened.live_ticket.ticket);
    expect(socket).not.toBeNull();
    socket?.ws.close(1000);

    const plain = await (await call('GET', `/courses/${lc.cid}`, { headers: ah })).json<Record<string, unknown>>();
    expect(plain.id).toBe(lc.cid);
    expect(plain).not.toHaveProperty('badges');
    expect(plain).not.toHaveProperty('live_ticket');
  });

  it('exams_since: a student gets exactly what their exam list opened since then has; nobody else gets the field', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('two students');
    const exam = async (over: Record<string, unknown> = {}) => {
      const items = [{ type: 'single', prompt: 'Capital?', points: 1, options: [{ label: 'A', is_correct: true }, { label: 'B' }] }];
      const res = await call('POST', `/courses/${lc.cid}/activities`, {
        body: { kind: 'exam', title: 'Exam', items, duration_sec: 600, ...over },
        headers: lc.staffHeaders,
      });
      return res.json<Question>();
    };
    const close = async (q: Question) => {
      await call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders });
      await drainAlarms(lc.stub);
    };
    const early = await exam();
    await playQuestion(lc, early);
    await close(early);
    advance(60_000);
    const since = clock();
    const over = await exam({ title: 'Over' });
    await playQuestion(lc, over);
    await close(over);
    // Only one student has a make-up of it; its title quotes a question, which students never see.
    const quoted = await exam({ title: 'Capital?' });
    await playQuestion(lc, quoted);
    await exam({ title: 'Not opened' });
    const mine = await call('PUT', `/activities/${over.id}/windows/${a.id}`, {
      body: { reason: 'leave', makeup_starts_at: clock() + 3_600_000, makeup_ends_at: clock() + 7_200_000 },
      headers: lc.staffHeaders,
    });
    expect(mine.status).toBe(200);

    const both = async (s: { id: string }) => {
      const headers = await bearer(s);
      const list = await call('GET', `/courses/${lc.cid}/activities?kind=exam&opened_since=${since}`, { headers });
      const opened = await call('GET', `/courses/${lc.cid}?open=true&exams_since=${since}`, { headers });
      return {
        list: (await list.json<{ results: { id: string; title: string }[] }>()).results,
        opened: (await opened.json<{ exams_today: { id: string }[] }>()).exams_today,
      };
    };
    for (const s of [a, b]) {
      const got = await both(s);
      expect(got.opened).toEqual(got.list);
      expect(got.list.map((x) => x.id)).toEqual([quoted.id, over.id]);
      expect(JSON.stringify(got.opened)).not.toContain('Capital?');
    }
    // A course that hides its history: a closed exam only for who has a window of it.
    const detail = await (await call('GET', `/courses/${lc.cid}`, { headers: lc.staffHeaders })).json<{ rev: number }>();
    const hidden = await call('PATCH', `/courses/${lc.cid}`, {
      body: { rev: detail.rev, student_history_enabled: false },
      headers: lc.staffHeaders,
    });
    expect(hidden.status).toBe(200);
    for (const [s, ids] of [
      [a, [quoted.id, over.id]],
      [b, [quoted.id]],
    ] as const) {
      const got = await both(s);
      expect(got.opened).toEqual(got.list);
      expect(got.opened.map((x) => x.id)).toEqual(ids);
    }

    const ah = await bearer(a);
    const body = async (q: string, headers: Record<string, string>) =>
      (await call('GET', `/courses/${lc.cid}${q}`, { headers })).json<Record<string, unknown>>();
    expect(await body(`?open=true&exams_since=${since}`, lc.staffHeaders)).not.toHaveProperty('exams_today');
    expect(await body('?open=true', ah)).not.toHaveProperty('exams_today');
    expect(await body(`?exams_since=${since}`, ah)).not.toHaveProperty('exams_today');
    expect((await call('GET', `/courses/${lc.cid}?open=true&exams_since=x`, { headers: ah })).status).toBe(400);
  });

  it('exams_since: an exam whose time counts from the start shows the student’s own deadline, as the list does', async () => {
    const lc = await liveCourse(2);
    const items = [{ type: 'single', prompt: 'Capital?', points: 1, options: [{ label: 'A', is_correct: true }, { label: 'B' }] }];
    const made = await call('POST', `/courses/${lc.cid}/activities`, {
      body: { kind: 'exam', title: 'Own time', items, duration_sec: 1800, exam: { timing: 'personal' } },
      headers: lc.staffHeaders,
    });
    const q = await made.json<Question>();
    await playQuestion(lc, q);
    const [a = lc.teacher, b = lc.teacher] = lc.students;
    expect((await call('GET', `/activities/${q.id}`, { headers: await bearer(a) })).status).toBe(200);
    const mine = clock() + 1_800_000;
    advance(60_000);
    for (const [s, my_ends_at] of [
      [a, mine],
      [b, null],
    ] as const) {
      const headers = await bearer(s);
      const list = await call('GET', `/courses/${lc.cid}/activities?kind=exam&opened_since=0`, { headers });
      const opened = await call('GET', `/courses/${lc.cid}?open=true&exams_since=0`, { headers });
      const { exams_today } = await opened.json<{ exams_today: unknown[] }>();
      expect(exams_today).toEqual((await list.json<{ results: unknown[] }>()).results);
      expect(exams_today).toMatchObject([{ id: q.id, status: 'open', my_ends_at }]);
    }
  });
});
