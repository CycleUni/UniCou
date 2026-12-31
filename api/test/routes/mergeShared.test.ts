import { d1 } from '../pg';
/** Merging two accounts that are in the same course (SDD §22.40). */
import { env } from 'cloudflare:workers';
import { describe, expect, it, vi } from 'vitest';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { handleUniAuthEvents, type UniAuthEventMessage } from '../../src/queues/uniauthEvents';
import { mergeData } from '../../src/services/accounts/linking';
import { schoolAccount } from '../../src/services/accounts/mergeShared';
import { testEnv } from '../helpers/app';
import { addMember, createCourse, createSchool, createUser, type TestUser } from '../helpers/fixtures';

const T = 1_700_000_000_000;
const id = () => crypto.randomUUID();
const run = (q: string, ...args: unknown[]) =>
  d1
    .prepare(q)
    .bind(...args)
    .run();
const rows = async <R = Record<string, unknown>>(q: string, ...args: unknown[]) =>
  (
    await d1
      .prepare(q)
      .bind(...args)
      .all<R>()
  ).results;
/** A TIMESTAMPTZ value to insert, and a column read back, as epoch milliseconds. */
const ts = (ms: number) => new Date(ms).toISOString();
const msOf = (column: string) => `(EXTRACT(EPOCH FROM ${column}) * 1000)::bigint AS ${column}`;
const insert = (table: string, values: Record<string, unknown>) => {
  const keys = Object.keys(values);
  return run(`INSERT INTO ${table} (${keys.join(', ')}) VALUES (${keys.map(() => '?').join(', ')})`, ...Object.values(values));
};

/** A course with a school account (roster import, academic address) and a personal one (join code) of one student. */
async function twins() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher, { joinCode: null });
  const school = await createUser({ email: `s-${id()}@school.edu.tw` });
  const personal = await createUser({ email: `p-${id()}@gmail.com` });
  await addMember(cid, school, 'student', 1);
  await addMember(cid, personal, 'student', 2);
  await run("UPDATE course_members SET joined_via = 'import', created_at = ? WHERE user_id = ?", T + 10, school.id);
  await run("UPDATE course_members SET joined_via = 'join_code', student_no = 'B1', created_at = ? WHERE user_id = ?", T, personal.id);
  return { teacher, cid, school, personal };
}
type Twins = Awaited<ReturnType<typeof twins>>;

async function sheet(t: Twins): Promise<string> {
  const sid = id();
  await insert('attendance_sessions', {
    id: sid,
    course_id: t.cid,
    title: 'Week',
    mode: 'manual',
    status: 'closed',
    on_time_min: 10,
    late_min: 10,
    status_changed_at: T,
    flushed_at: T,
    created_by: t.teacher.id,
    created_at: T,
  });
  return sid;
}
/** status null = the `absent` placeholder written when the sheet opens. */
const mark = (sid: string, u: TestUser, status: 'on_time' | 'late' | 'absent' | null) =>
  insert('attendance_records', {
    attendance_id: sid,
    user_id: u.id,
    status: status ?? 'absent',
    source: status === null ? 'system' : 'staff',
    rev: status === null ? 0 : 1,
    updated_at: T,
  });

async function activity(t: Twins, kind: 'exam' | 'set' | 'peer' = 'exam', extra: Record<string, unknown> = {}) {
  const aid = id();
  const item = id();
  await insert('activities', {
    id: aid,
    course_id: t.cid,
    kind,
    title: 'Quiz',
    status: 'closed',
    status_changed_at: T,
    flushed_at: T,
    created_by: t.teacher.id,
    created_at: T,
    updated_at: T,
    ...extra,
  });
  await insert('activity_items', { id: item, activity_id: aid, type: 'text' });
  return { aid, item };
}

/** A submitted paper; `score` null = opened but never answered. */
async function paper(a: { aid: string; item: string }, u: TestUser, score: number | null) {
  const sid = id();
  const key = `u:${u.id}`;
  await insert('submissions', {
    id: sid,
    activity_id: a.aid,
    run_no: 1,
    respondent_key: key,
    user_id: u.id,
    status: 'submitted',
    total_score: score ?? 0,
  });
  await insert('exam_item_assignments', { activity_id: a.aid, run_no: 1, user_id: u.id, item_id: a.item, draw_group: 'g' });
  if (score === null) return;
  await insert('responses', {
    id: id(),
    submission_id: sid,
    activity_id: a.aid,
    item_id: a.item,
    run_no: 1,
    respondent_key: key,
    user_id: u.id,
    answer_json: '{}',
    score,
    submitted_at: T,
  });
}

const scores = (aid: string) =>
  rows('SELECT user_id, respondent_key, total_score FROM submissions WHERE activity_id = ? ORDER BY user_id', aid);

