import { d1 } from '../pg';
/** Deleting an activity or a course removes its guests, monitor events, alerts and messages at the next cleanup (SDD §12.5). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { consistencyCheck } from '../../src/jobs/consistency';
import { call } from '../helpers/app';
import {
  answer,
  createQuestion,
  drainAlarms,
  liveCourse,
  openSheet,
  opt,
  playQuestion,
  type LiveCourse,
  type Question,
} from '../helpers/live';

const db = d1;

/** An open public question answered by one guest and by the course's first student. */
async function playedQuestion(lc: LiveCourse) {
  const q = await createQuestion(lc);
  await playQuestion(lc, q, { duration_sec: 60 });
  const on = await call('PATCH', `/activities/${q.id}/public`, { body: { enabled: true }, headers: lc.staffHeaders });
  const { public_code } = await on.json<{ public_code: string }>();
  const joined = await call('POST', '/public/join', { body: { code: public_code } });
  const { guest_token } = await joined.json<{ guest_token: string }>();
  const res = await call('POST', `/public/activities/${q.id}/responses`, {
    body: { item_id: q.items[0]?.id ?? '', answer: { options: [opt(q, 'A')] } },
    headers: { 'X-Guest-Token': guest_token, 'Idempotency-Key': crypto.randomUUID() },
  });
  expect(res.status).toBe(200);
  const student = lc.students[0];
  if (!student) throw new Error('need a student');
  expect((await answer(student, q, { options: [opt(q, 'B')] })).status).toBe(200);
  const guest = await db.prepare(`SELECT id FROM guests WHERE activity_id = ?`).bind(q.id).first<{ id: string }>();
  return { q, guest: guest?.id ?? '', student: student.id };
}

async function monitorEvent(q: Question, userId: string) {
  await db
    .prepare(
      `INSERT INTO exam_monitor_events (id, activity_id, run_no, user_id, kind, client_id, received_at) VALUES (?, ?, 1, ?, 'leave', ?, ?)`,
    )
    .bind(crypto.randomUUID(), q.id, userId, crypto.randomUUID(), Date.now())
    .run();
  // A signal (0154) and an SEB page event of the same exam go with it.
  await db
    .prepare(
      `INSERT INTO exam_monitor_signals (activity_id, run_no, user_id, kind, action, client_id, received_at) VALUES (?, 1, ?, 'clipboard', 'paste', ?, ?)`,
    )
    .bind(q.id, userId, crypto.randomUUID(), Date.now())
    .run();
  await db
    .prepare(`INSERT INTO exam_monitor_beats (activity_id, run_no, user_id, last_seen_at, beats) VALUES (?, 1, ?, ?, 1)`)
    .bind(q.id, userId, Date.now())
    .run();
  await db
    .prepare(
      `INSERT INTO exam_item_activity (activity_id, run_no, user_id, device_id, totals, total_ms, total_changes, received_at)
       VALUES (?, 1, ?, 'd', '{}', 0, 0, now())`,
    )
    .bind(q.id, userId)
    .run();
  await db
    .prepare(`INSERT INTO exam_student_rules (activity_id, user_id, no_limits, set_by) VALUES (?, ?, true, ?)`)
    .bind(q.id, userId, userId)
    .run();
  await db
    .prepare(`INSERT INTO seb_events (id, activity_id, user_id, reason, enforced, created_at) VALUES (?, ?, ?, 'browser.clipboard', 0, ?)`)
    .bind(crypto.randomUUID(), q.id, userId, Date.now())
    .run();
}

async function alertAndMessage(lc: LiveCourse) {
  const sid = lc.students[0]?.id ?? '';
  const t = Date.now();
  await db.batch([
    db
      .prepare(
        `INSERT INTO learning_alerts (id, course_id, user_id, rule, value, threshold, triggered_at, checked_at, created_at, updated_at)
         VALUES (?, ?, ?, 'answer_rate', 1, 2, ?, ?, ?, ?)`,
      )
      .bind(crypto.randomUUID(), lc.cid, sid, t, t, t, t),
    db
      .prepare(`INSERT INTO course_messages (id, course_id, student_id, sender_id, body, created_at) VALUES (?, ?, ?, ?, 'hi', ?)`)
      .bind(crypto.randomUUID(), lc.cid, sid, sid, t),
  ]);
}

