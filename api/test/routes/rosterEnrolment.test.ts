import { d1 } from '../pg';
/** Add/drop (SDD §22.43, P1-17): auditing students left out of every scoring statistic, freezing the roster, difference reports. */
import { describe, expect, it } from 'vitest';
import { courseCandidates } from '../../src/services/alerts/alerts';
import { DEFAULT_ALERT_CONFIG } from '../../src/schemas/alerts';
import { rowsFor } from '../../src/services/exports/generators';
import { selectableTerms } from '../../src/services/courses/terms';
import { syncRoster, type SyncRow } from '../../src/services/schools/rosterSync';
import { now } from '../../src/lib/time';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createSchool, createUser, type TestUser } from '../helpers/fixtures';
import { drainAlarms, liveCourse, playQuestion, type LiveCourse, type Question } from '../helpers/live';

const db = d1;
const at = (lc: LiveCourse, i: number) => lc.students[i] as TestUser;

async function json<T>(res: Response | Promise<Response>, status = 200): Promise<T> {
  const r = await res;
  expect(r.status, await r.clone().text()).toBe(status);
  return r.json<T>();
}

const audit = (lc: LiveCourse, i: number, auditing: boolean) =>
  call('PATCH', `/courses/${lc.cid}/members/${at(lc, i).id}`, { headers: lc.staffHeaders, body: { auditing } });

/** A closed one-question exam: student i picks the right option when right[i]. */
async function playedExam(lc: LiveCourse, right: boolean[]): Promise<Question> {
  const q = await json<Question>(
    call('POST', `/courses/${lc.cid}/activities`, {
      headers: lc.staffHeaders,
      body: {
        kind: 'exam',
        title: 'Quiz',
        items: [{ type: 'single', prompt: 'Q', points: 10, options: [{ label: 'right', is_correct: true }, { label: 'wrong' }] }],
      },
    }),
    201,
  );
  await playQuestion(lc, q);
  for (const [i, ok] of right.entries()) {
    const item = q.items[0] as Question['items'][number];
    await json(
      call('POST', `/activities/${q.id}/submission`, {
        body: {
          answers: [{ item_id: item.id, answer: { options: [item.options.find((o) => o.label === (ok ? 'right' : 'wrong'))?.id] } }],
        },
        headers: { ...(await bearer(at(lc, i))), 'Idempotency-Key': crypto.randomUUID() },
      }),
    );
  }
  await json(call('POST', `/activities/${q.id}/close`, { headers: lc.staffHeaders }));
  await drainAlarms(lc.stub);
  await db.prepare(`UPDATE activities SET revealed = 1 WHERE id = ?`).bind(q.id).run();
  return q;
}

async function exported(lc: LiveCourse, kind: Parameters<typeof rowsFor>[2], params: { activity_id?: string } = {}): Promise<string> {
  const out: unknown[][] = [];
  for await (const batch of rowsFor(testEnv(), lc.cid, kind, params)) out.push(...batch);
  return JSON.stringify(out);
}