async function homework(t: Twins) {
  const hid = id();
  await insert('assignments', { id: hid, course_id: t.cid, title: 'HW', created_by: t.teacher.id, created_at: T, updated_at: T });
  return hid;
}
async function handIn(hid: string, u: TestUser, score: number) {
  const fid = id();
  await insert('files', {
    id: fid,
    owner_id: u.id,
    purpose: 'assignment_submission',
    r2_key: fid,
    content_type: 'application/pdf',
    size_bytes: 1,
    created_at: T,
  });
  await insert('assignment_submissions', { assignment_id: hid, user_id: u.id, file_id: fid, submitted_at: T, score });
}

const member = (cid: string, uid: string) =>
  d1
    .prepare(
      'SELECT course_role, seat_no, student_no, joined_via, status, created_at FROM course_members WHERE course_id = ? AND user_id = ?',
    )
    .bind(cid, uid)
    .first();
const deleted = async (uid: string) => (await rows('SELECT 1 FROM users WHERE id = ? AND deleted_at IS NOT NULL', uid)).length === 1;

interface Audit {
  shared: { course_id: string; school_account: string; basis: string }[];
  overridden: { table: string; course_id: string; ref?: string; dropped: string }[];
  overridden_count: number;
}
const audits = async (from: string) =>
  (
    await rows<{ details_json: string }>("SELECT details_json FROM audit_events WHERE action = 'account.merge' AND target_id = ?", from)
  ).map((r) => JSON.parse(r.details_json) as Audit);

