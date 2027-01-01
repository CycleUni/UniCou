/**
 * Import runs of a school as its console sees them (SDD §22.116): start a file run, send its rows, have it checked, read the result,
 * apply or cancel. Every statement names the school, so another school's run is not there (404). Each write is one statement that says in
 * its WHERE what it needs, so two people, or one person twice, cannot do a thing twice; only when it wrote nothing is a second read made to
 * say why.
 */
import { sql, type SQL } from 'drizzle-orm';
import { createDb, rowsOf, type ImportRunStatus } from '../../../db';
import type { Env } from '../../../env';
import { AppError } from '../../../lib/errors';
import { uuidv7 } from '../../../lib/ids';
import { POLICY } from '../../../lib/policy';
import { jsonCol, jsonRows } from '../../../lib/sql';
import { now } from '../../../lib/time';
import type { RequestMeta } from '../../admin/audit';
import { uniauthEnabled } from '../../accounts/uniauth';
import type { ImportRowInput } from '../../../schemas/imports';
import { auditFrom, OPEN_STATES } from './store';

const COURSES_PAGE = 50;
const PEOPLE_PAGE = 200;

interface RunRow {
  id: string;
  term: string;
  file_name: string | null;
  status: ImportRunStatus;
  expected_rows: number;
  held_json: string | null;
  counts_json: string | null;
  error: string | null;
  created_by: string;
  created_at: number;
  applied_by: string | null;
  applied_at: number | null;
  ended_at: number | null;
  updated_at: number;
  any_teacher: number;
}

/** A run nobody came back to is over before the daily job says so: it can no longer be applied. */
const statusOf = (r: RunRow): ImportRunStatus =>
  (r.status === 'collecting' || r.status === 'ready' || r.status === 'held') && r.updated_at <= now() - POLICY.SCHOOL_IMPORT_UNFINISHED_TTL
    ? 'cancelled'
    : r.status;

const toRun = (r: RunRow) => ({
  id: r.id,
  term: r.term,
  file_name: r.file_name,
  status: statusOf(r),
  expected_rows: r.expected_rows,
  held: r.held_json === null ? [] : (JSON.parse(r.held_json) as string[]),
  counts: r.counts_json === null ? null : (JSON.parse(r.counts_json) as Record<string, number>),
  error: r.error,
  created_by: r.created_by,
  created_at: r.created_at,
  applied_by: r.applied_by,
  applied_at: r.applied_at,
  ended_at: r.ended_at,
});
export type ImportRunJson = ReturnType<typeof toRun>;

async function findRun(env: Env, schoolId: string, runId: string): Promise<RunRow> {
  const [row] = await rowsOf<RunRow>(
    createDb(env.UNICOU_DB),
    sql`SELECT * FROM import_runs WHERE id = ${runId} AND school_id = ${schoolId}`,
  );
  if (row === undefined) throw new AppError('common.errNotFound');
  return row;
}

const wrongState = (status: ImportRunStatus) => new AppError('admin.errImportState', { extra: { status } });

/** Has the step runner look at the run now. Also how a repeated press revives a run whose wake was lost. */
export async function wakeRunner(env: Env, runId: string): Promise<void> {
  await env.UNICOU_IMPORT_RUNNER.get(env.UNICOU_IMPORT_RUNNER.idFromName(runId)).wake(runId);
}

export async function createRun(
  env: Env,
  schoolId: string,
  actorId: string,
  input: { term: string; file_name: string; rows: number },
  meta: RequestMeta = {},
): Promise<ImportRunJson> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const runId = uuidv7();
  // A run nobody came back to makes room for the next one at once; the cleanup job does the same daily.
  const [made] = await rowsOf<RunRow>(
    db,
    sql`WITH stale AS (
        UPDATE import_runs SET status = 'cancelled', ended_at = ${t}, updated_at = ${t}
        WHERE school_id = ${schoolId} AND status IN ('collecting', 'ready', 'held') AND updated_at <= ${t - POLICY.SCHOOL_IMPORT_UNFINISHED_TTL}
        RETURNING id
      ), made AS (
      INSERT INTO import_runs (id, school_id, term, file_name, status, expected_rows, created_by, created_at, updated_at)
      SELECT ${runId}, s.id, ${input.term}, ${input.file_name}, 'collecting', ${input.rows}, ${actorId}, ${t}, ${t}
      FROM schools s, (SELECT count(*) FROM stale) x WHERE s.id = ${schoolId}
      ON CONFLICT (school_id) WHERE status IN ${OPEN_STATES} DO NOTHING
      RETURNING *
      ), logged AS (${auditFrom(sql`made`, { ...meta, actorId, schoolId, runId, action: 'school.import_start', details: { rows: input.rows } })})
      SELECT * FROM made`,
  );
  if (made !== undefined) return toRun(made);
  const [open] = await rowsOf<{ id: string }>(
    db,
    sql`SELECT id FROM import_runs WHERE school_id = ${schoolId} AND status IN ${OPEN_STATES}`,
  );
  if (open === undefined) throw new AppError('common.errNotFound');
  throw new AppError('admin.errImportRunExists', { extra: { run_id: open.id } });
}

