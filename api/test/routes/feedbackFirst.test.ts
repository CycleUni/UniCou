import { d1 } from '../pg';
/** Feedback-first reveal and one revision resubmission (P1-26, SDD §22.61): the score must not leave by any student path before it is revealed. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanupFiles } from '../../src/services/files/uploads';
import { scoreVisible } from '../../src/services/assignments/reveal';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, clock, liveCourse, type LiveCourse, uploadFile } from '../helpers/live';

const DAY = 86_400_000;
const NOTE = 'I will rewrite the second paragraph with a concrete example.';
/** A score that shows up nowhere by accident (as a score or as its share of 10). */
const SCORE = 7.37;
const FEEDBACK = 'Thesis is clear\nSecond paragraph needs an example';

interface Mine {
  id: string;
  scores_released: boolean;
  feedback_first?: { until: number; allow_revision: boolean };
  my_submission?: {
    file_id: string;
    version: number;
    grade: { score: number | null; feedback: string } | null;
    feedback_first?: { graded: boolean; opened: boolean; responded: boolean };
  } | null;
}

const student = (lc: LiveCourse, i: number) => lc.students[i] ?? lc.teacher;
const as = async (lc: LiveCourse, i: number) => bearer(student(lc, i));

async function submit(lc: LiveCourse, hid: string, i: number) {
  const f = await uploadFile(lc, student(lc, i), 'assignment_submission');
  const res = await call('PUT', `/assignments/${hid}/my-submission`, { body: { file_ids: [f] }, headers: await as(lc, i) });
  return { res, file: f };
}

const grade = (lc: LiveCourse, hid: string, i: number, body: Record<string, unknown>) =>
  call('PUT', `/assignments/${hid}/submissions/${student(lc, i).id}/grade`, { body, headers: lc.staffHeaders });

const list = async (lc: LiveCourse, i: number): Promise<Mine> => {
  const res = await call('GET', `/courses/${lc.cid}/assignments`, { headers: await as(lc, i) });
  return (await res.json<{ results: Mine[] }>()).results[0] as Mine;
};

const enable = (lc: LiveCourse, hid: string, body: Record<string, unknown> = {}) =>
  call('PUT', `/assignments/${hid}/feedback-first`, { body: { until: clock() + 7 * DAY, ...body }, headers: lc.staffHeaders });

const open = async (lc: LiveCourse, hid: string, i: number) =>
  call('PUT', `/assignments/${hid}/my-feedback/open`, { headers: await as(lc, i) });

const respond = async (lc: LiveCourse, hid: string, i: number, body: Record<string, unknown>) =>
  call('PUT', `/assignments/${hid}/my-feedback/response`, { body, headers: await as(lc, i) });

/** A closed, fully graded assignment worth 10 with `n` submissions; the switch still off. */
async function graded(n = 2, submitters = n) {
  const lc = await liveCourse(n);
  await call('PUT', `/courses/${lc.cid}/grade-scheme`, {
    body: {
      rev: 0,
      weights: { attendance: 0, answer_rate: 0, correct_rate: 0, exam: 0, homework: 100, peer: 0 },
      attendance: { late_credit: 100, leave_credit: 0 },
      visible_to_students: true,
    },
    headers: lc.staffHeaders,
  });
  const created = await call('POST', `/courses/${lc.cid}/assignments`, {
    body: { title: 'Report', status: 'published', max_score: 10, due_at: clock() + 60_000 },
    headers: lc.staffHeaders,
  });
  const hw = await created.json<{ id: string; rev: number }>();
  const originals: string[] = [];
  for (let i = 0; i < submitters; i++) originals.push((await submit(lc, hw.id, i)).file);
  advance(120_000);
  for (let i = 0; i < submitters; i++) expect((await grade(lc, hw.id, i, { score: SCORE, feedback: FEEDBACK })).status).toBe(200);
  return { lc, hid: hw.id, rev: hw.rev, originals };
}