// Either account may be the one that survives; which records win must not depend on it.
describe.each(['personal', 'school'] as const)('merging a shared course, keeping the %s account', (survivor) => {
  const go = async (t: Twins) => {
    const keep = t[survivor];
    const drop = survivor === 'school' ? t.personal : t.school;
    await mergeData(env, keep.id, drop.id, {});
    expect(await deleted(drop.id)).toBe(true);
    return { keep, drop };
  };

  it('one membership: the school account’s row, gaps filled from the other, the earlier join date', async () => {
    const t = await twins();
    const { keep, drop } = await go(t);
    expect(await member(t.cid, keep.id)).toEqual({
      course_role: 'student',
      seat_no: 1,
      student_no: 'B1',
      joined_via: 'import',
      status: 'active',
      created_at: T,
    });
    expect(await member(t.cid, drop.id)).toBeNull();
  });

  it('attendance: both weeks are kept, a placeholder never beats a real record, a real conflict takes the school one', async () => {
    const t = await twins();
    const [w1, w2, w3, w4, w5] = [await sheet(t), await sheet(t), await sheet(t), await sheet(t), await sheet(t)];
    await mark(w1, t.school, 'on_time');
    await mark(w1, t.personal, null);
    await mark(w2, t.school, null);
    await mark(w2, t.personal, 'on_time');
    await mark(w3, t.school, 'late');
    await mark(w3, t.personal, 'on_time');
    await mark(w4, t.personal, 'late'); // only one account has it
    await mark(w5, t.school, null);
    await mark(w5, t.personal, null);
    const { keep, drop } = await go(t);
    const got = new Map(
      (await rows<{ attendance_id: string; status: string }>('SELECT * FROM attendance_records WHERE user_id = ?', keep.id)).map((r) => [
        r.attendance_id,
        r.status,
      ]),
    );
    expect([w1, w2, w3, w4, w5].map((w) => got.get(w))).toEqual(['on_time', 'on_time', 'late', 'late', 'absent']);
    expect(await rows('SELECT 1 FROM attendance_records WHERE user_id = ?', drop.id)).toEqual([]);
    expect(await rows('SELECT record_count FROM attendance_sessions WHERE id = ?', w3)).toEqual([{ record_count: 1 }]);
    // Only the real record that was dropped is reported.
    const [log] = await audits(drop.id);
    expect(log?.overridden).toEqual([{ table: 'attendance_records', course_id: t.cid, ref: w3, dropped: t.personal.id }]);
    expect(log?.shared).toEqual([{ course_id: t.cid, school_account: t.school.id, basis: 'academic_email' }]);
  });

  it('papers are kept or dropped whole; an unanswered one loses; the only one is kept', async () => {
    const t = await twins();
    const both = await activity(t);
    await paper(both, t.school, 6);
    await paper(both, t.personal, 9);
    const blank = await activity(t);
    await paper(blank, t.school, null);
    await paper(blank, t.personal, 8);
    const only = await activity(t);
    await paper(only, t.personal, 7);
    const { keep } = await go(t);
    const mine = (score: number) => [{ user_id: keep.id, respondent_key: `u:${keep.id}`, total_score: score }];
    expect(await scores(both.aid)).toEqual(mine(6));
    expect(await scores(blank.aid)).toEqual(mine(8));
    expect(await scores(only.aid)).toEqual(mine(7));
    for (const a of [both, blank, only]) {
      expect(await rows('SELECT user_id, respondent_key FROM responses WHERE activity_id = ?', a.aid)).toEqual([
        { user_id: keep.id, respondent_key: `u:${keep.id}` },
      ]);
      expect(await rows('SELECT user_id FROM exam_item_assignments WHERE activity_id = ?', a.aid)).toEqual([{ user_id: keep.id }]);
    }
    expect(await rows('SELECT response_count, submission_count FROM activities WHERE id = ?', both.aid)).toEqual([
      { response_count: 1, submission_count: 1 },
    ]);
  });

  it('an anonymous activity’s override is counted without saying which activity', async () => {
    const t = await twins();
    const anon = await activity(t, 'set', { anonymous: 1 });
    await paper(anon, t.school, 1);
    await paper(anon, t.personal, 2);
    const { drop } = await go(t);
    const [log] = await audits(drop.id);
    expect(log?.overridden).toEqual([{ table: 'submissions', course_id: t.cid, dropped: t.personal.id }]);
    expect(JSON.stringify(log)).not.toContain(anon.aid);
  });

  it('homework, groups, group snapshots, extensions, SEB exemptions, alerts and monitor events', async () => {
    const t = await twins();
    const both = await homework(t);
    await handIn(both, t.school, 70);
    await handIn(both, t.personal, 90);
    const only = await homework(t);
    await handIn(only, t.personal, 80);

    const [g1, g2] = [id(), id()];
    for (const [g, u] of [
      [g1, t.school],
      [g2, t.personal],
    ] as const) {
      await insert('groups', { id: g, course_id: t.cid, name: g.slice(0, 8), created_at: T });
      await insert('group_members', { group_id: g, user_id: u.id, course_id: t.cid });
    }
    const exam = await activity(t);
    const otherExam = await activity(t);
    const itemActivity = (aid: string, userId: string, device: string, at: number) =>
      insert('exam_item_activity', {
        activity_id: aid,
        run_no: 1,
        user_id: userId,
        device_id: device,
        totals: '{}',
        total_ms: 0,
        total_changes: 0,
        received_at: ts(at),
      });
    for (const [g, u, extra] of [
      [g1, t.school, 60],
      [g2, t.personal, 120],
    ] as const) {
      await insert('activity_group_snapshots', { activity_id: exam.aid, run_no: 1, group_id: g, group_name: 'g', user_id: u.id });
      await insert('exam_windows', {
        id: id(),
        activity_id: exam.aid,
        run_no: 1,
        user_id: u.id,
        extra_sec: extra,
        reason: 'other',
        created_by: t.teacher.id,
        created_at: T,
        updated_at: T,
      });
      await insert('seb_exemptions', { activity_id: exam.aid, user_id: u.id, set_by: t.teacher.id, set_at: extra });
      await insert('exam_monitor_events', {
        id: id(),
        activity_id: exam.aid,
        run_no: 1,
        user_id: u.id,
        kind: 'leave',
        client_id: 'same',
        received_at: extra,
      });
      await insert('exam_monitor_events', {
        id: id(),
        activity_id: exam.aid,
        run_no: 1,
        user_id: u.id,
        kind: 'leave',
        client_id: `own-${extra}`,
        received_at: extra,
      });
      await insert('exam_monitor_signals', {
        activity_id: exam.aid,
        run_no: 1,
        user_id: u.id,
        kind: 'blur',
        client_id: 'same',
        received_at: extra,
      });
      await insert('exam_monitor_beats', { activity_id: exam.aid, run_no: 1, user_id: u.id, last_seen_at: extra, beats: 1 });
      await itemActivity(exam.aid, u.id, 'same', extra);
      await insert('exam_student_rules', {
        activity_id: exam.aid,
        user_id: u.id,
        no_limits: true,
        set_by: t.teacher.id,
        set_at: ts(extra),
      });
    }
    // Another device's row is its own; a rule set by the absorbed account is the kept one's.
    await itemActivity(exam.aid, t.personal.id, 'other', 180);
    await insert('exam_student_rules', {
      activity_id: otherExam.aid,
      user_id: t.personal.id,
      no_limits: true,
      set_by: t.personal.id,
      set_at: ts(1),
    });
    await insert('seb_exemptions', { activity_id: otherExam.aid, user_id: t.personal.id, set_by: t.teacher.id, set_at: 1 });
    await insert('exam_monitor_beats', { activity_id: otherExam.aid, run_no: 1, user_id: t.personal.id, last_seen_at: 1, beats: 1 });
    const alert = (u: TestUser, rule: string, value: number) =>
      insert('learning_alerts', {
        id: id(),
        course_id: t.cid,
        user_id: u.id,
        rule,
        value,
        threshold: 1,
        triggered_at: T,
        checked_at: T,
        created_at: T,
        updated_at: T,
      });
    await alert(t.school, 'grade', 10);
    await alert(t.personal, 'grade', 20);
    await alert(t.personal, 'answer_rate', 30);
    for (const [u, note] of [
      [t.school, 'school'],
      [t.personal, 'personal'],
    ] as const)
      await insert('early_warning_reviews', {
        id: id(),
        course_id: t.cid,
        user_id: u.id,
        decision: 'confirmed',
        reasons_json: '[]',
        note,
        decided_by: t.teacher.id,
        decided_at: T,
      });

    const { keep, drop } = await go(t);
    expect(await rows('SELECT user_id, score FROM assignment_submissions WHERE assignment_id = ?', both)).toEqual([
      { user_id: keep.id, score: 70 },
    ]);
    expect(await rows('SELECT user_id, score FROM assignment_submissions WHERE assignment_id = ?', only)).toEqual([
      { user_id: keep.id, score: 80 },
    ]);
    expect(await rows('SELECT group_id, user_id FROM group_members WHERE course_id = ?', t.cid)).toEqual([
      { group_id: g1, user_id: keep.id },
    ]);
    expect(await rows('SELECT group_id, user_id FROM activity_group_snapshots WHERE activity_id = ?', exam.aid)).toEqual([
      { group_id: g1, user_id: keep.id },
    ]);
    expect(await rows('SELECT user_id, extra_sec FROM exam_windows WHERE activity_id = ?', exam.aid)).toEqual([
      { user_id: keep.id, extra_sec: 60 },
    ]);
    expect(await rows('SELECT user_id, set_at FROM seb_exemptions WHERE activity_id = ?', exam.aid)).toEqual([
      { user_id: keep.id, set_at: 60 },
    ]);
    expect(await rows('SELECT user_id FROM seb_exemptions WHERE activity_id = ?', otherExam.aid)).toEqual([{ user_id: keep.id }]);
    expect(
      await rows('SELECT client_id, received_at, user_id FROM exam_monitor_events WHERE activity_id = ? ORDER BY client_id', exam.aid),
    ).toEqual([
      { client_id: 'own-120', received_at: 120, user_id: keep.id },
      { client_id: 'own-60', received_at: 60, user_id: keep.id },
      { client_id: 'same', received_at: 60, user_id: keep.id },
    ]);
    expect(await rows('SELECT client_id, received_at, user_id FROM exam_monitor_signals WHERE activity_id = ?', exam.aid)).toEqual([
      { client_id: 'same', received_at: 60, user_id: keep.id },
    ]);
    expect(
      await rows(
        'SELECT last_seen_at, user_id FROM exam_monitor_beats WHERE activity_id IN (?, ?) ORDER BY last_seen_at',
        exam.aid,
        otherExam.aid,
      ),
    ).toEqual([
      { last_seen_at: 1, user_id: keep.id },
      { last_seen_at: 60, user_id: keep.id },
    ]);
    expect(
      await rows(
        `SELECT device_id, ${msOf('received_at')}, user_id FROM exam_item_activity WHERE activity_id = ? ORDER BY device_id`,
        exam.aid,
      ),
    ).toEqual([
      { device_id: 'other', received_at: 180, user_id: keep.id },
      { device_id: 'same', received_at: 60, user_id: keep.id },
    ]);
    expect(await rows(`SELECT user_id, ${msOf('set_at')} FROM exam_student_rules WHERE activity_id = ?`, exam.aid)).toEqual([
      { user_id: keep.id, set_at: 60 },
    ]);
    expect(await rows('SELECT user_id, set_by FROM exam_student_rules WHERE activity_id = ?', otherExam.aid)).toEqual([
      { user_id: keep.id, set_by: keep.id },
    ]);
    expect(await rows('SELECT rule, value, user_id FROM learning_alerts WHERE course_id = ? ORDER BY rule', t.cid)).toEqual([
      { rule: 'answer_rate', value: 30, user_id: keep.id },
      { rule: 'grade', value: 10, user_id: keep.id },
    ]);
    expect(await rows('SELECT note, user_id FROM early_warning_reviews WHERE course_id = ?', t.cid)).toEqual([
      { note: 'school', user_id: keep.id },
    ]);
    const [log] = await audits(drop.id);
    expect(new Set(log?.overridden.map((o) => o.table))).toEqual(
      new Set([
        'assignment_submissions',
        'group_members',
        'activity_group_snapshots',
        'exam_windows',
        'seb_exemptions',
        'exam_monitor_events',
        'exam_monitor_signals',
        'exam_monitor_beats',
        'exam_item_activity',
        'exam_student_rules',
        'learning_alerts',
        'early_warning_reviews',
      ]),
    );
    expect(log?.overridden.every((o) => o.dropped === t.personal.id)).toBe(true);
    expect(log?.overridden_count).toBe(log?.overridden.length);
  });

  it('per-question activity and rules of a course only the absorbed account is in move to the kept one', async () => {
    const t = await twins();
    const absorbed = survivor === 'school' ? t.personal : t.school;
    const cid = await createCourse(t.teacher, { joinCode: null });
    await addMember(cid, absorbed, 'student', 3);
    const { aid } = await activity({ ...t, cid });
    await insert('exam_item_activity', {
      activity_id: aid,
      run_no: 1,
      user_id: absorbed.id,
      device_id: 'd',
      totals: '{}',
      total_ms: 0,
      total_changes: 0,
      received_at: ts(T),
    });
    await insert('exam_student_rules', { activity_id: aid, user_id: absorbed.id, no_limits: true, set_by: absorbed.id });
    const { keep } = await go(t);
    expect(await rows('SELECT user_id FROM exam_item_activity WHERE activity_id = ?', aid)).toEqual([{ user_id: keep.id }]);
    expect(await rows('SELECT user_id, set_by FROM exam_student_rules WHERE activity_id = ?', aid)).toEqual([
      { user_id: keep.id, set_by: keep.id },
    ]);
  });

  it('peer reviews: self-reviews vanish, a double review keeps the school account’s side', async () => {
    const t = await twins();
    const third = await createUser();
    await addMember(t.cid, third, 'student', 3);
    const peer = await activity(t, 'peer');
    const criterion = id();
    const review = (from: TestUser, to: TestUser, score: number) =>
      insert('peer_reviews', {
        id: id(),
        activity_id: peer.aid,
        run_no: 1,
        reviewer_id: from.id,
        target_user_id: to.id,
        criterion_id: criterion,
        score,
        submitted_at: T,
      });
    await review(t.school, third, 1);
    await review(t.personal, third, 2);
    await review(third, t.school, 3);
    await review(third, t.personal, 4);
    await review(t.school, t.personal, 5);
    await review(t.personal, t.school, 6);
    const { keep } = await go(t);
    expect(
      await rows('SELECT reviewer_id, target_user_id, score FROM peer_reviews WHERE activity_id = ? ORDER BY score', peer.aid),
    ).toEqual([
      { reviewer_id: keep.id, target_user_id: third.id, score: 1 },
      { reviewer_id: third.id, target_user_id: keep.id, score: 3 },
    ]);
    expect(await rows('SELECT response_count, submission_count FROM activities WHERE id = ?', peer.aid)).toEqual([
      { response_count: 2, submission_count: 2 },
    ]);
  });

  it('read marks and messages are put together, and the course statistics are invalidated', async () => {
    const t = await twins();
    const ann = id();
    const unread = id();
    for (const a of [ann, unread]) {
      await insert('announcements', { id: a, course_id: t.cid, title: 'x', author_id: t.teacher.id, published_at: T, updated_at: T });
    }
    await insert('announcement_reads', { announcement_id: ann, user_id: t.school.id, read_at: 20 });
    await insert('announcement_reads', { announcement_id: ann, user_id: t.personal.id, read_at: 10 });
    await insert('announcement_reads', { announcement_id: unread, user_id: t.personal.id, read_at: 30 });
    await insert('course_seen', { user_id: t.school.id, course_id: t.cid, tab: 'discussions', seen_at: 20 });
    await insert('course_seen', { user_id: t.personal.id, course_id: t.cid, tab: 'discussions', seen_at: 40 });
    for (const u of [t.school, t.personal]) {
      await insert('course_messages', { id: id(), course_id: t.cid, student_id: u.id, sender_id: u.id, body: 'hi', created_at: T });
    }
    const topic = id();
    await insert('discussion_topics', { id: topic, course_id: t.cid, title: 't', author_id: t.teacher.id, created_at: T, updated_at: T });
    for (const u of [t.school, t.personal]) {
      await insert('discussion_replies', { id: id(), topic_id: topic, author_id: u.id, body: 'r', created_at: T });
    }
    const { keep } = await go(t);
    expect(
      await rows(
        'SELECT read_at FROM announcement_reads WHERE user_id = ? AND announcement_id IN (?, ?) ORDER BY read_at',
        keep.id,
        ann,
        unread,
      ),
    ).toEqual([{ read_at: 10 }, { read_at: 30 }]);
    expect(await rows('SELECT user_id, seen_at FROM course_seen WHERE course_id = ?', t.cid)).toEqual([{ user_id: keep.id, seen_at: 40 }]);
    expect(await rows('SELECT student_id, sender_id FROM course_messages WHERE course_id = ?', t.cid)).toEqual([
      { student_id: keep.id, sender_id: keep.id },
      { student_id: keep.id, sender_id: keep.id },
    ]);
    expect(await rows('SELECT DISTINCT author_id FROM discussion_replies WHERE topic_id = ?', topic)).toEqual([{ author_id: keep.id }]);
    expect(await rows('SELECT stats_rev FROM courses WHERE id = ?', t.cid)).toEqual([{ stats_rev: 1 }]);
  });

  it('saved export layouts follow the account; where both saved one, the surviving account’s stays', async () => {
    const t = await twins();
    const other = await createCourse(t.teacher, { joinCode: null });
    const layout = (course_id: string, u: TestUser, config_json: string) =>
      insert('export_layouts', { course_id, kind: 'grade_summary', user_id: u.id, config_json, updated_by: u.id, updated_at: T });
    const keepFirst = survivor === 'school' ? t.school : t.personal;
    const dropFirst = survivor === 'school' ? t.personal : t.school;
    await layout(t.cid, keepFirst, 'kept');
    await layout(t.cid, dropFirst, 'dropped');
    await layout(other, dropFirst, 'moved');
    const { keep, drop } = await go(t);
    expect(await rows('SELECT config_json FROM export_layouts WHERE user_id = ? ORDER BY config_json', keep.id)).toEqual([
      { config_json: 'kept' },
      { config_json: 'moved' },
    ]);
    expect(await rows('SELECT 1 FROM export_layouts WHERE user_id = ?', drop.id)).toEqual([]);
  });
});

