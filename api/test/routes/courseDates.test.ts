import { d1 } from '../pg';
/** Courses with dates picked by hand (`range`) or no end (`open`), and the archive of unused ones (SDD §22.71). */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { runCron } from '../../src/jobs';
import { uuidv7 } from '../../src/lib/ids';
import { POLICY } from '../../src/lib/policy';
import { DAY, now, setClock } from '../../src/lib/time';
import { courseDates, currentTerm } from '../../src/services/calendar/feed';
import { archiveInactiveCourses } from '../../src/services/courses/lifecycle';
import { taipeiWeekday } from '../../src/services/courses/meetings';
import { dayStart, REGION_IDS, sameDayIn, selectableTerms } from '../../src/services/courses/terms';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createSchool, createUser } from '../helpers/fixtures';

let restore: (() => void) | null = null;
afterEach(() => {
  restore?.();
  restore = null;
});

type Course = {
  id: string;
  semester: string | null;
  region: string | null;
  date_mode: string;
  starts_at: number | null;
  ends_at: number | null;
  archived_at: number | null;
  rev: number;
};

/** The Taipei date [days] from today. */
const date = (days: number) => new Date(now() + days * DAY + 8 * 3_600_000).toISOString().slice(0, 10);
const midnight = (d: string) => Date.parse(`${d}T00:00:00+08:00`);

async function teacher(schoolId?: string) {
  const t = await createUser({ role: 'teacher', ...(schoolId !== undefined ? { schoolId } : {}) });
  return { t, h: await bearer(t) };
}
type H = Record<string, string>;
const post = (h: H, body: object) => call('POST', '/courses', { body: { title: 'C', ...body }, headers: h });
const make = async (h: H, body: object) => {
  const res = await post(h, body);
  expect(res.status).toBe(201);
  return res.json<Course>();
};
const patch = (h: H, c: { id: string }, body: object) => call('PATCH', `/courses/${c.id}`, { body, headers: h });
const fieldsOf = async (res: Response) => {
  expect(res.status).toBe(400);
  return (await res.json<{ error: { fields: Record<string, string> } }>()).error.fields;
};
const range = (from: number, to: number) => ({ date_mode: 'range', start_date: date(from), end_date: date(to) });
const autoArchive = async (cid: string) =>
  (await d1.prepare(`SELECT auto_archive FROM courses WHERE id = ?`).bind(cid).first<{ auto_archive: number }>())?.auto_archive;
const archivedAt = async (cid: string) =>
  (await d1.prepare(`SELECT archived_at FROM courses WHERE id = ?`).bind(cid).first<{ archived_at: number | null }>())?.archived_at;

describe('dates (unit)', () => {
  it('a date begins at local midnight in the region; the day after an end date respects daylight saving', () => {
    expect(dayStart('tw', '2026-12-31', 1)).toBe(Date.UTC(2026, 11, 31, 16));
    // New York: 8 March 2026 has 23 hours.
    expect(dayStart('us', '2026-03-08', 1) - dayStart('us', '2026-03-08')).toBe(23 * 3_600_000);
    for (const r of REGION_IDS) expect(sameDayIn(r, dayStart(r, '2027-04-01'), 'Asia/Taipei')).toBe(Date.UTC(2027, 2, 31, 16));
  });

  it('the feed repeats a course over its own dates, an open one to the end of the next term', () => {
    const current = currentTerm(Date.UTC(2026, 8, 2)); // 2026-08-01 – 2027-02-01
    const base = { region: 'tw', created_at: Date.UTC(2026, 7, 20, 3) };
    const jp = selectableTerms('jp', Date.UTC(2026, 8, 2)).current;
    expect(courseDates({ ...base, date_mode: 'term', region: 'jp', starts_at: jp.starts_at, ends_at: jp.ends_at }, current).term).toEqual({
      // Midnights in Tokyo, where its classes are.
      start: Date.parse('2026-09-01T00:00:00+09:00'),
      end: Date.parse('2027-04-01T00:00:00+09:00'),
    });
    // A Taiwanese term, and a course that names none, are what they were.
    for (const c of [
      { starts_at: current.start, ends_at: current.end },
      { starts_at: null, ends_at: null },
    ])
      expect(courseDates({ ...base, date_mode: 'term', ...c }, current)).toEqual({
        term: { start: current.start, end: current.end, ...(c.starts_at === null ? { index: current.index } : {}) },
        uid: `-t${current.index}`,
      });
    expect(courseDates({ ...base, date_mode: 'open', starts_at: null, ends_at: null }, current)).toEqual({
      term: { start: midnight('2026-08-20'), end: midnight('2027-08-01') },
      uid: '',
    });
  });
});