/** Every response a student can get that has anything to do with assignment grades, as one string. */
async function everythingTheStudentSees(lc: LiveCourse, i: number): Promise<string> {
  const headers = await as(lc, i);
  const out: string[] = [];
  for (const path of [
    `/courses/${lc.cid}/assignments`,
    `/courses/${lc.cid}/me/grade`,
    `/courses/${lc.cid}/badges`,
    `/courses/${lc.cid}/me/stats`,
    '/me/home',
  ]) {
    const res = await call('GET', path, { headers });
    expect(res.status, path).toBe(200);
    out.push(await res.text());
  }
  const data = await call('POST', '/me/data-export', { headers });
  expect(data.status).toBe(200);
  out.push(await data.text());
  return out.join('\n');
}

const SCORE_TEXT = /7\.37|0\.737|73\.7/;

describe('scoreVisible', () => {
  const reply = { opened_at: 1, responded_at: null, point: null, note: '', revision_file_id: null, revision_file_name: null, result: null };
  const gate = { until: 100, allow_revision: false };
  it('is the release switch when feedback-first is off, apart from a response already made', () => {
    expect(scoreVisible(false, undefined, reply, 1_000)).toBe(false);
    expect(scoreVisible(true, undefined, undefined, 0)).toBe(true);
    // except that a score already shown through a response stays shown
    expect(scoreVisible(false, undefined, { ...reply, responded_at: 5 }, 1_000)).toBe(true);
  });
  it('with it on: release, a response, or the deadline', () => {
    expect(scoreVisible(false, gate, undefined, 99)).toBe(false);
    expect(scoreVisible(false, gate, reply, 99)).toBe(false);
    expect(scoreVisible(false, gate, { ...reply, responded_at: 5 }, 99)).toBe(true);
    expect(scoreVisible(false, gate, undefined, 100)).toBe(true);
    expect(scoreVisible(true, gate, undefined, 0)).toBe(true);
  });
});

