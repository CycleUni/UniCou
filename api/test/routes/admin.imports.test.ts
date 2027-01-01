import { d1 } from '../pg';
/** SDD §22.116: school imports: rows staged under a run, checked, and applied course by course, one step at a time. */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { closeUnscoped, setQueryProbe } from '../../src/db';
import { cleanup } from '../../src/jobs/cleanup';
import { POLICY } from '../../src/lib/policy';
import { uuidv7 } from '../../src/lib/ids';
import { stepRun } from '../../src/services/schools/imports/runner';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import type { SyncRole, SyncRow } from '../../src/services/schools/rosterSync';
import { call, errCode, testEnv } from '../helpers/app';
import { acceptTermsFor, bearer, createSchool, createUser } from '../helpers/fixtures';
import { applied, at, checked, drive, ok, quietRunner, type RunJson, type Who } from '../helpers/imports';
import { linkedSchool, staffDirectory } from '../helpers/staff';

const TERM = '1151';
const row = (code: string, role: SyncRole, email: string, extra: Partial<SyncRow> = {}): SyncRow => ({
  course_code: code,
  course_title: `課程 ${code}`,
  role,
  email,
  ...extra,
});
const students = (code: string, n: number, from = 0): SyncRow[] =>
  Array.from({ length: n }, (_, i) => row(code, 'student', `${code.toLowerCase()}s${from + i}@example.edu`));
const course = (code: string, n: number): SyncRow[] => [row(code, 'teacher', `${code.toLowerCase()}t@example.edu`), ...students(code, n)];

afterEach(() => {
  setQueryProbe(undefined);
});

async function school(): Promise<Who & { woken: string[]; adminId: string }> {
  const { env: quiet, woken } = quietRunner();
  const schoolId = await createSchool();
  const admin = await createUser({ role: 'admin', adminScope: 'school', schoolId });
  return { env: quiet, woken, schoolId, adminId: admin.id, h: await bearer(admin) };
}

async function colleague(w: Who): Promise<Who> {
  const admin = await createUser({ role: 'admin', adminScope: 'school', schoolId: w.schoolId });
  return { ...w, h: await bearer(admin) };
}

const code = async (w: Who, method: string, path: string, body?: unknown) => {
  const res = await call(method, path, { headers: w.h, env: w.env, ...(body === undefined ? {} : { body }) });
  return res.status < 400 ? String(res.status) : `${res.status} ${await errCode(res)}`;
};

const count = async (sql: string, ...args: unknown[]) =>
  (
    await d1
      .prepare(sql)
      .bind(...args)
      .first<{ n: number }>()
  )?.n ?? 0;

const audits = async (runId: string) =>
  (
    await d1
      .prepare(`SELECT action, details_json, school_id FROM audit_events WHERE target_id = ? ORDER BY created_at, action`)
      .bind(runId)
      .all<{ action: string; details_json: string; school_id: string }>()
  ).results;

const emailsIn = async (cid: string) =>
  (
    await d1
      .prepare(
        `SELECT u.email FROM course_members m JOIN users u ON u.id = m.user_id WHERE m.course_id = ? AND m.status = 'active' AND m.course_role = 'student' ORDER BY u.email`,
      )
      .bind(cid)
      .all<{ email: string }>()
  ).results.map((r) => r.email);

const start = (w: Who, rows: number) => ok<RunJson>(w, 'POST', at(w), { term: TERM, file_name: 'f.csv', rows }, 201);