describe('auditing students', () => {
  it('answers like anyone, and is in no statistic, grade, alert or export', async () => {
    const lc = await liveCourse(3);
    for (const [i, s] of lc.students.entries())
      await db.prepare(`UPDATE course_members SET student_no = ? WHERE course_id = ? AND user_id = ?`).bind(`S00${i}`, lc.cid, s.id).run();
    await json(audit(lc, 2, true));
    // The auditor still answers (the submission above returns 200 for all three), and gets it right.
    const q = await playedExam(lc, [true, false, true]);
    const auditor = at(lc, 2);
    const h = lc.staffHeaders;

    const grades = await json<{ results: { user_id: string }[] }>(call('GET', `/courses/${lc.cid}/grades`, { headers: h }));
    expect(grades.results.map((r) => r.user_id)).toEqual([at(lc, 0).id, at(lc, 1).id]);

    const stats = await json<{
      roster_count: number;
      submitted_count: number;
      average: number;
      students: unknown[];
      items: { correct_rate: number; answered_count: number }[];
    }>(call('GET', `/activities/${q.id}/exam-stats`, { headers: h }));
    expect(stats).toMatchObject({ roster_count: 2, submitted_count: 2, average: 5 });
    expect(stats.students).toHaveLength(2);
    expect(stats.items[0]).toMatchObject({ correct_rate: 0.5, answered_count: 2 });

    const analysis = await json<{ respondent_count: number }>(call('GET', `/activities/${q.id}/item-analysis`, { headers: h }));
    expect(analysis.respondent_count).toBe(2);

    const folders = await json<{ roster_count: number; results: { responses: number; correct_rate: number }[] }>(
      call('GET', `/courses/${lc.cid}/stats/folders`, { headers: h }),
    );
    expect(folders.roster_count).toBe(2);
    expect(folders.results[0]).toMatchObject({ responses: 2, correct_rate: 0.5 });

    const summary = await json<{ results: unknown[] }>(call('GET', `/courses/${lc.cid}/stats/summary`, { headers: h }));
    expect(summary.results).toHaveLength(2);

    const review = await json<{ roster_count: number; respondent_count: number }>(
      call('GET', `/activities/${q.id}/review`, { headers: h }),
    );
    expect(review).toMatchObject({ roster_count: 2, respondent_count: 2 });

    for (const kind of ['weighted_grades', 'grade_summary', 'exam_scores', 'activity_result', 'attendance'] as const) {
      const text = await exported(lc, kind, { activity_id: q.id });
      expect(text, kind).toContain('S000');
      expect(text, kind).not.toContain('S002');
    }

    const alerts = await courseCandidates(testEnv(), lc.cid, {
      ...DEFAULT_ALERT_CONFIG,
      grade: { enabled: true, below: 100 },
    });
    expect(alerts.length).toBeGreaterThan(0);
    expect(alerts.map((a) => a.user_id)).not.toContain(auditor.id);

    await db
      .prepare(`INSERT INTO grade_schemes (course_id, config_json, visible_to_students, updated_at) VALUES (?, '{}', 1, 1)`)
      .bind(lc.cid)
      .run();
    const mine = await json<{ auditing: boolean; total: number | null }>(
      call('GET', `/courses/${lc.cid}/me/grade`, { headers: await bearer(auditor) }),
    );
    expect(mine).toMatchObject({ auditing: true, total: null });

    // The roster still lists them, marked; turning the flag off puts them back into the statistics.
    const roster = await json<{ results: { user_id: string; auditing: boolean }[] }>(
      call('GET', `/courses/${lc.cid}/members`, { headers: h }),
    );
    expect(roster.results.map((m) => m.auditing)).toEqual([false, false, true]);
    await json(audit(lc, 2, false));
    expect((await json<{ results: unknown[] }>(call('GET', `/courses/${lc.cid}/grades`, { headers: h }))).results).toHaveLength(3);
  });
});

