import { d1 } from '../pg';
/** Whole-course copy (SDD §22.34): what travels, what stays, resumption, idempotency, permissions, old-course deletion. */
import { env } from 'cloudflare:workers';
import { afterEach, describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { dbOf } from '../../src/lib/faults';
import { POLICY } from '../../src/lib/policy';
import { generateJoinCode } from '../../src/services/courses/courses';
import { DEFAULT_ALERT_CONFIG } from '../../src/schemas/alerts';
import { DEFAULT_GRADE_CONFIG } from '../../src/schemas/grades';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createSchool, createUser, type TestUser } from '../helpers/fixtures';
import { failD1, healD1, uploadFile } from '../helpers/live';
import { selectableTerms } from '../../src/services/courses/terms';
import { now } from '../../src/lib/time';

const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48, 0x44, 0x52, 1, 2, 3, 4]);
const PDF = new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x37, 1, 2, 3, 4]);

const limits = POLICY as unknown as { COPY_MEDIA_FILES_MAX: number };
const FILES_MAX = limits.COPY_MEDIA_FILES_MAX;
afterEach(() => {
  limits.COPY_MEDIA_FILES_MAX = FILES_MAX;
});

async function ok<T>(res: Response, status: number): Promise<T> {
  if (res.status !== status) throw new Error(`${res.status} ${await res.text()}`);
  return res.json<T>();
}

const count = async (sql: string, ...args: unknown[]) =>
  (
    await d1
      .prepare(sql)
      .bind(...args)
      .first<{ n: number }>()
  )?.n ?? 0;

const copy = (cid: string, headers: Record<string, string>, key: string = crypto.randomUUID(), body: unknown = { title: 'Spring' }) =>
  call('POST', `/courses/${cid}/copy`, { headers: { ...headers, 'Idempotency-Key': key }, body });

interface Done {
  status: 'done';
  course: { id: string; title: string; semester: string | null; description: string | null; join_code: string; meetings: unknown[] };
  copied: { folders: number; activities: number; assignments: number; files: number; files_missing: number };
  seb_not_copied: number;
}

/** A source course with one of everything, plus things that must not travel. */
async function world() {
  const teacher = await createUser({ role: 'teacher' });
  const joinCode = generateJoinCode();
  const cid = await createCourse(teacher, { title: 'Autumn', joinCode });
  const h = await bearer(teacher);
  await d1.prepare(`UPDATE courses SET description = 'About', semester = '115-1' WHERE id = ?`).bind(cid).run();
  const student = await createUser();
  await addMember(cid, student, 'student', 1);
  const ta = await createUser({ role: 'ta' });
  await addMember(cid, ta, 'ta');

  const folder = await ok<{ id: string }>(await call('POST', `/courses/${cid}/folders`, { headers: h, body: { name: 'Ch1' } }), 201);
  const img = await uploadFile({ cid }, teacher, 'item_media', PNG, 'image/png', 'a.png');
  const optImg = await uploadFile({ cid }, teacher, 'option_media', PNG, 'image/png', 'b.png');
  const brief = await uploadFile({ cid }, teacher, 'assignment_brief', PDF, 'application/pdf', 'brief.pdf');
  const exam = await ok<{ id: string }>(
    await call('POST', `/courses/${cid}/activities`, {
      headers: h,
      body: {
        kind: 'exam',
        title: 'Midterm',
        folder_id: folder.id,
        tags: ['mid'],
        items: [
          {
            type: 'single',
            prompt: 'Pick',
            points: 2,
            media_file_id: img,
            options: [{ label: 'A', is_correct: true, media_file_id: optImg }, { label: 'B' }],
          },
        ],
      },
    }),
    201,
  );
  const peer = await ok<{ id: string }>(
    await call('POST', `/courses/${cid}/activities`, {
      headers: h,
      body: { kind: 'peer', title: 'Peer', status: 'draft', items: [], peer: { mode: 'inter', criteria: [{ name: 'Clarity' }] } },
    }),
    201,
  );
  // A quick question made with an Idempotency-Key (stored in settings_json under a unique index per creator).
  const quick = await call('POST', `/courses/${cid}/quick`, {
    headers: { ...h, 'Idempotency-Key': crypto.randomUUID() },
    body: { type: 'single' },
  });
  expect(quick.status).toBeLessThan(300);
  await ok(
    await call('POST', `/courses/${cid}/assignments`, {
      headers: h,
      body: { title: 'HW1', body: 'Do it', status: 'published', due_at: Date.now() + 86_400_000, max_score: 10, attachment_ids: [brief] },
    }),
    201,
  );
  await ok(
    await call('PUT', `/courses/${cid}/grade-scheme`, {
      headers: h,
      body: { ...DEFAULT_GRADE_CONFIG, rev: 0, visible_to_students: true },
    }),
    200,
  );
  await ok(await call('PUT', `/courses/${cid}/alert-settings`, { headers: h, body: { ...DEFAULT_ALERT_CONFIG, rev: 0 } }), 200);
  await ok(
    await call('PUT', `/courses/${cid}/meetings`, { headers: h, body: { meetings: [{ weekday: 1, period_from: 0, period_to: 1 }] } }),
    200,
  );
  await ok(await call('POST', `/courses/${cid}/announcements`, { headers: h, body: { title: 'Hello' } }), 201);
  return { teacher, cid, joinCode, h, student, ta, exam, peer, files: [img, optImg, brief] };
}