/** A chunk of rows, by their numbers: sending it again changes nothing. Only who started the run sends them. */
export async function putRows(
  env: Env,
  schoolId: string,
  runId: string,
  actorId: string,
  rows: ImportRowInput[],
): Promise<{ added: number }> {
  const highest = rows.reduce((n, r) => Math.max(n, r.n), 0);
  const list = jsonRows(JSON.stringify(rows), 'j', [
    'n',
    'course_code:text',
    'course_title:text',
    'role:text',
    'email:text',
    'name:text',
    'student_no:text',
  ]);
  const col = (name: string) => jsonCol('j', name);
  // FOR SHARE: the check cannot start in the middle of a chunk.
  const [run] = await rowsOf<{ status: ImportRunStatus; created_by: string; expected_rows: number; added: number }>(
    createDb(env.UNICOU_DB),
    sql`WITH r AS (
        SELECT id, status, created_by, expected_rows FROM import_runs WHERE id = ${runId} AND school_id = ${schoolId} FOR SHARE
      ), ins AS (
        INSERT INTO import_rows (run_id, n, course_code, course_title, role, email, name, student_no)
        SELECT r.id, ${col('n')}, ${col('course_code')}, ${col('course_title')}, ${col('role')}, ${col('email')}, ${col('name')},
          ${col('student_no')}
        FROM r, ${list}
        WHERE r.status = 'collecting' AND r.created_by = ${actorId} AND r.expected_rows >= ${highest}
        ON CONFLICT DO NOTHING
        RETURNING 1
      )
      SELECT status, created_by, expected_rows, (SELECT count(*) FROM ins) AS added FROM r`,
  );
  if (run === undefined) throw new AppError('common.errNotFound');
  if (run.status !== 'collecting') throw wrongState(run.status);
  if (run.created_by !== actorId) throw new AppError('common.errForbidden');
  if (highest > run.expected_rows)
    throw new AppError('common.errValidation', { extra: { fields: { rows: 'common.validation.invalid_value' } } });
  return { added: run.added };
}

/** All rows are in: compare them with the courses. [platform]: the caller is a platform admin, who may make anybody a teacher. */
export async function startCheck(env: Env, schoolId: string, runId: string, actorId: string, platform: boolean): Promise<ImportRunJson> {
  const db = createDb(env.UNICOU_DB);
  const anyTeacher = platform && uniauthEnabled(env);
  const [started] = await rowsOf<RunRow>(
    db,
    sql`UPDATE import_runs r SET status = 'checking', any_teacher = ${anyTeacher ? 1 : 0}, updated_at = ${now()}
      WHERE r.id = ${runId} AND r.school_id = ${schoolId} AND r.status = 'collecting' AND r.created_by = ${actorId}
        AND r.expected_rows = (SELECT count(*) FROM import_rows w WHERE w.run_id = r.id AND w.n > 0)
      RETURNING *`,
  );
  const run = started ?? (await findRun(env, schoolId, runId));
  if (started === undefined) {
    if (run.status === 'collecting') {
      if (run.created_by !== actorId) throw new AppError('common.errForbidden');
      const [got] = await rowsOf<{ n: number }>(db, sql`SELECT count(*) AS n FROM import_rows WHERE run_id = ${runId} AND n > 0`);
      throw new AppError('admin.errImportIncomplete', { extra: { received: got?.n ?? 0, expected: run.expected_rows } });
    }
    // Pressed again: the check is already under way or done.
    if (run.status !== 'checking' && run.status !== 'ready' && run.status !== 'held') throw wrongState(run.status);
  }
  if (run.status === 'checking') await wakeRunner(env, runId);
  return toRun(run);
}

/**
 * Apply what the preview showed. A held run needs `acceptHeld`; one a platform admin checked, a platform admin. A second press, or a second
 * person, finds it applying or done and changes nothing.
 */
