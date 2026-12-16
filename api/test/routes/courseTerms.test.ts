/** Course terms by region, the per-term course quota and the automatic archive of ended terms (SDD §22.62). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { runCron } from '../../src/jobs';
import { POLICY } from '../../src/lib/policy';
import { now } from '../../src/lib/time';
import { taipeiWeekday } from '../../src/services/courses/meetings';
import { isTermCode, onTimetable, REGION_IDS, selectableTerms, termOf, type RegionId } from '../../src/services/courses/terms';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createSchool, createUser } from '../helpers/fixtures';

/** Local midnight in Taipei (UTC+8) on y-m-d. */
const taipei = (y: number, m: number, d: number, h = 0, min = 0) => Date.UTC(y, m - 1, d, h - 8, min);
const codes = (region: RegionId, at: number) => {
  const { current, next } = selectableTerms(region, at);
  return [current.code, next.code];
};

type Course = {
  id: string;
  semester: string | null;
  region: string | null;
  starts_at: number | null;
  ends_at: number | null;
  archived_at: number | null;
  rev: number;
};

describe('term calendars (unit)', () => {
  it('Taiwan: "115-1" from 1 August, "115-2" from 1 February, at Taipei midnight', () => {
    expect(codes('tw', taipei(2026, 12, 15, 12))).toEqual(['115-1', '115-2']);
    expect(codes('tw', taipei(2027, 1, 31, 23, 59))).toEqual(['115-1', '115-2']);
    expect(codes('tw', taipei(2027, 2, 1))).toEqual(['115-2', '116-1']);
    expect(codes('tw', taipei(2027, 8, 1))).toEqual(['116-1', '116-2']);
    expect(selectableTerms('tw', taipei(2026, 12, 15)).current).toMatchObject({
      starts_at: taipei(2026, 8, 1),
      ends_at: taipei(2027, 2, 1),
    });
  });

  it('each region writes its terms its own way', () => {
    const dec = taipei(2026, 12, 15, 12);
    expect(codes('hk', dec)).toEqual(['2026-27 S1', '2026-27 S2']);
    expect(codes('cn', dec)).toEqual(['2026-2027-1', '2026-2027-2']);
    expect(codes('jp', dec)).toEqual(['2026-2', '2027-1']);
    expect(codes('kr', dec)).toEqual(['2026-2', '2027-1']);
    expect(codes('us', dec)).toEqual(['Fall 2026', 'Spring 2027']);
    expect(codes('au', dec)).toEqual(['2026 S2', '2027 S1']);
    expect(codes('uk', dec)).toEqual(['Autumn 2026', 'Spring 2027']);
    // The UK has three terms: Spring is followed by Summer of the same academic year, then the next Autumn.
    expect(codes('uk', Date.UTC(2027, 2, 15))).toEqual(['Spring 2027', 'Summer 2027']);
    expect(codes('uk', Date.UTC(2027, 5, 15))).toEqual(['Summer 2027', 'Autumn 2027']);
    expect(codes('jp', Date.UTC(2027, 4, 1))).toEqual(['2027-1', '2027-2']);
  });

  it('a term begins at local midnight in its region, daylight saving included, and ends where the next begins', () => {
    // New York in August is UTC-4; Sydney in January is UTC+11.
    expect(termOf('us', 'Fall 2026')).toMatchObject({ starts_at: Date.UTC(2026, 7, 1, 4), ends_at: Date.UTC(2027, 0, 1, 5) });
    expect(termOf('au', '2027 S1')).toMatchObject({ starts_at: Date.UTC(2026, 11, 31, 13), ends_at: Date.UTC(2027, 5, 30, 14) });
    for (const r of REGION_IDS) {
      const { current, next } = selectableTerms(r, now());
      expect(current.ends_at).toBe(next.starts_at);
      expect(current.starts_at).toBeLessThanOrEqual(now());
      expect(current.ends_at).toBeGreaterThan(now());
      expect(termOf(r, current.code)).toEqual(current);
      expect(isTermCode(r, current.code)).toBe(true);
    }
  });

  it('reads a school\'s "1151" in Taiwan, but a teacher writes "115-1"; other strings name no term', () => {
    expect(termOf('tw', '1151')).toMatchObject({ code: '1151', starts_at: taipei(2026, 8, 1) });
    expect(isTermCode('tw', '1151')).toBe(false);
    for (const x of [null, '', '115-3', '115', 'Fall 2026', '11512']) expect(termOf('tw', x)).toBeNull();
    expect(termOf('us', 'Winter 2026')).toBeNull();
    expect(termOf('hk', '2026-28 S1')).toBeNull();
    expect(termOf('cn', '2026-2028-1')).toBeNull();
  });

  it('a course is on a timetable only inside its term, checked as it is read', () => {
    const term = { starts_at: taipei(2027, 2, 1), ends_at: taipei(2027, 8, 1) };
    expect(onTimetable(term, taipei(2027, 1, 31, 23, 59))).toBe(false);
    expect(onTimetable(term, taipei(2027, 2, 1))).toBe(true);
    expect(onTimetable(term, taipei(2027, 7, 31, 23, 59))).toBe(true);
    expect(onTimetable(term, taipei(2027, 8, 1))).toBe(false);
    expect(onTimetable({ starts_at: null, ends_at: null }, 0)).toBe(true);
  });
});

