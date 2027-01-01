import { d1 } from '../pg';
/**
 * SDD §22.117: a school's terms, what a course an import creates takes from them, the problems of a run as the console reads them, and
 * the last import on the overview.
 */
import { describe, expect, it } from 'vitest';
import { stepRun } from '../../src/services/schools/imports/runner';
import type { SyncRole, SyncRow } from '../../src/services/schools/rosterSync';
import { dayStart } from '../../src/services/courses/terms';
import { call, errCode } from '../helpers/app';
import { bearer, createSchool, createUser } from '../helpers/fixtures';
import { applied, at, checked, importer, ok, type RunJson, type Who } from '../helpers/imports';

interface Term {
  code: string;
  name: string;
  first_day: string;
  last_day: string;
  current?: boolean;
}

const term = (code: string, first_day: string, last_day: string): Term => ({ code, name: `學期 ${code}`, first_day, last_day });
const row = (code: string, role: SyncRole, email: string): SyncRow => ({ course_code: code, course_title: code, role, email });
const terms = (w: Who, tail = '') => `/admin/schools/${w.schoolId}/terms${tail}`;
const school = async () => importer(await createSchool());
const list = async (w: Who) => (await ok<{ results: Term[] }>(w, 'GET', terms(w))).results;

async function refused(w: Who, method: string, path: string, body?: unknown): Promise<string> {
  const res = await call(method, path, { headers: w.h, env: w.env, ...(body === undefined ? {} : { body }) });
  return `${res.status} ${await errCode(res)}`;
}

describe('terms', () => {
  it('are added, changed and listed newest first, with the one of today marked', async () => {
    const w = await school();
    await ok(w, 'POST', terms(w), term('old', '2000-08-01', '2001-01-31'), 201);
    await ok(w, 'POST', terms(w), term('now', '2001-02-01', '2999-07-31'), 201);
    expect((await list(w)).map((t) => [t.code, t.current])).toEqual([
      ['now', true],
      ['old', false],
    ]);
    // Its own days are no overlap, and its code may change.
    await ok(w, 'PUT', terms(w, '/old'), { ...term('1141', '2000-09-01', '2001-01-31'), name: '上學期' });
    expect((await list(w))[1]).toEqual({ ...term('1141', '2000-09-01', '2001-01-31'), name: '上學期', current: false });
    const audit = await d1
      .prepare(`SELECT action FROM audit_events WHERE school_id = ? ORDER BY created_at, action`)
      .bind(w.schoolId)
      .all<{ action: string }>();
    expect(audit.results.map((a) => a.action).sort()).toEqual(['school.term_add', 'school.term_add', 'school.term_update']);
  });

  it('refuses overlapping or reversed days, a code twice and a date that does not exist', async () => {
    const w = await school();
    await ok(w, 'POST', terms(w), term('a', '2030-02-01', '2030-06-30'), 201);
    await ok(w, 'POST', terms(w), term('b', '2030-08-01', '2030-12-31'), 201);
    expect(await refused(w, 'POST', terms(w), term('c', '2030-06-30', '2030-07-31'))).toBe('409 admin.errTermOverlap');
    expect(await refused(w, 'POST', terms(w), term('c', '2029-01-01', '2031-01-01'))).toBe('409 admin.errTermOverlap');
    expect(await refused(w, 'PUT', terms(w, '/b'), term('b', '2030-06-01', '2030-12-31'))).toBe('409 admin.errTermOverlap');
    expect(await refused(w, 'POST', terms(w), term('a', '2040-01-01', '2040-02-01'))).toBe('409 admin.errTermExists');
    expect(await refused(w, 'PUT', terms(w, '/b'), term('a', '2030-08-01', '2030-12-31'))).toBe('409 admin.errTermExists');
    expect(await refused(w, 'PUT', terms(w, '/nope'), term('x', '2041-01-01', '2041-02-01'))).toBe('404 common.errNotFound');
    for (const bad of [
      term('c', '2031-02-01', '2031-01-01'),
      term('c', '2031-02-30', '2031-03-01'),
      term('c d', '2031-01-01', '2031-02-01'),
    ])
      expect(await refused(w, 'POST', terms(w), bad)).toBe('400 common.errValidation');
    expect((await list(w)).map((t) => t.code)).toEqual(['b', 'a']);
  });

  it('two people saving overlapping terms: one of them is refused', async () => {
    const w = await school();
    const other = await importer(w.schoolId);
    const [one, two] = await Promise.all(
      [
        [w, term('a', '2030-01-01', '2030-06-30')],
        [other, term('b', '2030-03-01', '2030-08-31')],
      ].map(([who, body]) => call('POST', terms(w), { headers: (who as Who).h, env: w.env, body })),
    );
    expect([one?.status, two?.status].sort()).toEqual([201, 409]);
    expect(await list(w)).toHaveLength(1);
  });

  it('are another school’s own, and need a recent sign-in to change', async () => {
    const w = await school();
    const away = await school();
    await ok(w, 'POST', terms(w), term('a', '2030-01-01', '2030-06-30'), 201);
    expect(await refused(away, 'GET', terms(w))).toBe('403 admin.errForbiddenTarget');
    expect(await refused(away, 'PUT', terms(w, '/a'), term('a', '2030-01-01', '2030-06-30'))).toBe('403 admin.errForbiddenTarget');
    expect(await refused(away, 'PUT', terms(away, '/a'), term('a', '2030-01-01', '2030-06-30'))).toBe('404 common.errNotFound');
    expect(await list(away)).toEqual([]);
    const old = await createUser({ role: 'admin', adminScope: 'school', schoolId: w.schoolId });
    const stale = { ...w, h: await bearer(old, { authTime: 1 }) };
    expect(await refused(stale, 'POST', terms(w), term('b', '2031-01-01', '2031-06-30'))).toBe('401 auth.errRecentSignInRequired');
  });

  it('a course an import creates gets the days of its term, else what the region reads in the code', async () => {
    const w = await school();
    await ok(w, 'POST', terms(w), term('2990A', '2990-03-04', '2990-06-05'), 201);
    const dates = async (code: string) => {
      const done = await applied(w, await checked(w, code, [row('CS1', 'teacher', `t-${code}@example.edu`)]));
      return d1
        .prepare(`SELECT semester, date_mode, term_starts_at, term_ends_at FROM courses WHERE id = ?`)
        .bind(done.courses?.[0]?.course_id)
        .first();
    };
    expect(await dates('2990A')).toEqual({
      semester: '2990A',
      date_mode: 'term',
      term_starts_at: dayStart('tw', '2990-03-04'),
      term_ends_at: dayStart('tw', '2990-06-05', 1),
    });
    expect(await dates('summer')).toEqual({ semester: 'summer', date_mode: 'term', term_starts_at: null, term_ends_at: null });
  });
});