describe('memberships of a shared course', () => {
  const state = (cid: string, uid: string) =>
    rows('SELECT course_role, status FROM course_members WHERE course_id = ? AND user_id = ?', cid, uid);

  it.each(['ta', 'owner'] as const)('refuses when one is %s and the other a student, even removed, and changes nothing', async (role) => {
    const t = await twins();
    await run('UPDATE course_members SET course_role = ?, seat_no = NULL WHERE user_id = ?', role, t.personal.id);
    await run("UPDATE course_members SET status = 'removed', removed_at = ? WHERE user_id = ?", T, t.school.id);
    const w = await sheet(t);
    await mark(w, t.school, 'on_time');
    for (const [a, b] of [
      [t.school, t.personal],
      [t.personal, t.school],
    ] as const) {
      await expect(mergeData(env, a.id, b.id, {})).rejects.toMatchObject({
        code: 'auth.errMergeRoleConflict',
      });
    }
    expect(await state(t.cid, t.school.id)).toEqual([{ course_role: 'student', status: 'removed' }]);
    expect(await state(t.cid, t.personal.id)).toEqual([{ course_role: role, status: 'active' }]);
    expect(await deleted(t.school.id)).toBe(false);
    expect(await deleted(t.personal.id)).toBe(false);
  });

  it.each([
    { school: 1, personal: 0, merged: 0 },
    { school: 0, personal: 1, merged: 0 },
    { school: 1, personal: 1, merged: 1 },
  ])('auditing $school + $personal merges to $merged: a formal enrolment is never lost', async (c) => {
    const t = await twins();
    await run('UPDATE course_members SET auditing = ? WHERE user_id = ?', c.school, t.school.id);
    await run('UPDATE course_members SET auditing = ? WHERE user_id = ?', c.personal, t.personal.id);
    await mergeData(env, t.school.id, t.personal.id, {});
    expect(await rows('SELECT auditing FROM course_members WHERE course_id = ? AND user_id = ?', t.cid, t.school.id)).toEqual([
      { auditing: c.merged },
    ]);
  });

  it('two staff accounts keep the higher role', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const second = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher, { joinCode: null });
    await addMember(cid, second, 'ta');
    await mergeData(env, second.id, teacher.id, {});
    expect(await state(cid, second.id)).toEqual([{ course_role: 'owner', status: 'active' }]);
    expect(await rows('SELECT owner_id FROM courses WHERE id = ?', cid)).toEqual([{ owner_id: second.id }]);
  });

  it.each([
    ['school', 'active'],
    ['personal', 'active'],
    ['both', 'removed'],
  ] as const)('removed (%s) → %s', async (which, expected) => {
    const t = await twins();
    const gone = which === 'both' ? [t.school, t.personal] : [t[which]];
    for (const u of gone) await run("UPDATE course_members SET status = 'removed', removed_at = ? WHERE user_id = ?", T, u.id);
    await mergeData(env, t.personal.id, t.school.id, {});
    expect(await state(t.cid, t.personal.id)).toEqual([{ course_role: 'student', status: expected }]);
  });

  it('a removed row’s seat that someone else now holds is not taken back', async () => {
    const t = await twins();
    await run("UPDATE course_members SET status = 'removed', removed_at = ? WHERE user_id = ?", T, t.school.id);
    await run('UPDATE course_members SET seat_no = NULL WHERE user_id = ?', t.personal.id);
    await addMember(t.cid, await createUser(), 'student', 1);
    await mergeData(env, t.personal.id, t.school.id, {});
    expect(await member(t.cid, t.personal.id)).toMatchObject({ status: 'active', seat_no: null });
  });
});