async function teacher(schoolId?: string) {
  const t = await createUser({ role: 'teacher', ...(schoolId !== undefined ? { schoolId } : {}) });
  return { t, h: await bearer(t) };
}

describe('GET /courses/terms', () => {
  it("gives the teacher's region (their pick, else their school's, else Taiwan) and every region's two terms", async () => {
    const school = await createSchool();
    await env.UNICOU_DB.prepare(`UPDATE schools SET term_region = 'jp' WHERE id = ?`).bind(school).run();
    const { h } = await teacher(school);
    const res = await (await call('GET', '/courses/terms', { headers: h })).json<{ region: string; regions: { id: string }[] }>();
    expect(res.region).toBe('jp');
    expect(res.regions.map((r) => r.id)).toEqual([...REGION_IDS]);
    expect(res.regions[0]).toEqual({ id: 'tw', ...selectableTerms('tw', now()) });
    const { h: plain } = await teacher();
    expect((await (await call('GET', '/courses/terms', { headers: plain })).json<{ region: string }>()).region).toBe('tw');
  });
});

describe('POST /courses: the region and the term', () => {
  it('defaults to the current term, may pick the next, and stores the term with its bounds', async () => {
    const { current, next } = selectableTerms('tw', now());
    const { h } = await teacher();
    const a = await call('POST', '/courses', { body: { title: 'A' }, headers: h });
    expect(a.status).toBe(201);
    expect(await a.json()).toMatchObject({ semester: current.code, region: 'tw', starts_at: current.starts_at, ends_at: current.ends_at });
    const b = await (await call('POST', '/courses', { body: { title: 'B', semester: next.code }, headers: h })).json<Course>();
    expect(b).toMatchObject({ semester: next.code, starts_at: next.starts_at });
    expect(b.starts_at ?? 0).toBeGreaterThan(now());
    const list = await (await call('GET', '/courses', { headers: h })).json<{ results: Course[] }>();
    expect(list.results.find((c) => c.id === b.id)).toMatchObject({ semester: next.code, region: 'tw', starts_at: next.starts_at });
  });

  it("another region's terms, remembered for the teacher's next course", async () => {
    const us = selectableTerms('us', now());
    const { t, h } = await teacher();
    const c = await (await call('POST', '/courses', { body: { title: 'US', region: 'us' }, headers: h })).json<Course>();
    expect(c).toMatchObject({ region: 'us', semester: us.current.code, starts_at: us.current.starts_at });
    const row = await env.UNICOU_DB.prepare(`SELECT term_region FROM users WHERE id = ?`).bind(t.id).first();
    expect(row).toEqual({ term_region: 'us' });
    const d = await (await call('POST', '/courses', { body: { title: 'again', semester: us.next.code }, headers: h })).json<Course>();
    expect(d).toMatchObject({ region: 'us', semester: us.next.code });
    // A Taiwanese term in the US calendar is not a term there.
    const bad = await call('POST', '/courses', { body: { title: 'x', semester: selectableTerms('tw', now()).current.code }, headers: h });
    expect(await bad.json()).toMatchObject({ error: { fields: { semester: 'courses.validation.semesterInvalid' } } });
    const region = await call('POST', '/courses', { body: { title: 'x', region: 'mars' }, headers: h });
    expect(await region.json()).toMatchObject({ error: { fields: { region: 'courses.validation.regionInvalid' } } });
  });

  it('refuses other terms and other shapes', async () => {
    const { current } = selectableTerms('tw', now());
    const roc = Number(current.code.split('-')[0]);
    const { h } = await teacher();
    for (const semester of [`${roc - 1}-2`, `${roc + 1}-2`]) {
      const res = await call('POST', '/courses', { body: { title: 'x', semester }, headers: h });
      expect(res.status).toBe(400);
      expect(await res.json()).toMatchObject({ error: { fields: { semester: 'courses.validation.semesterNotSelectable' } } });
    }
    for (const semester of ['115-3', 'Fall 2026', '1151']) {
      const res = await call('POST', '/courses', { body: { title: 'x', semester }, headers: h });
      expect(await res.json()).toMatchObject({ error: { fields: { semester: 'courses.validation.semesterInvalid' } } });
    }
  });
});

