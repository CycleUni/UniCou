import { d1 } from '../pg';
/** Deleting a course removes everything uploaded or generated for it, stored files included (SDD §12.5, jobs/purgeCourses.ts). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { purgeDeletedCourses, PURGED_TABLES } from '../../src/jobs/purgeCourses';
import { call } from '../helpers/app';
import { createCourse, createUser } from '../helpers/fixtures';
import { createQuestion, drainAlarms, liveCourse, openSheet, opt, playQuestion, answer, type LiveCourse } from '../helpers/live';

const db = d1;
const id = () => crypto.randomUUID();
const now = () => Date.now();

async function file(lc: LiveCourse, purpose: string, status = 'committed', owner = lc.students[0]?.id ?? lc.teacher.id) {
  const fid = id();
  const key = `c/${lc.cid}/${purpose}/${fid}`;
  await db
    .prepare(
      `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at) VALUES (?, ?, ?, ?, ?, 'application/pdf', 1, ?, ?, ?)`,
    )
    .bind(fid, owner, lc.cid, purpose, key, status, now(), status === 'pending' ? null : now())
    .run();
  await env.UNICOU_R2_FILES.put(key, new Uint8Array([1]));
  return { id: fid, key };
}

interface Seeded {
  keys: string[];
  exportKey: string;
  pendingKey: string;
  ids: Record<string, string[]>;
}

/** One per-question activity row and one rule of a student in an exam. */
async function examPageRows(activityId: string, userId: string) {
  await db
    .prepare(
      `INSERT INTO exam_item_activity (activity_id, run_no, user_id, device_id, totals, total_ms, total_changes, received_at)
       VALUES (?, 1, ?, 'd', '{}', 0, 0, now())`,
    )
    .bind(activityId, userId)
    .run();
  await db
    .prepare(`INSERT INTO exam_student_rules (activity_id, user_id, no_limits, set_by) VALUES (?, ?, true, ?)`)
    .bind(activityId, userId, userId)
    .run();
}

it('the monitoring data state goes with its activity or user, for a release whose purge does not name the table', async () => {
  const lc = await liveCourse(2);
  const [a = lc.teacher, b = lc.teacher] = lc.students;
  const q = await createQuestion(lc);
  const put = async (uid: string) => {
    await db.prepare(`INSERT INTO exam_monitor_beats (activity_id, run_no, user_id) VALUES (?, 1, ?)`).bind(q.id, uid).run();
    await examPageRows(q.id, uid);
  };
  const left = async () =>
    Promise.all(
      ['exam_monitor_beats', 'exam_item_activity', 'exam_student_rules'].map(
        async (t) =>
          (await db.prepare(`SELECT user_id FROM ${t} WHERE activity_id = ?`).bind(q.id).all<{ user_id: string }>()).results.length,
      ),
    );
  const guest = await createUser();
  for (const uid of [a.id, b.id, guest.id]) await put(uid);
  await db.prepare(`DELETE FROM user_consents WHERE user_id = ?`).bind(guest.id).run();
  await db.prepare(`DELETE FROM users WHERE id = ?`).bind(guest.id).run();
  expect(await left()).toEqual([2, 2, 2]);
  await db.prepare(`DELETE FROM activities WHERE id = ?`).bind(q.id).run();
  expect(await left()).toEqual([0, 0, 0]);
});

