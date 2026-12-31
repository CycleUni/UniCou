/**
 * The steps of an import run (SDD §22.116), driven by the ImportRunner Durable Object's alarm. One step at a time: the run's row holds a
 * lease, a step that died is repeated once it lapses, and repeating a step changes nothing. A check is one step; applying is one changed
 * course per step, through the roster sync's own `syncCourse`.
 */
import { sql } from 'drizzle-orm';
import { createDb, rowsOf, runBatch, raw } from '../../../db';
import type { Env } from '../../../env';
import { AppError, ERROR_CODES, type ErrorCode } from '../../../lib/errors';
import { uuidv7 } from '../../../lib/ids';
import { log } from '../../../lib/log';
import { POLICY } from '../../../lib/policy';
import { captureError } from '../../../lib/sentry';
import { jsonCol, jsonRows } from '../../../lib/sql';
import { now } from '../../../lib/time';
import { type CourseOutcome, syncCourse, type SyncRole, type SyncRow, vouchesFor } from '../rosterSync';
import { checkRun } from './check';
import { auditFrom } from './store';

interface Claimed {
  id: string;
  school_id: string;
  term: string;
  status: 'checking' | 'applying';
  any_teacher: number;
  applied_by: string | null;
  attempts: number;
}

interface NextCourse {
  code: string;
  title: string;
}

/** Errors that say nothing about the data: the same step may well succeed a moment later. */
const transient = (code: string) =>
  code === 'roster.errImportInProgress' ||
  code === 'roster.errImportConflict' ||
  (Object.hasOwn(ERROR_CODES, code) && ERROR_CODES[code as ErrorCode] >= 500);

const errorCode = (e: unknown) => (e instanceof AppError ? e.code : 'common.errInternal');

/** Does the run's next step. `next`: when to look again, null when the run waits for a person or is over. */
export async function stepRun(env: Env, runId: string): Promise<{ next: number | null }> {
  const db = createDb(env.UNICOU_DB);
  const t = now();
  const lease = uuidv7();
  const [run] = await rowsOf<Claimed>(
    db,
    sql`UPDATE import_runs SET lease = ${lease}, lease_until = ${t + POLICY.SCHOOL_IMPORT_LEASE}, attempts = attempts + 1
      WHERE id = ${runId} AND status IN ('checking', 'applying') AND (lease_until IS NULL OR lease_until <= ${t})
      RETURNING id, school_id, term, status, any_teacher, applied_by, attempts`,
  );
  if (run === undefined) {
    const [busy] = await rowsOf<{ lease_until: number | null }>(
      db,
      sql`SELECT lease_until FROM import_runs WHERE id = ${runId} AND status IN ('checking', 'applying')`,
    );
    return { next: busy === undefined ? null : (busy.lease_until ?? t) };
  }
  // A step that keeps dying without reporting it.
  if (run.attempts > POLICY.SCHOOL_IMPORT_STEP_TRIES) return fail(env, run, lease, 'common.errInternal');
  try {
    if (run.status === 'checking') {
      await checkRun(env, {
        id: run.id,
        schoolId: run.school_id,
        term: run.term,
        anyTeacher: run.any_teacher === 1,
        lease,
      });
      return { next: null };
    }
    return await applyStep(env, run, lease);
  } catch (e) {
    log('error', { msg: 'import.step_failed', run_id: run.id, attempt: run.attempts, err: errorCode(e) });
    captureError(e, { tags: { job: 'import' } });
    if (run.attempts >= POLICY.SCHOOL_IMPORT_STEP_TRIES) return fail(env, run, lease, errorCode(e));
    const next = now() + POLICY.SCHOOL_IMPORT_RETRY * 2 ** (run.attempts - 1);
    await db.execute(sql`UPDATE import_runs SET lease = NULL, lease_until = ${next} WHERE id = ${run.id} AND lease = ${lease}`);
    return { next };
  }
}

/** The run stops with its reason. Courses already done stay done: the same file again applies the rest. */
async function fail(env: Env, run: Claimed, lease: string, error: string): Promise<{ next: null }> {
  const t = now();
  await createDb(env.UNICOU_DB).execute(sql`
    WITH u AS (
      UPDATE import_runs SET status = 'failed', error = ${error}, ended_at = ${t}, updated_at = ${t}, lease = NULL, lease_until = NULL
      WHERE id = ${run.id} AND lease = ${lease}
      RETURNING id
    )
    ${auditFrom(sql`u`, {
      actorId: run.applied_by,
      schoolId: run.school_id,
      runId: run.id,
      action: 'school.import_failed',
      details: { error },
    })}`);
  return { next: null };
}