describe('a file run', () => {
  it('is checked, then applied; the same file again changes nothing', async () => {
    const w = await school();
    const rows = [...course('CS1', 3), ...course('CS2', 2)];
    const run = await checked(w, TERM, rows);
    expect(run).toMatchObject({ status: 'ready', held: [], counts: { courses: 2, new: 2, changed: 0, added: 5, removed: 0, errors: 0 } });
    expect(run.courses?.map((c) => [c.code, c.state, c.added])).toEqual([
      ['CS1', 'new', 3],
      ['CS2', 'new', 2],
    ]);
    expect(await count(`SELECT COUNT(*) AS n FROM courses WHERE school_id = ?`, w.schoolId)).toBe(0);
    const people = await ok<{ people: { action: string; email: string; role: string }[] }>(w, 'GET', at(w, `/${run.id}/courses/CS2`));
    expect(people.people.map((p) => `${p.action} ${p.role} ${p.email}`)).toEqual([
      'add teacher cs2t@example.edu',
      'add student cs2s0@example.edu',
      'add student cs2s1@example.edu',
    ]);

    const done = await applied(w, run);
    expect(done).toMatchObject({ status: 'done', progress: { done: 2, total: 2 } });
    expect(done.counts).toMatchObject({ applied_courses: 2, applied_added: 5, applied_removed: 0, failed_courses: 0 });
    expect(done.courses?.map((c) => [c.result, c.result_added])).toEqual([
      ['done', 3],
      ['done', 2],
    ]);
    const cid = done.courses?.[0]?.course_id ?? '';
    expect(await emailsIn(cid)).toEqual(['cs1s0@example.edu', 'cs1s1@example.edu', 'cs1s2@example.edu']);
    const trail = await audits(run.id);
    expect(trail.map((a) => a.action).sort()).toEqual(['school.import_apply', 'school.import_finished', 'school.import_start']);
    expect(trail.every((a) => a.school_id === w.schoolId && !a.details_json.includes('@'))).toBe(true);

    const again = await checked(w, TERM, rows);
    expect(again).toMatchObject({ status: 'ready', counts: { new: 0, changed: 0, unchanged: 2, added: 0, removed: 0 } });
    expect(again.courses).toEqual([]);
    const syncs = await count(`SELECT COUNT(*) AS n FROM roster_imports`);
    expect((await applied(w, again)).status).toBe('done');
    expect(await count(`SELECT COUNT(*) AS n FROM roster_imports`)).toBe(syncs);
  });

  it('only the changed course goes through the sync', async () => {
    const w = await school();
    const rows = Array.from({ length: 6 }, (_, i) => course(`C${i}`, 2)).flat();
    await applied(w, await checked(w, TERM, rows));
    const run = await checked(w, TERM, [...rows, row('C3', 'student', 'late@example.edu')]);
    expect(run.counts).toMatchObject({ changed: 1, unchanged: 5, added: 1 });
    expect(run.courses?.map((c) => c.code)).toEqual(['C3']);
    const done = await applied(w, run);
    expect(done.progress).toEqual({ done: 1, total: 1 });
  });

  it('takes rows once, only from who started it, and only as announced', async () => {
    const w = await school();
    const run = await start(w, 3);
    const chunk = { rows: course('A', 1).map((r, i) => ({ n: i + 1, ...r })) };
    expect(await ok(w, 'PUT', at(w, `/${run.id}/rows`), chunk)).toEqual({ added: 2 });
    expect(await ok(w, 'PUT', at(w, `/${run.id}/rows`), chunk)).toEqual({ added: 0 });
    expect(await code(await colleague(w), 'PUT', at(w, `/${run.id}/rows`), chunk)).toBe('403 common.errForbidden');
    expect(await code(await colleague(w), 'POST', at(w, `/${run.id}/check`))).toBe('403 common.errForbidden');
    const over = { rows: [{ n: 4, ...row('A', 'student', 'x@example.edu') }] };
    expect(await code(w, 'PUT', at(w, `/${run.id}/rows`), over)).toBe('400 common.errValidation');
    const res = await call('POST', at(w, `/${run.id}/check`), { headers: w.h, env: w.env });
    expect(await res.json()).toMatchObject({ error: { code: 'admin.errImportIncomplete', received: 2, expected: 3 } });
    expect(await code(w, 'POST', at(w, `/${run.id}/apply`))).toBe('409 admin.errImportState');
    await ok(w, 'PUT', at(w, `/${run.id}/rows`), { rows: [{ n: 3, ...row('A', 'student', 'x@example.edu') }] });
    await ok(w, 'POST', at(w, `/${run.id}/check`));
    // Pressed again while it works: the same run, woken again.
    expect((await ok<RunJson>(w, 'POST', at(w, `/${run.id}/check`))).status).toBe('checking');
    expect(w.woken).toEqual([run.id, run.id]);
    expect(await code(w, 'PUT', at(w, `/${run.id}/rows`), chunk)).toBe('409 admin.errImportState');
  });

  it('refuses a chunk that is too big or says one number twice, and text the database cannot hold', async () => {
    const w = await school();
    const run = await start(w, 1000);
    const many = Array.from({ length: POLICY.SCHOOL_IMPORT_CHUNK_ROWS + 1 }, (_, i) => ({
      n: i + 1,
      ...row('A', 'student', `${i}@example.edu`),
    }));
    expect(await code(w, 'PUT', at(w, `/${run.id}/rows`), { rows: many })).toBe('400 common.errValidation');
    const twice = [1, 1].map((n) => ({ n, ...row('A', 'student', 'a@example.edu') }));
    expect(await code(w, 'PUT', at(w, `/${run.id}/rows`), { rows: twice })).toBe('400 common.errValidation');
    for (const bad of [{ course_code: 'A\u0000' }, { name: '\ud800' }, { email: 'no' }, { role: 'owner' }, { extra: 1 }])
      expect(await code(w, 'PUT', at(w, `/${run.id}/rows`), { rows: [{ n: 1, ...row('A', 'student', 'a@example.edu'), ...bad }] })).toBe(
        '400 common.errValidation',
      );
    const big = many.slice(0, 500).map((r) => ({ ...r, course_title: '課'.repeat(100), name: '名'.repeat(200) }));
    expect(await code(w, 'PUT', at(w, `/${run.id}/rows`), { rows: big })).toBe('413 common.errPayloadTooLarge');
    expect(await code(w, 'POST', at(w), { term: TERM, file_name: 'f', rows: POLICY.SCHOOL_IMPORT_ROWS_MAX + 1 })).toBe(
      '400 common.errValidation',
    );
  });

  it('one unfinished run per school; a second press or person changes nothing', async () => {
    const w = await school();
    const other = await colleague(w);
    const run = await checked(w, TERM, course('A', 2));
    const res = await call('POST', at(w), { headers: other.h, env: w.env, body: { term: TERM, file_name: 'x', rows: 1 } });
    expect(await res.json()).toMatchObject({ error: { code: 'admin.errImportRunExists', run_id: run.id } });
    const [one, two] = await Promise.all([w, other].map((who) => ok<RunJson>(who, 'POST', at(who, `/${run.id}/apply`))));
    expect([one?.status, two?.status]).toEqual(['applying', 'applying']);
    expect(await code(w, 'POST', at(w, `/${run.id}/cancel`))).toBe('409 admin.errImportState');
    await drive(w.env, run.id);
    await drive(w.env, run.id);
    expect((await ok<RunJson>(other, 'POST', at(w, `/${run.id}/apply`))).status).toBe('done');
    expect((await audits(run.id)).map((a) => a.action).sort()).toEqual([
      'school.import_apply',
      'school.import_finished',
      'school.import_start',
    ]);
    expect(await count(`SELECT COUNT(*) AS n FROM courses WHERE school_id = ?`, w.schoolId)).toBe(1);
    await start(other, 1);
  });

  it('can be cancelled before it is applied, also while it is being checked', async () => {
    const w = await school();
    const run = await start(w, 1);
    await ok(w, 'PUT', at(w, `/${run.id}/rows`), { rows: [{ n: 1, ...row('A', 'teacher', 't@example.edu') }] });
    await ok(w, 'POST', at(w, `/${run.id}/check`));
    expect((await ok<RunJson>(await colleague(w), 'POST', at(w, `/${run.id}/cancel`))).status).toBe('cancelled');
    expect(await stepRun(w.env, run.id)).toEqual({ next: null });
    expect((await ok<RunJson>(w, 'POST', at(w, `/${run.id}/cancel`))).status).toBe('cancelled');
    expect(await code(w, 'POST', at(w, `/${run.id}/apply`))).toBe('409 admin.errImportState');
    expect(await code(w, 'POST', at(w, `/${run.id}/check`))).toBe('409 admin.errImportState');
    expect((await audits(run.id)).map((a) => a.action)).toEqual(['school.import_start', 'school.import_cancel']);
    expect(await count(`SELECT COUNT(*) AS n FROM import_courses WHERE run_id = ?`, run.id)).toBe(0);
  });

  it('a preview a day old is not applied, and makes room for the next run', async () => {
    const w = await school();
    const run = await checked(w, TERM, course('A', 1));
    await d1
      .prepare(`UPDATE import_runs SET updated_at = updated_at - ? WHERE id = ?`)
      .bind(POLICY.SCHOOL_IMPORT_UNFINISHED_TTL, run.id)
      .run();
    expect((await ok<RunJson>(w, 'GET', at(w, `/${run.id}`))).status).toBe('cancelled');
    expect(await code(w, 'POST', at(w, `/${run.id}/apply`))).toBe('409 admin.errImportState');
    await start(w, 1);
    expect((await ok<RunJson>(w, 'GET', at(w, `/${run.id}`))).status).toBe('cancelled');
  });

  it('is not there for another school', async () => {
    const w = await school();
    const run = await checked(w, TERM, course('A', 1));
    const away = await school();
    const paths: [string, string, unknown?][] = [
      ['GET', ''],
      ['GET', '/courses/A'],
      ['PUT', '/rows', { rows: [{ n: 1, ...row('A', 'student', 'x@example.edu') }] }],
      ['POST', '/check'],
      ['POST', '/apply'],
      ['POST', '/cancel'],
    ];
    for (const [method, tail, body] of paths) {
      expect(await code(away, method, at(away, `/${run.id}${tail}`), body), tail).toBe('404 common.errNotFound');
      expect((await code(away, method, at(w, `/${run.id}${tail}`), body)).startsWith('403'), tail).toBe(true);
    }
    expect((await ok<{ results: unknown[] }>(away, 'GET', at(away))).results).toEqual([]);
    expect((await ok<{ results: { id: string }[] }>(w, 'GET', at(w))).results.map((r) => r.id)).toEqual([run.id]);
    expect(await code(w, 'GET', at(w, `/${run.id}/courses/NOPE`))).toBe('404 common.errNotFound');
  });

  it('a platform admin’s check is for a platform admin to apply', async () => {
    const directory = staffDirectory();
    const createInvite = () => Promise.resolve({ ok: true, data: { userId: uuidv7(), activated: false } });
    const rpc = { ...(directory.env.UNICOU_AUTH as object), createInvite } as unknown as UniAuthRpc;
    const { env: quiet } = quietRunner({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: rpc });
    const schoolId = await linkedSchool();
    const platform = await createUser({ role: 'admin', adminScope: 'platform' });
    const owner = await createUser({ role: 'teacher' });
    directory.grant(owner, schoolId, 'school_owner');
    const root: Who = { env: quiet, schoolId, h: await bearer(platform) };
    const local: Who = { env: quiet, schoolId, h: await bearer(owner) };
    // An address of no school domain: only the platform admin's run makes them a teacher.
    const run = await checked(root, TERM, [row('A', 'teacher', 'anyone@elsewhere.org')]);
    expect(run.counts).toMatchObject({ new: 1, errors: 0 });
    expect(await code(local, 'POST', at(local, `/${run.id}/apply`))).toBe('403 admin.errImportPlatformOnly');
    expect((await applied(root, run)).status).toBe('done');
    // The school's own run is judged by the school's domains, whoever presses.
    const own = await checked(local, TERM, [row('B', 'teacher', 'other@elsewhere.org')]);
    expect(own.counts).toMatchObject({ new: 0, refused: 1 });
  });
});

