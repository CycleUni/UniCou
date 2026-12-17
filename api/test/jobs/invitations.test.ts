import { d1 } from '../pg';
/** Expired invitations (pending accounts never claimed by Google / Apple sign-in) are deleted by the hourly cleanup. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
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
});