export async function applyRun(
  env: Env,
  schoolId: string,
  runId: string,
  actor: { id: string; platform: boolean },
  acceptHeld: boolean,
  meta: RequestMeta,
): Promise<ImportRunJson> {
  const t = now();
  const states = acceptHeld ? sql`('ready', 'held')` : sql`('ready')`;
  const platform = actor.platform || !uniauthEnabled(env);
  const [applied] = await rowsOf<RunRow>(
    createDb(env.UNICOU_DB),
    sql`WITH u AS (
        UPDATE import_runs SET status = 'applying', applied_by = ${actor.id}, applied_at = ${t}, updated_at = ${t}, attempts = 0,
          lease = NULL, lease_until = NULL
        WHERE id = ${runId} AND school_id = ${schoolId} AND status IN ${states}
          AND updated_at > ${t - POLICY.SCHOOL_IMPORT_UNFINISHED_TTL} AND (any_teacher = 0 OR ${platform ? 1 : 0} = 1)
        RETURNING *
      ), a AS (${auditFrom(sql`u`, {
        ...meta,
        actorId: actor.id,
        schoolId,
        runId,
        action: 'school.import_apply',
        details: acceptHeld ? { accept_held: true } : {},
      })})
      SELECT * FROM u`,
  );
  const run = applied ?? (await findRun(env, schoolId, runId));
  if (applied === undefined && run.status !== 'applying' && run.status !== 'done') {
    if (run.status === 'held' && !acceptHeld)
      throw new AppError('admin.errImportHeld', { extra: { held: JSON.parse(run.held_json ?? '[]') as string[] } });
    if ((run.status === 'ready' || run.status === 'held') && run.any_teacher === 1 && !platform)
      throw new AppError('admin.errImportPlatformOnly');
    // Too old counts as cancelled: what the preview showed is a day old.
    throw wrongState(run.status === 'ready' || run.status === 'held' ? 'cancelled' : run.status);
  }
  if (run.status === 'applying') await wakeRunner(env, runId);
  return toRun(run);
}

/** Only before applying: a run that started goes to its end, so that no school is left half imported by a press. */
export async function cancelRun(env: Env, schoolId: string, runId: string, actorId: string, meta: RequestMeta): Promise<ImportRunJson> {
  const t = now();
  const [cancelled] = await rowsOf<RunRow>(
    createDb(env.UNICOU_DB),
    sql`WITH u AS (
        UPDATE import_runs SET status = 'cancelled', ended_at = ${t}, updated_at = ${t}, lease = NULL, lease_until = NULL
        WHERE id = ${runId} AND school_id = ${schoolId} AND status IN ('collecting', 'checking', 'ready', 'held')
        RETURNING *
      ), a AS (${auditFrom(sql`u`, { ...meta, actorId, schoolId, runId, action: 'school.import_cancel', details: {} })})
      SELECT * FROM u`,
  );
  const run = cancelled ?? (await findRun(env, schoolId, runId));
  if (cancelled === undefined && run.status !== 'cancelled') throw wrongState(run.status);
  return toRun(run);
}

export async function listRuns(env: Env, schoolId: string): Promise<ImportRunJson[]> {
  const rows = await rowsOf<RunRow>(
    createDb(env.UNICOU_DB),
    sql`SELECT * FROM import_runs WHERE school_id = ${schoolId} ORDER BY created_at DESC, id DESC LIMIT 30`,
  );
  return rows.map(toRun);
}

interface CourseJson {
  pos: number;
  code: string;
  title: string;
  course_id: string | null;
  state: 'new' | 'changed' | 'unchanged' | 'refused' | 'missing';
  added: number;
  removed: number;
  imported: number;
  row_errors: number;
  errors: string[];
  over_share: boolean;
  result: 'done' | 'failed' | null;
  result_added: number | null;
  result_removed: number | null;
  result_errors: number | null;
  result_error: string | null;
}

/** One run with a page of its courses (problems first) and, while it is applying, how far it is. One statement. */
export async function getRun(env: Env, schoolId: string, runId: string, cursor: number) {
  const [row] = await rowsOf<RunRow & { courses: CourseJson[] | string | null; done: number; todo: number }>(
    createDb(env.UNICOU_DB),
    sql`SELECT r.*,
        (SELECT jsonb_agg(c ORDER BY c.pos) FROM (
          SELECT pos, code, title, course_id, state, added, removed, imported, row_errors, errors_json::jsonb AS errors,
            over_share = 1 AS over_share, result, result_added, result_removed, result_errors, result_error
          FROM import_courses WHERE run_id = r.id AND pos > ${cursor} ORDER BY pos LIMIT ${COURSES_PAGE + 1}) c)::text AS courses,
        (SELECT count(*) FROM import_courses WHERE run_id = r.id AND state IN ('new', 'changed') AND result IS NOT NULL) AS done,
        (SELECT count(*) FROM import_courses WHERE run_id = r.id AND state IN ('new', 'changed')) AS todo
      FROM import_runs r WHERE r.id = ${runId} AND r.school_id = ${schoolId}`,
  );
  if (row === undefined) throw new AppError('common.errNotFound');
  const courses = JSON.parse(typeof row.courses === 'string' ? row.courses : '[]') as CourseJson[];
  const page = courses.slice(0, COURSES_PAGE);
  return {
    ...toRun(row),
    progress: { done: row.done, total: row.todo },
    courses: page.map(({ pos: _, ...c }) => c),
    next_cursor: courses.length > COURSES_PAGE ? (page.at(-1)?.pos ?? null) : null,
  };
}

