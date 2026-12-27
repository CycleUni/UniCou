/** Submitted homework files expire (SDD §12.6): removed a year after the due date, 30-day notice, staff may keep them longer. */
import { d1 } from '../pg';
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { expireSubmissionFiles, noticeExpiringFiles } from '../../src/services/assignments/fileRetention';
import { POLICY } from '../../src/lib/policy';
import { DAY } from '../../src/lib/time';
import { call, errCode, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';

interface Hw {
  id: string;
  files_expire_at: number;
  files_expired: boolean;
}

async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const student = await createUser({ role: 'student' });
  const cid = await createCourse(teacher);
  return { teacher, student, cid, headers: await bearer(teacher) };
}

/** A committed homework file of the student with its stored object. */
async function storedFile(s: Awaited<ReturnType<typeof setup>>, at: number) {
  const id = crypto.randomUUID();
  const key = `c/${s.cid}/assignment_submission/${id}`;
  await d1
    .prepare(
      `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at) VALUES (?, ?, ?, 'assignment_submission', ?, 'application/zip', 1, 'committed', ?, ?)`,
    )
    .bind(id, s.student.id, s.cid, key, at, at)
    .run();
  await env.UNICOU_R2_FILES.put(key, new Uint8Array([1]));
  return { id, key };
}

/** An assignment due [daysAgo] days ago with one submission of [n] stored files. */
async function assignment(s: Awaited<ReturnType<typeof setup>>, daysAgo: number, n = 2) {
  const res = await call('POST', `/courses/${s.cid}/assignments`, { body: { title: 'HW', status: 'published' }, headers: s.headers });
  const hw = await res.json<Hw>();
  const due = Date.now() - daysAgo * DAY;
  await d1
    .prepare(`UPDATE assignments SET due_at = ?, created_at = ? WHERE id = ?`)
    .bind(due, due - 30 * DAY, hw.id)
    .run();
  const fileIds: { id: string; key: string }[] = [];
  for (let i = 0; i < n; i++) fileIds.push(await storedFile(s, due));
  await d1
    .prepare(
      `INSERT INTO assignment_submissions (assignment_id, user_id, file_id, file_ids_json, submitted_at, version, score, feedback) VALUES (?, ?, ?, ?, ?, 1, 90, 'good')`,
    )
    .bind(hw.id, s.student.id, fileIds[0]?.id, JSON.stringify(fileIds.map((f) => f.id)), due - DAY)
    .run();
  return { hid: hw.id, fileIds, due };
}

const status = async (id: string) =>
  (await d1.prepare(`SELECT status FROM files WHERE id = ?`).bind(id).first<{ status: string }>())?.status ?? null;