describe('which account is the school one', () => {
  const row = (user_id: string, email: string, joined_via: string, created_at: number) => ({
    course_id: 'c',
    user_id,
    email,
    joined_via,
    created_at,
    course_role: 'student' as const,
    seat_no: null,
    student_no: null,
    student_no_state: null,
    student_no_from_roster: null,
    student_no_taken: null,
    status: 'active' as const,
    removed_at: null,
    auditing: 0,
  });
  const pick = (a: ReturnType<typeof row>, b: ReturnType<typeof row>, domains: string[] = []) => {
    const one = schoolAccount(a, b, new Set(domains));
    const reversed = schoolAccount(b, a, new Set(domains));
    expect(reversed.row.user_id).toBe(one.row.user_id);
    return [one.row.user_id, one.basis];
  };

  it('school domain, then academic address, then roster, then who joined first, then the id', () => {
    expect(pick(row('a', 'x@other.edu', 'import', 1), row('b', 'x@uni.tw', 'join_code', 2), ['uni.tw'])).toEqual(['b', 'school_domain']);
    expect(pick(row('a', 'x@gmail.com', 'import', 1), row('b', 'x@mail.ntu.edu.tw', 'join_code', 2))).toEqual(['b', 'academic_email']);
    expect(pick(row('a', 'x@gmail.com', 'join_code', 1), row('b', 'y@gmail.com', 'invite', 2))).toEqual(['b', 'roster']);
    expect(pick(row('a', 'x@u.ac.jp', 'import', 2), row('b', 'y@a.edu', 'manual', 1))).toEqual(['b', 'joined_first']);
    expect(pick(row('b', 'x@gmail.com', 'join_code', 1), row('a', 'y@gmail.com', 'join_code', 1))).toEqual(['a', 'user_id']);
  });

  it('uses the e-mail domains of the course’s school', async () => {
    const t = await twins();
    const schoolId = await createSchool();
    await insert('school_sso', {
      school_id: schoolId,
      authorization_endpoint: 'https://x/a',
      token_endpoint: 'https://x/t',
      client_id: 'c',
      email_domains_json: JSON.stringify(['gmail.com']),
      updated_at: T,
    });
    await run('UPDATE courses SET school_id = ? WHERE id = ?', schoolId, t.cid);
    const w = await sheet(t);
    await mark(w, t.school, 'late');
    await mark(w, t.personal, 'on_time');
    await mergeData(env, t.school.id, t.personal.id, {});
    expect(await rows('SELECT status FROM attendance_records WHERE attendance_id = ?', w)).toEqual([{ status: 'on_time' }]);
    expect((await audits(t.personal.id))[0]?.shared[0]?.basis).toBe('school_domain');
  });
});

