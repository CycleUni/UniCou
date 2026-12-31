/**
 * The check of an import run (SDD §22.116): the staged rows against the live courses, in SQL, in one transaction and a fixed number of
 * statements however large the school is. It says, for every row and course, what `syncRoster` would do, by the rules and error keys of
 * `previewCourse` (rosterSync.ts; test/services/importCheck.test.ts holds the two together). Live tables are only read: nothing locks them.
 *
 * Rows are taken in the order the sync takes them: courses by their first row, in a course its teachers, then TAs, then students. An
 * account that an earlier row would make or promote is seen by the later ones, as in the sync.
 */
import { eq, sql, type SQL } from 'drizzle-orm';
import { createDb, raw, runBatch, schools, type Statement } from '../../../db';
import type { Env } from '../../../env';
import { POLICY } from '../../../lib/policy';
import { now } from '../../../lib/time';
import { uniauthEnabled } from '../../accounts/uniauth';
import { NOT_OURS } from '../rosterSync';
import { schoolDomains } from '../staffRules';

export interface CheckedRun {
  id: string;
  schoolId: string;
  term: string;
  anyTeacher: boolean;
  /** The step's claim on the run: the check writes nothing once it is gone (cancelled, or taken over). */
  lease: string;
}

/** JS counts a character outside the Basic Plane as two; the limits of names and numbers do. */
const jsLength = (v: SQL) => sql`(2 * length(${v}) - length(regexp_replace(${v}, '[\\U00010000-\\U0010FFFF]', '', 'g')))`;
const key = (no: SQL) => sql`upper(btrim(${no}))`;

/** Whose addresses may be made a teacher (rosterSync.vouchesFor), as a condition on `[email]`. */
async function vouchedSql(env: Env, run: CheckedRun, email: SQL): Promise<SQL> {
  if (run.anyTeacher || !uniauthEnabled(env)) return sql`TRUE`;
  const [school] = await createDb(env.UNICOU_DB).select().from(schools).where(eq(schools.id, run.schoolId)).limit(1);
  const domains = school === undefined ? [] : [...schoolDomains(school), school.uniauthStudentDomain ?? ''].filter((d) => d !== '');
  return sql`EXISTS (SELECT 1 FROM jsonb_array_elements_text(${JSON.stringify(domains)}::jsonb) AS d
    WHERE right(${email}, length(d) + 1) IN ('@' || d, '.' || d))`;
}