describe('homework files expire', () => {
  it('an assignment with links only has nothing to remove and is not marked as expired', async () => {
    const s = await setup();
    const hw = await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 5, 1);
    await d1
      .prepare(`UPDATE assignment_submissions SET file_id = NULL, file_ids_json = '[]', links_json = ? WHERE assignment_id = ?`)
      .bind(JSON.stringify(['https://example.edu/']), hw.hid)
      .run();
    // Nothing points at it now; the clean-up of another test here would find it.
    await d1.prepare(`DELETE FROM files WHERE id = ?`).bind(hw.fileIds[0]?.id).run();
    await expireSubmissionFiles(env);
    expect(await d1.prepare(`SELECT 1 AS x FROM assignment_file_retention WHERE assignment_id = ?`).bind(hw.hid).first()).toBeNull();
  });

  it('past a year after the due date the files go (every file of the submission); grade and submission stay', async () => {
    const s = await setup();
    const old = await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 5);
    const recent = await assignment(s, 100);
    const run = await expireSubmissionFiles(env);
    expect(run.assignments).toBeGreaterThanOrEqual(1);
    for (const f of old.fileIds) expect(await status(f.id)).toBe('expired');
    for (const f of recent.fileIds) expect(await status(f.id)).toBe('committed');

    for (const f of old.fileIds) expect(await env.UNICOU_R2_FILES.head(f.key)).toBeNull();
    expect(await env.UNICOU_R2_FILES.head(recent.fileIds[0]?.key ?? '')).not.toBeNull();
    const row = await d1
      .prepare(`SELECT score, feedback FROM assignment_submissions WHERE assignment_id = ?`)
      .bind(old.hid)
      .first<{ score: number; feedback: string }>();
    expect(row).toEqual({ score: 90, feedback: 'good' });

    const list = await (await call('GET', `/courses/${s.cid}/assignments`, { headers: s.headers })).json<{ results: Hw[] }>();
    expect(list.results.find((h) => h.id === old.hid)?.files_expired).toBe(true);
    expect(list.results.find((h) => h.id === recent.hid)?.files_expired).toBe(false);
    // Already handled: a second run finds nothing for it.
    expect((await expireSubmissionFiles(env)).files).toBe(0);
  });

  it('the original and the revision a feedback-first response holds go with the submission (SDD §22.61)', async () => {
    const s = await setup();
    const old = await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 5, 1);
    const recent = await assignment(s, 100, 1);
    const [original, revision] = [await storedFile(s, old.due), await storedFile(s, old.due)];
    const others = await storedFile(s, recent.due);
    const reply = `INSERT INTO assignment_reveal_replies (assignment_id, user_id, opened_at, responded_at, original_file_id, revision_file_id) VALUES (?, ?, 1, 1, ?, ?)`;
    await d1.prepare(reply).bind(old.hid, s.student.id, original.id, revision.id).run();
    // A response without a revised file.
    await d1.prepare(reply).bind(recent.hid, s.student.id, others.id, null).run();
    await expireSubmissionFiles(env);
    for (const f of [...old.fileIds, original, revision]) {
      expect(await status(f.id)).toBe('expired');
      expect(await env.UNICOU_R2_FILES.head(f.key)).toBeNull();
    }
    expect(await status(others.id)).toBe('committed');
  });

  it('every original a response lists goes with the submission, also from a damaged list', async () => {
    const s = await setup();
    const reply = `INSERT INTO assignment_reveal_replies (assignment_id, user_id, opened_at, responded_at, original_file_id, original_file_ids_json) VALUES (?, ?, 1, 1, ?, ?)`;
    // Handed in again since: only the response still names the originals.
    const old = await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 5, 1);
    const originals = [await storedFile(s, old.due), await storedFile(s, old.due), await storedFile(s, old.due)];
    const ids = originals.map((f) => f.id);
    await d1.prepare(reply).bind(old.hid, s.student.id, ids[0], JSON.stringify(ids)).run();
    const damaged = await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 5, 1);
    const [first, second] = [await storedFile(s, damaged.due), await storedFile(s, damaged.due)];
    await d1.prepare(reply).bind(damaged.hid, s.student.id, first.id, `["${first.id}","${second.id}`).run();
    await expireSubmissionFiles(env);
    for (const f of [...old.fileIds, ...originals, ...damaged.fileIds, first, second]) {
      expect(await status(f.id)).toBe('expired');
      expect(await env.UNICOU_R2_FILES.head(f.key)).toBeNull();
    }
  });

  it('more files than one R2 delete takes go in several, and none is marked unless every one worked', async () => {
    const s = await setup();
    const a = await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 5, 1);
    await d1
      .prepare(
        `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at)
         SELECT ? || '-' || n, ?, ?, 'assignment_submission', ? || '/' || n, 'application/zip', 1, 'committed', 1, 1 FROM generate_series(1, 1500) AS n`,
      )
      .bind(a.hid, s.student.id, s.cid, a.hid)
      .run();
    await d1
      .prepare(
        `UPDATE assignment_submissions SET file_ids_json = (SELECT json_agg(id)::text FROM files WHERE course_id = ?) WHERE assignment_id = ?`,
      )
      .bind(s.cid, a.hid)
      .run();
    const byStatus = async () =>
      (
        await d1
          .prepare(`SELECT status, COUNT(*) AS n FROM files WHERE course_id = ? GROUP BY status`)
          .bind(s.cid)
          .all<{ status: string; n: number }>()
      ).results.map((r) => ({ ...r }));
    let calls = 0;
    const secondFails = {
      delete: () => (++calls === 2 ? Promise.reject(new Error('R2 is down')) : Promise.resolve()),
    };
    await expect(expireSubmissionFiles(testEnv({ UNICOU_R2_FILES: secondFails as unknown as R2Bucket }))).rejects.toThrow('R2 is down');
    expect(await byStatus()).toEqual([{ status: 'committed', n: 1501 }]);

    const sizes: number[] = [];
    const counting = { delete: (keys: string[]) => Promise.resolve(void sizes.push(keys.length)) };
    await expireSubmissionFiles(testEnv({ UNICOU_R2_FILES: counting as unknown as R2Bucket }));
    expect(sizes).toEqual([1000, 501]);
    expect(await byStatus()).toEqual([{ status: 'expired', n: 1501 }]);
  });

  it('one assignment that fails does not stop the others, is reported, and is tried again', async () => {
    const s = await setup();
    const all = [
      await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 5, 1),
      await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 5, 1),
      await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 5, 1),
    ];
    // Whichever comes first fails, so there are always others after it.
    let calls = 0;
    const firstFails = {
      delete: (keys: string[]) => (++calls === 1 ? Promise.reject(new Error('R2 is down')) : env.UNICOU_R2_FILES.delete(keys)),
    };
    const report = await cleanup(testEnv({ UNICOU_R2_FILES: firstFails as unknown as R2Bucket }));
    expect(report.failedSteps).toContain('hwFilesExpire');
    const statuses = async () => (await Promise.all(all.map((a) => status(a.fileIds[0]?.id ?? '')))).sort();
    expect(await statuses()).toEqual(['committed', 'expired', 'expired']);
    await expireSubmissionFiles(env);
    expect(await statuses()).toEqual(['expired', 'expired', 'expired']);
  });

  it('the files of a deleted assignment go on the same date, and staff are not told about it', async () => {
    const s = await setup();
    const old = await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 5, 1);
    const soon = await assignment(s, POLICY.HW_FILE_RETENTION_DAYS - 20, 1);
    for (const a of [old, soon]) expect((await call('DELETE', `/assignments/${a.hid}`, { headers: s.headers })).status).toBe(204);
    await noticeExpiringFiles(env);
    const { results } = await d1
      .prepare(`SELECT assignment_id FROM assignment_file_retention WHERE assignment_id IN (?, ?)`)
      .bind(old.hid, soon.hid)
      .all();
    expect(results).toEqual([]);
    await expireSubmissionFiles(env);
    expect(await status(old.fileIds[0]?.id ?? '')).toBe('expired');
    expect(await env.UNICOU_R2_FILES.head(old.fileIds[0]?.key ?? '')).toBeNull();
    expect(await status(soon.fileIds[0]?.id ?? '')).toBe('committed');
  });

  it('the cleanup cron reports them', async () => {
    const s = await setup();
    await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 1, 3);
    const report = await cleanup(env);
    expect(report.hwFilesExpired).toBeGreaterThanOrEqual(3);
  });

  it('staff are noticed once, 30 days before; keeping the files longer resets it and moves the date', async () => {
    const s = await setup();
    const a = await assignment(s, POLICY.HW_FILE_RETENTION_DAYS - 20); // expires in 20 days
    const early = await assignment(s, 100); // expires in 265 days: no notice yet
    const first = await noticeExpiringFiles(env);
    expect(first.assignments).toBeGreaterThanOrEqual(1);
    const noticed = async (id: string) =>
      (
        await d1
          .prepare(`SELECT notified_at FROM assignment_file_retention WHERE assignment_id = ?`)
          .bind(id)
          .first<{ notified_at: number | null }>()
      )?.notified_at ?? null;
    expect(await noticed(a.hid)).not.toBeNull();
    expect(await noticed(early.hid)).toBeNull();
    expect((await noticeExpiringFiles(env)).assignments).toBe(0);

    const kept = await call('POST', `/assignments/${a.hid}/keep-files`, { headers: s.headers });
    expect(kept.status).toBe(200);
    const body = await kept.json<{ files_expire_at: number }>();
    expect(body.files_expire_at).toBe(
      Math.min(a.due + 2 * POLICY.HW_FILE_RETENTION_DAYS * DAY, a.due + POLICY.HW_FILE_MAX_KEEP_DAYS * DAY),
    );
    expect(await noticed(a.hid)).toBeNull();
    // At the longest time allowed: no further extension.
    expect(await errCode(await call('POST', `/assignments/${a.hid}/keep-files`, { headers: s.headers }))).toBe('hw.errKeepMax');
    // Kept: the daily expiry leaves it alone even a year after its due date.
    await expireSubmissionFiles(env);
    for (const f of a.fileIds) expect(await status(f.id)).toBe('committed');
  });

  it('files already removed cannot be kept; students cannot keep', async () => {
    const s = await setup();
    const gone = await assignment(s, POLICY.HW_FILE_RETENTION_DAYS + 10, 1);
    await expireSubmissionFiles(env);
    expect(await errCode(await call('POST', `/assignments/${gone.hid}/keep-files`, { headers: s.headers }))).toBe('hw.errFilesExpired');
    const live = await assignment(s, 10, 1);
    const asStudent = await call('POST', `/assignments/${live.hid}/keep-files`, { headers: await bearer(s.student) });
    expect([403, 404]).toContain(asStudent.status);
  });
});