describe('still refused, and safe to repeat', () => {
  const snapshot = (t: Twins) =>
    Promise.all(
      ['course_members', 'attendance_records', 'submissions', 'responses'].map((table) =>
        rows(`SELECT * FROM ${table} WHERE user_id IN (?, ?) ORDER BY ctid`, t.school.id, t.personal.id),
      ),
    );
  async function withData() {
    const t = await twins();
    const w = await sheet(t);
    await mark(w, t.school, 'late');
    await mark(w, t.personal, 'on_time');
    const exam = await activity(t);
    await paper(exam, t.school, 6);
    await paper(exam, t.personal, 9);
    return { t, exam };
  }

  it('something live in the shared course', async () => {
    const { t } = await withData();
    await activity(t, 'set', { status: 'open', flushed_at: null, hard_close_at: T });
    await expect(mergeData(env, t.personal.id, t.school.id, {})).rejects.toMatchObject({
      code: 'auth.errMergeBusy',
    });
  });

  it('an exam window still to come on either account of a shared course', async () => {
    const { t } = await withData();
    const exam = await activity(t, 'exam', { status: 'ready', flushed_at: null });
    await insert('exam_windows', {
      id: id(),
      activity_id: exam.aid,
      run_no: 1,
      user_id: t.personal.id,
      extra_sec: 60,
      reason: 'other',
      created_by: t.teacher.id,
      created_at: T,
      updated_at: T,
    });
    for (const [a, b] of [
      [t.school, t.personal],
      [t.personal, t.school],
    ] as const) {
      await expect(mergeData(env, a.id, b.id, {})).rejects.toMatchObject({ code: 'auth.errMergeBusy' });
    }
  });

  it('a write that fails midway leaves both accounts untouched, and the retry completes', async () => {
    const { t } = await withData();
    const before = await snapshot(t);
    // The retirement is near the end of the batch: everything before it has already run when it fails.
    await run(`CREATE FUNCTION boom() RETURNS trigger LANGUAGE plpgsql AS $$ BEGIN RAISE EXCEPTION 'boom'; END $$`);
    await run(`CREATE TRIGGER boom BEFORE UPDATE ON users FOR EACH ROW WHEN (NEW.deleted_at IS NOT NULL AND OLD.id = '${t.school.id}')
               EXECUTE FUNCTION boom()`);
    await expect(mergeData(env, t.personal.id, t.school.id, {})).rejects.toThrow(/boom/);
    expect(await snapshot(t)).toEqual(before);
    expect(await audits(t.school.id)).toEqual([]);
    await run('DROP TRIGGER boom ON users');
    await run('DROP FUNCTION boom()');
    await mergeData(env, t.personal.id, t.school.id, {});
    expect(await deleted(t.school.id)).toBe(true);
  });

  it('a redelivered event changes nothing more, and acknowledges again', async () => {
    const { t, exam } = await withData();
    const ackMerge = vi
      .fn()
      .mockRejectedValueOnce(new Error('down'))
      .mockResolvedValue({ ok: true, data: { status: 'done' } });
    const e = testEnv({ UNICOU_AUTH: { ackMerge } as unknown as UniAuthRpc });
    const requestId = id();
    const deliver = async () => {
      const body: UniAuthEventMessage = {
        type: 'account.merged',
        requestId,
        fromUserId: t.school.id,
        toUserId: t.personal.id,
        eventId: id(),
        at: T,
      };
      const msg = { body, ack: vi.fn(), retry: vi.fn() };
      await handleUniAuthEvents({ queue: 'uniauth-events-unicou', messages: [msg] } as unknown as MessageBatch, e);
      return msg;
    };
    expect((await deliver()).retry).toHaveBeenCalled(); // merged, but the ack was lost
    const after = await snapshot(t);
    expect((await deliver()).ack).toHaveBeenCalled();
    expect(await snapshot(t)).toEqual(after);
    expect(ackMerge).toHaveBeenLastCalledWith({ requestId, ok: true });
    expect(await audits(t.school.id)).toHaveLength(1);
    expect(await scores(exam.aid)).toEqual([{ user_id: t.personal.id, respondent_key: `u:${t.personal.id}`, total_score: 6 }]);
  });

  it('two deliveries at once merge once', async () => {
    const { t } = await withData();
    const results = await Promise.allSettled([
      mergeData(env, t.personal.id, t.school.id, {}),
      mergeData(env, t.personal.id, t.school.id, {}),
    ]);
    expect(results.filter((r) => r.status === 'fulfilled').length).toBeGreaterThanOrEqual(1);
    expect(await audits(t.school.id)).toHaveLength(1);
    expect(await rows('SELECT status FROM attendance_records WHERE user_id = ?', t.personal.id)).toEqual([{ status: 'late' }]);
    expect(await rows('SELECT total_score FROM submissions WHERE user_id = ?', t.personal.id)).toEqual([{ total_score: 6 }]);
  });
});

