import { d1 } from '../pg';
/** /admin/stats/* (docs/04-admin.md §4.4) and the active-user analytics behind them. */
import { afterEach, describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/lib/ids';
import {
  _resetActivityThrottle,
  activeUserAnalytics,
  countsAsActivity,
  dauSql,
  recordActivity,
  rollingActiveSql,
} from '../../src/services/admin/activity';
import { periodStart, SeriesBuckets, termIndex, termLabel, termStart, zonedMidnight } from '../../src/services/admin/statsTime';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';
import { mockOutbound } from '../helpers/outbound';

let restore: () => void = () => undefined;
afterEach(() => {
  restore();
  _resetActivityThrottle();
});

/** A school with a teacher, two students, a course, one closed run and one closed roll call, all happening `at`. */
async function schoolWithActivity(at = Date.now()) {
  const school = await createSchool();
  const teacher = await createUser({ role: 'teacher', schoolId: school });
  const s1 = await createUser({ schoolId: school });
  const s2 = await createUser({ schoolId: school });
  const cid = await createCourse(teacher);
  await d1
    .prepare(`UPDATE course_members SET created_at = ? WHERE course_id = ?`)
    .bind(at - 1000, cid)
    .run();
  await addMember(cid, s1, 'student');
  await addMember(cid, s2, 'student');
  await d1
    .prepare(`UPDATE course_members SET created_at = ? WHERE course_id = ?`)
    .bind(at - 1000, cid)
    .run();
  const aid = uuidv7();
  const tid = uuidv7();
  await d1.batch([
    d1
      .prepare(
        `INSERT INTO activities (id, course_id, kind, title, status, opened_at, closed_at, flushed_at, status_changed_at, created_by, created_at, updated_at)
       VALUES (?, ?, 'question', 'Q', 'closed', ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(aid, cid, at, at + 60_000, at + 60_000, at, teacher.id, at, at),
    d1
      .prepare(
        `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status, submitted_at) VALUES (?, ?, 1, ?, ?, 'submitted', ?)`,
      )
      .bind(uuidv7(), aid, `u:${s1.id}`, s1.id, at + 30_000),
    d1
      .prepare(
        `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, opened_at, closes_at, closed_at, flushed_at, status_changed_at, created_by, created_at)
       VALUES (?, ?, 'Roll', 'quick', 'closed', 3, 5, ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(tid, cid, at, at + 600_000, at + 600_000, at + 600_000, at, teacher.id, at),
    d1
      .prepare(
        `INSERT INTO attendance_records (attendance_id, user_id, status, checked_in_at, source, updated_at) VALUES (?, ?, 'on_time', ?, 'self', ?)`,
      )
      .bind(tid, s1.id, at + 10_000, at),
    d1
      .prepare(
        `INSERT INTO attendance_records (attendance_id, user_id, status, checked_in_at, source, updated_at) VALUES (?, ?, 'absent', NULL, 'system', ?)`,
      )
      .bind(tid, s2.id, at),
  ]);
  return { school, teacher, s1, s2, cid };
}

const platformAdmin = async () => bearer(await createUser({ role: 'admin' }));

describe('statsTime', () => {
  it('buckets days at Taipei midnight and hours for today', () => {
    const now = Date.UTC(2026, 10, 29, 4, 30); // 12:30 in Taipei
    const days = new SeriesBuckets(7, now);
    expect(days.unit).toBe('day');
    expect(days.labels).toHaveLength(7);
    expect(days.labels.at(-1)).toBe('2026-11-29');
    expect(days.buckets[0]?.start).toBe(zonedMidnight(2026, 11, 23));
    expect(zonedMidnight(2026, 11, 29)).toBe(Date.UTC(2026, 10, 28, 16));
    const hours = new SeriesBuckets(1, now);
    expect(hours.unit).toBe('hour');
    expect(hours.labels).toHaveLength(13);
    expect(periodStart(0, now)).toBeNull();
    expect(periodStart(1, now)).toBe(Date.UTC(2026, 10, 28, 16));
  });

  it('names semesters the Taiwanese way', () => {
    const t = termIndex(Date.UTC(2024, 8, 15)); // September 2024
    expect(termLabel(t)).toEqual({ year: 2024, season: 'autumn', roc_year: 113, semester: 1 });
    expect(termLabel(t + 1)).toEqual({ year: 2025, season: 'spring', roc_year: 113, semester: 2 });
    expect(termIndex(Date.UTC(2025, 0, 10))).toBe(t); // January still belongs to the first semester
    expect(termStart(t + 1)).toBe(zonedMidnight(2025, 2, 1));
  });
});

describe('activity recording', () => {
  it('skips the admin console, background refresh and the live socket', () => {
    expect(countsAsActivity('/api/v1/me')).toBe(true);
    expect(countsAsActivity('/api/v1/admin/users')).toBe(false);
    expect(countsAsActivity('/api/v1/auth/refresh')).toBe(false);
    expect(countsAsActivity('/api/v1/courses/x/live/ws')).toBe(false);
  });

  it('writes one data point per user per 5 minutes with school, user and role', () => {
    const points: AnalyticsEngineDataPoint[] = [];
    const e = testEnv({ UNICOU_ACTIVITY_EVENTS: { writeDataPoint: (p) => points.push(p ?? {}) } });
    const u = { id: 'u1', role: 'student', schoolId: 's1' };
    recordActivity(e, '/api/v1/me', u, 1_000_000);
    recordActivity(e, '/api/v1/me/home', u, 1_000_000 + 60_000);
    recordActivity(e, '/api/v1/me', u, 1_000_000 + 6 * 60_000);
    recordActivity(e, '/api/v1/admin/overview', { ...u, id: 'u2' }, 1_000_000);
    expect(points).toHaveLength(2);
    expect(points[0]).toEqual({ indexes: ['u1'], blobs: ['s1', 'u1', 'student'], doubles: [1] });
  });

  it('authenticated API calls record activity', async () => {
    const points: AnalyticsEngineDataPoint[] = [];
    const u = await createUser();
    await call('GET', '/me', {
      headers: await bearer(u),
      env: testEnv({ UNICOU_ACTIVITY_EVENTS: { writeDataPoint: (p) => points.push(p ?? {}) } }),
    });
    expect(points.map((p) => p.indexes?.[0])).toContain(u.id);
  });
});

describe('active-user analytics (Analytics Engine SQL API)', () => {
  it('is unavailable without CF_ACCOUNT_ID / CF_ANALYTICS_TOKEN', async () => {
    const h = await platformAdmin();
    const res = await call('GET', '/admin/stats/active-users', { headers: h });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ available: false });
  });

  it('builds DAU / MAU / rolling actives from the SQL API and filters by school', async () => {
    const now = Date.UTC(2026, 10, 29, 4);
    const bodies: string[] = [];
    const m = mockOutbound({
      'https://api.cloudflare.com/client/v4/accounts/acct/analytics_engine/sql': ({ init }) => {
        const q = typeof init?.body === 'string' ? init.body : '';
        bodies.push(q);
        if (q.includes('%Y-%m-%d'))
          return Response.json({
            data: [
              { bucket: '2026-11-29', dau: 4 },
              { bucket: '2026-11-28', dau: 2 },
            ],
          });
        if (q.includes('%Y-%m')) return Response.json({ data: [{ month: '2026-11', mau: 9 }] });
        if (q.includes('GROUP BY role'))
          return Response.json({
            data: [
              { role: 'student', active_users: 7 },
              { role: 'teacher', active_users: 2 },
            ],
          });
        return Response.json({ data: [{ active_users: q.includes(`'2026-10-30`) || q.includes(`'2026-10-29`) ? 10 : 6 }] });
      },
    });
    restore = m.restore;
    const school = '0190f0f0-0000-7000-8000-000000000001';
    const e = testEnv({ CF_ACCOUNT_ID: 'acct', CF_ANALYTICS_TOKEN: 'tok' });
    const r = await activeUserAnalytics(e, { schoolId: school, days: 7 }, now);
    expect(r).toMatchObject({ available: true, today_dau: 4, active_7d: 6, active_30d: 10, by_role: { student: 7, teacher: 2 } });
    if (!r.available) throw new Error('unavailable');
    expect(r.dau_series).toHaveLength(7);
    expect(r.mau_series.at(-1)).toEqual({ month: '2026-11', mau: 9 });
    expect(r.stickiness).toBeCloseTo(6 / 30 / 10, 4);
    expect(bodies.every((b) => b.includes(`blob1 = '${school}'`))).toBe(true);
    expect(m.calls[0]?.init?.headers).toMatchObject({ Authorization: 'Bearer tok' });

    // Cached in KV: a second call does not query again.
    const before = m.calls.length;
    await activeUserAnalytics(e, { schoolId: school, days: 7 }, now);
    expect(m.calls.length).toBe(before);
  });

  it('answers unavailable (and caches nothing) when the SQL API fails', async () => {
    const m = mockOutbound({ 'https://api.cloudflare.com/': () => new Response('nope', { status: 500 }) });
    restore = m.restore;
    const e = testEnv({ CF_ACCOUNT_ID: 'acct2', CF_ANALYTICS_TOKEN: 'tok' });
    expect(await activeUserAnalytics(e, { schoolId: null, days: 3 })).toEqual({ available: false });
  });

  it('only ever embeds UUID-shaped school ids and fixed zones in the SQL', () => {
    const b = new SeriesBuckets(7).buckets;
    expect(dauSql(b, "x' OR 1=1 --")).not.toContain('OR 1=1');
    expect(rollingActiveSql(0, 1, null)).toContain("timestamp >= toDateTime('1970-01-01 00:00:00')");
    expect(dauSql(b, null)).toContain("'Asia/Taipei'");
  });
});