describe('guards', () => {
  const ten = course('G', 20);

  it('holds a run that removes too many, until a person accepts it', async () => {
    const w = await school();
    await applied(w, await checked(w, TERM, ten));
    const run = await checked(w, TERM, ten.slice(0, -5));
    expect(run).toMatchObject({ status: 'held', held: ['course_share', 'school_share'], counts: { removed: 5 } });
    expect(run.courses?.[0]).toMatchObject({ code: 'G', over_share: true, removed: 5 });
    const people = await ok<{ people: { action: string; email: string }[] }>(w, 'GET', at(w, `/${run.id}/courses/G`));
    expect(people.people.filter((p) => p.action === 'remove')).toHaveLength(5);
    const res = await call('POST', at(w, `/${run.id}/apply`), { headers: w.h, env: w.env });
    expect(await res.json()).toMatchObject({ error: { code: 'admin.errImportHeld', held: ['course_share', 'school_share'] } });
    const done = await applied(w, run, { accept_held: true });
    expect(done).toMatchObject({ status: 'done', counts: { applied_removed: 5 } });
    expect(await emailsIn(done.courses?.[0]?.course_id ?? '')).toHaveLength(15);
    expect((await audits(run.id)).find((a) => a.action === 'school.import_apply')?.details_json).toBe('{"accept_held":true}');
  });

  it('holds a file that lost a course or every row, and never touches the missing course', async () => {
    const w = await school();
    await applied(w, await checked(w, TERM, [...course('A', 3), ...course('B', 3)]));
    const half = await checked(w, TERM, course('A', 3));
    expect(half).toMatchObject({ status: 'held', held: ['missing_courses'], counts: { missing: 1, removed: 0 } });
    expect(half.courses).toEqual([expect.objectContaining({ code: 'B', state: 'missing' })]);
    const done = await applied(w, half, { accept_held: true });
    expect(done.counts).toMatchObject({ applied_courses: 0, applied_removed: 0 });
    const none = await checked(w, TERM, []);
    expect(none).toMatchObject({ status: 'held', held: ['empty', 'missing_courses'] });
    expect((await applied(w, none, { accept_held: true })).counts).toMatchObject({ applied_removed: 0 });
    const removed = `SELECT COUNT(*) AS n FROM course_members m JOIN courses c ON c.id = m.course_id WHERE c.school_id = ? AND m.status = 'removed'`;
    expect(await count(removed, w.schoolId)).toBe(0);
  });

  it('a course with few imported students is judged by the school’s share only', async () => {
    const w = await school();
    await applied(w, await checked(w, TERM, [...course('S', 3), ...course('L', 40)]));
    const run = await checked(w, TERM, [...course('S', 1), ...course('L', 40)]);
    expect(run).toMatchObject({ status: 'ready', counts: { removed: 2, imported: 43 } });
  });
});