describe('feedback-first', () => {
  it('is off by default and adds nothing while off', async () => {
    const { lc } = await graded(1);
    const a = await list(lc, 0);
    expect(a).not.toHaveProperty('feedback_first');
    expect(a.my_submission).not.toHaveProperty('feedback_first');
    expect(a.my_submission?.grade).toBeNull();
  });

  it('shows the feedback without the score on every path until the student responds', async () => {
    const { lc, hid } = await graded(2);
    expect((await enable(lc, hid)).status).toBe(200);

    const a = await list(lc, 0);
    expect(a.feedback_first).toMatchObject({ allow_revision: false });
    expect(a.my_submission).toMatchObject({ grade: null, feedback_first: { graded: true, opened: false, responded: false } });
    expect(await everythingTheStudentSees(lc, 0)).not.toMatch(SCORE_TEXT);

    const seen = await open(lc, hid, 0);
    expect(seen.status).toBe(200);
    const body = await seen.text();
    expect(body).not.toMatch(SCORE_TEXT);
    expect(JSON.parse(body)).toMatchObject({ revealed: false, points: FEEDBACK.split('\n'), max_score: 10, response: null });
    expect(JSON.parse(body)).not.toHaveProperty('score');
    expect(await everythingTheStudentSees(lc, 0)).not.toMatch(SCORE_TEXT);

    // refused responses reveal nothing
    const point = 'Second paragraph needs an example';
    expect(await errCode(await respond(lc, hid, 0, { point, note: 'too short' }))).toBe('common.errValidation');
    expect(await errCode(await respond(lc, hid, 0, { point, note: 'x'.repeat(201) }))).toBe('common.errValidation');
    expect(await errCode(await respond(lc, hid, 0, { point: 'not a line of it', note: NOTE }))).toBe('common.errValidation');

    const done = await respond(lc, hid, 0, { point, note: NOTE });
    expect(done.status).toBe(200);
    expect(await done.json()).toMatchObject({ revealed: true, score: SCORE, response: { point, note: NOTE, result: null } });
    expect((await list(lc, 0)).my_submission?.grade).toMatchObject({ score: SCORE });
    expect(await everythingTheStudentSees(lc, 0)).toMatch(SCORE_TEXT);
    // only the one who responded
    expect(await everythingTheStudentSees(lc, 1)).not.toMatch(SCORE_TEXT);

    // once: the same again is a resend, anything else is refused
    expect((await respond(lc, hid, 0, { point, note: NOTE })).status).toBe(200);
    expect(await errCode(await respond(lc, hid, 0, { point, note: `${NOTE} again` }))).toBe('hw.errRevealResponded');

    // The weighted course grade waits for the teacher's release, as before
    const gradeOf = async () =>
      (await call('GET', `/courses/${lc.cid}/me/grade`, { headers: await as(lc, 0) })).json<{ scores: { homework: number | null } }>();
    expect((await gradeOf()).scores.homework).toBeNull();
  });

  it('reveals by itself at the deadline, after which nobody can respond', async () => {
    const { lc, hid } = await graded(1);
    await enable(lc, hid, { until: clock() + DAY });
    expect((await list(lc, 0)).my_submission?.grade).toBeNull();
    advance(DAY);
    expect((await list(lc, 0)).my_submission?.grade).toMatchObject({ score: SCORE });
    expect(await errCode(await respond(lc, hid, 0, { point: 'Thesis is clear', note: NOTE }))).toBe('hw.errRevealClosed');
  });

  it('the teacher can release every score at any time', async () => {
    const { lc, hid, rev } = await graded(2);
    await enable(lc, hid);
    const released = await call('PATCH', `/assignments/${hid}`, { body: { rev, scores_released: true }, headers: lc.staffHeaders });
    expect(released.status).toBe(200);
    for (const i of [0, 1]) expect((await list(lc, i)).my_submission?.grade).toMatchObject({ score: SCORE });
  });

  it('switching off hides the scores nobody has seen yet, keeps the ones already shown, and keeps the responses', async () => {
    const { lc, hid } = await graded(2);
    await enable(lc, hid);
    await respond(lc, hid, 0, { point: 'Thesis is clear', note: NOTE });
    expect((await call('DELETE', `/assignments/${hid}/feedback-first`, { headers: lc.staffHeaders })).status).toBe(204);
    const a = await list(lc, 0);
    expect(a).not.toHaveProperty('feedback_first');
    // a score that was shown is not taken back
    expect(a.my_submission?.grade).toMatchObject({ score: SCORE });
    expect((await list(lc, 1)).my_submission?.grade).toBeNull();
    expect(await everythingTheStudentSees(lc, 1)).not.toMatch(SCORE_TEXT);
    expect(await errCode(await open(lc, hid, 0))).toBe('hw.errRevealOff');
    const o = await (await call('GET', `/assignments/${hid}/feedback-first`, { headers: lc.staffHeaders })).json();
    expect(o).toMatchObject({ enabled: false, counts: { responded: 1 } });
  });

  it('a deadline that has passed cannot be moved, so scores shown by it stay shown', async () => {
    const { lc, hid } = await graded(1);
    await enable(lc, hid, { until: clock() + DAY });
    expect((await enable(lc, hid, { until: clock() + 2 * DAY })).status).toBe(200); // still running: may change
    advance(2 * DAY);
    expect((await list(lc, 0)).my_submission?.grade).toMatchObject({ score: SCORE });
    const staff = await bearer(lc.teacher);
    const moved = await call('PUT', `/assignments/${hid}/feedback-first`, { body: { until: clock() + DAY }, headers: staff });
    expect(await errCode(moved)).toBe('hw.errRevealClosed');
    expect(await errCode(await call('DELETE', `/assignments/${hid}/feedback-first`, { headers: staff }))).toBe('hw.errRevealClosed');
    expect((await list(lc, 0)).my_submission?.grade).toMatchObject({ score: SCORE });
  });

  it('a score taken off the assignment is not sent with the feedback', async () => {
    const { lc, hid, rev } = await graded(1);
    await enable(lc, hid);
    await respond(lc, hid, 0, { point: 'Thesis is clear', note: NOTE });
    const patched = await call('PATCH', `/assignments/${hid}`, { body: { rev, max_score: null }, headers: lc.staffHeaders });
    expect(patched.status).toBe(200);
    const body = await (await open(lc, hid, 0)).json<{ revealed: boolean; score?: number | null }>();
    expect(body.revealed).toBe(true);
    expect(body.score ?? null).toBeNull();
  });

  it('someone who never handed in can still hand in when the work is re-opened', async () => {
    const { lc, hid, rev, originals } = await graded(2, 1);
    expect((await enable(lc, hid)).status).toBe(200);
    await call('PATCH', `/assignments/${hid}`, { body: { rev, due_at: clock() + DAY }, headers: lc.staffHeaders });
    expect((await submit(lc, hid, 1)).res.status).toBe(200);
    expect(await errCode((await submit(lc, hid, 0)).res)).toBe('hw.errRevealLocked');
    // The same file again (a retry) changes nothing, so it is not refused.
    const again = await call('PUT', `/assignments/${hid}/my-submission`, { body: { file_ids: [originals[0]] }, headers: await as(lc, 0) });
    expect(again.status).toBe(200);
    expect(await again.json()).toMatchObject({ file_id: originals[0], version: 1, replaced: false });
  });

  it('re-opened after the deadline, handing in again works as on any assignment', async () => {
    const { lc, hid, rev } = await graded(1);
    expect((await enable(lc, hid, { until: clock() + DAY })).status).toBe(200);
    advance(DAY);
    const staff = await bearer(lc.teacher);
    // The deadline has passed: the switch cannot be turned off any more, and the work is no longer held for the responses.
    expect(await errCode(await call('DELETE', `/assignments/${hid}/feedback-first`, { headers: staff }))).toBe('hw.errRevealClosed');
    await call('PATCH', `/assignments/${hid}`, { body: { rev, due_at: clock() + DAY }, headers: staff });
    expect((await submit(lc, hid, 0)).res.status).toBe(200);
    expect((await list(lc, 0)).my_submission).toMatchObject({ version: 2 });
  });

  it('one revised file, within the deadline; the original is kept; the teacher accepts or rejects', async () => {
    const { lc, hid, rev, originals } = await graded(2);
    await enable(lc, hid, { allow_revision: true });
    const point = 'Second paragraph needs an example';
    const revision = await uploadFile(lc, student(lc, 0), 'assignment_submission');
    // not the original file, not somebody else's
    expect(await errCode(await respond(lc, hid, 0, { point, file_id: originals[0] }))).toBe('hw.errFileInvalid');
    expect(await errCode(await respond(lc, hid, 0, { point, file_id: originals[1] }))).toBe('hw.errFileInvalid');
    expect((await respond(lc, hid, 0, { point, file_id: revision })).status).toBe(200);
    const second = await uploadFile(lc, student(lc, 0), 'assignment_submission');
    expect(await errCode(await respond(lc, hid, 0, { point, file_id: second }))).toBe('hw.errRevealResponded');
    expect((await list(lc, 0)).my_submission).toMatchObject({ file_id: originals[0], version: 1 });

    const o = await (
      await call('GET', `/assignments/${hid}/feedback-first`, { headers: lc.staffHeaders })
    ).json<{ counts: Record<string, number>; results: { user_id: string; state: string; revision_file_id: string | null }[] }>();
    expect(o.counts).toMatchObject({ students: 2, responded: 1, not_opened: 1, opened: 0, to_review: 1 });
    expect(o.results.find((r) => r.user_id === student(lc, 0).id)?.revision_file_id).toBe(revision);

    const resolve = (i: number, result: string) =>
      call('PUT', `/assignments/${hid}/feedback-first/replies/${student(lc, i).id}`, { body: { result }, headers: lc.staffHeaders });
    expect((await resolve(0, 'accepted')).status).toBe(200);
    expect(await errCode(await resolve(1, 'rejected'))).toBe('hw.errRevealNoResponse');

    // re-opened: the graded work cannot be swapped out while it is on …
    await call('PATCH', `/assignments/${hid}`, { body: { rev, due_at: clock() + DAY }, headers: lc.staffHeaders });
    expect(await errCode((await submit(lc, hid, 0)).res)).toBe('hw.errRevealLocked');
    // … and once off, a resubmission still does not orphan what the response points at
    await call('DELETE', `/assignments/${hid}/feedback-first`, { headers: lc.staffHeaders });
    expect((await submit(lc, hid, 0)).res.status).toBe(200);
    expect((await submit(lc, hid, 1)).res.status).toBe(200);
    const status = async (id: string | undefined) =>
      (await d1.prepare('SELECT status FROM files WHERE id = ?').bind(id).first<{ status: string }>())?.status;
    expect(await status(originals[0])).toBe('committed');
    expect(await status(revision)).toBe('committed');
    expect(await status(originals[1])).toBe('orphaned');
  });

  it('the daily cleanup keeps the original and the revision, also after the response deadline and a resubmission', async () => {
    const { lc, hid, rev, originals } = await graded(1);
    await enable(lc, hid, { allow_revision: true });
    const revision = await uploadFile(lc, student(lc, 0), 'assignment_submission');
    expect((await respond(lc, hid, 0, { point: 'Thesis is clear', file_id: revision })).status).toBe(200);
    const original = originals[0] ?? '';
    const stored = async (id: string) => {
      const row = await d1.prepare('SELECT status, r2_key FROM files WHERE id = ?').bind(id).first<{ status: string; r2_key: string }>();
      return row && { status: row.status, object: (await env.UNICOU_R2_FILES.head(row.r2_key)) !== null };
    };

    advance(8 * DAY);
    await cleanupFiles(env);
    expect(await stored(original), 'original').toEqual({ status: 'committed', object: true });
    expect(await stored(revision), 'revision').toEqual({ status: 'committed', object: true });

    // The deadline has passed: re-opened, the work is replaced, and only the response still points at the original.
    const staff = await bearer(lc.teacher);
    await call('PATCH', `/assignments/${hid}`, { body: { rev, due_at: clock() + DAY }, headers: staff });
    expect((await submit(lc, hid, 0)).res.status).toBe(200);
    advance(8 * DAY);
    await cleanupFiles(env);
    expect(await stored(original), 'original after a resubmission').toEqual({ status: 'committed', object: true });
    expect(await stored(revision), 'revision after a resubmission').toEqual({ status: 'committed', object: true });
  });

  /** One graded student who handed in three files, answered the feedback, and may hand in again: the response deadline has passed. */
  async function threeFilesAnswered() {
    const lc = await liveCourse(1);
    const staff = async () => bearer(lc.teacher);
    const created = await call('POST', `/courses/${lc.cid}/assignments`, {
      body: { title: 'Report', status: 'published', max_score: 10, due_at: clock() + 60_000 },
      headers: lc.staffHeaders,
    });
    const { id: hid, rev } = await created.json<{ id: string; rev: number }>();
    const originals: string[] = [];
    for (let i = 0; i < 3; i++) originals.push(await uploadFile(lc, student(lc, 0), 'assignment_submission'));
    const handIn = await call('PUT', `/assignments/${hid}/my-submission`, { body: { file_ids: originals }, headers: await as(lc, 0) });
    expect(handIn.status).toBe(200);
    advance(120_000);
    expect((await grade(lc, hid, 0, { score: SCORE, feedback: FEEDBACK })).status).toBe(200);
    expect((await enable(lc, hid, { allow_revision: true })).status).toBe(200);
    for (const file_id of originals)
      expect(await errCode(await respond(lc, hid, 0, { point: 'Thesis is clear', file_id })), 'an original is no revision').toBe(
        'hw.errFileInvalid',
      );
    expect((await respond(lc, hid, 0, { point: 'Thesis is clear', note: NOTE })).status).toBe(200);
    advance(8 * DAY);
    await call('PATCH', `/assignments/${hid}`, { body: { rev, due_at: clock() + DAY }, headers: await staff() });
    const stored = async () =>
      Promise.all(
        originals.map(async (id) => {
          const row = await d1
            .prepare('SELECT status, r2_key FROM files WHERE id = ?')
            .bind(id)
            .first<{ status: string; r2_key: string }>();
          return row && { status: row.status, object: (await env.UNICOU_R2_FILES.head(row.r2_key)) !== null };
        }),
      );
    return { lc, hid, originals, staff, stored };
  }
  const KEPT = { status: 'committed', object: true };

  it('every file of the original is kept, not only the first, and none can be handed in elsewhere', async () => {
    const { lc, hid, originals, staff, stored } = await threeFilesAnswered();
    expect((await submit(lc, hid, 0)).res.status).toBe(200);
    // Before the cleanup, which would put back a file orphaned by mistake.
    expect(await stored(), 'after a resubmission').toEqual([KEPT, KEPT, KEPT]);
    advance(8 * DAY);
    await cleanupFiles(env);
    expect(await stored(), 'after the cleanup').toEqual([KEPT, KEPT, KEPT]);

    const other = await (
      await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'Next', status: 'published' }, headers: await staff() })
    ).json<{ id: string }>();
    for (const file_id of originals) {
      const res = await call('PUT', `/assignments/${other.id}/my-submission`, { body: { file_ids: [file_id] }, headers: await as(lc, 0) });
      expect(await errCode(res)).toBe('hw.errFileInvalid');
    }
  });

  it('a response recorded without the list keeps the one original it names', async () => {
    const { lc, hid, stored } = await threeFilesAnswered();
    await d1.prepare('UPDATE assignment_reveal_replies SET original_file_ids_json = NULL WHERE assignment_id = ?').bind(hid).run();
    expect((await submit(lc, hid, 0)).res.status).toBe(200);
    expect((await stored()).map((f) => f?.status)).toEqual(['committed', 'orphaned', 'orphaned']);
    await cleanupFiles(env);
    expect(await stored()).toEqual([KEPT, null, null]);
  });

  it('a file is a revision or work handed in elsewhere, never both', async () => {
    const { lc, hid } = await graded(1);
    await enable(lc, hid, { allow_revision: true });
    const other = await (
      await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'Next', status: 'published' }, headers: lc.staffHeaders })
    ).json<{ id: string }>();
    const elsewhere = await submit(lc, other.id, 0);
    expect(elsewhere.res.status).toBe(200);
    const point = 'Thesis is clear';
    expect(await errCode(await respond(lc, hid, 0, { point, file_id: elsewhere.file }))).toBe('hw.errFileInvalid');
    const revision = await uploadFile(lc, student(lc, 0), 'assignment_submission');
    expect((await respond(lc, hid, 0, { point, file_id: revision })).status).toBe(200);
    const handIn = await call('PUT', `/assignments/${other.id}/my-submission`, {
      body: { file_ids: [revision] },
      headers: await as(lc, 0),
    });
    expect(await errCode(handIn)).toBe('hw.errFileInvalid');
  });

  it('a revised file needs the teacher to allow it', async () => {
    const { lc, hid } = await graded(1);
    await enable(lc, hid);
    const file = await uploadFile(lc, student(lc, 0), 'assignment_submission');
    expect(await errCode(await respond(lc, hid, 0, { point: 'Thesis is clear', file_id: file }))).toBe('hw.errRevealNoRevision');
  });

  it('can only be switched on for closed, unreleased, fully graded scored work', async () => {
    const lc = await liveCourse(1);
    const make = async (body: Record<string, unknown>) =>
      (
        await call('POST', `/courses/${lc.cid}/assignments`, {
          body: { title: 'R', status: 'published', ...body },
          headers: lc.staffHeaders,
        })
      ).json<{ id: string; rev: number }>();
    const unscored = await make({});
    expect(await errCode(await enable(lc, unscored.id))).toBe('hw.errNoMaxScore');
    const hw = await make({ max_score: 10, due_at: clock() + 60_000 });
    await submit(lc, hw.id, 0);
    expect(await errCode(await enable(lc, hw.id))).toBe('hw.errRevealStillOpen');
    advance(120_000);
    expect(await errCode(await enable(lc, hw.id))).toBe('hw.errRevealUngraded');
    await grade(lc, hw.id, 0, { score: 5 });
    expect(await errCode(await enable(lc, hw.id))).toBe('hw.errRevealUngraded'); // no written feedback
    await grade(lc, hw.id, 0, { score: 5, feedback: 'ok' });
    expect(await errCode(await enable(lc, hw.id, { until: clock() }))).toBe('common.errValidation');
    expect(await errCode(await enable(lc, hw.id, { until: clock() + 61 * DAY }))).toBe('common.errValidation');
    await call('PATCH', `/assignments/${hw.id}`, { body: { rev: hw.rev, scores_released: true }, headers: lc.staffHeaders });
    expect(await errCode(await enable(lc, hw.id))).toBe('hw.errRevealReleased');
  });

  it('reminds those who have not responded, not too often', async () => {
    const { lc, hid } = await graded(2);
    const remind = () => call('POST', `/assignments/${hid}/feedback-first/remind`, { headers: lc.staffHeaders });
    expect(await errCode(await remind())).toBe('hw.errRevealOff');
    await enable(lc, hid);
    await respond(lc, hid, 0, { point: 'Thesis is clear', note: NOTE });
    expect(await (await remind()).json()).toMatchObject({ students: 1 });
    expect(await errCode(await remind())).toBe('hw.errRevealRemindedRecently');
    advance(7 * 3_600_000);
    // The teacher's token of seven hours ago has expired.
    const again = await call('POST', `/assignments/${hid}/feedback-first/remind`, { headers: await bearer(lc.teacher) });
    expect(again.status).toBe(200);
  });

  it('a course hidden from students sends no reminder and keeps the slot', async () => {
    const { lc, hid } = await graded(1);
    await enable(lc, hid);
    const remind = () => call('POST', `/assignments/${hid}/feedback-first/remind`, { headers: lc.staffHeaders });
    await d1.prepare('UPDATE courses SET visible_to_students = 0 WHERE id = ?').bind(lc.cid).run();
    expect(await (await remind()).json()).toEqual({ students: 1, pushed: false });
    await d1.prepare('UPDATE courses SET visible_to_students = 1 WHERE id = ?').bind(lc.cid).run();
    expect((await remind()).status).toBe(200);
  });

  it('two responses at once: one is kept, and only it is audited', async () => {
    const { lc, hid } = await graded(1);
    await enable(lc, hid);
    const both = await Promise.all([
      respond(lc, hid, 0, { point: 'Thesis is clear', note: NOTE }),
      respond(lc, hid, 0, { point: 'Second paragraph needs an example', note: NOTE }),
    ]);
    expect(both.map((r) => r.status).sort()).toEqual([200, 409]);
    const audits = await d1
      .prepare(`SELECT COUNT(*) AS n FROM audit_events WHERE action = 'assignment.reveal_respond' AND target_id = ?`)
      .bind(hid)
      .first<{ n: number }>();
    expect(audits?.n).toBe(1);
  });
});