describe('blocks', () => {
  const block = (blocker: string, blocked: string, at: number) =>
    insert('user_blocks', { blocker_id: blocker, blocked_id: blocked, created_at: at });
  const blocksOf = (...ids: string[]) =>
    rows<{ blocker_id: string; blocked_id: string; created_at: number }>(
      `SELECT blocker_id, blocked_id, created_at FROM user_blocks
        WHERE blocker_id IN (${ids.map(() => '?').join(', ')}) OR blocked_id IN (${ids.map(() => '?').join(', ')}) ORDER BY created_at`,
      ...ids,
      ...ids,
    );
  const people = async () => ({ keep: (await createUser()).id, gone: (await createUser()).id, x: (await createUser()).id });

  it('follow the account, both the ones it made and the ones made against it', async () => {
    const { keep, gone, x } = await people();
    const y = (await createUser()).id;
    await block(gone, x, 1);
    await block(y, gone, 2);
    await mergeData(env, keep, gone, {});
    expect(await blocksOf(keep, gone)).toEqual([
      { blocker_id: keep, blocked_id: x, created_at: 1 },
      { blocker_id: y, blocked_id: keep, created_at: 2 },
    ]);
  });

  it('a block both accounts have, in either direction, is kept once', async () => {
    const { keep, gone, x } = await people();
    await block(keep, x, 1);
    await block(gone, x, 2);
    await block(x, keep, 3);
    await block(x, gone, 4);
    await mergeData(env, keep, gone, {});
    expect(await blocksOf(keep, gone)).toEqual([
      { blocker_id: keep, blocked_id: x, created_at: 1 },
      { blocker_id: x, blocked_id: keep, created_at: 3 },
    ]);
  });

  it('ends a friendship the other account had with somebody blocked, whoever did the blocking', async () => {
    const { keep, gone, x } = await people();
    const y = (await createUser()).id;
    const z = (await createUser()).id;
    const friends = async (a: string, b: string) => {
      const [lo, hi] = a < b ? [a, b] : [b, a];
      await insert('friendships', { user_lo: lo, user_hi: hi, requested_by: a, status: 'accepted', created_at: 1, accepted_at: 1 });
    };
    await friends(gone, x);
    await friends(keep, y);
    await friends(gone, z);
    await block(keep, x, 1);
    await block(y, gone, 2);
    await mergeData(env, keep, gone, {});
    const left = await rows<{ user_lo: string; user_hi: string }>(
      'SELECT user_lo, user_hi FROM friendships WHERE user_lo IN (?, ?) OR user_hi IN (?, ?)',
      keep,
      gone,
      keep,
      gone,
    );
    expect(left.map((r) => [r.user_lo, r.user_hi].sort())).toEqual([[keep, z].sort()]);
  });

  it('the two accounts having blocked each other leaves nobody blocking themselves', async () => {
    const { keep, gone, x } = await people();
    await block(keep, gone, 1);
    await block(gone, keep, 2);
    await block(gone, x, 3);
    await block(x, gone, 4);
    await mergeData(env, keep, gone, {});
    expect(await blocksOf(keep, gone)).toEqual([
      { blocker_id: keep, blocked_id: x, created_at: 3 },
      { blocker_id: x, blocked_id: keep, created_at: 4 },
    ]);
  });
});