/** One of everything a teacher and students can leave in a course. */
async function seed(lc: LiveCourse): Promise<Seeded> {
  const student = lc.students[0];
  if (student === undefined) throw new Error('need a student');
  const t = now();
  // Activities with answers (registered student), item media and an answer image.
  const q = await createQuestion(lc);
  await playQuestion(lc, q, { duration_sec: 60 });
  await answer(student, q, { options: [opt(q, 'B')] });
  await drainAlarms(lc.stub);
  const media = await file(lc, 'item_media', 'committed', lc.teacher.id);
  const answerImage = await file(lc, 'answer_image');
  // Some of these tests run the cleanup a year ahead: the picture must outlive its own retention (as the homework files below).
  await db
    .prepare(`UPDATE files SET committed_at = ? WHERE id = ?`)
    .bind(t + 3650 * 86_400_000, answerImage.id)
    .run();
  await db.prepare(`UPDATE activity_items SET media_file_id = ? WHERE activity_id = ?`).bind(media.id, q.id).run();
  await examPageRows(q.id, student.id);
  // Attendance with a record.
  const sheet = await openSheet(lc);
  // Homework: a brief, a submission with two files (one is only listed in the files table: the 0004 JSON lists them all), a pending upload.
  const aid = id();
  await db
    .prepare(
      `INSERT INTO assignments (id, course_id, title, status, created_by, created_at, updated_at) VALUES (?, ?, 'hw', 'published', ?, ?, ?)`,
    )
    .bind(aid, lc.cid, lc.teacher.id, t, t)
    .run();
  // These tests run the cleanup a year ahead: the files must outlive homework retention so they test course purging only.
  await db
    .prepare(`INSERT INTO assignment_file_retention (assignment_id, keep_until) VALUES (?, ?)`)
    .bind(aid, t + 3650 * 86_400_000)
    .run();
  const brief = await file(lc, 'assignment_brief', 'committed', lc.teacher.id);
  const sub1 = await file(lc, 'assignment_submission');
  const sub2 = await file(lc, 'assignment_submission');
  const pending = await file(lc, 'assignment_submission', 'pending');
  await db
    .prepare(`INSERT INTO attachments (owner_type, owner_id, file_id, sort) VALUES ('assignment', ?, ?, 0)`)
    .bind(aid, brief.id)
    .run();
  await db
    .prepare(`INSERT INTO assignment_submissions (assignment_id, user_id, file_id, submitted_at) VALUES (?, ?, ?, ?)`)
    .bind(aid, student.id, sub1.id, t)
    .run();
  // sub2 belongs to the same submission (a second file): without a reference the cleanup would orphan it first.
  await db
    .prepare(`UPDATE assignment_submissions SET file_ids_json = ? WHERE assignment_id = ? AND user_id = ?`)
    .bind(JSON.stringify([sub1.id, sub2.id]), aid, student.id)
    .run();
  // Announcement with an attachment.
  const nid = id();
  await db
    .prepare(`INSERT INTO announcements (id, course_id, title, author_id, published_at, updated_at) VALUES (?, ?, 'n', ?, ?, ?)`)
    .bind(nid, lc.cid, lc.teacher.id, t, t)
    .run();
  const ann = await file(lc, 'announcement', 'committed', lc.teacher.id);
  await db
    .prepare(`INSERT INTO attachments (owner_type, owner_id, file_id, sort) VALUES ('announcement', ?, ?, 0)`)
    .bind(nid, ann.id)
    .run();
  await db.prepare(`INSERT INTO announcement_reads (announcement_id, user_id, read_at) VALUES (?, ?, ?)`).bind(nid, student.id, t).run();
  // An inbox snapshot of it in the student's notification center (course_id has no foreign key to cascade it).
  await db
    .prepare(
      `INSERT INTO notifications (id, user_id, kind, course_id, ref_id, title, created_at) VALUES (?, ?, 'announcement', ?, ?, 'n', ?)`,
    )
    .bind(id(), student.id, lc.cid, nid, t)
    .run();
  // Account-level inbox data is not course data: the purge must leave both of these alone.
  await db
    .prepare(`INSERT INTO user_notification_prefs (user_id, push_enabled, updated_at) VALUES (?, 1, ?) ON CONFLICT (user_id) DO NOTHING`)
    .bind(student.id, t)
    .run();
  await db
    .prepare(`INSERT INTO notifications (id, user_id, kind, title, created_at) VALUES (?, ?, 'site_notice', 'keep', ?)`)
    .bind(id(), student.id, t)
    .run();
  // Discussion, message, alert, group, folder.
  const topic = id();
  await db
    .prepare(`INSERT INTO discussion_topics (id, course_id, title, author_id, created_at, updated_at) VALUES (?, ?, 'd', ?, ?, ?)`)
    .bind(topic, lc.cid, student.id, t, t)
    .run();
  await db
    .prepare(`INSERT INTO discussion_replies (id, topic_id, author_id, body, created_at) VALUES (?, ?, ?, 'r', ?)`)
    .bind(id(), topic, student.id, t)
    .run();
  await db
    .prepare(`INSERT INTO course_messages (id, course_id, student_id, sender_id, body, created_at) VALUES (?, ?, ?, ?, 'hi', ?)`)
    .bind(id(), lc.cid, student.id, student.id, t)
    .run();
  const gid = id();
  await db.prepare(`INSERT INTO groups (id, course_id, name, created_at) VALUES (?, ?, 'g', ?)`).bind(gid, lc.cid, t).run();
  await db.prepare(`INSERT INTO group_members (group_id, user_id, course_id) VALUES (?, ?, ?)`).bind(gid, student.id, lc.cid).run();
  await db.prepare(`INSERT INTO folders (id, course_id, name, created_at) VALUES (?, ?, 'f', ?)`).bind(id(), lc.cid, t).run();
  // Slides: a deck with one page object. Export: a finished job with its object. A stray object whose row is gone.
  const deck = id();
  await db
    .prepare(
      `INSERT INTO slide_decks (id, course_id, title, page_count, bytes, rights_confirmed_at, created_at, ready_at) VALUES (?, ?, 's', 1, 1, ?, ?, ?)`,
    )
    .bind(deck, lc.cid, t, t, t)
    .run();
  await db
    .prepare(`INSERT INTO slide_pages (deck_id, page_no, content_type, size_bytes, uploaded) VALUES (?, 1, 'image/webp', 1, 1)`)
    .bind(deck)
    .run();
  const slideKey = `slides/${lc.cid}/${deck}/1`;
  await env.UNICOU_R2_FILES.put(slideKey, new Uint8Array([1]));
  const job = id();
  const exportKey = `exports/${lc.cid}/${job}.xlsx`;
  await db
    .prepare(
      `INSERT INTO export_jobs (id, course_id, requested_by, kind, format, status, r2_key, created_at, expires_at) VALUES (?, ?, ?, 'grade_summary', 'xlsx', 'done', ?, ?, ?)`,
    )
    .bind(job, lc.cid, lc.teacher.id, exportKey, t, t + 400 * 86_400_000)
    .run();
  await env.UNICOU_R2_EXPORTS.put(exportKey, new Uint8Array([1]));
  const stray = `c/${lc.cid}/answer_image/${id()}`;
  await env.UNICOU_R2_FILES.put(stray, new Uint8Array([1]));
  return {
    keys: [media, answerImage, brief, sub1, sub2, ann].map((f) => f.key).concat(slideKey, stray),
    // Uncommitted uploads are the regular cleanup's business (it may take it first); only the course purge must not leave it.
    pendingKey: pending.key,
    exportKey,
    ids: {
      course_id: [lc.cid],
      activity_id: [q.id],
      attendance_id: [sheet.id],
      assignment_id: [aid],
      announcement_id: [nid],
      topic_id: [topic],
      deck_id: [deck],
      group_id: [gid],
      file_id: [media.id, answerImage.id, brief.id, sub1.id, ann.id],
    },
  };
}