describe('POST /courses: date_mode', () => {
  it('range: both dates, the end inclusive, no semester; the list and the detail carry them', async () => {
    const { h } = await teacher();
    const c = await make(h, range(-3, 10));
    const want = {
      date_mode: 'range',
      semester: null,
      region: 'tw',
      starts_at: midnight(date(-3)),
      ends_at: midnight(date(11)),
    };
    expect(c).toMatchObject(want);
    expect(await (await call('GET', `/courses/${c.id}`, { headers: h })).json()).toMatchObject(want);
    const list = await (await call('GET', '/courses', { headers: h })).json<{ results: Course[] }>();
    expect(list.results.find((x) => x.id === c.id)).toMatchObject(want);
    // One day, today, is a range.
    expect(await make(h, range(0, 0))).toMatchObject({ ends_at: midnight(date(1)) });
  });

  it('open: no end, the start optional; the dates are days of the picked region', async () => {
    const { h } = await teacher();
    expect(await make(h, { date_mode: 'open' })).toMatchObject({ date_mode: 'open', semester: null, starts_at: null, ends_at: null });
    const us = await make(h, { date_mode: 'open', region: 'us', start_date: '2026-12-01', end_date: null });
    expect(us).toMatchObject({ region: 'us', starts_at: dayStart('us', '2026-12-01'), ends_at: null });
  });

  it("an older App's body, and `term`, are a term", async () => {
    const { current } = selectableTerms('tw', now());
    const { h } = await teacher();
    for (const body of [{}, { semester: current.code }, { date_mode: 'term' }])
      expect(await make(h, body)).toMatchObject({ date_mode: 'term', semester: current.code, ends_at: current.ends_at });
  });

  it('refuses dates that make no sense', async () => {
    const { h } = await teacher();
    const K = 'courses.validation.';
    const max = POLICY.COURSE_RANGE_MAX_DAYS;
    const cases: [object, Record<string, string>][] = [
      [{ date_mode: 'weekly' }, { date_mode: `${K}dateModeInvalid` }],
      [{ date_mode: 'range' }, { start_date: `${K}dateRequired`, end_date: `${K}dateRequired` }],
      [{ date_mode: 'range', start_date: date(1), end_date: null }, { end_date: `${K}dateRequired` }],
      [{ date_mode: 'range', start_date: '2027-02-30', end_date: '2027-03-01' }, { start_date: `${K}dateInvalid` }],
      [{ date_mode: 'range', start_date: '1/2/2027', end_date: '2027-03-01' }, { start_date: `${K}dateInvalid` }],
      [range(5, 4), { end_date: `${K}dateOrder` }],
      [range(-5, -1), { end_date: `${K}dateEnded` }],
      [range(1, max + 5), { end_date: `${K}dateTooFar` }],
      [range(-max - 5, 5), { start_date: `${K}dateTooFar` }],
      [range(-10, max - 5), { end_date: `${K}dateTooLong` }],
      [{ date_mode: 'open', start_date: '9999-01-01' }, { start_date: `${K}dateTooFar` }],
      [{ date_mode: 'open', end_date: date(5) }, { end_date: `${K}dateNotForMode` }],
      [{ date_mode: 'open', semester: '115-1' }, { semester: `${K}dateNotForMode` }],
      [
        { start_date: date(1), end_date: date(5) },
        { start_date: `${K}dateNotForMode`, end_date: `${K}dateNotForMode` },
      ],
    ];
    for (const [body, fields] of cases) expect(await fieldsOf(await post(h, body))).toEqual(fields);
  });
});