describe('frozen roster', () => {
  it('fixes who counts, records who froze and unfroze it, and keeps removed students on file', async () => {
    const lc = await liveCourse(2);
    const h = lc.staffHeaders;
    await db.prepare(`UPDATE courses SET join_code = 'FREEZ2' WHERE id = ?`).bind(lc.cid).run();
    await json(audit(lc, 1, true));

    interface State {
      frozen: { frozen_by: string; frozen_at: number; student_count: number } | null;
      history: { unfrozen_at: number | null; unfrozen_by: string | null }[];
    }
    const frozen = await json<State>(call('POST', `/courses/${lc.cid}/roster-freeze`, { headers: h }));
    expect(frozen.frozen).toMatchObject({ frozen_by: lc.teacher.id, student_count: 1 });
    // Freezing again changes nothing.
    expect((await json<State>(call('POST', `/courses/${lc.cid}/roster-freeze`, { headers: h }))).history).toHaveLength(1);

    const counted = async () =>
      (await json<{ results: unknown[] }>(call('GET', `/courses/${lc.cid}/grades`, { headers: h }))).results.length;
    expect(await counted()).toBe(1);

    const newcomer = await createUser();
    const refused = [
      await call('POST', `/courses/${lc.cid}/members`, { headers: h, body: { email: newcomer.email } }),
      await call('DELETE', `/courses/${lc.cid}/members/${at(lc, 0).id}`, { headers: h }),
      await call('POST', `/courses/${lc.cid}/leave`, { headers: await bearer(at(lc, 0)) }),
      await audit(lc, 1, false),
      await audit(lc, 0, true),
    ];
    for (const r of refused) expect(await errCode(r)).toBe('roster.errFrozen');

    const preview = await json<{ import_id: string; frozen: boolean }>(
      call('POST', `/courses/${lc.cid}/roster-imports`, { headers: h, body: { csv: 'email\nlate@example.edu' } }),
      201,
    );
    expect(preview.frozen).toBe(true);
    expect(await errCode(await call('POST', `/roster-imports/${preview.import_id}/commit`, { headers: h }))).toBe('roster.errFrozen');

    // Joining by code still works, as an auditing student: the denominator does not move.
    await json(call('POST', '/courses/join', { headers: await bearer(newcomer), body: { code: 'FREEZ2', student_no: 'N1' } }), 201);
    expect(await counted()).toBe(1);
    const late = await createUser();
    await json(call('POST', `/courses/${lc.cid}/members`, { headers: h, body: { email: late.email, auditing: true } }), 201);
    expect(await counted()).toBe(1);
    // An auditing student is not part of the frozen roster, so they can be removed.
    expect((await call('DELETE', `/courses/${lc.cid}/members/${late.id}`, { headers: h })).status).toBe(204);

    const open = await json<State>(call('DELETE', `/courses/${lc.cid}/roster-freeze`, { headers: h }));
    expect(open.frozen).toBeNull();
    expect(open.history[0]).toMatchObject({ unfrozen_by: lc.teacher.id });
    expect((await call('DELETE', `/courses/${lc.cid}/members/${at(lc, 0).id}`, { headers: h })).status).toBe(204);
    const gone = await json<{ results: { user_id: string }[] }>(call('GET', `/courses/${lc.cid}/members?role=withdrawn`, { headers: h }));
    expect(gone.results.map((m) => m.user_id)).toContain(at(lc, 0).id);
    const actions = await db
      .prepare(`SELECT action FROM audit_events WHERE course_id = ? AND action LIKE 'roster.%freeze' ORDER BY action`)
      .bind(lc.cid)
      .all<{ action: string }>();
    expect(actions.results.map((a) => a.action)).toEqual(['roster.freeze', 'roster.unfreeze']);
  });
});

interface Person {
  user_id: string | null;
  email: string | null;
  student_no: string | null;
}
interface Diffs {
  results: { source: string; applied: boolean; added: Person[]; removed: Person[]; missing: Person[] }[];
}
const emails = (p: Person[]) => p.map((x) => x.email).sort();