describe('PATCH /courses/{cid}: the term', () => {
  it('moves a course to the next term or another region; another term is refused; its own term may come back unchanged', async () => {
    const { next } = selectableTerms('tw', now());
    const { h } = await teacher();
    const c = await (await call('POST', '/courses', { body: { title: 'A' }, headers: h })).json<Course>();
    const moved = await call('PATCH', `/courses/${c.id}`, { body: { rev: 0, semester: next.code }, headers: h });
    expect(await moved.json()).toMatchObject({ semester: next.code, starts_at: next.starts_at, rev: 1 });
    const bad = await call('PATCH', `/courses/${c.id}`, { body: { rev: 1, semester: '100-1' }, headers: h });
    expect(await bad.json()).toMatchObject({ error: { fields: { semester: 'courses.validation.semesterNotSelectable' } } });
    // Another region needs one of its own terms.
    const kr = selectableTerms('kr', now());
    expect(await (await call('PATCH', `/courses/${c.id}`, { body: { rev: 1, region: 'kr' }, headers: h })).json()).toMatchObject({
      error: { fields: { semester: 'courses.validation.semesterInvalid' } },
    });
    const korea = await call('PATCH', `/courses/${c.id}`, { body: { rev: 1, region: 'kr', semester: kr.current.code }, headers: h });
    expect(await korea.json()).toMatchObject({ region: 'kr', semester: kr.current.code, ends_at: kr.current.ends_at, rev: 2 });

    // A course still in an earlier term (or a school's term string) keeps it when saved as it is.
    await env.UNICOU_DB.prepare(`UPDATE courses SET semester = '1131', term_region = 'tw' WHERE id = ?`).bind(c.id).run();
    const same = await call('PATCH', `/courses/${c.id}`, { body: { rev: 2, semester: '1131', title: 'B' }, headers: h });
    expect(same.status).toBe(200);
    expect(await same.json()).toMatchObject({ semester: '1131', title: 'B' });
  });
});