const count = async (sql: string, ...args: string[]) =>
  (
    await db
      .prepare(`SELECT COUNT(*) AS n FROM ${sql}`)
      .bind(...args)
      .first<{ n: number }>()
  )?.n;

/** Row counts of one activity: [guest users, guests, guest answers, guest submissions, student answers, student submissions, events, signals, data state, SEB events, item activity, student rules]. */
async function activityRows(p: { q: Question; guest: string; student: string }) {
  return [
    await count(`users WHERE id = ?`, p.guest),
    await count(`guests WHERE id = ?`, p.guest),
    await count(`responses WHERE activity_id = ? AND user_id = ?`, p.q.id, p.guest),
    await count(`submissions WHERE activity_id = ? AND user_id = ?`, p.q.id, p.guest),
    await count(`responses WHERE activity_id = ? AND user_id = ?`, p.q.id, p.student),
    await count(`submissions WHERE activity_id = ? AND user_id = ?`, p.q.id, p.student),
    await count(`exam_monitor_events WHERE activity_id = ?`, p.q.id),
    await count(`exam_monitor_signals WHERE activity_id = ?`, p.q.id),
    await count(`exam_monitor_beats WHERE activity_id = ?`, p.q.id),
    await count(`seb_events WHERE activity_id = ?`, p.q.id),
    await count(`exam_item_activity WHERE activity_id = ?`, p.q.id),
    await count(`exam_student_rules WHERE activity_id = ?`, p.q.id),
  ];
}
const UNTOUCHED = [1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1];
const PURGED = [0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0];

const courseRows = async (cid: string) => [
  await count(`learning_alerts WHERE course_id = ?`, cid),
  await count(`course_messages WHERE course_id = ?`, cid),
];

const nothing = {
  monitorEventsDeleted: 0,
  monitorSignalsDeleted: 0,
  monitorBeatsDeleted: 0,
  sebEventsDeleted: 0,
  itemActivityDeleted: 0,
  studentRulesDeleted: 0,
  deletedActivityGuests: 0,
  courseAlertsDeleted: 0,
  courseMessagesDeleted: 0,
  failedSteps: [],
};