describe('POST /courses/{cid}/copy', () => {
  it('copies the teaching content and nothing about people, answers or dates', async () => {
    const w = await world();
    // The tests' clock runs a year ahead (helpers/live.ts): the next term is the server's.
    const NEXT = selectableTerms('tw', now()).next.code;
    const done = await ok<Done>(await copy(w.cid, w.h, crypto.randomUUID(), { title: 'Spring', semester: NEXT }), 201);
    expect(done.copied).toEqual({ folders: 1, activities: 3, assignments: 1, files: 3, files_missing: 0 });
    expect(done.course).toMatchObject({ title: 'Spring', semester: NEXT, description: 'About', meetings: [] });
    expect(done.course.join_code).toMatch(/^[A-Z0-9]{6}$/);
    expect(done.course.join_code).not.toBe(w.joinCode);
    const n = done.course.id;

    expect(await count(`SELECT COUNT(*) AS n FROM course_members WHERE course_id = ?`, n)).toBe(1);
    expect(await count(`SELECT COUNT(*) AS n FROM announcements WHERE course_id = ?`, n)).toBe(0);
    expect(await count(`SELECT COUNT(*) AS n FROM grade_schemes WHERE course_id = ?`, n)).toBe(1);
    expect(await count(`SELECT COUNT(*) AS n FROM alert_settings WHERE course_id = ?`, n)).toBe(1);
    const hw = await d1.prepare(`SELECT status, due_at, max_score FROM assignments WHERE course_id = ?`).bind(n).first();
    expect(hw).toEqual({ status: 'draft', due_at: null, max_score: 10 });
    const { results: acts } = await d1
      .prepare(
        `SELECT a.kind, a.status, a.opened_at, a.tags_json, f.course_id AS folder_course FROM activities a
         LEFT JOIN folders f ON f.id = a.folder_id WHERE a.course_id = ? ORDER BY a.created_at, a.id`,
      )
      .bind(n)
      .all<{ kind: string; status: string; opened_at: number | null; tags_json: string | null; folder_course: string | null }>();
    expect(acts.map((a) => [a.kind, a.status])).toEqual([
      ['exam', 'ready'],
      ['peer', 'draft'],
      ['quick', 'ready'],
    ]);
    expect(acts[0]).toMatchObject({ opened_at: null, tags_json: '["mid"]', folder_course: n });
    expect(
      await count(`SELECT COUNT(*) AS n FROM peer_criteria p JOIN activities a ON a.id = p.activity_id WHERE a.course_id = ?`, n),
    ).toBe(1);
  });

  it('the new course owns its files: deleting the old course and running the cleanup leaves them working', async () => {
    const w = await world();
    const done = await ok<Done>(await copy(w.cid, w.h), 201);
    const n = done.course.id;
    expect((await call('DELETE', `/courses/${w.cid}`, { headers: await bearer(w.teacher) })).status).toBe(204);
    await cleanup(testEnv());
    const { results } = await d1
      .prepare(
        `SELECT media_file_id AS id FROM activity_items i JOIN activities a ON a.id = i.activity_id WHERE a.course_id = ?1 AND media_file_id IS NOT NULL
       UNION ALL SELECT o.media_file_id FROM item_options o JOIN activity_items i ON i.id = o.item_id JOIN activities a ON a.id = i.activity_id
                  WHERE a.course_id = ?1 AND o.media_file_id IS NOT NULL
       UNION ALL SELECT t.file_id FROM attachments t JOIN assignments h ON h.id = t.owner_id WHERE h.course_id = ?1`,
      )
      .bind(n)
      .all<{ id: string }>();
    expect(results).toHaveLength(3);
    for (const { id } of results) {
      expect(w.files).not.toContain(id);
      const f = await d1
        .prepare(`SELECT course_id, status, r2_key FROM files WHERE id = ?`)
        .bind(id)
        .first<{ course_id: string; status: string; r2_key: string }>();
      expect(f).toMatchObject({ course_id: n, status: 'committed' });
      const bytes = new Uint8Array((await (await env.UNICOU_R2_FILES.get(f?.r2_key ?? ''))?.arrayBuffer()) ?? new ArrayBuffer(0));
      expect([PNG, PDF]).toContainEqual(bytes);
      expect((await call('POST', `/uploads/${id}/download-url`, { headers: w.h })).status).toBe(200);
    }
  });

  it('a big course takes several requests; no course exists until the last one; a repeat never makes a second one', async () => {
    const w = await world();
    limits.COPY_MEDIA_FILES_MAX = 1;
    const key = crypto.randomUUID();
    const courses = () => count(`SELECT COUNT(*) AS n FROM courses WHERE owner_id = ?`, w.teacher.id);
    for (const filesDone of [1, 2]) {
      const res = await ok<{ status: string; files_done: number; files_total: number }>(await copy(w.cid, w.h, key), 202);
      expect(res).toEqual({ status: 'copying', files_done: filesDone, files_total: 3 });
      expect(await courses()).toBe(1);
    }
    const done = await ok<Done>(await copy(w.cid, w.h, key), 201);
    expect(done.copied.files).toBe(3);
    expect(await count(`SELECT COUNT(*) AS n FROM files WHERE course_id = ? AND status = 'committed'`, done.course.id)).toBe(3);
    const again = await ok<Done>(await copy(w.cid, w.h, key), 200);
    expect(again.course.id).toBe(done.course.id);
    expect(await courses()).toBe(2);
    expect(await errCode(await copy(w.cid, w.h, key, { title: 'Other' }))).toBe('common.errIdempotencyMismatch');
  });

  it('a failure while writing the course leaves nothing behind, and the same request then succeeds', async () => {
    const w = await world();
    const key = crypto.randomUUID();
    failD1((op, sql) => op === 'batch' && /insert into "assignments"/i.test(sql));
    const faulty = { ...testEnv(), UNICOU_DB: dbOf(env.UNICOU_DB) };
    const failed = await call('POST', `/courses/${w.cid}/copy`, {
      headers: { ...w.h, 'Idempotency-Key': key },
      body: { title: 'Spring' },
      env: faulty,
    });
    expect(failed.status).toBeGreaterThanOrEqual(500);
    healD1();
    expect(await count(`SELECT COUNT(*) AS n FROM courses WHERE owner_id = ?`, w.teacher.id)).toBe(1);
    const done = await ok<Done>(await copy(w.cid, w.h, key), 201);
    expect(done.copied).toMatchObject({ activities: 3, files: 3 });
    // The files copied by the failed attempt were reused, not copied again.
    expect(await count(`SELECT COUNT(*) AS n FROM files WHERE owner_id = ?`, w.teacher.id)).toBe(6);
  });

  it('a failure between two files keeps the ones that arrived for the next try', async () => {
    const w = await world();
    const key = crypto.randomUUID();
    const real = env.UNICOU_R2_FILES;
    let puts = 0;
    const failing = new Proxy(real, {
      get(target, name) {
        const v = Reflect.get(target, name) as unknown;
        if (name === 'put')
          return (...a: Parameters<R2Bucket['put']>) => (++puts === 2 ? Promise.reject(new Error('R2 down')) : target.put(...a));
        return typeof v === 'function' ? (v as (...a: unknown[]) => unknown).bind(target) : v;
      },
    });
    const failed = await call('POST', `/courses/${w.cid}/copy`, {
      headers: { ...w.h, 'Idempotency-Key': key },
      body: { title: 'Spring' },
      env: testEnv({ UNICOU_R2_FILES: failing }),
    });
    expect(failed.status).toBeGreaterThanOrEqual(500);
    const done = await ok<Done>(await copy(w.cid, w.h, key), 201);
    expect(done.copied.files).toBe(3);
    const { results } = await d1
      .prepare(`SELECT r2_key FROM files WHERE course_id = ? AND status = 'committed'`)
      .bind(done.course.id)
      .all<{ r2_key: string }>();
    expect(results).toHaveLength(3);
    for (const f of results) expect(await real.head(f.r2_key)).not.toBeNull();
  });

  it('a file whose object is gone is left out and counted; an archived course can be copied', async () => {
    const w = await world();
    const row = await d1.prepare(`SELECT r2_key FROM files WHERE id = ?`).bind(w.files[2]).first<{ r2_key: string }>();
    await env.UNICOU_R2_FILES.delete(row?.r2_key ?? '');
    await d1.prepare(`UPDATE courses SET archived_at = 1 WHERE id = ?`).bind(w.cid).run();
    const done = await ok<Done>(await copy(w.cid, w.h), 201);
    expect(done.copied).toMatchObject({ files: 2, files_missing: 1 });
    expect(
      await count(`SELECT COUNT(*) AS n FROM attachments t JOIN assignments h ON h.id = t.owner_id WHERE h.course_id = ?`, done.course.id),
    ).toBe(0);
  });

  it('primary teacher only, with an Idempotency-Key, inside one school', async () => {
    const w = await world();
    const coTeacher = await createUser({ role: 'teacher' });
    await d1
      .prepare(`INSERT INTO course_members (course_id, user_id, course_role, joined_via, created_at) VALUES (?, ?, 'owner', 'manual', 1)`)
      .bind(w.cid, coTeacher.id)
      .run();
    expect(await errCode(await copy(w.cid, await bearer(coTeacher)))).toBe('courses.errPrimaryOnly');
    for (const who of [w.ta, w.student] as TestUser[]) expect((await copy(w.cid, await bearer(who))).status).toBe(403);
    expect((await copy(await createCourse(coTeacher), w.h)).status).toBe(404);
    expect(await errCode(await call('POST', `/courses/${w.cid}/copy`, { headers: w.h, body: { title: 'x' } }))).toBe(
      'common.errIdempotencyRequired',
    );
    await d1
      .prepare(`UPDATE courses SET school_id = ? WHERE id = ?`)
      .bind(await createSchool(), w.cid)
      .run();
    expect(await errCode(await copy(w.cid, w.h))).toBe('courses.errCrossSchool');
  });
});