interface Problem {
  course_code: string;
  email: string | null;
  errors: string[];
}

describe('the problems of a run', () => {
  const page = (w: Who, run: RunJson, part: string, cursor?: number) =>
    ok<{ problems: Problem[]; next_cursor: number | null }>(
      w,
      'GET',
      at(w, `/${run.id}/problems?part=${part}${cursor === undefined ? '' : `&cursor=${cursor}`}`),
    );

  it('are the courses’ own and the rows’, page by page, for its school only', async () => {
    const w = await school();
    await applied(w, await checked(w, 'p1', [row('GONE', 'teacher', 'gone@example.edu')]));
    const bad = Array.from({ length: 501 }, (_, i) => ({ ...row('CS1', 'student', `p${i}@example.edu`), student_no: 'x'.repeat(21) }));
    const run = await checked(w, 'p1', [row('CS1', 'teacher', 'pt@example.edu'), row('NOBODY', 'student', 'n@example.edu'), ...bad]);
    const courses = await page(w, run, 'courses');
    expect(courses.next_cursor).toBeNull();
    expect(courses.problems.map((p) => [p.course_code, p.errors])).toEqual([
      ['GONE', ['missing']],
      ['NOBODY', ['schools.validation.rosterNoTeacher']],
    ]);
    const first = await page(w, run, 'people');
    expect(first.problems).toHaveLength(500);
    expect(first.problems[0]).toMatchObject({
      course_code: 'CS1',
      email: 'p0@example.edu',
      errors: ['roster.validation.studentNoInvalid'],
    });
    const rest = await page(w, run, 'people', first.next_cursor ?? 0);
    expect(rest).toMatchObject({ next_cursor: null, problems: [{ email: 'p500@example.edu' }] });
    const away = await school();
    expect(await refused(away, 'GET', at(away, `/${run.id}/problems?part=people`))).toBe('404 common.errNotFound');
    expect(await refused(w, 'GET', at(w, `/${run.id}/problems?part=all`))).toBe('400 common.errValidation');
  });
});

describe('the overview', () => {
  const shown = async (w: Who) => (await ok<{ import_run: { id: string; status: string } | null }>(w, 'GET', '/admin/overview')).import_run;

  it('names the last import while it is held or failed, to its own school', async () => {
    const w = await school();
    const away = await school();
    expect(await shown(w)).toBeNull();
    const held = await checked(w, 'o1', []);
    expect(held.status).toBe('held');
    expect(await shown(w)).toEqual({ id: held.id, status: 'held' });
    expect(await shown(away)).toBeNull();
    await ok(w, 'POST', at(w, `/${held.id}/cancel`));
    expect(await shown(w)).toBeNull();
    const failed = await checked(w, 'o1', [row('A', 'teacher', 'o@example.edu')]);
    await d1.prepare(`UPDATE import_runs SET status = 'failed', ended_at = ? WHERE id = ?`).bind(Date.now(), failed.id).run();
    expect(await stepRun(w.env, failed.id)).toEqual({ next: null });
    expect(await shown(w)).toEqual({ id: failed.id, status: 'failed' });
  });
});