/** Every row of every table that still names one of the course's ids, whatever the table (finds tables added later too). */
async function leftovers(ids: Record<string, string[]>) {
  const cols = (
    await db
      .prepare(
        `SELECT table_name, column_name FROM information_schema.columns WHERE table_schema = 'public' AND column_name = ANY(?::text[]) AND table_name <> 'audit_events' ORDER BY 1, 2`,
      )
      .bind(`{${Object.keys(ids).join(',')}}`)
      .all<{ table_name: string; column_name: string }>()
  ).results;
  const found: string[] = [];
  for (const c of cols) {
    const n = await db
      .prepare(`SELECT COUNT(*) AS n FROM "${c.table_name}" WHERE "${c.column_name}" = ANY(?::text[])`)
      .bind(`{${(ids[c.column_name] ?? []).join(',')}}`)
      .first<{ n: number }>();
    if ((n?.n ?? 0) > 0) found.push(`${c.table_name}.${c.column_name}=${n?.n}`);
  }
  return found;
}

const exists = async (key: string) => (await env.UNICOU_R2_FILES.head(key)) !== null;
const courseRow = async (cid: string) =>
  (await db.prepare(`SELECT COUNT(*) AS n FROM courses WHERE id = ?`).bind(cid).first<{ n: number }>())?.n;