describe('PATCH /courses/{cid}: date_mode', () => {
  it('moves both ways between a term, dates and no end; every move turns the automatic archive back on', async () => {
    const { current, next } = selectableTerms('tw', now());
    const { h } = await teacher();
    const c = await make(h, {});
    const off = () => d1.prepare(`UPDATE courses SET auto_archive = 0 WHERE id = ?`).bind(c.id).run();
    const steps: [object, object][] = [
      [range(0, 30), { date_mode: 'range', semester: null, ends_at: midnight(date(31)) }],
      [range(0, 40), { date_mode: 'range', ends_at: midnight(date(41)) }],
      [{ date_mode: 'open' }, { date_mode: 'open', starts_at: null, ends_at: null }],
      // No term named: the current one.
      [{ date_mode: 'term' }, { date_mode: 'term', semester: current.code, starts_at: current.starts_at, ends_at: current.ends_at }],
      [
        { date_mode: 'open', start_date: date(-2) },
        { date_mode: 'open', starts_at: midnight(date(-2)) },
      ],
      // An older App picks a term.
      [{ semester: next.code }, { date_mode: 'term', semester: next.code }],
    ];
    for (const [i, [body, want]] of steps.entries()) {
      await off();
      const res = await patch(h, c, { rev: i, ...body });
      expect(res.status).toBe(200);
      expect(await res.json()).toMatchObject({ ...want, rev: i + 1 });
      expect(await autoArchive(c.id)).toBe(1);
    }
  });

  it('leaves the dates alone when they come back unchanged, also once they are over', async () => {
    const { t, h } = await teacher();
    const c = await make(h, range(-5, 0));
    // An older App's edit of the title.
    expect(await (await patch(h, c, { rev: 0, title: 'B' })).json()).toMatchObject({ title: 'B', date_mode: 'range', ends_at: c.ends_at });
    const same = range(-5, 0);
    await d1.prepare(`UPDATE courses SET auto_archive = 0 WHERE id = ?`).bind(c.id).run();
    const at = now();
    restore = setClock(() => at + 3 * DAY);
    const h2 = await bearer(t);
    const res = await patch(h2, c, { rev: 1, title: 'C', ...same });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ title: 'C', ends_at: c.ends_at });
    expect(await autoArchive(c.id)).toBe(0);
    // A real change is checked.
    expect(await fieldsOf(await patch(h2, c, { rev: 2, ...same, end_date: date(-1) }))).toEqual({
      end_date: 'courses.validation.dateEnded',
    });
  });

  it('another region needs the dates again; a school-managed course keeps its term', async () => {
    const { h } = await teacher();
    const c = await make(h, range(0, 5));
    expect(await fieldsOf(await patch(h, c, { rev: 0, region: 'jp' }))).toEqual({ date_mode: 'courses.validation.dateModeInvalid' });
    const jp = await patch(h, c, { rev: 0, region: 'jp', ...range(0, 5) });
    expect(await jp.json()).toMatchObject({ region: 'jp', starts_at: dayStart('jp', date(0)) });

    const managed = await make(h, {});
    await d1
      .prepare(`UPDATE courses SET school_id = ?, external_key = 'k' WHERE id = ?`)
      .bind(await createSchool(), managed.id)
      .run();
    expect(await fieldsOf(await patch(h, managed, { rev: 0, date_mode: 'open' }))).toEqual({
      date_mode: 'courses.validation.dateModeManaged',
    });
    // The App keeps the choice off for it (SDD §22.75).
    const detail = async (id: string) => (await call('GET', `/courses/${id}`, { headers: h })).json<Record<string, unknown>>();
    expect((await detail(managed.id)).school_managed).toBe(true);
    expect((await detail(c.id)).school_managed).toBe(false);
  });
});