describe('GET /admin/stats/*', () => {
  it('needs a global admin; a school admin is pinned to their school', async () => {
    const teacher = await createUser({ role: 'teacher' });
    expect((await call('GET', '/admin/stats/timeseries', { headers: await bearer(teacher) })).status).toBe(403);

    const { school } = await schoolWithActivity();
    const other = await createSchool();
    const sa = await createUser({ role: 'admin', adminScope: 'school', schoolId: school });
    const own = await call('GET', '/admin/stats/timeseries?days=7', { headers: await bearer(sa) });
    expect(own.status).toBe(200);
    expect((await own.json<{ school_id: string }>()).school_id).toBe(school);
    const foreign = await call('GET', `/admin/stats/timeseries?school_id=${other}`, { headers: await bearer(sa) });
    expect(foreign.status).toBe(403);
    expect(await errCode(foreign)).toBe('admin.errForbiddenTarget');
    const homeless = await createUser({ role: 'admin', adminScope: 'school' });
    expect(await errCode(await call('GET', '/admin/stats/engagement', { headers: await bearer(homeless) }))).toBe('admin.errNoSchool');
  });

  it('rejects periods outside the allowed set', async () => {
    const h = await platformAdmin();
    expect((await call('GET', '/admin/stats/timeseries?days=5', { headers: h })).status).toBe(400);
    expect((await call('GET', '/admin/stats/active-users?days=91', { headers: h })).status).toBe(400);
    expect((await call('GET', '/admin/stats/retention?terms=9', { headers: h })).status).toBe(400);
  });

  it('timeseries counts one school per day', async () => {
    const { school } = await schoolWithActivity();
    const res = await call('GET', `/admin/stats/timeseries?days=7&school_id=${school}`, { headers: await platformAdmin() });
    const body = await res.json<{ unit: string; totals: Record<string, number>; series: Record<string, number | string>[] }>();
    expect(body.unit).toBe('day');
    expect(body.series).toHaveLength(7);
    expect(body.totals).toEqual({ new_users: 3, new_courses: 1, activities_run: 1, answers: 1, attendance_sessions: 1, check_ins: 1 });
    expect(body.series.at(-1)?.answers).toBe(1);
  });

  it('engagement reports usage, attendance, response rate and speed', async () => {
    const { school } = await schoolWithActivity();
    const res = await call('GET', `/admin/stats/engagement?days=30&school_id=${school}`, { headers: await platformAdmin() });
    const body = await res.json<Record<string, Record<string, number | null>>>();
    expect(body.courses).toMatchObject({ active: 1, used: 1, with_activity: 1, with_attendance: 1, usage_rate: 1, teachers: 1 });
    expect(body.students).toMatchObject({ participating: 1, answering: 1, checking_in: 1, submitting: 0 });
    expect(body.attendance).toMatchObject({ on_time: 1, absent: 1, marked: 2, present_rate: 0.5, absent_rate: 0.5 });
    expect(body.answering).toMatchObject({ runs: 1, respondents: 1, eligible: 2, response_rate: 0.5, median_seconds: 30 });
  });

  it('retention groups newcomers by their first semester', async () => {
    const { school } = await schoolWithActivity();
    const h = await platformAdmin();
    const res = await call('GET', `/admin/stats/retention?terms=2&role=student&school_id=${school}`, { headers: h });
    const body = await res.json<{ terms: unknown[]; cohorts: { size: number; retained: number[] }[] }>();
    expect(body.terms).toHaveLength(2);
    expect(body.cohorts.at(-1)).toMatchObject({ size: 1, retained: [1] });
    const teachers = await (
      await call('GET', `/admin/stats/retention?terms=1&role=teacher&school_id=${school}`, { headers: h })
    ).json<{
      cohorts: { size: number }[];
    }>();
    expect(teachers.cohorts[0]?.size).toBe(1);
  });
});