describe('the apply step', () => {
  it('works on what is true now, and removes nobody the preview did not list', async () => {
    const w = await school();
    const base = course('T', 12);
    const first = await applied(w, await checked(w, TERM, base));
    const cid = first.courses?.[0]?.course_id ?? '';
    const run = await checked(w, TERM, [...base.slice(0, -1), row('T', 'student', 'new@example.edu')]);
    expect(run.counts).toMatchObject({ added: 1, removed: 1 });

    // Meanwhile the teacher imports a list of their own, and adds somebody by hand.
    const teacher = await d1.prepare(`SELECT owner_id AS id FROM courses WHERE id = ?`).bind(cid).first<{ id: string }>();
    await acceptTermsFor({ id: teacher?.id ?? '' });
    const h = await bearer({ id: teacher?.id ?? '' });
    const preview = await call('POST', `/courses/${cid}/roster-imports`, { headers: h, body: { csv: 'name,email\nX,mine@example.edu' } });
    expect(preview.status, await preview.clone().text()).toBe(201);
    const { import_id } = await preview.json<{ import_id: string }>();
    const committed = await call('POST', `/roster-imports/${import_id}/commit`, { headers: h });
    expect(committed.status, await committed.clone().text()).toBe(200);
    const added = await call('POST', `/courses/${cid}/members`, { headers: h, body: { email: 'hand@example.edu', name: 'H' } });
    expect(added.status, await added.clone().text()).toBeLessThan(300);

    const done = await applied(w, run);
    expect(done.counts).toMatchObject({ applied_added: 1, applied_removed: 1, applied_errors: 1 });
    const left = await emailsIn(cid);
    expect(left).toEqual(expect.arrayContaining(['mine@example.edu', 'hand@example.edu', 'new@example.edu']));
    expect(left).not.toContain('ts11@example.edu');
    const people = await ok<{ people: { action: string; email: string; error: string | null }[] }>(w, 'GET', at(w, `/${run.id}/courses/T`));
    expect(people.people).toContainEqual(
      expect.objectContaining({ action: 'error', email: 'mine@example.edu', error: 'schools.validation.rosterRemovalHeld' }),
    );
  });

  it('a step that fails in the middle is repeated, and counted once', async () => {
    const w = await school();
    const run = await checked(w, TERM, course('K', 4));
    await ok(w, 'POST', at(w, `/${run.id}/apply`));
    await closeUnscoped();
    let thrown = false;
    setQueryProbe({
      query: (q) => {
        // After the students joined, before the step records anything.
        if (!thrown && q.includes('INSERT INTO roster_diffs')) {
          thrown = true;
          throw new Error('killed');
        }
      },
      batch: () => undefined,
    });
    const first = await stepRun(w.env, run.id);
    setQueryProbe(undefined);
    await closeUnscoped();
    expect(thrown).toBe(true);
    expect(first.next).toBeGreaterThan(Date.now() + 1000);
    // Not before its time.
    expect(await stepRun(w.env, run.id)).toEqual(first);
    await d1.prepare(`UPDATE import_runs SET lease_until = 0 WHERE id = ?`).bind(run.id).run();
    await drive(w.env, run.id);
    const done = await ok<RunJson>(w, 'GET', at(w, `/${run.id}`));
    expect(done.status).toBe('done');
    expect(await emailsIn(done.courses?.[0]?.course_id ?? '')).toHaveLength(4);
    expect(await count(`SELECT COUNT(*) AS n FROM courses WHERE school_id = ?`, w.schoolId)).toBe(1);
  });

  it('a step whose object died is taken up when its lease lapses', async () => {
    const w = await school();
    const run = await checked(w, TERM, course('D', 1));
    await ok(w, 'POST', at(w, `/${run.id}/apply`));
    const until = Date.now() + POLICY.SCHOOL_IMPORT_LEASE;
    await d1.prepare(`UPDATE import_runs SET lease = 'gone', lease_until = ?, attempts = 1 WHERE id = ?`).bind(until, run.id).run();
    expect(await stepRun(w.env, run.id)).toEqual({ next: until });
    await d1.prepare(`UPDATE import_runs SET lease_until = 1 WHERE id = ?`).bind(run.id).run();
    await drive(w.env, run.id);
    expect((await ok<RunJson>(w, 'GET', at(w, `/${run.id}`))).status).toBe('done');
  });

  it('gives up after the last try, with the reason in the run', async () => {
    const w = await school();
    const run = await checked(w, TERM, course('F', 1));
    await ok(w, 'POST', at(w, `/${run.id}/apply`));
    await closeUnscoped();
    setQueryProbe({
      query: (q) => {
        if (q.includes('"external_key"')) throw new Error('down');
      },
      batch: () => undefined,
    });
    for (let i = 0; i < POLICY.SCHOOL_IMPORT_STEP_TRIES; i++) {
      await stepRun(w.env, run.id);
      await d1.prepare(`UPDATE import_runs SET lease_until = 0 WHERE id = ? AND status = 'applying'`).bind(run.id).run();
    }
    setQueryProbe(undefined);
    await closeUnscoped();
    expect(await ok<RunJson>(w, 'GET', at(w, `/${run.id}`))).toMatchObject({ status: 'failed', error: 'common.errInternal' });
    expect((await audits(run.id)).map((a) => a.action).sort()).toEqual([
      'school.import_apply',
      'school.import_failed',
      'school.import_start',
    ]);
    expect(await stepRun(w.env, run.id)).toEqual({ next: null });
    await start(w, 1);
  });

  it('runs in its own Durable Object', async () => {
    const w = await school();
    const own: Who = { ...w, env: testEnv() };
    const run = await start(own, 1);
    await ok(own, 'PUT', at(own, `/${run.id}/rows`), { rows: [{ n: 1, ...row('DO', 'teacher', 'do@example.edu') }] });
    await ok(own, 'POST', at(own, `/${run.id}/check`));
    const until = async (status: string) => {
      for (let i = 0; i < 100; i++) {
        const found = await d1.prepare(`SELECT status FROM import_runs WHERE id = ?`).bind(run.id).first<{ status: string }>();
        if (found?.status === status) return;
        await new Promise((r) => setTimeout(r, 100));
      }
      throw new Error(`never ${status}`);
    };
    await until('ready');
    await ok(own, 'POST', at(own, `/${run.id}/apply`));
    await until('done');
    expect(await count(`SELECT COUNT(*) AS n FROM courses WHERE school_id = ?`, w.schoolId)).toBe(1);
  });
});