export async function checkRun(env: Env, run: CheckedRun): Promise<void> {
  const vouched = await vouchedSql(env, run, sql`r.email`);
  const db = createDb(env.UNICOU_DB);
  /** The run, while this step still owns it. */
  const mine = sql`(SELECT id FROM import_runs WHERE id = ${run.id} AND status = 'checking' AND lease = ${run.lease})`;
  const temp = (name: string, select: SQL) => raw(sql`CREATE TEMPORARY TABLE ${sql.raw(name)} ON COMMIT DROP AS ${select}`);
  const index = (on: string) => raw(sql`CREATE INDEX ON ${sql.raw(on)}`);
  const analyze = (name: string) => raw(sql`ANALYZE ${sql.raw(name)}`);
  const full = sql`(c.students > ${POLICY.ROSTER_MAX})`;

  const statements: [Statement, ...Statement[]] = [
    // Compiling these plans costs more than it saves (0.6 s of a statement over 60,000 rows).
    raw(sql`SET LOCAL jit = off`),
    // Held until the commit, so a cancel waits for the check and then applies to what it found.
    raw(sql`SELECT id FROM import_runs WHERE id = ${run.id} FOR UPDATE`),
    // Every member row, with the account behind its address. A blank address: its account was deleted since the upload (forgetAddress).
    temp(
      't_row',
      sql`SELECT r.n, r.course_code AS code, r.course_title AS title, r.role, r.email, r.name,
          CASE r.role WHEN 'teacher' THEN 0 WHEN 'ta' THEN 1 ELSE 2 END AS phase,
          nullif(btrim(r.student_no), '') AS no, u.role AS acct, coalesce(u.is_banned, 0) AS banned, ${vouched} AS vouched,
          min(r.n) OVER (PARTITION BY r.course_code) AS seq
        FROM import_rows r LEFT JOIN users u ON u.email = r.email AND u.deleted_at IS NULL
        WHERE r.run_id = ${mine} AND r.n > 0 AND r.kind = 'member' AND r.email <> ''`,
    ),
    analyze('t_row'),
    // Every course of the rows. refused: it does not exist and nobody may be made its teacher.
    temp(
      't_course',
      sql`SELECT x.code, x.seq, x.students, f.title, c.id AS cid, c.id IS NULL AS is_new, (c.id IS NULL AND NOT x.has_teacher) AS refused,
          EXISTS (SELECT 1 FROM roster_freezes z WHERE z.course_id = c.id AND z.unfrozen_at IS NULL) AS frozen
        FROM (SELECT code, min(seq) AS seq, count(*) FILTER (WHERE role = 'student') AS students,
                bool_or(role = 'teacher' AND (vouched OR coalesce(acct, 'student') NOT IN ('student', 'ta'))) AS has_teacher
              FROM t_row GROUP BY code) x
        JOIN t_row f ON f.n = x.seq
        LEFT JOIN courses c ON c.school_id = ${run.schoolId} AND c.external_key = ${`${run.term}|`} || x.code AND c.deleted_at IS NULL`,
    ),
    index('t_course (code)'),
    analyze('t_course'),
    // The members of the courses that exist ...
    temp(
      't_member',
      sql`SELECT c.code, u.email, u.id AS user_id, u.display_name, m.course_role, m.status, m.joined_via, m.auditing, m.student_no,
          m.student_no_state
        FROM t_course c JOIN course_members m ON m.course_id = c.cid JOIN users u ON u.id = m.user_id`,
    ),
    // ... and of the new ones: the teacher each would be created with.
    raw(sql`INSERT INTO t_member (code, email, course_role, status, joined_via, auditing)
      SELECT DISTINCT ON (r.code) r.code, r.email, 'owner', 'active', 'owner', 0
      FROM t_row r JOIN t_course c ON c.code = r.code
      WHERE c.is_new AND r.role = 'teacher' AND (r.vouched OR coalesce(r.acct, 'student') NOT IN ('student', 'ta'))
      ORDER BY r.code, r.n`),
    index('t_member (code, email)'),
    analyze('t_member'),
    // Each row with its course and its place in it; e1 and dup are what a student row is wrong in by itself.
    temp(
      't_x',
      sql`SELECT q.*, (row_number() OVER (PARTITION BY q.code, q.email, q.role = 'student' AND q.e1 IS NULL ORDER BY q.n) > 1
            AND q.role = 'student' AND q.e1 IS NULL) AS dup,
          NULL::text AS err, FALSE AS adds, FALSE AS cand
        FROM (SELECT r.*, c.cid, c.frozen, c.students, c.refused, m.course_role AS m_role, m.status AS m_status, m.auditing AS m_auditing,
            (r.role = 'teacher' AND NOT r.vouched AND coalesce(r.acct, 'student') IN ('student', 'ta')) AS not_ours,
            row_number() OVER (ORDER BY r.seq, r.phase, r.n) AS ord,
            CASE WHEN r.role = 'student' AND NOT ${full} THEN
              CASE WHEN ${jsLength(sql`r.name`)} > 50 THEN 'roster.validation.nameTooLong'
                   WHEN ${jsLength(sql`r.no`)} > 20 THEN 'roster.validation.studentNoInvalid' END
            END AS e1
          FROM t_row r JOIN t_course c ON c.code = r.code LEFT JOIN t_member m ON m.code = r.code AND m.email = r.email) q`,
    ),
    index('t_x (n)'),
    index('t_x (email)'),
    index('t_x (code, email)'),
    analyze('t_x'),
    // What the run does with each address: where it is first listed as teacher, as TA, and as a student who could be added.
    temp(
      't_email',
      sql`SELECT email, min(ord) FILTER (WHERE role = 'teacher' AND NOT not_ours) AS teach, min(ord) FILTER (WHERE role = 'ta') AS ta,
          min(ord) FILTER (WHERE role = 'student' AND students <= ${POLICY.ROSTER_MAX} AND e1 IS NULL AND NOT dup
            AND m_status IS DISTINCT FROM 'active' AND NOT frozen) AS stud
        FROM t_x WHERE NOT refused GROUP BY email`,
    ),
    index('t_email (email)'),
    analyze('t_email'),
    // Students: each row by itself. Staff, by their account or by an earlier row of the run, are no students.
    raw(sql`UPDATE t_x x SET
        err = CASE
          WHEN x.e1 IS NOT NULL THEN x.e1
          WHEN x.dup THEN 'roster.validation.duplicateEmail'
          WHEN x.m_status = 'active' THEN CASE WHEN x.m_role <> 'student' THEN 'roster.validation.isStaff' END
          WHEN coalesce(x.acct, 'student') <> 'student' OR coalesce(e.teach < x.ord, FALSE)
            OR (x.acct IS NULL AND coalesce(e.ta < x.ord, FALSE) AND NOT coalesce(e.stud < e.ta, FALSE))
            THEN 'roster.validation.notStudentAccount'
        END,
        adds = x.e1 IS NULL AND NOT x.dup AND x.m_status IS DISTINCT FROM 'active' AND coalesce(x.acct, 'student') = 'student'
          AND NOT coalesce(e.teach < x.ord, FALSE)
          AND NOT (x.acct IS NULL AND coalesce(e.ta < x.ord, FALSE) AND NOT coalesce(e.stud < e.ta, FALSE))
      FROM t_email e
      WHERE e.email = x.email AND x.role = 'student' AND x.students <= ${POLICY.ROSTER_MAX} AND NOT x.refused`),
    // Student numbers (lib/studentNo.numbersHeldTwice): held by a row that adds nobody, by an earlier row that does, or by a member.
    raw(sql`WITH held AS (
        SELECT code, ${key(sql`no`)} AS k, count(DISTINCT email) AS people, min(email) AS one FROM t_x
        WHERE role = 'student' AND students <= ${POLICY.ROSTER_MAX} AND NOT refused AND NOT adds AND no IS NOT NULL GROUP BY 1, 2
      ), taken AS (
        SELECT DISTINCT code, ${key(sql`student_no`)} AS k FROM t_member
        WHERE status = 'active' AND student_no IS NOT NULL AND student_no_state IS DISTINCT FROM 'claimed'
          AND student_no_state IS DISTINCT FROM 'conflict'
      ), a AS (
        SELECT x.n, x.code, ${key(sql`x.no`)} AS k, coalesce(h.people > 1 OR h.one <> x.email, FALSE) AS blocked
        FROM t_x x LEFT JOIN held h ON h.code = x.code AND h.k = ${key(sql`x.no`)}
        WHERE x.adds AND x.no IS NOT NULL
      ), r AS (SELECT a.*, row_number() OVER (PARTITION BY code, k, blocked ORDER BY n) AS nth FROM a)
      UPDATE t_x x SET err = 'roster.validation.duplicateStudentNo', adds = FALSE
      FROM r LEFT JOIN taken t ON t.code = r.code AND t.k = r.k
      WHERE x.n = r.n AND (r.blocked OR r.nth > 1 OR t.k IS NOT NULL)`),
    // Per course: who is there, who would join, who is no longer listed.
    temp(
      't_sum',
      sql`WITH members AS (
          SELECT code, count(*) FILTER (WHERE course_role = 'student') AS before,
            count(*) FILTER (WHERE course_role = 'student' AND joined_via = 'import' AND auditing = 0) AS imported,
            count(*) FILTER (WHERE course_role IN ('owner', 'ta')) AS staff
          FROM t_member WHERE status = 'active' GROUP BY code
        ), incoming AS (
          SELECT code, count(*) FILTER (WHERE adds) AS adds,
            count(*) FILTER (WHERE err IS NULL AND NOT adds AND m_status = 'active' AND m_role = 'student' AND m_auditing = 1) AS auditors
          FROM t_x WHERE role = 'student' AND students <= ${POLICY.ROSTER_MAX} AND NOT refused GROUP BY code
        )
        SELECT c.code, coalesce(m.before, 0) AS before, coalesce(m.imported, 0) AS imported, coalesce(m.staff, 0) AS staff,
          coalesce(i.adds, 0) AS adds, coalesce(i.auditors, 0) AS auditors,
          (NOT c.frozen AND coalesce(i.adds, 0) + coalesce(i.auditors, 0) > 0
            AND coalesce(m.before, 0) + coalesce(i.adds, 0) > ${POLICY.ROSTER_MAX}) AS full_up,
          0::bigint AS dropped
        FROM t_course c LEFT JOIN members m ON m.code = c.code LEFT JOIN incoming i ON i.code = c.code`,
    ),
    index('t_sum (code)'),
    temp(
      't_drop',
      sql`SELECT m.code, m.email, m.display_name, m.student_no FROM t_member m
        WHERE m.status = 'active' AND m.course_role = 'student' AND m.joined_via = 'import' AND m.auditing = 0
          AND NOT EXISTS (SELECT 1 FROM t_x x WHERE x.code = m.code AND x.email = m.email AND x.role = 'student')`,
    ),
    raw(sql`UPDATE t_sum s SET dropped = d.n FROM (SELECT code, count(*) AS n FROM t_drop GROUP BY code) d WHERE d.code = s.code`),
    // A student row that makes an account: one that is added, in a course that takes students.
    raw(sql`UPDATE t_email e SET stud = q.stud
      FROM (SELECT x.email, min(x.ord) FILTER (WHERE x.adds AND NOT c.frozen AND NOT s.full_up) AS stud
        FROM t_x x JOIN t_course c ON c.code = x.code JOIN t_sum s ON s.code = x.code WHERE x.role = 'student' GROUP BY x.email) q
      WHERE q.email = e.email`),
    // Teachers and TAs (rosterSync previewCourse), before the staff limit.
    raw(sql`UPDATE t_x x SET err = q.err, cand = q.err IS NULL AND NOT coalesce(x.m_status = 'active' AND x.m_role IN ('owner', 'ta'), FALSE)
      FROM (SELECT t.n, CASE
          WHEN t.not_ours THEN ${NOT_OURS}
          WHEN t.refused THEN NULL
          WHEN t.role = 'teacher' THEN CASE
            WHEN t.banned = 1 THEN 'teachers.errNoAccount'
            WHEN coalesce(t.acct, 'teacher') NOT IN ('teacher', 'student', 'ta') THEN 'teachers.errNotTeacher'
            WHEN t.m_status = 'active' AND t.m_role = 'owner' THEN NULL
            WHEN t.m_role = 'student' THEN 'tas.errNotEligible'
          END
          ELSE CASE
            WHEN (CASE WHEN e.teach < t.ord AND coalesce(t.acct, 'student') IN ('student', 'ta') THEN 'teacher'
                       WHEN t.acct IS NOT NULL THEN t.acct WHEN e.stud < e.ta THEN 'student' ELSE 'ta' END) NOT IN ('ta', 'teacher')
              THEN 'tas.errNotEligible'
            WHEN t.m_status = 'active' THEN CASE WHEN t.m_role NOT IN ('owner', 'ta') THEN 'tas.errNotEligible' END
            WHEN t.m_role <> 'ta' THEN 'tas.errNotEligible'
          END
        END AS err
        FROM t_x t LEFT JOIN t_email e ON e.email = t.email WHERE t.role <> 'student') q
      WHERE q.n = x.n`),
    // Course staff limit: the addresses that need a seat, in order.
    raw(sql`WITH wanted AS (SELECT code, email, min(ord) AS ord FROM t_x WHERE cand AND NOT refused GROUP BY code, email),
        ranked AS (SELECT code, email, row_number() OVER (PARTITION BY code ORDER BY ord) AS nth FROM wanted)
      UPDATE t_x x SET err = 'courses.errStaffLimit', cand = FALSE
      FROM ranked r JOIN t_sum s ON s.code = r.code
      WHERE x.cand AND x.code = r.code AND x.email = r.email AND r.nth > ${POLICY.COURSE_STAFF_MAX} - s.staff`),
    // Listed as a teacher and as a TA: the teacher's seat is the TA's too.
    raw(sql`UPDATE t_x x SET err = NULL, cand = FALSE WHERE x.role = 'ta' AND NOT x.refused AND EXISTS
      (SELECT 1 FROM t_x t WHERE t.code = x.code AND t.email = x.email AND t.role = 'teacher' AND t.err IS NULL AND NOT t.not_ours)`),
    // A student row of somebody who becomes this course's staff.
    raw(sql`UPDATE t_x x SET err = 'roster.validation.isStaff' WHERE x.role = 'student' AND x.err = 'roster.validation.notStudentAccount'
      AND EXISTS (SELECT 1 FROM t_x t WHERE t.code = x.code AND t.email = x.email AND t.role <> 'student' AND t.err IS NULL)`),
    // Courses in which staff change: a new seat, a promotion, or a school's word for a self-declared teacher (SDD §22.108).
    temp(
      't_staff',
      sql`SELECT x.code, count(DISTINCT x.email) AS n FROM t_x x
        WHERE x.role <> 'student' AND x.err IS NULL AND NOT x.refused AND (
          x.cand
          OR (x.role = 'teacher' AND (NOT coalesce(x.m_status = 'active' AND x.m_role = 'owner', FALSE)
            OR x.acct IN ('student', 'ta')
            OR (x.vouched AND x.acct = 'teacher'
              AND EXISTS (SELECT 1 FROM users u JOIN self_teachers s ON s.user_id = u.id WHERE u.email = x.email AND u.deleted_at IS NULL)))))
        GROUP BY x.code`,
    ),
    index('t_staff (code)'),
    raw(sql`UPDATE import_rows r SET action = CASE WHEN x.err IS NOT NULL THEN 'error' ELSE 'add' END, error = x.err
      FROM (SELECT t.n, t.err, t.cand, t.adds, t.role, row_number() OVER (PARTITION BY t.code, t.email, t.cand ORDER BY t.ord) AS nth,
              row_number() OVER (PARTITION BY t.code, t.email, t.role = 'student' ORDER BY t.ord) AS first_as_staff,
              -- The teacher a new course is created with already has their seat in t_member: listed all the same.
              (c.is_new AND t.role = 'teacher' AND t.m_role = 'owner') AS owner,
              c.frozen, s.full_up FROM t_x t JOIN t_course c ON c.code = t.code JOIN t_sum s ON s.code = t.code) x
      WHERE r.run_id = ${mine} AND r.n = x.n
        AND (x.err IS NOT NULL OR (x.role = 'student' AND x.adds AND NOT x.frozen AND NOT x.full_up) OR (x.cand AND x.nth = 1)
          OR (x.owner AND x.first_as_staff = 1))`),
    // The removals, as rows of their own: the apply step removes nobody who is not among them.
    raw(sql`INSERT INTO import_rows (run_id, n, course_code, course_title, role, email, name, student_no, action)
      SELECT ${run.id}, -row_number() OVER (ORDER BY d.code, d.email), d.code, c.title, 'student', d.email, d.display_name, d.student_no,
        'remove'
      FROM t_drop d JOIN t_course c ON c.code = d.code WHERE NOT c.frozen AND EXISTS ${mine}`),
    raw(sql`INSERT INTO import_courses (run_id, code, title, course_id, state, seq, added, removed, changed, imported, row_errors,
        errors_json, over_share)
      SELECT ${run.id}, v.code, v.title, v.cid,
        CASE WHEN v.refused THEN 'refused' WHEN v.is_new THEN 'new'
          WHEN v.added + v.removed + v.changed > 0 OR (v.frozen AND v.adds + v.auditors + v.dropped > 0) THEN 'changed'
          ELSE 'unchanged' END,
        v.seq, v.added, v.removed, v.changed, v.imported, v.row_errors,
        to_jsonb(array_remove(ARRAY[
          CASE WHEN v.refused THEN 'schools.validation.rosterNoTeacher' END,
          CASE WHEN NOT v.refused AND v.students > ${POLICY.ROSTER_MAX} THEN 'common.errValidation' END,
          CASE WHEN v.full_up THEN 'courses.errRosterFull' END,
          CASE WHEN v.frozen AND v.adds + v.auditors + v.dropped > 0 THEN 'roster.errFrozen' END
        ], NULL))::text,
        CASE WHEN v.imported >= ${POLICY.SCHOOL_IMPORT_GUARD_COURSE_MIN}
          AND v.removed > v.imported * ${POLICY.SCHOOL_IMPORT_GUARD_COURSE_SHARE}::numeric THEN 1 ELSE 0 END
      FROM (SELECT c.code, c.title, c.cid, c.is_new, c.refused, c.frozen, c.seq, c.students, s.adds, s.auditors, s.dropped, s.imported,
          s.full_up,
          CASE WHEN c.frozen OR s.full_up THEN 0 ELSE s.adds END AS added,
          CASE WHEN c.frozen THEN 0 ELSE s.dropped END AS removed,
          coalesce(f.n, 0) + CASE WHEN c.frozen OR s.full_up THEN 0 ELSE s.auditors END AS changed,
          (SELECT count(*) FROM t_x x WHERE x.code = c.code AND x.err IS NOT NULL) AS row_errors
        FROM t_course c JOIN t_sum s ON s.code = c.code LEFT JOIN t_staff f ON f.code = c.code) v
      WHERE EXISTS ${mine}`),
    // Courses of the term that the rows do not name: reported, never touched.
    raw(sql`INSERT INTO import_courses (run_id, code, title, course_id, state, seq, imported)
      SELECT ${run.id}, substr(c.external_key, ${run.term.length + 2}), c.title, c.id, 'missing', 0,
        (SELECT count(*) FROM course_members m WHERE m.course_id = c.id AND m.status = 'active' AND m.course_role = 'student'
           AND m.joined_via = 'import' AND m.auditing = 0)
      FROM courses c
      WHERE c.school_id = ${run.schoolId} AND c.external_key IS NOT NULL AND starts_with(c.external_key, ${`${run.term}|`})
        AND c.deleted_at IS NULL AND c.archived_at IS NULL AND EXISTS ${mine}
        AND NOT EXISTS (SELECT 1 FROM t_course t WHERE t.cid = c.id)
      ON CONFLICT DO NOTHING`),
    // The list a person reads: problems first, then by code. Courses with nothing to say are not in it.
    raw(sql`UPDATE import_courses c SET pos = p.pos FROM (
        SELECT code, row_number() OVER (ORDER BY (row_errors > 0 OR errors_json <> '[]' OR over_share = 1
            OR state IN ('refused', 'missing')) DESC, code) AS pos
        FROM import_courses WHERE run_id = ${run.id}
          AND (state <> 'unchanged' OR row_errors > 0 OR errors_json <> '[]')) p
      WHERE c.run_id = ${mine} AND c.code = p.code`),
    // The run: its numbers, and whether a guard holds it for a person.
    raw(sql`WITH t AS (
        SELECT count(*) FILTER (WHERE state <> 'missing') AS courses, count(*) FILTER (WHERE state = 'new') AS new,
          count(*) FILTER (WHERE state = 'changed') AS changed, count(*) FILTER (WHERE state = 'unchanged') AS unchanged,
          count(*) FILTER (WHERE state = 'refused') AS refused, count(*) FILTER (WHERE state = 'missing') AS missing,
          coalesce(sum(added), 0) AS added, coalesce(sum(removed), 0) AS removed, coalesce(sum(imported), 0) AS imported,
          coalesce(sum(row_errors + jsonb_array_length(errors_json::jsonb)), 0) AS errors, coalesce(max(over_share), 0) AS over_share
        FROM import_courses WHERE run_id = ${run.id}
      ), h AS (
        SELECT array_remove(ARRAY[
            CASE WHEN r.expected_rows = 0 THEN 'empty' END,
            CASE WHEN t.missing > 0 THEN 'missing_courses' END,
            CASE WHEN t.over_share = 1 THEN 'course_share' END,
            CASE WHEN t.removed > t.imported * ${POLICY.SCHOOL_IMPORT_GUARD_SCHOOL_SHARE}::numeric THEN 'school_share' END
          ], NULL) AS held, r.expected_rows, t.*
        FROM t, import_runs r WHERE r.id = ${run.id}
      )
      UPDATE import_runs r SET
        status = CASE WHEN cardinality(h.held) = 0 THEN 'ready' ELSE 'held' END,
        held_json = CASE WHEN cardinality(h.held) = 0 THEN NULL ELSE to_jsonb(h.held)::text END,
        counts_json = jsonb_build_object('rows', h.expected_rows, 'courses', h.courses, 'new', h.new, 'changed', h.changed,
          'unchanged', h.unchanged, 'refused', h.refused, 'missing', h.missing, 'added', h.added, 'removed', h.removed,
          'errors', h.errors, 'imported', h.imported)::text,
        lease = NULL, lease_until = NULL, attempts = 0, updated_at = ${now()}
      FROM h WHERE r.id = ${mine}`),
  ];
  await runBatch(db, statements);
}