interface PersonRow {
  code: string;
  n: number | null;
  action: 'add' | 'remove' | 'error' | null;
  role: string | null;
  email: string | null;
  name: string | null;
  student_no: string | null;
  error: string | null;
}

/** The people of one course: removals, then the file's rows that join or are wrong. */
export async function getRunCourse(env: Env, schoolId: string, runId: string, code: string, cursor: number | undefined) {
  const after = cursor === undefined ? sql`TRUE` : sql`w.n > ${cursor}`;
  // The course stands even when nobody is listed; its row then carries no number.
  const rows = await rowsOf<PersonRow>(
    createDb(env.UNICOU_DB),
    sql`SELECT c.code, w.n, w.action, w.role, w.email, w.name, w.student_no, w.error
      FROM import_runs r JOIN import_courses c ON c.run_id = r.id AND c.code = ${code}
      LEFT JOIN import_rows w ON w.run_id = r.id AND w.course_code = c.code AND w.action IS NOT NULL AND ${after}
      WHERE r.id = ${runId} AND r.school_id = ${schoolId}
      ORDER BY w.n LIMIT ${PEOPLE_PAGE + 1}`,
  );
  if (rows.length === 0) throw new AppError('common.errNotFound');
  const listed = rows.filter((r) => r.n !== null);
  const page = listed.slice(0, PEOPLE_PAGE);
  return {
    people: page.map((r) => ({
      action: r.action,
      role: r.role,
      email: r.email,
      name: r.name,
      student_no: r.student_no,
      error: r.error,
    })),
    next_cursor: listed.length > PEOPLE_PAGE ? (page.at(-1)?.n ?? null) : null,
  };
}

const PROBLEMS_PAGE = 500;

interface ProblemRow {
  n: number | null;
  code: string | null;
  role: string | null;
  email: string | null;
  name: string | null;
  student_no: string | null;
  error: string | null;
  state: string | null;
  over_share: number | null;
}

/**
 * A page of everything wrong in a run, for the console's CSV: first the courses with a problem of their own, then the rows with one.
 * One statement; the staged rows are gone 14 days after the run ended, its courses stay.
 */
export async function getRunProblems(env: Env, schoolId: string, runId: string, part: 'courses' | 'people', cursor: number | undefined) {
  const after = (column: SQL) => (cursor === undefined ? sql`TRUE` : sql`${column} > ${cursor}`);
  // The run stands even when nothing is wrong; its row then carries no number.
  const rows = await rowsOf<ProblemRow>(
    createDb(env.UNICOU_DB),
    part === 'courses'
      ? sql`SELECT c.pos AS n, c.code, NULL AS role, NULL AS email, NULL AS name, NULL AS student_no, c.errors_json AS error, c.state,
          c.over_share
        FROM import_runs r LEFT JOIN import_courses c ON c.run_id = r.id AND c.pos IS NOT NULL AND ${after(sql`c.pos`)}
          AND (c.state IN ('missing', 'refused') OR c.errors_json <> '[]' OR c.over_share = 1)
        WHERE r.id = ${runId} AND r.school_id = ${schoolId}
        ORDER BY c.pos LIMIT ${PROBLEMS_PAGE + 1}`
      : sql`SELECT w.n, w.course_code AS code, w.role, w.email, w.name, w.student_no, w.error, NULL AS state, NULL AS over_share
        FROM import_runs r LEFT JOIN import_rows w ON w.run_id = r.id AND w.action = 'error' AND ${after(sql`w.n`)}
        WHERE r.id = ${runId} AND r.school_id = ${schoolId}
        ORDER BY w.n LIMIT ${PROBLEMS_PAGE + 1}`,
  );
  if (rows.length === 0) throw new AppError('common.errNotFound');
  const listed = rows.filter((r) => r.n !== null);
  const page = listed.slice(0, PROBLEMS_PAGE);
  return {
    problems: page.map((r) => ({
      course_code: r.code,
      role: r.role,
      email: r.email,
      name: r.name,
      student_no: r.student_no,
      errors:
        part === 'people'
          ? [r.error ?? 'common.errInternal']
          : [
              ...(r.state === 'missing' ? ['missing'] : []),
              ...(r.over_share === 1 ? ['over_share'] : []),
              ...(JSON.parse(r.error ?? '[]') as string[]),
            ],
    })),
    next_cursor: listed.length > PROBLEMS_PAGE ? (page.at(-1)?.n ?? null) : null,
  };
}