describe('what is kept', () => {
  it('cancels what was left unfinished and deletes staged rows in time', async () => {
    const w = await school();
    const run = await checked(w, TERM, course('A', 2));
    const age = (ms: number) =>
      d1.prepare(`UPDATE import_runs SET updated_at = updated_at - ?, ended_at = ended_at - ? WHERE id = ?`).bind(ms, ms, run.id).run();
    const rows = () => count(`SELECT COUNT(*) AS n FROM import_rows WHERE run_id = ?`, run.id);
    await age(POLICY.SCHOOL_IMPORT_UNFINISHED_TTL);
    expect((await cleanup(env)).importsCancelled).toBe(1);
    expect(await rows()).toBe(3);
    await age(POLICY.SCHOOL_IMPORT_ROWS_RETENTION + 1000);
    expect((await cleanup(env)).importRows).toBe(3);
    expect(await rows()).toBe(0);
    expect((await ok<RunJson>(w, 'GET', at(w, `/${run.id}`))).counts).toMatchObject({ courses: 1 });
  });

  it('a deleted account’s address leaves the staged rows, and the apply does not bring it back', async () => {
    const w = await school();
    const gone = await createUser({ email: 'gone@example.edu' });
    const run = await checked(w, TERM, [...course('A', 1), row('A', 'student', gone.email, { name: 'G', student_no: 'G1' })]);
    expect((await call('DELETE', '/me', { headers: await bearer(gone) })).status).toBe(204);
    expect(await count(`SELECT COUNT(*) AS n FROM import_rows WHERE email = ? OR name = 'G' OR student_no = 'G1'`, gone.email)).toBe(0);
    const done = await applied(w, run);
    expect(await emailsIn(done.courses?.[0]?.course_id ?? '')).toEqual(['as0@example.edu']);
    expect(await count(`SELECT COUNT(*) AS n FROM users WHERE email = ? AND deleted_at IS NULL`, gone.email)).toBe(0);
  });

  it('an account deleted before the check is not in the preview', async () => {
    const w = await school();
    const gone = await createUser({ email: 'early@example.edu' });
    const rows = [...course('A', 1), row('A', 'student', gone.email)];
    const run = await start(w, rows.length);
    await ok(w, 'PUT', at(w, `/${run.id}/rows`), { rows: rows.map((r, i) => ({ n: i + 1, ...r })) });
    expect((await call('DELETE', '/me', { headers: await bearer(gone) })).status).toBe(204);
    await ok(w, 'POST', at(w, `/${run.id}/check`));
    await drive(w.env, run.id);
    expect((await ok<RunJson>(w, 'GET', at(w, `/${run.id}`))).counts).toMatchObject({ added: 1, errors: 0 });
  });

  it('a school takes its imports with it', async () => {
    const w = await school();
    const empty = await createSchool();
    await d1
      .prepare(
        `INSERT INTO import_runs (id, school_id, term, status, expected_rows, created_by, created_at, updated_at) VALUES (?, ?, '1', 'collecting', 1, 'x', 0, 0)`,
      )
      .bind(uuidv7(), empty)
      .run();
    const root = await createUser({ role: 'admin', adminScope: 'super' });
    expect((await call('DELETE', `/admin/schools/${empty}`, { headers: await bearer(root), env: w.env })).status).toBe(204);
    expect(await count(`SELECT COUNT(*) AS n FROM import_runs WHERE school_id = ?`, empty)).toBe(0);
  });
});