describe('cleanup: a deleted course is purged whole', () => {
  it('removes every row and every stored object of the course; another course and the accounts stay', async () => {
    const lc = await liveCourse(2);
    const other = await liveCourse(1);
    const mine = await seed(lc);
    const theirs = await seed(other);
    expect(await leftovers(mine.ids)).not.toEqual([]); // the sweep sees what was seeded

    expect((await call('DELETE', `/courses/${lc.cid}`, { headers: lc.staffHeaders })).status).toBe(204);
    await drainAlarms(lc.stub);
    // Soft-deleted, nothing purged before the cleanup.
    expect(await exists(mine.keys[0] ?? '')).toBe(true);

    const report = await cleanup(env);
    expect(report.failedSteps).toEqual([]);
    expect(report.coursesPurged).toBe(1);
    expect(report.courseObjectsDeleted).toBeGreaterThanOrEqual(7);

    expect(await courseRow(lc.cid)).toBe(0);
    expect(await leftovers(mine.ids)).toEqual([]);
    for (const k of [...mine.keys, mine.pendingKey]) expect(await exists(k), k).toBe(false);
    expect(await env.UNICOU_R2_EXPORTS.head(mine.exportKey)).toBeNull();
    // The course's inbox snapshots went with it (the leftovers sweep above); account-level ones stay.
    const keptInbox = await db
      .prepare(`SELECT COUNT(*) AS n FROM notifications WHERE user_id = ? AND course_id IS NULL`)
      .bind(lc.students[0]?.id)
      .first<{ n: number }>();
    expect(keptInbox?.n).toBe(1);
    const keptPrefs = await db
      .prepare(`SELECT COUNT(*) AS n FROM user_notification_prefs WHERE user_id = ?`)
      .bind(lc.students[0]?.id)
      .first<{ n: number }>();
    expect(keptPrefs?.n).toBe(1);
    // Accounts are not course data.
    for (const u of [lc.teacher, ...lc.students]) {
      expect((await db.prepare(`SELECT COUNT(*) AS n FROM users WHERE id = ?`).bind(u.id).first<{ n: number }>())?.n).toBe(1);
    }

    // The other course is whole.
    expect(await courseRow(other.cid)).toBe(1);
    expect((await leftovers(theirs.ids)).length).toBeGreaterThan(0);
    for (const k of theirs.keys) expect(await exists(k), k).toBe(true);
    expect(await env.UNICOU_R2_EXPORTS.head(theirs.exportKey)).not.toBeNull();

    // Nothing left to do.
    expect(await cleanup(env)).toMatchObject({ coursesPurged: 0, courseObjectsDeleted: 0, failedSteps: [] });
  });

  it('removes the public-play guests of the course with their accounts', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    await db
      .prepare(`INSERT INTO users (id, email, display_name, role, created_at, updated_at) VALUES (?, ?, 'g', 'student', ?, ?)`)
      .bind('guest-1', 'guest-1@guest.invalid', now(), now())
      .run();
    await db.prepare(`INSERT INTO guests (id, activity_id, token_hash, created_at) VALUES ('guest-1', ?, 'h', ?)`).bind(q.id, now()).run();
    await db.prepare(`UPDATE courses SET deleted_at = ? WHERE id = ?`).bind(now(), lc.cid).run();
    expect((await cleanup(env)).coursesPurged).toBe(1);
    expect((await db.prepare(`SELECT COUNT(*) AS n FROM users WHERE id = 'guest-1'`).first<{ n: number }>())?.n).toBe(0);
    expect(await courseRow(lc.cid)).toBe(0);
  });

  it('waits while a unit is still settling, and while a course copy still reads the files', async () => {
    const lc = await liveCourse(1);
    const q = await createQuestion(lc);
    const f = await file(lc, 'item_media', 'committed', lc.teacher.id);
    await db.prepare(`UPDATE courses SET deleted_at = ? WHERE id = ?`).bind(now(), lc.cid).run();
    await db.prepare(`UPDATE activities SET status = 'flushing', hard_close_at = ? WHERE id = ?`).bind(now(), q.id).run();
    expect((await cleanup(env)).coursesPurged, 'flushing').toBe(0);
    expect(await courseRow(lc.cid)).toBe(1);
    expect(await exists(f.key)).toBe(true);

    await db.prepare(`UPDATE activities SET status = 'closed', flushed_at = ? WHERE id = ?`).bind(now(), q.id).run();
    const t = now() + 400 * 86_400_000; // the test clock may run ahead of the wall clock
    const copy = id();
    await db
      .prepare(
        `INSERT INTO course_copies (actor_id, idem_key, source_course_id, body_hash, new_course_id, files_json, created_at) VALUES (?, ?, ?, 'h', ?, '{}', ?)`,
      )
      .bind(lc.teacher.id, copy, lc.cid, id(), t)
      .run();
    expect((await cleanup(env)).coursesPurged, 'copy').toBe(0);
    expect(await courseRow(lc.cid)).toBe(1);
    await db.prepare(`UPDATE course_copies SET result_json = '{}' WHERE source_course_id = ?`).bind(lc.cid).run();
    expect((await cleanup(env)).coursesPurged).toBe(1);
    expect(await exists(f.key)).toBe(false);
  });

  it.each(['closing', 'flushing', 'flush_failed'])(
    'waits for an attendance sheet that is %s: its records are still on their way',
    async (status) => {
      const lc = await liveCourse(1);
      const sheet = await openSheet(lc);
      await db.prepare(`UPDATE courses SET deleted_at = ? WHERE id = ?`).bind(now(), lc.cid).run();
      await db.prepare(`UPDATE attendance_sessions SET status = ? WHERE id = ?`).bind(status, sheet.id).run();
      expect((await cleanup(env)).coursesPurged).toBe(0);
      expect(await courseRow(lc.cid)).toBe(1);
      await db.prepare(`UPDATE attendance_sessions SET status = 'closed', flushed_at = ? WHERE id = ?`).bind(now(), sheet.id).run();
      expect((await cleanup(env)).coursesPurged).toBe(1);
      expect(await courseRow(lc.cid)).toBe(0);
    },
  );

  it('more deleted courses than one run takes: the rest are reported and go in the next', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cids: string[] = [];
    for (let i = 0; i < 5; i++) cids.push(await createCourse(teacher));
    for (const [i, cid] of cids.entries())
      await db
        .prepare(`UPDATE courses SET deleted_at = ? WHERE id = ?`)
        .bind(now() + i, cid)
        .run();
    const left = async () => {
      const rows = await Promise.all(cids.map(courseRow));
      return cids.filter((_, i) => rows[i] === 1);
    };
    expect(await cleanup(env)).toMatchObject({ coursesPurged: 3, backlog: true });
    expect(await left()).toEqual(cids.slice(3)); // the longest deleted first
    expect(await cleanup(env)).toMatchObject({ coursesPurged: 2, backlog: false });
    expect(await left()).toEqual([]);
  });

  it('a run that may not send more statements stops, and the next goes on where it was', async () => {
    const lc = await liveCourse(1);
    const seeded = await seed(lc);
    await drainAlarms(lc.stub);
    await db.prepare(`UPDATE courses SET deleted_at = ? WHERE id = ?`).bind(now(), lc.cid).run();
    const count = async (sql: string) => (await db.prepare(sql).bind(lc.cid).first<{ n: number }>())?.n;
    const activities = () => count(`SELECT COUNT(*) AS n FROM activities WHERE course_id = ?`);
    const files = () => count(`SELECT COUNT(*) AS n FROM files WHERE course_id = ?`);

    // Among the answer tables: the rest is untouched.
    expect(await purgeDeletedCourses(env, 5)).toEqual({ courses: 0, objects: 0, backlog: true });
    expect(await activities()).toBeGreaterThan(0);
    // After the seven answer tables and the files with a row: what has none is still there, and so is the course.
    expect(await purgeDeletedCourses(env, 9)).toMatchObject({ courses: 0, backlog: true });
    expect([await activities(), await files()]).toEqual([0, 0]);
    expect(await env.UNICOU_R2_EXPORTS.head(seeded.exportKey)).not.toBeNull();
    expect(await courseRow(lc.cid)).toBe(1);

    expect(await purgeDeletedCourses(env)).toMatchObject({ courses: 1, backlog: false });
    expect(await env.UNICOU_R2_EXPORTS.head(seeded.exportKey)).toBeNull();
    expect(await courseRow(lc.cid)).toBe(0);
  });

  it('leaves a live or archived course alone', async () => {
    const lc = await liveCourse(1);
    const mine = await seed(lc);
    await call('POST', `/courses/${lc.cid}/archive`, { headers: lc.staffHeaders });
    expect((await cleanup(env)).coursesPurged).toBe(0);
    expect(await courseRow(lc.cid)).toBe(1);
    for (const k of mine.keys) expect(await exists(k), k).toBe(true);
  });

  it('keeps retrying after a storage failure: the course row stays until its files are gone', async () => {
    const lc = await liveCourse(1);
    const f = await file(lc, 'item_media', 'committed', lc.teacher.id);
    await db.prepare(`UPDATE courses SET deleted_at = ? WHERE id = ?`).bind(now(), lc.cid).run();
    const bucket = env.UNICOU_R2_FILES;
    const real = bucket.delete.bind(bucket);
    let fail = true;
    (bucket as unknown as { delete: unknown }).delete = async (k: string | string[]) => {
      if (fail) throw new Error('r2 down');
      return real(k);
    };
    try {
      const first = await cleanup(env);
      expect(first.failedSteps).toContain('purgeCourses');
      expect(first.backlog).toBe(true);
      expect(await courseRow(lc.cid)).toBe(1);
      expect(await exists(f.key)).toBe(true);
      fail = false;
      const second = await cleanup(env);
      expect(second.failedSteps).toEqual([]);
    } finally {
      (bucket as unknown as { delete: unknown }).delete = real;
    }
    expect(await courseRow(lc.cid)).toBe(0);
    expect(await exists(f.key)).toBe(false);
  });
});

describe('course purge: schema coverage', () => {
  it('every table that names a course, activity, sheet, assignment, announcement, topic, deck or group is purged (audit events keep their own retention)', async () => {
    const rows = (
      await db
        .prepare(
          `SELECT DISTINCT table_name FROM information_schema.columns WHERE table_schema = 'public'
             AND column_name IN ('course_id', 'activity_id', 'attendance_id', 'assignment_id', 'announcement_id', 'topic_id', 'deck_id', 'group_id', 'source_course_id')`,
        )
        .all<{ table_name: string }>()
    ).results.map((r) => r.table_name);
    // A new table that holds course data must be added to jobs/purgeCourses.ts, or named here with the reason it stays.
    const kept = ['audit_events'];
    expect(rows.filter((t) => !PURGED_TABLES.includes(t) && !kept.includes(t))).toEqual([]);
  });
});