describe('per-term course quota', () => {
  it(`stops at COURSES_PER_TERM_MAX (${POLICY.COURSES_PER_TERM_MAX}) a term, deleted ones counted, school ones not`, async () => {
    const { current, next } = selectableTerms('tw', now());
    const { t, h } = await teacher();
    const fill = (n: number, extra: string) =>
      env.UNICOU_DB.prepare(
        `WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < ?)
         INSERT INTO courses (id, owner_id, title, semester, term_region, created_at, updated_at, deleted_at, school_id, external_key)
         SELECT ? || '-' || i, ?, 'filler', ?, 'tw', 0, 0, ${extra} FROM n`,
      )
        .bind(n, crypto.randomUUID(), t.id, current.code)
        .run();
    await fill(POLICY.COURSES_PER_TERM_MAX - 2, 'NULL, NULL, NULL');
    await fill(1, '1, NULL, NULL'); // deleted: still counted
    const last = await call('POST', '/courses', { body: { title: 'last' }, headers: h });
    expect(last.status).toBe(201);
    const over = await call('POST', '/courses', { body: { title: 'over' }, headers: h });
    expect(over.status).toBe(409);
    expect(await over.json()).toMatchObject({ error: { code: 'courses.errTermCourseLimit', max: POLICY.COURSES_PER_TERM_MAX } });
    // The next term has its own count, and moving a course into a full term is refused too.
    const other = await (await call('POST', '/courses', { body: { title: 'n', semester: next.code }, headers: h })).json<Course>();
    expect(await errCode(await call('PATCH', `/courses/${other.id}`, { body: { rev: 0, semester: current.code }, headers: h }))).toBe(
      'courses.errTermCourseLimit',
    );
  });
});

describe('a course of the next term is on no timetable yet', () => {
  it("is left out of today's classes and a friend's week, but stays in the course list", async () => {
    const { next } = selectableTerms('tw', now());
    const { h } = await teacher();
    const c = await (await call('POST', '/courses', { body: { title: 'Later', semester: next.code }, headers: h })).json<Course>();
    const wd = taipeiWeekday(now());
    expect(
      (await call('PUT', `/courses/${c.id}/meetings`, { body: { meetings: [{ weekday: wd, period_from: 0, period_to: 1 }] }, headers: h }))
        .status,
    ).toBe(200);
    const s = await createUser();
    await addMember(c.id, s, 'student', 1);
    const sh = await bearer(s);
    const home = await (await call('GET', '/me/home', { headers: sh })).json<{ today: { course_id: string }[] }>();
    expect(home.today.filter((x) => x.course_id === c.id)).toEqual([]);
    const mine = await (await call('GET', '/courses', { headers: sh })).json<{ results: Course[] }>();
    expect(mine.results.map((x) => x.id)).toContain(c.id);
  });
});