describe('difference reports', () => {
  it('an import reports who it added and who is not in the file, and makes listed auditing students count', async () => {
    const lc = await liveCourse(2);
    const h = lc.staffHeaders;
    await json(audit(lc, 1, true));
    const preview = await json<{ import_id: string; missing: { email: string }[]; rows: { auditing?: boolean }[] }>(
      call('POST', `/courses/${lc.cid}/roster-imports`, { headers: h, body: { csv: `email\n${at(lc, 1).email}\nnew@example.edu` } }),
      201,
    );
    expect(preview.missing.map((m) => m.email)).toEqual([at(lc, 0).email]);
    expect(preview.rows[0]?.auditing).toBe(true);
    const done = await json<{ added: number; promoted: number }>(
      call('POST', `/roster-imports/${preview.import_id}/commit`, { headers: h }),
    );
    expect(done).toMatchObject({ added: 1, promoted: 1 });
    const diff = (await json<Diffs>(call('GET', `/courses/${lc.cid}/roster-diffs`, { headers: h }))).results[0] as Diffs['results'][number];
    expect(diff).toMatchObject({ source: 'import', applied: true, removed: [] });
    expect(emails(diff.added)).toEqual([at(lc, 1).email, 'new@example.edu'].sort());
    expect(emails(diff.missing)).toEqual([at(lc, 0).email]);
  });

  it('a school sync reports additions and drops, never removes an auditing student, and only reports while frozen', async () => {
    const schoolId = await createSchool();
    const teacher = await createUser({ role: 'teacher' });
    const row = (role: SyncRow['role'], email: string, student_no?: string): SyncRow => ({
      course_code: 'AD1',
      course_title: '加退選',
      role,
      email,
      student_no,
    });
    const sync = (students: SyncRow[]) =>
      syncRoster(
        testEnv(),
        {
          schoolId,
          term: selectableTerms('tw', now()).current.code,
          source: 'upload',
          anyTeacher: true,
          actorId: teacher.id,
          rows: [row('teacher', teacher.email), ...students],
        },
        {},
      );
    const first = await sync([row('student', 'a@example.edu', 'A1'), row('student', 'b@example.edu', 'B1')]);
    const cid = first.results[0]?.course_id ?? '';
    const h = await bearer(teacher);
    const latest = async () =>
      (await json<Diffs>(call('GET', `/courses/${cid}/roster-diffs`, { headers: h }))).results[0] as Diffs['results'][number];
    expect(emails((await latest()).added)).toEqual(['a@example.edu', 'b@example.edu']);

    const aud = await createUser();
    await json(call('POST', `/courses/${cid}/members`, { headers: h, body: { email: aud.email, auditing: true } }), 201);
    await db.prepare(`UPDATE course_members SET joined_via = 'import' WHERE course_id = ? AND user_id = ?`).bind(cid, aud.id).run();

    const second = await sync([row('student', 'a@example.edu', 'A1'), row('student', 'c@example.edu', 'C1')]);
    expect(second).toMatchObject({ added: 1, removed: 1 });
    let diff = await latest();
    expect(diff).toMatchObject({ source: 'sync', applied: true });
    expect(emails(diff.added)).toEqual(['c@example.edu']);
    expect(emails(diff.removed)).toEqual(['b@example.edu']);
    const status = () =>
      db
        .prepare(
          `SELECT u.email, m.status FROM course_members m JOIN users u ON u.id = m.user_id WHERE m.course_id = ? AND m.course_role = 'student'`,
        )
        .bind(cid)
        .all<{ email: string; status: string }>()
        .then((r) => Object.fromEntries(r.results.map((x) => [x.email, x.status])));
    expect(await status()).toMatchObject({ 'b@example.edu': 'removed', [aud.email]: 'active' });

    await json(call('POST', `/courses/${cid}/roster-freeze`, { headers: h }));
    const third = await sync([row('student', 'd@example.edu', 'D1')]);
    expect(third).toMatchObject({ added: 0, removed: 0 });
    expect(third.results[0]?.errors).toContainEqual({ email: '', error: 'roster.errFrozen' });
    diff = await latest();
    expect(diff.applied).toBe(false);
    expect(diff.added).toEqual([expect.objectContaining({ email: 'd@example.edu', student_no: 'D1', user_id: null })]);
    expect(emails(diff.removed)).toEqual(['a@example.edu', 'c@example.edu']);
    expect(await status()).toMatchObject({ 'a@example.edu': 'active', 'c@example.edu': 'active' });
  });

  it('the freeze history says when older freezes were left out (truncated)', async () => {
    const lc = await liveCourse(0);
    const h = lc.staffHeaders;
    const state = () => json<{ history: unknown[]; truncated: boolean }>(call('GET', `/courses/${lc.cid}/roster-freeze`, { headers: h }));
    expect((await state()).truncated).toBe(false);
    for (let i = 0; i < 51; i++) {
      await db
        .prepare(
          `INSERT INTO roster_freezes (id, course_id, frozen_at, frozen_by, student_count, student_ids_json, unfrozen_at, unfrozen_by) VALUES (?, ?, ?, ?, 0, '[]', ?, ?)`,
        )
        .bind(crypto.randomUUID(), lc.cid, 1000 + i, lc.teacher.id, 2000 + i, lc.teacher.id)
        .run();
    }
    const after = await state();
    expect(after.history).toHaveLength(50);
    expect(after.truncated).toBe(true);
  });
});