describe('what the statistics count', () => {
  type Series = { totals: Record<string, number> };
  type Engagement = {
    courses: { active: number; used: number; teachers: number };
    students: { participating: number };
    attendance: { marked: number };
    answering: { runs: number; sample: number };
    assignments: { submissions: number };
  };
  async function numbers(school: string) {
    const h = await platformAdmin();
    const read = async <T>(path: string) => (await call('GET', `${path}?days=7&school_id=${school}`, { headers: h })).json<T>();
    const series = await read<Series>('/admin/stats/timeseries');
    const e = await read<Engagement>('/admin/stats/engagement');
    const sa = await bearer(await createUser({ role: 'admin', adminScope: 'school', schoolId: school }));
    const o = await (
      await call('GET', '/admin/overview', { headers: sa })
    ).json<{ courses: { active: number }; last_7d: { activities: number; attendance_sessions: number } }>();
    const { new_courses, activities_run, answers, attendance_sessions, check_ins } = series.totals;
    return {
      series: [new_courses, activities_run, answers, attendance_sessions, check_ins],
      engagement: [e.courses.active, e.courses.used, e.students.participating, e.attendance.marked, e.answering.runs, e.answering.sample],
      submissions: e.assignments.submissions,
      overview: [o.courses.active, o.last_7d.activities, o.last_7d.attendance_sessions],
    };
  }
  async function handedIn(cid: string, by: { id: string }) {
    const id = uuidv7();
    const t = Date.now();
    await d1.batch([
      d1
        .prepare(
          `INSERT INTO assignments (id, course_id, title, status, created_by, created_at, updated_at) VALUES (?, ?, 'H', 'published', ?, ?, ?)`,
        )
        .bind(id, cid, by.id, t, t),
      d1.prepare(`INSERT INTO assignment_submissions (assignment_id, user_id, submitted_at) VALUES (?, ?, ?)`).bind(id, by.id, t),
    ]);
    return id;
  }
  const NOTHING = { series: [0, 0, 0, 0, 0], engagement: [0, 0, 0, 0, 0, 0], submissions: 0, overview: [0, 0, 0] };
  const run = (q: string, ...v: unknown[]) =>
    d1
      .prepare(q)
      .bind(...v)
      .run();

  it('counts a course for the school it was imported for, not for its teacher’s', async () => {
    const w = await schoolWithActivity();
    const other = await createSchool();
    const before = await numbers(w.school);
    expect(before).toMatchObject({ series: [1, 1, 1, 1, 1], engagement: [1, 1, 1, 2, 1, 1], overview: [1, 1, 1] });
    await run('UPDATE courses SET school_id = ? WHERE id = ?', other, w.cid);
    expect(await numbers(other)).toEqual(before);
    expect(await numbers(w.school)).toEqual(NOTHING);
  });

  it('never counts a sample course or what happened in it', async () => {
    const w = await schoolWithActivity();
    await handedIn(w.cid, w.s1);
    await run('UPDATE courses SET is_sample = 1 WHERE id = ?', w.cid);
    expect(await numbers(w.school)).toEqual(NOTHING);
  });

  it('does not count what is in a deleted course, activity, roll call or assignment', async () => {
    const w = await schoolWithActivity();
    const hw = await handedIn(w.cid, w.s1);
    const t = Date.now();
    expect((await numbers(w.school)).submissions).toBe(1);
    await run('UPDATE activities SET deleted_at = ? WHERE course_id = ?', t, w.cid);
    await run('UPDATE attendance_sessions SET deleted_at = ? WHERE course_id = ?', t, w.cid);
    await run('UPDATE assignments SET deleted_at = ? WHERE id = ?', t, hw);
    expect(await numbers(w.school)).toEqual({ ...NOTHING, series: [1, 0, 0, 0, 0], engagement: [1, 0, 0, 0, 0, 0], overview: [1, 0, 0] });
    const gone = await schoolWithActivity();
    await handedIn(gone.cid, gone.s1);
    await run('UPDATE courses SET deleted_at = ? WHERE id = ?', t, gone.cid);
    expect(await numbers(gone.school)).toEqual(NOTHING);
  });
});
