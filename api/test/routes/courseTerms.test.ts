/** Course terms and the per-term course quota (SDD §22.62). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { now } from '../../src/lib/time';
import { taipeiWeekday } from '../../src/services/courses/meetings';
import { onTimetable, parseTerm, selectableTerms, termCode, termStartsAt } from '../../src/services/courses/terms';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';

/** Local midnight in Taipei (UTC+8) on y-m-d. */
const taipei = (y: number, m: number, d: number, h = 0, min = 0) => Date.UTC(y, m - 1, d, h - 8, min);

type Course = { id: string; semester: string | null; starts_at: number | null; rev: number };

describe('terms (unit)', () => {
  it('names the current and the next term the way schools do', () => {
    expect(selectableTerms(taipei(2026, 12, 15, 12))).toEqual({ current: '115-1', next: '115-2' });
    // January still belongs to the first semester; 1 February starts the second.
    expect(selectableTerms(taipei(2027, 1, 31, 23, 59))).toEqual({ current: '115-1', next: '115-2' });
    expect(selectableTerms(taipei(2027, 2, 1))).toEqual({ current: '115-2', next: '116-1' });
    expect(selectableTerms(taipei(2027, 8, 1))).toEqual({ current: '116-1', next: '116-2' });
  });

  it('reads "115-1" and a school\'s "1151" alike; anything else names no term', () => {
    const i = parseTerm('115-1');
    expect(i).not.toBeNull();
    expect(termCode(i ?? 0)).toBe('115-1');
    expect(parseTerm('1151')).toBe(i);
    expect(termCode(parseTerm('115-2') ?? 0)).toBe('115-2');
    for (const x of [null, '', '115-3', '115', 'Fall 2026', '11512', '15-1x']) expect(parseTerm(x)).toBeNull();
    expect(parseTerm('99-2')).not.toBeNull();
  });

  it('a term starts at local midnight on 1 August / 1 February', () => {
    expect(termStartsAt('115-1')).toBe(taipei(2026, 8, 1));
    expect(termStartsAt('115-2')).toBe(taipei(2027, 2, 1));
    expect(termStartsAt('1152')).toBe(taipei(2027, 2, 1));
    expect(termStartsAt('Fall')).toBeNull();
    const next = { starts_at: taipei(2027, 2, 1) };
    expect(onTimetable(next, taipei(2027, 1, 31, 23, 59))).toBe(false);
    expect(onTimetable(next, taipei(2027, 2, 1))).toBe(true);
    expect(onTimetable({ starts_at: null }, 0)).toBe(true);
  });
});

async function teacher() {
  const t = await createUser({ role: 'teacher' });
  return { t, h: await bearer(t) };
}

describe('POST /courses: the term', () => {
  it('defaults to the current term, may pick the next, and says when it starts', async () => {
    const { current, next } = selectableTerms(now());
    const { h } = await teacher();
    const a = await call('POST', '/courses', { body: { title: 'A' }, headers: h });
    expect(a.status).toBe(201);
    expect(await a.json()).toMatchObject({ semester: current, starts_at: termStartsAt(current) });
    const b = await call('POST', '/courses', { body: { title: 'B', semester: next }, headers: h });
    expect(b.status).toBe(201);
    const course = await b.json<Course>();
    expect(course).toMatchObject({ semester: next, starts_at: termStartsAt(next) });
    expect(course.starts_at ?? 0).toBeGreaterThan(now());
    const list = await (await call('GET', '/courses', { headers: h })).json<{ results: Course[] }>();
    expect(list.results.find((c) => c.id === course.id)).toMatchObject({ semester: next, starts_at: termStartsAt(next) });
  });

  it('refuses other terms and other shapes', async () => {
    const { current } = selectableTerms(now());
    const past = termCode((parseTerm(current) ?? 0) - 1);
    const later = termCode((parseTerm(current) ?? 0) + 2);
    const { h } = await teacher();
    for (const semester of [past, later]) {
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
  it('moves a course to the next term; another term is refused; its own term may come back unchanged', async () => {
    const { current, next } = selectableTerms(now());
    const { h } = await teacher();
    const c = await (await call('POST', '/courses', { body: { title: 'A' }, headers: h })).json<Course>();
    const moved = await call('PATCH', `/courses/${c.id}`, { body: { rev: 0, semester: next }, headers: h });
    expect(await moved.json()).toMatchObject({ semester: next, starts_at: termStartsAt(next), rev: 1 });
    const past = termCode((parseTerm(current) ?? 0) - 1);
    const bad = await call('PATCH', `/courses/${c.id}`, { body: { rev: 1, semester: past }, headers: h });
    expect(await bad.json()).toMatchObject({ error: { fields: { semester: 'courses.validation.semesterNotSelectable' } } });

    // A course still in an earlier term (or a school's term string) keeps it when saved as it is.
    await env.UNICOU_DB.prepare(`UPDATE courses SET semester = '1131' WHERE id = ?`).bind(c.id).run();
    const same = await call('PATCH', `/courses/${c.id}`, { body: { rev: 1, semester: '1131', title: 'B' }, headers: h });
    expect(same.status).toBe(200);
    expect(await same.json()).toMatchObject({ semester: '1131', title: 'B' });
  });
});

describe('per-term course quota', () => {
  it(`stops at COURSES_PER_TERM_MAX (${POLICY.COURSES_PER_TERM_MAX}) a term, deleted ones counted, school ones not`, async () => {
    const { current, next } = selectableTerms(now());
    const { t, h } = await teacher();
    const fill = (n: number, extra: string) =>
      env.UNICOU_DB.prepare(
        `WITH RECURSIVE n(i) AS (SELECT 1 UNION ALL SELECT i + 1 FROM n WHERE i < ?)
         INSERT INTO courses (id, owner_id, title, semester, created_at, updated_at, deleted_at, school_id, external_key)
         SELECT ? || '-' || i, ?, 'filler', ?, 0, 0, ${extra} FROM n`,
      )
        .bind(n, crypto.randomUUID(), t.id, current)
        .run();
    await fill(POLICY.COURSES_PER_TERM_MAX - 2, 'NULL, NULL, NULL');
    await fill(1, '1, NULL, NULL'); // deleted: still counted
    const last = await call('POST', '/courses', { body: { title: 'last' }, headers: h });
    expect(last.status).toBe(201);
    const over = await call('POST', '/courses', { body: { title: 'over' }, headers: h });
    expect(over.status).toBe(409);
    expect(await over.json()).toMatchObject({ error: { code: 'courses.errTermCourseLimit', max: POLICY.COURSES_PER_TERM_MAX } });
    // The next term has its own count, and moving a course into a full term is refused too.
    const other = await (await call('POST', '/courses', { body: { title: 'n', semester: next }, headers: h })).json<Course>();
    expect(await errCode(await call('PATCH', `/courses/${other.id}`, { body: { rev: 0, semester: current }, headers: h }))).toBe(
      'courses.errTermCourseLimit',
    );
  });
});

describe('a course of the next term is on no timetable yet', () => {
  it("is left out of today's classes and a friend's week, but stays in the course list", async () => {
    const { next } = selectableTerms(now());
    const { h } = await teacher();
    const c = await (await call('POST', '/courses', { body: { title: 'Later', semester: next }, headers: h })).json<Course>();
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
