import { d1 } from '../pg';
/** Cleanup steps added with the audit: guests, passkey rows, export jobs, and one failing step never stopping the others. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { POLICY } from '../../src/lib/policy';
import { DAY } from '../../src/lib/time';
import { testEnv } from '../helpers/app';
import { createUser } from '../helpers/fixtures';
import { clock, createQuestion, liveCourse, playQuestion } from '../helpers/live';

const db = d1;
const ids = <T extends string>(rows: { results: Record<T, string>[] }, col: T) => rows.results.map((r) => r[col]);

async function guest(activityId: string, createdAt: number, answered = false) {
  const id = crypto.randomUUID();
  await db.batch([
    db
      .prepare(
        `INSERT INTO users (id, email, display_name, role, is_active, created_at, updated_at) VALUES (?, ?, '訪客', 'student', 1, ?, ?)`,
      )
      .bind(id, `guest-${id}@guest.invalid`, createdAt, createdAt),
    db.prepare(`INSERT INTO guests (id, activity_id, token_hash, created_at) VALUES (?, ?, ?, ?)`).bind(id, activityId, id, createdAt),
  ]);
  if (answered) {
    await db
      .prepare(`INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status) VALUES (?, ?, 1, ?, ?, 'submitted')`)
      .bind(crypto.randomUUID(), activityId, `u:${id}`, id)
      .run();
  }
  return id;
}

const present = async (table: string, col: string, want: string[]) =>
  ids(
    await db
      .prepare(`SELECT ${col} AS id FROM ${table} WHERE ${col} IN (SELECT jsonb_array_elements_text(?::jsonb))`)
      .bind(JSON.stringify(want))
      .all<{ id: string }>(),
    'id',
  );

describe('cleanup: public-play guests', () => {
  it('deletes unclaimed guests past the retention, answered or not, and the activity counts follow; keeps recent ones', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    const running = await createQuestion(lc);
    const old = clock() - POLICY.GUEST_RETENTION - 1000;
    const oldIdle = await guest(q.id, old);
    const oldAnswered = await guest(q.id, old, true);
    const recent = await guest(q.id, clock() - DAY, true);
    // Its answers are still in the Durable Object: left until the question has settled.
    const oldRunning = await guest(running.id, old);
    await db.prepare(`UPDATE activities SET response_count = 0, submission_count = 2 WHERE id = ?`).bind(q.id).run();
    await playQuestion(lc, running);
    const report = await cleanup(env);
    expect(report.guestsDeleted).toBeGreaterThanOrEqual(2);
    expect(report.failedSteps).toEqual([]);
    const all = [oldIdle, oldAnswered, recent, oldRunning];
    expect((await present('guests', 'id', all)).sort()).toEqual([recent, oldRunning].sort());
    expect((await present('users', 'id', all)).sort()).toEqual([recent, oldRunning].sort());
    expect(await present('submissions', 'user_id', all)).toEqual([recent]);
    expect(await db.prepare(`SELECT submission_count FROM activities WHERE id = ?`).bind(q.id).first()).toEqual({ submission_count: 1 });
  });

  it('works in batches of CRON_BATCH_LIMIT and reports the backlog', async () => {
    const lc = await liveCourse(0);
    const q = await createQuestion(lc);
    const old = clock() - POLICY.GUEST_RETENTION - 1000;
    // Each guest() opens its own connection and the test server allows 100: a few dozen at a time.
    const made: Awaited<ReturnType<typeof guest>>[] = [];
    while (made.length < POLICY.CRON_BATCH_LIMIT + 3) {
      const n = Math.min(40, POLICY.CRON_BATCH_LIMIT + 3 - made.length);
      made.push(...(await Promise.all(Array.from({ length: n }, () => guest(q.id, old)))));
    }
    const first = await cleanup(env);
    expect(first.guestsDeleted).toBe(POLICY.CRON_BATCH_LIMIT);
    expect(first.backlog).toBe(true);
    const second = await cleanup(env);
    expect(second.guestsDeleted).toBe(3);
    expect(await present('guests', 'id', made)).toEqual([]);
  });
});

describe('cleanup: passkey rows and export jobs', () => {
  it('deletes expired challenges and second-factor marks older than a refresh token; keeps live ones', async () => {
    const u = await createUser();
    const t = clock();
    const chOld = crypto.randomUUID();
    const chLive = crypto.randomUUID();
    const sfOld = crypto.randomUUID();
    const sfLive = crypto.randomUUID();
    await db.batch([
      db
        .prepare(`INSERT INTO webauthn_challenges (id, user_id, kind, challenge, expires_at) VALUES (?, ?, 'verify', 'c', ?)`)
        .bind(chOld, u.id, t - 1),
      db
        .prepare(`INSERT INTO webauthn_challenges (id, user_id, kind, challenge, expires_at) VALUES (?, ?, 'verify', 'c', ?)`)
        .bind(chLive, u.id, t + 60_000),
      db
        .prepare(`INSERT INTO session_second_factors (family_id, user_id, verified_at) VALUES (?, ?, ?)`)
        .bind(sfOld, u.id, t - POLICY.REFRESH_TTL - 1),
      db.prepare(`INSERT INTO session_second_factors (family_id, user_id, verified_at) VALUES (?, ?, ?)`).bind(sfLive, u.id, t - 1000),
    ]);
    const report = await cleanup(env);
    expect(report.passkeyRows).toBeGreaterThanOrEqual(2);
    expect(await present('webauthn_challenges', 'id', [chOld, chLive])).toEqual([chLive]);
    expect(await present('session_second_factors', 'family_id', [sfOld, sfLive])).toEqual([sfLive]);
  });

  it('deletes old failed / expired export jobs and fails stuck queued / running ones; keeps the rest', async () => {
    const lc = await liveCourse(0);
    const t = clock();
    const job = async (status: string, createdAt: number, over: { finished?: number; expires?: number; key?: string } = {}) => {
      const id = crypto.randomUUID();
      await db
        .prepare(
          `INSERT INTO export_jobs (id, course_id, requested_by, kind, format, status, created_at, finished_at, expires_at, r2_key) VALUES (?, ?, ?, 'attendance', 'csv', ?, ?, ?, ?, ?)`,
        )
        .bind(id, lc.cid, lc.teacher.id, status, createdAt, over.finished ?? null, over.expires ?? null, over.key ?? null)
        .run();
      return id;
    };
    const longAgo = t - POLICY.EXPORT_JOB_RETENTION - 1000;
    const failedOld = await job('failed', longAgo - DAY, { finished: longAgo });
    const failedRecent = await job('failed', t - DAY, { finished: t - DAY });
    const expiredOld = await job('expired', longAgo - 7 * DAY, { finished: longAgo - 7 * DAY, expires: longAgo });
    const doneOld = await job('done', longAgo - 7 * DAY, { finished: longAgo, expires: t + DAY, key: 'exports/done-old' });
    const stuckQueued = await job('queued', t - POLICY.EXPORT_STUCK_AFTER - 1000);
    const stuckRunning = await job('running', t - POLICY.EXPORT_STUCK_AFTER - 1000);
    const freshQueued = await job('queued', t - 1000);
    const freshRunning = await job('running', t - 1000);
    const report = await cleanup(env);
    expect(report.exportsStuck).toBe(2);
    expect(report.exportJobsDeleted).toBeGreaterThanOrEqual(2);
    const all = [failedOld, failedRecent, expiredOld, doneOld, stuckQueued, stuckRunning, freshQueued, freshRunning];
    expect((await present('export_jobs', 'id', all)).sort()).toEqual(
      [failedRecent, doneOld, stuckQueued, stuckRunning, freshQueued, freshRunning].sort(),
    );
    const status = async (id: string) =>
      (await db.prepare(`SELECT status, error_code FROM export_jobs WHERE id = ?`).bind(id).first()) ?? {};
    expect(await status(stuckQueued)).toEqual({ status: 'failed', error_code: 'common.errInternal' });
    expect(await status(stuckRunning)).toMatchObject({ status: 'failed' });
    expect(await status(freshQueued)).toMatchObject({ status: 'queued' });
    expect(await status(freshRunning)).toMatchObject({ status: 'running' });
  });
});

describe('cleanup: steps are isolated', () => {
  it('a step that throws is reported and counts as backlog, and the later steps still run', async () => {
    const lc = await liveCourse(0);
    const t = clock();
    // Step "exportsExpire": a done export past expiry whose R2 delete fails.
    const failing = crypto.randomUUID();
    await db
      .prepare(
        `INSERT INTO export_jobs (id, course_id, requested_by, kind, format, status, r2_key, created_at, finished_at, expires_at) VALUES (?, ?, ?, 'attendance', 'csv', 'done', 'exports/x', ?, ?, ?)`,
      )
      .bind(failing, lc.cid, lc.teacher.id, t - DAY, t - DAY, t - 1)
      .run();
    // Steps before and after it: an expired one-time token, an old guest, a stuck export.
    const u = await createUser();
    const ott = crypto.randomUUID();
    await db
      .prepare(
        `INSERT INTO one_time_tokens (id, user_id, purpose, token_hash, expires_at, created_at) VALUES (?, ?, 'reset_password', ?, ?, ?)`,
      )
      .bind(ott, u.id, ott, t - 1, t - 1000)
      .run();
    const q = await createQuestion(lc);
    const g = await guest(q.id, t - POLICY.GUEST_RETENTION - 1000);
    const stuck = crypto.randomUUID();
    await db
      .prepare(
        `INSERT INTO export_jobs (id, course_id, requested_by, kind, format, status, created_at) VALUES (?, ?, ?, 'attendance', 'csv', 'queued', ?)`,
      )
      .bind(stuck, lc.cid, lc.teacher.id, t - POLICY.EXPORT_STUCK_AFTER - 1000)
      .run();

    const broken = { ...env.UNICOU_R2_EXPORTS, delete: () => Promise.reject(new Error('r2 down')) } as unknown as R2Bucket;
    const report = await cleanup(testEnv({ UNICOU_R2_EXPORTS: broken }));
    expect(report.failedSteps).toEqual(['exportsExpire']);
    expect(report.backlog).toBe(true);
    expect(report.exportsExpired).toBe(0);
    expect(await present('one_time_tokens', 'id', [ott])).toEqual([]);
    expect(await present('guests', 'id', [g])).toEqual([]);
    expect(await db.prepare(`SELECT status FROM export_jobs WHERE id = ?`).bind(stuck).first()).toEqual({ status: 'failed' });
    // The failed step is retried by the next run.
    const again = await cleanup(env);
    expect(again.failedSteps).toEqual([]);
    expect(await db.prepare(`SELECT status FROM export_jobs WHERE id = ?`).bind(failing).first()).toEqual({ status: 'expired' });
  });
});