async function applyStep(env: Env, run: Claimed, lease: string): Promise<{ next: number | null }> {
  const db = createDb(env.UNICOU_DB);
  const [course] = await rowsOf<NextCourse>(
    db,
    sql`SELECT code, title FROM import_courses
      WHERE run_id = ${run.id} AND result IS NULL AND state IN ('new', 'changed') ORDER BY seq LIMIT 1`,
  );
  if (course === undefined) return finish(env, run, lease);

  const rows = await rowsOf<{ n: number; role: SyncRole; email: string; name: string | null; student_no: string | null; action: string }>(
    db,
    sql`SELECT n, role, email, name, student_no, action FROM import_rows
      WHERE run_id = ${run.id} AND course_code = ${course.code} AND kind = 'member' AND email <> '' ORDER BY n`,
  );
  const listed: SyncRow[] = rows
    .filter((r) => r.n > 0)
    .map((r) => ({
      course_code: course.code,
      course_title: course.title,
      role: r.role,
      email: r.email,
      ...(r.name === null ? {} : { name: r.name }),
      ...(r.student_no === null ? {} : { student_no: r.student_no }),
    }));
  const mayRemove = new Set(rows.filter((r) => r.action === 'remove').map((r) => r.email));
  const vouches = await vouchesFor(env, run.school_id, run.any_teacher === 1);

  let outcome: CourseOutcome;
  let thrown: string | null = null;
  try {
    outcome = await syncCourse(
      env,
      run.applied_by,
      run.school_id,
      run.term,
      course.code,
      listed,
      { schoolId: run.school_id },
      vouches,
      mayRemove,
    );
  } catch (e) {
    // What the data itself causes is the course's result; anything else is tried again.
    if (!(e instanceof AppError) || transient(e.code)) throw e;
    thrown = e.code;
    outcome = { course_code: course.code, course_id: null, created: false, added: 0, removed: 0, errors: [] };
  }
  const retry = run.attempts < POLICY.SCHOOL_IMPORT_STEP_TRIES ? outcome.errors.find((e) => transient(e.error)) : undefined;
  if (retry !== undefined) {
    // What it did do is counted now: the next try adds nothing for these.
    await db.execute(sql`UPDATE import_courses SET result_added = coalesce(result_added, 0) + ${outcome.added},
      result_removed = coalesce(result_removed, 0) + ${outcome.removed} WHERE run_id = ${run.id} AND code = ${course.code}`);
    throw new AppError(retry.error as ErrorCode);
  }
  await finishCourse(env, run, lease, course.code, outcome, thrown);
  return { next: now() };
}

/** The course's result and the rows that failed, and the run given back, in one transaction. */
async function finishCourse(env: Env, run: Claimed, lease: string, code: string, out: CourseOutcome, thrown: string | null) {
  const whole = [...new Set([...out.errors.filter((e) => e.email === '').map((e) => e.error), ...(thrown === null ? [] : [thrown])])];
  const people = [...new Map(out.errors.filter((e) => e.email !== '').map((e) => [e.email, e])).values()];
  const json = JSON.stringify(people);
  const mine = sql`EXISTS (SELECT 1 FROM import_runs WHERE id = ${run.id} AND lease = ${lease})`;
  const from = jsonRows(json, 'j', ['email:text', 'error:text']);
  await runBatch(createDb(env.UNICOU_DB), [
    raw(sql`UPDATE import_courses SET result = ${thrown === null ? 'done' : 'failed'},
        result_added = coalesce(result_added, 0) + ${out.added}, result_removed = coalesce(result_removed, 0) + ${out.removed},
        result_errors = ${out.errors.length + (thrown === null ? 0 : 1)}, result_error = ${whole[0] ?? null},
        course_id = coalesce(course_id, ${out.course_id}),
        errors_json = (SELECT coalesce(jsonb_agg(e), '[]'::jsonb)::text FROM (SELECT jsonb_array_elements(errors_json::jsonb) AS e
          UNION SELECT to_jsonb(x) FROM jsonb_array_elements_text(${JSON.stringify(whole)}::jsonb) AS x) u)
      WHERE run_id = ${run.id} AND code = ${code} AND result IS NULL AND ${mine}`),
    // Somebody an error is about who is not in the file (held back from removal) gets a row of their own, below the others.
    raw(sql`INSERT INTO import_rows (run_id, n, course_code, course_title, email, action, error)
      SELECT ${run.id}, (SELECT least(min(n), 0) FROM import_rows WHERE run_id = ${run.id}) - j.ord, c.code, c.title, ${jsonCol('j', 'email')},
        'error', ${jsonCol('j', 'error')}
      FROM import_courses c, ${from}
      WHERE c.run_id = ${run.id} AND c.code = ${code} AND ${mine} AND NOT EXISTS (SELECT 1 FROM import_rows w
        WHERE w.run_id = ${run.id} AND w.course_code = ${code} AND w.email = ${jsonCol('j', 'email')})`),
    raw(sql`UPDATE import_rows w SET action = 'error', error = ${jsonCol('j', 'error')} FROM ${from}
      WHERE w.run_id = ${run.id} AND w.course_code = ${code} AND w.email = ${jsonCol('j', 'email')} AND ${mine}`),
    raw(sql`UPDATE import_runs SET lease = NULL, lease_until = NULL, attempts = 0, updated_at = ${now()}
      WHERE id = ${run.id} AND lease = ${lease}`),
  ]);
}

async function finish(env: Env, run: Claimed, lease: string): Promise<{ next: null }> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const [sum] = await rowsOf<{ courses: number; failed: number; added: number; removed: number; errors: number }>(
    db,
    sql`SELECT count(*) FILTER (WHERE result = 'done') AS courses, count(*) FILTER (WHERE result = 'failed') AS failed,
        coalesce(sum(result_added), 0) AS added, coalesce(sum(result_removed), 0) AS removed, coalesce(sum(result_errors), 0) AS errors
      FROM import_courses WHERE run_id = ${run.id}`,
  );
  const counts = {
    applied_courses: sum?.courses ?? 0,
    failed_courses: sum?.failed ?? 0,
    applied_added: sum?.added ?? 0,
    applied_removed: sum?.removed ?? 0,
    applied_errors: sum?.errors ?? 0,
  };
  await db.execute(sql`
    WITH u AS (
      UPDATE import_runs SET status = 'done', ended_at = ${t}, updated_at = ${t}, lease = NULL, lease_until = NULL, attempts = 0,
        counts_json = (coalesce(counts_json, '{}')::jsonb || ${JSON.stringify(counts)}::jsonb)::text
      WHERE id = ${run.id} AND status = 'applying' AND lease = ${lease}
      RETURNING id
    )
    ${auditFrom(sql`u`, { actorId: run.applied_by, schoolId: run.school_id, runId: run.id, action: 'school.import_finished', details: counts })}`);
  return { next: null };
}