describe('the quota', () => {
  it('counts courses in no term over the last year, deleted ones too, on create, copy and a move out of a term', async () => {
    const { t, h } = await teacher();
    const fill = (n: number, mode: string, created: number, deleted: number | null) =>
      d1
        .prepare(
          `WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < ?)
           INSERT INTO courses (id, owner_id, title, date_mode, created_at, updated_at, deleted_at)
           SELECT ? || '-' || i, ?, 'filler', ?, ?, ?, ? FROM n`,
        )
        .bind(n, crypto.randomUUID(), t.id, mode, created, created, deleted)
        .run();
    const max = POLICY.COURSES_PER_TERM_MAX;
    await fill(5, 'open', now() - 366 * DAY, 1); // more than a year ago
    await fill(max - 2, 'range', now() - 300 * DAY, 1);
    const term = await make(h, {}); // a term's own count
    const open = await make(h, { date_mode: 'open' });
    await make(h, range(0, 5));
    const over = await post(h, { date_mode: 'open' });
    expect(over.status).toBe(409);
    expect(await over.json()).toMatchObject({ error: { code: 'courses.errTermCourseLimit', max } });
    expect(await errCode(await patch(h, term, { rev: 0, date_mode: 'open' }))).toBe('courses.errTermCourseLimit');
    const copy = await call('POST', `/courses/${term.id}/copy`, {
      body: { title: 'x', date_mode: 'open' },
      headers: { ...h, 'Idempotency-Key': uuidv7() },
    });
    expect(await errCode(copy)).toBe('courses.errTermCourseLimit');
    // One that is counted already may still change its dates; a term has room.
    expect((await patch(h, open, { rev: 0, ...range(0, 9) })).status).toBe(200);
    await make(h, {});
  });
});

describe('POST /courses/{cid}/copy: date_mode', () => {
  it('takes the picked dates; without any the copy is in the current term, whatever the source had', async () => {
    const { h } = await teacher();
    const src = await make(h, range(-3, 3));
    const copy = async (body: object, key = uuidv7()) =>
      call('POST', `/courses/${src.id}/copy`, { body: { title: 'Copy', ...body }, headers: { ...h, 'Idempotency-Key': key } });
    const { current } = selectableTerms('tw', now());
    expect(await (await copy({})).json()).toMatchObject({ course: { date_mode: 'term', semester: current.code } });
    const key = uuidv7();
    const made = await copy(range(1, 60), key);
    expect(made.status).toBe(201);
    expect(await made.json()).toMatchObject({ course: { date_mode: 'range', semester: null, ends_at: midnight(date(61)) } });
    // The dates are part of the request the key stands for.
    expect((await copy(range(1, 60), key)).status).toBe(200);
    expect(await errCode(await copy(range(1, 61), key))).toBe('common.errIdempotencyMismatch');
    expect(await fieldsOf(await copy(range(-9, -5)))).toEqual({ end_date: 'courses.validation.dateEnded' });
  });
});

describe('timetables', () => {
  it("today's classes hold a course between its dates only; the feed repeats it only there", async () => {
    const { h } = await teacher();
    const wd = taipeiWeekday(now());
    const seen: Record<string, Course> = {};
    for (const [name, body] of Object.entries({
      running: range(-7, 7),
      later: range(1, 30),
      open: { date_mode: 'open' },
      openLater: { date_mode: 'open', start_date: date(3) },
    })) {
      const c = await make(h, { title: name, ...body });
      seen[name] = c;
      const meetings = [{ weekday: wd, period_from: 0, period_to: 1 }];
      expect((await call('PUT', `/courses/${c.id}/meetings`, { body: { meetings }, headers: h })).status).toBe(200);
    }
    const today = async () =>
      (await (await call('GET', '/me/home', { headers: h })).json<{ today: { course_title: string }[] }>()).today
        .map((x) => x.course_title)
        .sort();
    expect(await today()).toEqual(['open', 'running']);

    const { url } = await (await call('POST', '/me/calendar-feed', { headers: h, body: {} })).json<{ url: string }>();
    const ics = async () => (await call('GET', new URL(url).pathname.replace('/api/v1', ''), { browser: false })).text();
    const events = (body: string) =>
      Object.fromEntries(
        body
          .split('BEGIN:VEVENT')
          .slice(1)
          .map((e) => [
            /SUMMARY:(.*)\r/.exec(e)?.[1] ?? '',
            { from: /DTSTART[^:]*:(\d{8})/.exec(e)?.[1], until: /UNTIL=(\w+)/.exec(e)?.[1] },
          ]),
      );
    const compact = (d: string) => d.replaceAll('-', '');
    expect(events(await ics())).toEqual({
      running: { from: compact(date(-7)), until: `${compact(date(7))}T155959Z` },
      open: {
        from: compact(date(0)),
        until: new Date(currentTerm(currentTerm(now()).end).end - 1000).toISOString().replace(/[-:]|\.\d+/g, ''),
      },
    });

    // Three days without that weekday hold no class at all, not one on the day after.
    const running = seen.running;
    if (running === undefined) throw new Error('no course');
    expect((await patch(h, running, { rev: running.rev, ...range(-3, 0) })).status).toBe(200);
    const other = [{ weekday: (wd + 1) % 7, period_from: 0, period_to: 1 }];
    expect((await call('PUT', `/courses/${running.id}/meetings`, { body: { meetings: other }, headers: h })).status).toBe(200);
    expect(Object.keys(events(await ics()))).toEqual(['open']);
  });
});

