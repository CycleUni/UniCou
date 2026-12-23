/** Photo answers expire (SDD §12.6): removed a year after the activity closes, 30-day notice, staff may keep them longer. */
import { d1 } from '../pg';
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { expireAnswerImages, noticeExpiringImages } from '../../src/services/activities/imageRetention';
import { POLICY } from '../../src/lib/policy';
import { DAY } from '../../src/lib/time';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

const YEAR = POLICY.HW_FILE_RETENTION_DAYS;

async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const student = await createUser({ role: 'student' });
  const cid = await createCourse(teacher);
  await addMember(cid, student, 'student');
  return { teacher, student, cid, headers: await bearer(teacher), studentHeaders: await bearer(student) };
}
type Ctx = Awaited<ReturnType<typeof setup>>;

async function picture(s: Ctx, at: number) {
  const id = crypto.randomUUID();
  const key = `c/${s.cid}/answer_image/${id}`;
  await d1
    .prepare(
      `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at) VALUES (?, ?, ?, 'answer_image', ?, 'image/png', 1, 'committed', ?, ?)`,
    )
    .bind(id, s.student.id, s.cid, key, at, at)
    .run();
  await env.UNICOU_R2_FILES.put(key, new Uint8Array([1]));
  return { id, key };
}

/** A photo question closed [daysAgo] days ago with one stored answer. */
async function closed(s: Ctx, daysAgo: number) {
  const res = await call('POST', `/courses/${s.cid}/activities`, {
    body: { kind: 'question', title: 'Q', items: [{ type: 'image', prompt: 'Draw it' }] },
    headers: s.headers,
  });
  expect(res.status).toBe(201);
  const a = await res.json<{ id: string; run_no: number; items: { id: string }[] }>();
  const at = Date.now() - daysAgo * DAY;
  await d1.prepare(`UPDATE activities SET status = 'closed', closed_at = ?, flushed_at = ? WHERE id = ?`).bind(at, at, a.id).run();
  const file = await picture(s, at - 1000);
  const sub = crypto.randomUUID();
  await d1
    .prepare(
      `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status, submitted_at) VALUES (?, ?, ?, ?, ?, 'submitted', ?)`,
    )
    .bind(sub, a.id, a.run_no, `u:${s.student.id}`, s.student.id, at - 500)
    .run();
  await d1
    .prepare(
      `INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, answer_json, submitted_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
    )
    .bind(
      crypto.randomUUID(),
      sub,
      a.id,
      a.items[0]?.id,
      a.run_no,
      `u:${s.student.id}`,
      s.student.id,
      JSON.stringify({ file_id: file.id, note: 'my note' }),
      at - 500,
    )
    .run();
  return { aid: a.id, file, at };
}

const status = async (id: string) =>
  (await d1.prepare(`SELECT status FROM files WHERE id = ?`).bind(id).first<{ status: string }>())?.status ?? null;
const noticed = async (id: string) =>
  (
    await d1
      .prepare(`SELECT notified_at FROM activity_image_retention WHERE activity_id = ?`)
      .bind(id)
      .first<{ notified_at: number | null }>()
  )?.notified_at ?? null;
const drain = async () => {
  while ((await expireAnswerImages(env)).backlog);
};

describe('photo answers expire', () => {
  it('past a year after the close the picture goes; the answer and its note stay and say so', async () => {
    const s = await setup();
    const old = await closed(s, YEAR + 5);
    const recent = await closed(s, YEAR - 5);
    await drain();
    expect(await status(old.file.id)).toBe('expired');
    expect(await env.UNICOU_R2_FILES.head(old.file.key)).toBeNull();
    expect(await status(recent.file.id)).toBe('committed');
    expect(await env.UNICOU_R2_FILES.head(recent.file.key)).not.toBeNull();

    type Out = { results: { answer: { note: string; file_url?: string; file_expired?: boolean } }[] };
    const read = async (path: string, headers: Record<string, string>) =>
      (await (await call('GET', path, { headers })).json<Out>()).results[0]?.answer;
    const gone = await read(`/activities/${old.aid}/responses`, s.headers);
    expect(gone).toMatchObject({ note: 'my note', file_expired: true });
    expect(gone?.file_url).toBeUndefined();
    expect(await read(`/activities/${old.aid}/my-response`, s.studentHeaders)).toMatchObject({ file_expired: true });
    const there = await read(`/activities/${recent.aid}/responses`, s.headers);
    expect(there?.file_url).toBeTruthy();
    expect(there?.file_expired).toBeUndefined();

    const detail = async (id: string) =>
      (await call('GET', `/activities/${id}`, { headers: s.headers })).json<{ images_expire_at: number; images_expired: boolean }>();
    expect(await detail(old.aid)).toMatchObject({ images_expired: true });
    expect(await detail(recent.aid)).toMatchObject({ images_expired: false, images_expire_at: recent.at + YEAR * DAY });
  });

  it('a picture uploaded long ago stays while the activity is open or closed less than a year ago', async () => {
    const s = await setup();
    const late = await closed(s, 10);
    const open = await closed(s, YEAR + 5);
    await d1
      .prepare(`UPDATE activities SET status = 'open', opened_at = ?, hard_close_at = ?, closed_at = NULL WHERE id = ?`)
      .bind(open.at, Date.now() + DAY, open.aid)
      .run();
    await d1
      .prepare(`UPDATE files SET committed_at = ? WHERE id IN (?, ?)`)
      .bind(Date.now() - 2 * YEAR * DAY, late.file.id, open.file.id)
      .run();
    await drain();
    expect(await status(late.file.id)).toBe('committed');
    expect(await status(open.file.id)).toBe('committed');
  });

  it('pictures nobody handed in, of a cleared run or of a deleted activity go a year after the upload', async () => {
    const s = await setup();
    const unused = await picture(s, Date.now() - (YEAR + 1) * DAY);
    const fresh = await picture(s, Date.now() - 5 * DAY);
    const cleared = await closed(s, YEAR + 1);
    await d1.prepare(`UPDATE activities SET status = 'ready', closed_at = NULL, run_no = run_no + 1 WHERE id = ?`).bind(cleared.aid).run();
    const deleted = await closed(s, YEAR + 1);
    await d1.prepare(`UPDATE activities SET deleted_at = ? WHERE id = ?`).bind(Date.now(), deleted.aid).run();
    const report = await cleanup(env);
    expect(report.answerImagesExpired).toBeGreaterThanOrEqual(3);
    for (const f of [unused, cleared.file, deleted.file]) expect(await status(f.id)).toBe('expired');
    expect(await status(fresh.id)).toBe('committed');
  });

  it('staff are noticed once, 30 days before; keeping them moves the date, up to two years', async () => {
    const s = await setup();
    const a = await closed(s, YEAR - 20);
    const early = await closed(s, 100);
    expect((await noticeExpiringImages(env)).activities).toBeGreaterThanOrEqual(1);
    expect(await noticed(a.aid)).not.toBeNull();
    expect(await noticed(early.aid)).toBeNull();
    expect((await noticeExpiringImages(env)).activities).toBe(0);

    const kept = await call('POST', `/activities/${a.aid}/keep-images`, { headers: s.headers });
    expect(kept.status).toBe(200);
    expect(await kept.json()).toEqual({ images_expire_at: a.at + POLICY.HW_FILE_MAX_KEEP_DAYS * DAY, images_expired: false });
    expect(await noticed(a.aid)).toBeNull();
    expect(await errCode(await call('POST', `/activities/${a.aid}/keep-images`, { headers: s.headers }))).toBe('live.errImagesKeepMax');

    // Kept: a year and a half after the close the picture is still there; past two years it goes.
    const move = async (days: number) => {
      const at = Date.now() - days * DAY;
      await d1.prepare(`UPDATE activities SET closed_at = ? WHERE id = ?`).bind(at, a.aid).run();
      await d1
        .prepare(`UPDATE files SET committed_at = ? WHERE id = ?`)
        .bind(at - 1000, a.file.id)
        .run();
      await d1
        .prepare(`UPDATE activity_image_retention SET keep_until = ? WHERE activity_id = ?`)
        .bind(at + POLICY.HW_FILE_MAX_KEEP_DAYS * DAY, a.aid)
        .run();
      await drain();
    };
    await move(YEAR + 180);
    expect(await status(a.file.id)).toBe('committed');
    await move(2 * YEAR + 1);
    expect(await status(a.file.id)).toBe('expired');
  });

  it('expired pictures and running activities cannot be kept; students cannot keep', async () => {
    const s = await setup();
    const old = await closed(s, YEAR + 1);
    expect(await errCode(await call('POST', `/activities/${old.aid}/keep-images`, { headers: s.headers }))).toBe('live.errImagesExpired');
    const a = await closed(s, 5);
    expect([403, 404]).toContain((await call('POST', `/activities/${a.aid}/keep-images`, { headers: s.studentHeaders })).status);
    await d1.prepare(`UPDATE activities SET status = 'ready', closed_at = NULL WHERE id = ?`).bind(a.aid).run();
    expect(await errCode(await call('POST', `/activities/${a.aid}/keep-images`, { headers: s.headers }))).toBe('live.errNotClosed');
  });
});
