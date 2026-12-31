import { d1 } from '../pg';
/** Expired invitations (pending accounts never claimed by Google / Apple sign-in) are deleted by the hourly cleanup. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { mergeData } from '../../src/services/accounts/linking';
import { CRON_JOBS } from '../../src/jobs';
import { addMember, createCourse, createUser } from '../helpers/fixtures';

const run = (q: string, ...args: unknown[]) =>
  d1
    .prepare(q)
    .bind(...args)
    .run();
const count = async (q: string, ...args: unknown[]) =>
  (
    await d1
      .prepare(q)
      .bind(...args)
      .first<{ n: number }>()
  )?.n;

describe('cleanup cron: expired invitations', () => {
  it('runs in the daily cleanup job', () => {
    expect(CRON_JOBS['0 19 * * *']?.map((j) => j.name)).toContain('cleanup');
  });

  it('deletes expired pending accounts with their enrolment, group seat and attendance marks; keeps the rest', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher, { joinCode: null });
    const t = Date.now();
    const expired = await createUser({ activated: false });
    const fresh = await createUser({ activated: false });
    const activated = await createUser();
    const legacy = await createUser({ activated: false }); // no expiry: never deleted by the job
    await run(`UPDATE users SET invite_expires_at = ? WHERE id IN (?, ?)`, t - 1000, expired.id, activated.id);
    await run(`UPDATE users SET invite_expires_at = ? WHERE id = ?`, t + 60_000, fresh.id);
    for (const [i, u] of [expired, fresh, activated, legacy].entries()) await addMember(cid, u, 'student', i + 1);
    const gid = crypto.randomUUID();
    await run(`INSERT INTO groups (id, course_id, name, created_at) VALUES (?, ?, 'G', ?)`, gid, cid, t);
    await run(`INSERT INTO group_members (group_id, user_id, course_id) VALUES (?, ?, ?)`, gid, expired.id, cid);
    const before = await count(`SELECT stats_rev AS n FROM courses WHERE id = ?`, cid);

    const report = await cleanup(env);
    expect(report.invitesExpired).toBeGreaterThanOrEqual(1);

    expect(await count(`SELECT COUNT(*) AS n FROM users WHERE id = ?`, expired.id)).toBe(0);
    expect(await count(`SELECT COUNT(*) AS n FROM course_members WHERE user_id = ?`, expired.id)).toBe(0);
    expect(await count(`SELECT COUNT(*) AS n FROM group_members WHERE user_id = ?`, expired.id)).toBe(0);
    for (const u of [fresh, activated, legacy]) {
      expect(await count(`SELECT COUNT(*) AS n FROM users WHERE id = ?`, u.id)).toBe(1);
      expect(await count(`SELECT COUNT(*) AS n FROM course_members WHERE user_id = ?`, u.id)).toBe(1);
    }
    expect(await count(`SELECT stats_rev AS n FROM courses WHERE id = ?`, cid)).toBeGreaterThan(before ?? 0);
    expect(
      await count(`SELECT COUNT(*) AS n FROM audit_events WHERE action = 'account.invite_expired' AND target_id = ?`, expired.id),
    ).toBe(1);
  });

  it('a closed sheet that loses the mark of a deleted account still counts its records', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher, { joinCode: null });
    const t = Date.now();
    const [marked, blank, other] = [await createUser({ activated: false }), await createUser({ activated: false }), await createUser()];
    await run(`UPDATE users SET invite_expires_at = ? WHERE id IN (?, ?)`, t - 1000, marked.id, blank.id);
    for (const [i, u] of [marked, blank, other].entries()) await addMember(cid, u, 'student', i + 1);
    const sheet = crypto.randomUUID();
    await run(
      `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, opened_at, status_changed_at, flushed_at, record_count, created_by, created_at)
       VALUES (?, ?, 'S', 'quick', 'closed', 3, 5, ?, ?, ?, 2, ?, ?)`,
      // Opened long ago: a course being taught keeps its invitations alive.
      ...[sheet, cid, 1, t, t, teacher.id, 1],
    );
    for (const [u, rev] of [
      [marked, 1],
      [blank, 0],
      [other, 1],
    ] as const)
      await run(
        `INSERT INTO attendance_records (attendance_id, user_id, status, updated_at, rev) VALUES (?, ?, 'absent', ?, ?)`,
        ...[sheet, u.id, t, rev],
      );
    await cleanup(env);
    expect(await count(`SELECT COUNT(*) AS n FROM attendance_records WHERE attendance_id = ?`, sheet)).toBe(1);
    expect(await count(`SELECT record_count AS n FROM attendance_sessions WHERE id = ?`, sheet)).toBe(1);
  });

  it('deletes one that holds an answered paper too, answers before the paper they point at', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher, { joinCode: null });
    const t = Date.now();
    const expired = await createUser({ activated: false });
    await run(`UPDATE users SET invite_expires_at = ? WHERE id = ?`, t - 1000, expired.id);
    await addMember(cid, expired, 'student', 1);
    const [aid, item, sid] = [crypto.randomUUID(), crypto.randomUUID(), crypto.randomUUID()];
    await run(
      `INSERT INTO activities (id, course_id, kind, title, status, status_changed_at, flushed_at, created_by, created_at, updated_at)
       VALUES (?, ?, 'exam', 'Quiz', 'closed', ?, ?, ?, ?, ?)`,
      ...[aid, cid, t, t, teacher.id, t, t],
    );
    await run(`INSERT INTO activity_items (id, activity_id, type) VALUES (?, ?, 'text')`, item, aid);
    await run(
      `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status) VALUES (?, ?, 1, ?, ?, 'submitted')`,
      ...[sid, aid, `u:${expired.id}`, expired.id],
    );
    await run(
      `INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, answer_json, submitted_at)
       VALUES (?, ?, ?, ?, 1, ?, ?, '{}', ?)`,
      ...[crypto.randomUUID(), sid, aid, item, `u:${expired.id}`, expired.id, t],
    );
    await cleanup(env);
    expect(await count(`SELECT COUNT(*) AS n FROM users WHERE id = ?`, expired.id)).toBe(0);
    expect(await count(`SELECT COUNT(*) AS n FROM submissions WHERE activity_id = ?`, aid)).toBe(0);
  });

  it('keeps one that another account was merged into: it holds somebody’s records now, and can still be claimed', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher, { joinCode: null });
    const invited = await createUser({ activated: false });
    await run(`UPDATE users SET invite_expires_at = ? WHERE id = ?`, Date.now() - 1000, invited.id);
    const student = await createUser();
    await addMember(cid, student, 'student', 1);
    await mergeData(env, invited.id, student.id, {});
    await cleanup(env);
    expect(await count(`SELECT COUNT(*) AS n FROM course_members WHERE course_id = ? AND user_id = ?`, cid, invited.id)).toBe(1);
    expect(await count(`SELECT COUNT(*) AS n FROM users WHERE id = ? AND deleted_at IS NULL AND activated_at IS NULL`, invited.id)).toBe(1);
  });
});