describe('the daily run', () => {
  const YEAR = POLICY.COURSE_IDLE_DAYS * DAY;
  const daily = () => runCron('0 19 * * *', env);
  /** An open course made [ago] ms ago and untouched since. */
  async function old(h: H, title: string, ago = YEAR + DAY, body: object = { date_mode: 'open' }) {
    const c = await make(h, { title, ...body });
    await d1
      .prepare(`UPDATE courses SET created_at = ?, updated_at = ? WHERE id = ?`)
      .bind(now() - ago, now() - ago, c.id)
      .run();
    await d1
      .prepare(`UPDATE course_members SET created_at = ? WHERE course_id = ?`)
      .bind(now() - ago, c.id)
      .run();
    return c;
  }
  const reason = (cid: string) =>
    d1.prepare(`SELECT actor_id, details_json FROM audit_events WHERE target_id = ? AND action = 'course.archive'`).bind(cid).all();

  it('archives a range once its last day is over', async () => {
    const { h } = await teacher();
    const c = await make(h, range(-5, 0));
    await daily();
    expect(await archivedAt(c.id)).toBeNull();
    await d1
      .prepare(`UPDATE courses SET term_ends_at = ? WHERE id = ?`)
      .bind(now() - 1, c.id)
      .run();
    await daily();
    expect(await archivedAt(c.id)).not.toBeNull();
    expect((await reason(c.id)).results).toEqual([{ actor_id: null, details_json: '{"reason":"term_ended"}' }]);
  });

  it('archives an open course nobody used for a year, cancels its scheduled sheets; other modes and newer ones stay', async () => {
    const { t, h } = await teacher();
    const idle = await old(h, 'idle');
    const recent = await old(h, 'recent', YEAR - DAY);
    const term = await old(h, 'term', YEAR + DAY, {});
    const dated = await old(h, 'range', YEAR + DAY, range(0, 9));
    const later = await old(h, 'starts later', YEAR + DAY, { date_mode: 'open', start_date: date(3) });
    const long = now() - 2 * YEAR;
    const sheet = uuidv7();
    await d1
      .prepare(
        `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, status_changed_at, created_by, created_at)
         VALUES (?, ?, 'x', 'quick', 'scheduled', 5, 5, ?, ?, ?)`,
      )
      .bind(sheet, idle.id, long, t.id, long)
      .run();
    expect(await daily()).toContainEqual({ name: 'inactive-archive', ran: true });
    expect(await archivedAt(idle.id)).not.toBeNull();
    expect((await reason(idle.id)).results).toEqual([{ actor_id: null, details_json: '{"reason":"inactive"}' }]);
    expect(await d1.prepare(`SELECT status FROM attendance_sessions WHERE id = ?`).bind(sheet).first()).toEqual({ status: 'cancelled' });
    for (const c of [recent, term, dated, later]) expect(await archivedAt(c.id)).toBeNull();
  });

  it('any use within the year keeps it', async () => {
    const { t, h } = await teacher();
    const at = now() - 30 * DAY;
    const long = now() - 2 * YEAR;
    const s = await createUser();
    const used: Record<string, (cid: string) => Promise<unknown>> = {
      activity: (cid) =>
        d1
          .prepare(
            `INSERT INTO activities (id, course_id, kind, title, status, status_changed_at, created_by, created_at, updated_at)
             VALUES (?, ?, 'question', 'x', 'ready', ?, ?, ?, ?)`,
          )
          .bind(uuidv7(), cid, at, t.id, long, long)
          .run(),
      attendance: (cid) =>
        d1
          .prepare(
            `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, status_changed_at, created_by, created_at)
             VALUES (?, ?, 'x', 'quick', 'cancelled', 5, 5, ?, ?, ?)`,
          )
          .bind(uuidv7(), cid, at, t.id, long)
          .run(),
      announcement: (cid) =>
        d1
          .prepare(`INSERT INTO announcements (id, course_id, title, author_id, published_at, updated_at) VALUES (?, ?, 'x', ?, ?, ?)`)
          .bind(uuidv7(), cid, t.id, long, at)
          .run(),
      'assignment due': (cid) =>
        d1
          .prepare(
            `INSERT INTO assignments (id, course_id, title, due_at, created_by, created_at, updated_at) VALUES (?, ?, 'x', ?, ?, ?, ?)`,
          )
          .bind(uuidv7(), cid, at, t.id, long, long)
          .run(),
      'hand-in': async (cid) => {
        const [hw, file] = [uuidv7(), uuidv7()];
        await d1
          .prepare(`INSERT INTO assignments (id, course_id, title, created_by, created_at, updated_at) VALUES (?, ?, 'x', ?, ?, ?)`)
          .bind(hw, cid, t.id, long, long)
          .run();
        await d1
          .prepare(
            `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, created_at)
             VALUES (?, ?, ?, 'assignment_submission', ?, 'text/plain', 1, ?)`,
          )
          .bind(file, s.id, cid, file, at)
          .run();
        await d1
          .prepare(`INSERT INTO assignment_submissions (assignment_id, user_id, file_id, submitted_at) VALUES (?, ?, ?, ?)`)
          .bind(hw, s.id, file, at)
          .run();
      },
      reply: async (cid) => {
        const topic = uuidv7();
        await d1
          .prepare(`INSERT INTO discussion_topics (id, course_id, title, author_id, created_at, updated_at) VALUES (?, ?, 'x', ?, ?, ?)`)
          .bind(topic, cid, t.id, long, long)
          .run();
        await d1
          .prepare(`INSERT INTO discussion_replies (id, topic_id, author_id, body, created_at) VALUES (?, ?, ?, 'x', ?)`)
          .bind(uuidv7(), topic, s.id, at)
          .run();
      },
      message: (cid) =>
        d1
          .prepare(`INSERT INTO course_messages (id, course_id, student_id, sender_id, body, created_at) VALUES (?, ?, ?, ?, 'x', ?)`)
          .bind(uuidv7(), cid, s.id, s.id, at)
          .run(),
      member: (cid) => addMember(cid, s, 'student', 1),
    };
    const made: [string, string][] = [];
    for (const [name, use] of Object.entries(used)) {
      const c = await old(h, name);
      await use(c.id);
      made.push([name, c.id]);
    }
    await archiveInactiveCourses(env, now());
    for (const [name, id] of made) expect([name, await archivedAt(id)]).toEqual([name, null]);
    // The same courses a year on: nothing keeps them any more.
    expect(await archiveInactiveCourses(env, now() + YEAR)).toBeGreaterThanOrEqual(made.length);
    for (const [name, id] of made) expect([name, typeof (await archivedAt(id))]).toEqual([name, 'number']);
  });

  it('taking it out of the archive starts the year again, and it can be archived again after it', async () => {
    const { h } = await teacher();
    const c = await old(h, 'back');
    await archiveInactiveCourses(env, now());
    expect(await archivedAt(c.id)).not.toBeNull();
    expect((await call('POST', `/courses/${c.id}/unarchive`, { headers: h })).status).toBe(200);
    expect(await autoArchive(c.id)).toBe(1);
    await archiveInactiveCourses(env, now() + YEAR - DAY);
    expect(await archivedAt(c.id)).toBeNull();
    await archiveInactiveCourses(env, now() + YEAR + DAY);
    expect(await archivedAt(c.id)).not.toBeNull();
  });

  it('lists the archive by term first, courses of no term together at the end', async () => {
    const { h } = await teacher();
    const dated = await make(h, { title: 'range', ...range(-1, 5) });
    const open = await make(h, { title: 'open', date_mode: 'open' });
    const term = await make(h, { title: 'term' });
    for (const c of [term, open, dated]) expect((await call('POST', `/courses/${c.id}/archive`, { headers: h })).status).toBe(200);
    const list = await (await call('GET', '/courses?archived=true', { headers: h })).json<{ results: Course[] }>();
    expect(list.results.map((c) => c.id)).toEqual([term.id, dated.id, open.id]);
  });
});
