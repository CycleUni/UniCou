/** Exam countdown, the review plan around the timetable, and the reminder on a study day (SDD §22.52.3). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { studyRemindersJob } from '../../src/jobs/studyReminders';
import { now } from '../../src/lib/time';
import { planSessions } from '../../src/services/learning/plan';
import { pushContent, type DeliverMessage } from '../../src/services/notify/push';
import { call, fakeQueue, testEnv } from '../helpers/app';
import { bearer, type TestUser } from '../helpers/fixtures';
import { liveCourse } from '../helpers/live';

const HOUR = 3_600_000;
const DAY = 24 * HOUR;
/** 2027-01-04 (a Monday) 00:00 in Taipei. */
const MONDAY = Date.UTC(2027, 0, 4) - 8 * HOUR;
const taipei = (ms: number) => new Date(ms + 8 * HOUR);

describe('planSessions', () => {
  const exam = { id: 'e', kind: 'exam' as const, title: '期中', at: MONDAY + 20 * DAY + 10 * HOUR };

  it('spreads sessions over the two weeks before an exam at the chosen hour', () => {
    const s = planSessions([exam], [], 19, MONDAY);
    expect(s.map((x) => 20 - Math.floor((x.start_at - MONDAY) / DAY))).toEqual([14, 10, 7, 5, 3, 2, 1]);
    expect(new Set(s.map((x) => taipei(x.start_at).getUTCHours()))).toEqual(new Set([19]));
  });

  it('never lands on a class: later that day, else earlier, else not that day', () => {
    // Every day: class 19:00–20:30, so the first free hour after 19 is 21.
    const evening = Array.from({ length: 7 }, (_, weekday) => ({ weekday, start_time: '19:00', end_time: '20:30' }));
    for (const x of planSessions([exam], evening, 19, MONDAY)) expect(taipei(x.start_at).getUTCHours()).toBe(21);
    const late = evening.map((c) => ({ ...c, end_time: '23:00' }));
    for (const x of planSessions([exam], late, 19, MONDAY)) expect(taipei(x.start_at).getUTCHours()).toBe(18);
    const allDay = evening.map((c) => ({ ...c, start_time: '00:00', end_time: '23:59' }));
    expect(planSessions([exam], allDay, 19, MONDAY)).toEqual([]);
  });

  it('keeps one session a day, gives deadlines the last two days, and plans nothing in the past', () => {
    const hw = { id: 'h', kind: 'assignment' as const, title: '作業', at: MONDAY + 5 * DAY + 23 * HOUR };
    const s = planSessions([exam, hw], [], 19, MONDAY);
    expect(new Set(s.map((x) => Math.floor((x.start_at - MONDAY) / DAY))).size).toBe(s.length);
    expect(s.filter((x) => x.event_id === 'h')).toHaveLength(2);
    expect(s.every((x) => x.start_at >= MONDAY && x.end_at <= (x.event_id === 'h' ? hw.at : exam.at))).toBe(true);
  });
});

interface Plan {
  events: { id: string; kind: string; title: string; days_left: number }[];
  sessions: { start_at: number; event_id: string }[];
}
const plan = async (s: TestUser) => (await call('GET', '/me/study-plan', { headers: await bearer(s) })).json<Plan>();
const add = async (s: TestUser, title: string, exam_at: number) =>
  call('POST', '/me/study-exams', { body: { title, exam_at }, headers: await bearer(s) });

describe('study plan', () => {
  it('counts down to own exam dates and published deadlines, and never to a draft or a scheduled exam', async () => {
    const lc = await liveCourse(2);
    const [s, other] = lc.students as [TestUser, TestUser];
    const created = await add(s, '普物期中', now() + 10 * DAY);
    expect(created.status).toBe(201);
    const { id } = await created.json<{ id: string }>();
    const hw = (title: string, status: string) =>
      env.UNICOU_DB.prepare(
        `INSERT INTO assignments (id, course_id, title, due_at, status, created_by, created_at, updated_at) VALUES (?, ?, ?, ?, ?, ?, 1, 1)`,
      )
        .bind(crypto.randomUUID(), lc.cid, title, now() + 3 * DAY, status, lc.teacher.id)
        .run();
    await hw('作業一', 'published');
    await hw('SECRET-DRAFT', 'draft');
    const scheduled = await call('POST', `/courses/${lc.cid}/activities`, {
      body: {
        kind: 'exam',
        title: 'SECRET-EXAM',
        items: [{ type: 'single', prompt: 'p', points: 1, options: [{ label: 'a', is_correct: true }, { label: 'b' }] }],
      },
      headers: lc.staffHeaders,
    });
    await env.UNICOU_DB.prepare(`UPDATE activities SET status = 'scheduled', scheduled_open_at = ? WHERE id = ?`)
      .bind(now() + 5 * DAY, (await scheduled.json<{ id: string }>()).id)
      .run();

    const mine = await plan(s);
    expect(mine.events.map((e) => [e.kind, e.title, e.days_left])).toEqual([
      ['assignment', '作業一', 3],
      ['exam', '普物期中', 10],
    ]);
    expect(mine.sessions.length).toBeGreaterThan(0);
    expect(JSON.stringify(mine)).not.toContain('SECRET');
    // Somebody else sees the class deadline, not this student's own date.
    expect((await plan(other)).events.map((e) => e.title)).toEqual(['作業一']);
    expect((await call('DELETE', `/me/study-exams/${id}`, { headers: await bearer(other) })).status).toBe(404);

    const ics = await call('GET', '/me/study-plan.ics', { headers: await bearer(s) });
    expect(ics.headers.get('content-type')).toContain('text/calendar');
    const text = await ics.text();
    expect(text).toContain('SUMMARY:複習：普物期中');
    expect(text).toContain('DTEND:');

    expect((await call('DELETE', `/me/study-exams/${id}`, { headers: await bearer(s) })).status).toBe(204);
    expect((await plan(s)).events.map((e) => e.title)).toEqual(['作業一']);
  });

  it('reminds on a study day with the countdown, only while the reminder is on', async () => {
    const lc = await liveCourse(1);
    const [s] = lc.students as [TestUser];
    await env.UNICOU_DB.prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'ios', 1, 1)`)
      .bind(crypto.randomUUID(), s.id)
      .run();
    // Seven days out is a study day.
    await add(s, '普物期中', now() + 7 * DAY);
    const hour = taipei(now()).getUTCHours();
    const run = async () => {
      const q = fakeQueue();
      await studyRemindersJob(testEnv({ FCM_SERVICE_ACCOUNT: '{}', UNICOU_PUSH_QUEUE: q.queue }));
      return q.sent as DeliverMessage[];
    };
    const set = async (enabled: boolean) => call('PUT', '/me/study-reminder', { body: { enabled, hour }, headers: await bearer(s) });
    await set(false);
    expect(await run()).toEqual([]);
    await set(true);
    const sent = await run();
    expect(sent).toHaveLength(1);
    expect(pushContent(sent[0] as DeliverMessage).body).toContain('「普物期中」還有 7 天');
  });
});