describe('the daily run archives the courses whose term has ended', () => {
  const endTerm = (cid: string, at: number) =>
    env.UNICOU_DB.prepare(`UPDATE courses SET term_starts_at = ?, term_ends_at = ? WHERE id = ?`)
      .bind(at - 86_400_000, at, cid)
      .run();
  const daily = () => runCron('0 19 * * *', env);
  const row = (cid: string) =>
    env.UNICOU_DB.prepare(`SELECT archived_at, auto_archive, rev FROM courses WHERE id = ?`)
      .bind(cid)
      .first<{ archived_at: number | null; auto_archive: number; rev: number }>();

  it('archives them all in the daily 03:00 run, newest term first in the archive, audited with no actor; read-only', async () => {
    const { h } = await teacher();
    const a = await (await call('POST', '/courses', { body: { title: 'Old' }, headers: h })).json<Course>();
    const b = await (await call('POST', '/courses', { body: { title: 'Older' }, headers: h })).json<Course>();
    const keep = await (await call('POST', '/courses', { body: { title: 'Now' }, headers: h })).json<Course>();
    await endTerm(a.id, now() - 1000);
    await endTerm(b.id, now() - 200 * 86_400_000);
    // Nothing is written until the run: opening the course leaves it as it is.
    expect((await call('GET', `/courses/${a.id}`, { headers: h })).status).toBe(200);
    expect((await row(a.id))?.archived_at).toBeNull();

    expect(await daily()).toContainEqual({ name: 'term-archive', ran: true });
    expect((await row(a.id))?.archived_at).not.toBeNull();
    expect((await row(b.id))?.archived_at).not.toBeNull();
    expect((await row(keep.id))?.archived_at).toBeNull();
    const archived = await (await call('GET', '/courses?archived=true', { headers: h })).json<{ results: Course[] }>();
    expect(archived.results.map((c) => c.id)).toEqual([a.id, b.id]);
    const audit = await env.UNICOU_DB.prepare(
      `SELECT actor_id, details_json FROM audit_events WHERE target_id = ? AND action = 'course.archive'`,
    )
      .bind(a.id)
      .all();
    expect(audit.results).toEqual([{ actor_id: null, details_json: '{"reason":"term_ended"}' }]);
    expect(await errCode(await call('POST', `/courses/${a.id}/announcements`, { body: { title: 'x', body: 'y' }, headers: h }))).toBe(
      'courses.errArchived',
    );
    // A second run finds nothing more to do.
    await daily();
    expect(
      (
        await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE target_id = ? AND action = 'course.archive'`)
          .bind(a.id)
          .first<{ n: number }>()
      )?.n,
    ).toBe(1);
  });

  it('a course taken out of the archive after its term stays out until it moves to a new term', async () => {
    const { h } = await teacher();
    const c = await (await call('POST', '/courses', { body: { title: 'Old' }, headers: h })).json<Course>();
    await endTerm(c.id, now() - 1000);
    await daily();
    expect((await row(c.id))?.archived_at).not.toBeNull();
    expect((await call('POST', `/courses/${c.id}/unarchive`, { headers: h })).status).toBe(200);
    expect(await row(c.id)).toMatchObject({ archived_at: null, auto_archive: 0 });
    await daily();
    expect((await row(c.id))?.archived_at).toBeNull();
    // A new term turns the automatic archive back on.
    const rev = (await row(c.id))?.rev ?? 0;
    const { next } = selectableTerms('tw', now());
    expect((await call('PATCH', `/courses/${c.id}`, { body: { rev, semester: next.code }, headers: h })).status).toBe(200);
    expect(await row(c.id)).toMatchObject({ auto_archive: 1 });
  });

  it("a school's own term string the region doesn't read names no term: never hidden, never archived", async () => {
    const { h } = await teacher();
    const c = await (await call('POST', '/courses', { body: { title: 'A' }, headers: h })).json<Course>();
    await env.UNICOU_DB.prepare(`UPDATE courses SET semester = '夏季班', term_starts_at = NULL, term_ends_at = NULL WHERE id = ?`)
      .bind(c.id)
      .run();
    await daily();
    const list = await (await call('GET', '/courses', { headers: h })).json<{ results: Course[] }>();
    expect(list.results.find((x) => x.id === c.id)).toMatchObject({
      semester: '夏季班',
      starts_at: null,
      ends_at: null,
      archived_at: null,
    });
  });
});

describe('PATCH /admin/schools/{id}: the term calendar', () => {
  it('a platform admin sets it (null = the platform default); new courses of its teachers follow it', async () => {
    const school = await createSchool();
    const admin = await bearer(await createUser({ role: 'admin' }));
    const set = await call('PATCH', `/admin/schools/${school}`, { headers: admin, body: { term_region: 'cn' } });
    expect(set.status).toBe(200);
    expect(await set.json()).toMatchObject({ term_region: 'cn' });
    const { h } = await teacher(school);
    const c = await (await call('POST', '/courses', { body: { title: 'C' }, headers: h })).json<Course>();
    expect(c).toMatchObject({ region: 'cn', semester: selectableTerms('cn', now()).current.code });
    expect(await (await call('PATCH', `/admin/schools/${school}`, { headers: admin, body: { term_region: null } })).json()).toMatchObject({
      term_region: null,
    });
    expect(await errCode(await call('PATCH', `/admin/schools/${school}`, { headers: admin, body: { term_region: 'xx' } }))).toBe(
      'common.errValidation',
    );
  });
});