describe('cleanup: deleted activities', () => {
  it('removes only that activity’s guests and monitor events; student records, other activities and course data stay', async () => {
    const lc = await liveCourse(1);
    const gone = await playedQuestion(lc);
    await drainAlarms(lc.stub);
    const kept = await playedQuestion(lc);
    await drainAlarms(lc.stub);
    await monitorEvent(gone.q, gone.student);
    await monitorEvent(kept.q, kept.student);
    await db
      .prepare(
        `INSERT INTO exam_item_activity (activity_id, run_no, user_id, device_id, totals, total_ms, total_changes, received_at)
         VALUES (?, 1, ?, 'd', '{}', 0, 0, now())`,
      )
      .bind(gone.q.id, gone.guest)
      .run();
    await alertAndMessage(lc);
    expect(await cleanup(env)).toMatchObject(nothing);
    // The guest's own per-question activity is the second row.
    expect(await activityRows(gone)).toEqual(UNTOUCHED.with(10, 2));

    expect((await call('DELETE', `/activities/${gone.q.id}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect(await cleanup(env)).toMatchObject({
      ...nothing,
      monitorEventsDeleted: 1,
      monitorSignalsDeleted: 1,
      monitorBeatsDeleted: 1,
      sebEventsDeleted: 1,
      itemActivityDeleted: 2,
      studentRulesDeleted: 1,
      deletedActivityGuests: 1,
    });
    expect(await activityRows(gone)).toEqual(PURGED);
    expect(await count(`exam_item_activity WHERE user_id = ?`, gone.guest)).toBe(0);
    expect(await activityRows(kept)).toEqual(UNTOUCHED);
    expect(await courseRows(lc.cid)).toEqual([1, 1]);
    // The guest's answer is gone, so the sealed counts no longer match: not a finding.
    expect((await consistencyCheck(env)).mismatches).not.toContain(gone.q.id);
    expect(await cleanup(env)).toMatchObject(nothing);
  });

  it('resetting an activity is not deleting it', async () => {
    const lc = await liveCourse(1);
    const p = await playedQuestion(lc);
    await drainAlarms(lc.stub);
    await monitorEvent(p.q, p.student);
    expect((await call('POST', `/activities/${p.q.id}/reset`, { body: {}, headers: lc.staffHeaders })).status).toBe(200);
    expect(await cleanup(env)).toMatchObject(nothing);
    expect(await activityRows(p)).toEqual(UNTOUCHED);
  });

  it('keeps a guest who also has answers in an activity that still exists', async () => {
    const lc = await liveCourse(1);
    const gone = await playedQuestion(lc);
    await drainAlarms(lc.stub);
    const other = await createQuestion(lc);
    await db
      .prepare(`INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status) VALUES (?, ?, 1, ?, ?, 'submitted')`)
      .bind(crypto.randomUUID(), other.id, `u:${gone.guest}`, gone.guest)
      .run();
    expect((await call('DELETE', `/activities/${gone.q.id}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect(await cleanup(env)).toMatchObject(nothing);
    expect(await activityRows(gone)).toEqual([1, 1, 1, 1, 1, 1, 0, 0, 0, 0, 0, 0]);
  });
});

describe('cleanup: deleted courses', () => {
  it('waits for settlement, then removes the whole course (guests, events, alerts, messages, student records); other courses stay', async () => {
    const lc = await liveCourse(1);
    const sheet = await openSheet(lc);
    const p = await playedQuestion(lc);
    await monitorEvent(p.q, p.student);
    await alertAndMessage(lc);
    const other = await liveCourse(1);
    const q2 = await playedQuestion(other);
    await drainAlarms(other.stub);
    await monitorEvent(q2.q, q2.student);
    await alertAndMessage(other);

    expect((await call('DELETE', `/courses/${lc.cid}`, { headers: lc.staffHeaders })).status).toBe(204);
    // Still settling: the guest's answer has yet to be written, so the course (and its answers) wait; the alerts and messages need no settlement.
    const early = await cleanup(env);
    expect(early).toMatchObject({ ...nothing, courseAlertsDeleted: 1, courseMessagesDeleted: 1, coursesPurged: 0 });
    expect(await count(`guests WHERE id = ?`, p.guest)).toBe(1);
    expect(await count(`courses WHERE id = ?`, lc.cid)).toBe(1);

    await drainAlarms(lc.stub);
    expect(await cleanup(env)).toMatchObject({
      ...nothing,
      monitorEventsDeleted: 1,
      monitorSignalsDeleted: 1,
      monitorBeatsDeleted: 1,
      sebEventsDeleted: 1,
      itemActivityDeleted: 1,
      studentRulesDeleted: 1,
      deletedActivityGuests: 1,
      coursesPurged: 1,
    });
    // Everything of the course is gone, the student's answers and attendance included (SDD §12.5, 2026-12-18).
    expect(await activityRows(p)).toEqual([0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]);
    expect(await courseRows(lc.cid)).toEqual([0, 0]);
    expect(await count(`attendance_records WHERE attendance_id = ?`, sheet.id)).toBe(0);
    expect(await count(`course_members WHERE course_id = ?`, lc.cid)).toBe(0);
    expect(await count(`courses WHERE id = ?`, lc.cid)).toBe(0);
    expect(await count(`users WHERE id = ?`, p.student)).toBe(1);
    expect(await activityRows(q2)).toEqual(UNTOUCHED);
    expect(await courseRows(other.cid)).toEqual([1, 1]);
    expect((await consistencyCheck(env)).mismatches).not.toContain(p.q.id);
    expect(await cleanup(env)).toMatchObject(nothing);
  });

  it('archiving a course removes nothing', async () => {
    const lc = await liveCourse(1);
    const p = await playedQuestion(lc);
    await drainAlarms(lc.stub);
    await monitorEvent(p.q, p.student);
    await alertAndMessage(lc);
    expect((await call('POST', `/courses/${lc.cid}/archive`, { headers: lc.staffHeaders })).status).toBe(200);
    expect(await cleanup(env)).toMatchObject(nothing);
    expect(await activityRows(p)).toEqual(UNTOUCHED);
    expect(await courseRows(lc.cid)).toEqual([1, 1]);
  });
});
