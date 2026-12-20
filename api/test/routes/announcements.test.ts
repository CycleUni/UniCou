import { d1 } from '../pg';
/** Announcements (T-FBK-01, S-FBK-01), push enqueue (C-FBK-01) and device tokens (SDD §9.2). */
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/lib/ids';
import type { Env } from '../../src/env';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher, { title: 'Physics' });
  const student = await createUser();
  await addMember(cid, student, 'student', 1);
  return { teacher, cid, student, th: await bearer(teacher), sh: await bearer(student) };
}

async function file(cid: string, owner: string, opts: { purpose?: string; status?: string; course?: string } = {}): Promise<string> {
  const id = uuidv7();
  const t = Date.now();
  const status = opts.status ?? 'committed';
  const purpose = opts.purpose ?? 'announcement';
  const course = opts.course ?? cid;
  await d1
    .prepare(
      `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, original_name, status, created_at, committed_at)
     VALUES (?, ?, ?, ?, ?, 'application/pdf', 42, 'notes.pdf', ?, ?, ?)`,
    )
    .bind(id, owner, course, purpose, `c/${course}/${purpose}/${id}`, status, t, status === 'pending' ? null : t)
    .run();
  return id;
}

const fileStatus = async (id: string) =>
  (await d1.prepare(`SELECT status FROM files WHERE id = ?`).bind(id).first<{ status: string }>())?.status;

interface Ann {
  id: string;
  title: string;
  body: string;
  rev?: number;
  is_read: boolean;
  edited: boolean;
  author: { id: string; display_name: string | null };
  attachments: { file_id: string; name: string; content_type: string; size_bytes: number }[];
}

describe('announcements CRUD', () => {
  it('staff post with attachments; students list, read and get unread marks', async () => {
    const s = await setup();
    const f1 = await file(s.cid, s.teacher.id);
    const res = await call('POST', `/courses/${s.cid}/announcements`, {
      headers: s.th,
      body: { title: ' Midterm ', body: 'Room 101', attachment_ids: [f1] },
    });
    expect(res.status, await res.clone().text()).toBe(201);
    const a = await res.json<Ann>();
    expect(a).toMatchObject({ title: 'Midterm', body: 'Room 101', rev: 0, is_read: true, edited: false, author: { id: s.teacher.id } });
    expect(a.attachments).toEqual([{ file_id: f1, name: 'notes.pdf', content_type: 'application/pdf', size_bytes: 42 }]);

    const list = await (
      await call('GET', `/courses/${s.cid}/announcements`, { headers: s.sh })
    ).json<{
      results: Ann[];
      next_cursor: string | null;
      unread_count: number;
    }>();
    expect(list.unread_count).toBe(1);
    expect(list.next_cursor).toBeNull();
    expect(list.results[0]).toMatchObject({ id: a.id, is_read: false });
    expect(list.results[0]).not.toHaveProperty('rev'); // staff-only field

    expect((await call('PUT', `/announcements/${a.id}/read`, { headers: s.sh })).status).toBe(204);
    expect((await call('PUT', `/announcements/${a.id}/read`, { headers: s.sh })).status).toBe(204); // idempotent
    const one = await (await call('GET', `/announcements/${a.id}`, { headers: s.sh })).json<Ann>();
    expect(one.is_read).toBe(true);
    const after = await (await call('GET', `/courses/${s.cid}/announcements`, { headers: s.sh })).json<{ unread_count: number }>();
    expect(after.unread_count).toBe(0);

    // the attachment is downloadable by students of the course
    expect((await call('POST', `/uploads/${f1}/download-url`, { headers: s.sh })).status).toBe(200);
  });

  it('paginates newest first and marks all read', async () => {
    const s = await setup();
    for (const t of ['a', 'b', 'c'])
      expect((await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title: t } })).status).toBe(201);
    const p1 = await (
      await call('GET', `/courses/${s.cid}/announcements?limit=2`, { headers: s.sh })
    ).json<{
      results: Ann[];
      next_cursor: string;
      unread_count: number;
    }>();
    expect(p1.results.map((r) => r.title)).toEqual(['c', 'b']);
    expect(p1.unread_count).toBe(3);
    const p2 = await (
      await call('GET', `/courses/${s.cid}/announcements?limit=2&cursor=${p1.next_cursor}`, { headers: s.sh })
    ).json<{ results: Ann[]; next_cursor: string | null }>();
    expect(p2.results.map((r) => r.title)).toEqual(['a']);
    expect(p2.next_cursor).toBeNull();
    expect((await call('PUT', `/courses/${s.cid}/announcements/read`, { headers: s.sh })).status).toBe(204);
    const all = await (
      await call('GET', `/courses/${s.cid}/announcements`, { headers: s.sh })
    ).json<{ results: Ann[]; unread_count: number }>();
    expect(all.unread_count).toBe(0);
    expect(all.results.every((r) => r.is_read)).toBe(true);
  });

  it('rejects invalid attachments', async () => {
    const s = await setup();
    const other = await createCourse(s.teacher);
    const bad = [
      await file(s.cid, s.teacher.id, { purpose: 'assignment_brief' }),
      await file(s.cid, s.teacher.id, { status: 'pending' }),
      await file(other, s.teacher.id, { course: other }),
    ];
    for (const f of bad) {
      const res = await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title: 'x', attachment_ids: [f] } });
      expect(res.status).toBe(400);
      expect(await errCode(res)).toBe('announce.errFileInvalid');
    }
    // a file can belong to one announcement only
    const f = await file(s.cid, s.teacher.id);
    expect(
      (await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title: 'x', attachment_ids: [f] } })).status,
    ).toBe(201);
    const dup = await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title: 'y', attachment_ids: [f] } });
    expect(await errCode(dup)).toBe('announce.errFileInvalid');
    // too many / empty title / long title
    const six = Array.from({ length: 6 }, () => uuidv7());
    const many = await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title: 'x', attachment_ids: six } });
    expect(many.status).toBe(400);
    expect((await many.json<{ error: { fields: Record<string, string> } }>()).error.fields).toMatchObject({
      attachment_ids: 'announce.validation.tooManyAttachments',
    });
    expect((await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title: '  ' } })).status).toBe(400);
    expect((await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title: 'x'.repeat(101) } })).status).toBe(400);
  });

  it('edit with optimistic lock orphans dropped attachments; delete orphans the rest', async () => {
    const s = await setup();
    const [f1, f2] = [await file(s.cid, s.teacher.id), await file(s.cid, s.teacher.id)];
    const a = await (
      await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title: 'x', attachment_ids: [f1] } })
    ).json<Ann>();
    const stale = await call('PATCH', `/announcements/${a.id}`, { headers: s.th, body: { rev: 5, attachment_ids: [f2] } });
    expect(stale.status).toBe(409);
    expect(await fileStatus(f1)).toBe('committed');
    const ed = await call('PATCH', `/announcements/${a.id}`, { headers: s.th, body: { rev: 0, body: 'new', attachment_ids: [f2] } });
    expect(ed.status, await ed.clone().text()).toBe(200);
    const edited = await ed.json<Ann>();
    expect(edited).toMatchObject({ body: 'new', rev: 1 });
    expect(edited.attachments.map((x) => x.file_id)).toEqual([f2]);
    expect(await fileStatus(f1)).toBe('orphaned');
    expect((await call('PATCH', `/announcements/${a.id}`, { headers: s.th, body: { rev: 1 } })).status).toBe(400);

    expect((await call('DELETE', `/announcements/${a.id}`, { headers: s.sh })).status).toBe(403);
    expect((await call('DELETE', `/announcements/${a.id}`, { headers: s.th })).status).toBe(204);
    expect(await fileStatus(f2)).toBe('orphaned');
    expect((await call('GET', `/announcements/${a.id}`, { headers: s.sh })).status).toBe(404);
    const list = await (await call('GET', `/courses/${s.cid}/announcements`, { headers: s.sh })).json<{ results: Ann[] }>();
    expect(list.results).toEqual([]);
  });

  it('students cannot post; outsiders see 404', async () => {
    const s = await setup();
    expect((await call('POST', `/courses/${s.cid}/announcements`, { headers: s.sh, body: { title: 'x' } })).status).toBe(403);
    const outsider = await createUser();
    expect((await call('GET', `/courses/${s.cid}/announcements`, { headers: await bearer(outsider) })).status).toBe(404);
  });
});

describe('push trigger (C-FBK-01, D-18)', () => {
  function capture(): { sent: unknown[]; env: Env } {
    const sent: unknown[] = [];
    const queue = {
      send: (b: unknown) => {
        sent.push(b);
        return Promise.resolve();
      },
      sendBatch: () => Promise.resolve(),
    } as unknown as Queue;
    return { sent, env: testEnv({ UNICOU_PUSH_QUEUE: queue, FCM_SERVICE_ACCOUNT: '{"client_email":"x","private_key":"y"}' }) };
  }

  it('posting enqueues one fanout message (ids only)', async () => {
    const s = await setup();
    const q = capture();
    const a = await (
      await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title: 'x' }, env: q.env })
    ).json<Ann>();
    expect(q.sent).toEqual([
      {
        v: 1,
        kind: 'fanout',
        event: 'announcement',
        course_id: s.cid,
        ref_id: a.id,
        actor_id: s.teacher.id,
        at: expect.any(Number) as number,
        traceId: expect.any(String) as string,
      },
    ]);
  });

  it('identical content within 5 minutes pushes once; a course pushes at most 10 announcements per hour; all are stored', async () => {
    const s = await setup();
    const q = capture();
    const env = {
      ...q.env,
      RATE_LIMIT_IN_TEST: '1',
      UNICOU_LIMIT_30_PER_MIN: { limit: () => Promise.resolve({ success: true }) },
    } as unknown as Env;
    const post = async (title: string) => {
      expect((await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title, body: 'b' }, env })).status).toBe(201);
    };
    await post('same');
    await post('same'); // duplicate: stored, no second push
    expect(q.sent).toHaveLength(1);
    for (let i = 0; i < 9; i++) await post(`n${i}`); // 10th distinct push
    expect(q.sent).toHaveLength(10);
    await post('eleventh');
    expect(q.sent).toHaveLength(10); // over the hourly budget: stored without push
    const list = await (await call('GET', `/courses/${s.cid}/announcements`, { headers: s.sh })).json<{ results: Ann[] }>();
    expect(list.results).toHaveLength(12);
  });

  it('does not enqueue when push is not configured', async () => {
    const s = await setup();
    const q = capture();
    const e = { ...q.env, FCM_SERVICE_ACCOUNT: undefined } as Env;
    expect((await call('POST', `/courses/${s.cid}/announcements`, { headers: s.th, body: { title: 'x' }, env: e })).status).toBe(201);
    expect(q.sent).toEqual([]);
  });

  it('opening attendance never enqueues a push (D-18)', async () => {
    const s = await setup();
    const q = capture();
    const res = await call('POST', `/courses/${s.cid}/attendance`, { headers: s.th, body: { mode: 'quick' }, env: q.env });
    expect(res.status).toBe(201);
    expect(await res.json()).toMatchObject({ status: 'open', show_on_home: true });
    expect(q.sent).toEqual([]);
  });
});

describe('device tokens (PUT/DELETE /me/push-tokens/{token})', () => {
  const tok = () => `fcm_${crypto.randomUUID()}:APA91b-${crypto.randomUUID()}`;
  const owner = async (token: string) =>
    (await d1.prepare(`SELECT user_id, platform, app_version FROM device_tokens WHERE token = ?`).bind(token).first()) ?? null;

  it('registers, moves between accounts, and unregisters idempotently', async () => {
    const u1 = await createUser();
    const u2 = await createUser();
    const t = tok();
    const res = await call('PUT', `/me/push-tokens/${t}`, {
      headers: await bearer(u1),
      body: { platform: 'android', app_version: '1.2.0' },
    });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ platform: 'android', app_version: '1.2.0' });
    expect(await owner(t)).toEqual({ user_id: u1.id, platform: 'android', app_version: '1.2.0' });
    expect((await call('PUT', `/me/push-tokens/${t}`, { headers: await bearer(u2), body: { platform: 'ios' } })).status).toBe(200);
    expect(await owner(t)).toEqual({ user_id: u2.id, platform: 'ios', app_version: null });
    // u1 can no longer remove it; u2 can, twice
    expect((await call('DELETE', `/me/push-tokens/${t}`, { headers: await bearer(u1) })).status).toBe(204);
    expect(await owner(t)).not.toBeNull();
    expect((await call('DELETE', `/me/push-tokens/${t}`, { headers: await bearer(u2) })).status).toBe(204);
    expect((await call('DELETE', `/me/push-tokens/${t}`, { headers: await bearer(u2) })).status).toBe(204);
    expect(await owner(t)).toBeNull();
  });

  it('registers a browser (web) token', async () => {
    const u = await createUser();
    const t = tok();
    const res = await call('PUT', `/me/push-tokens/${t}`, { headers: await bearer(u), body: { platform: 'web' } });
    expect(res.status).toBe(200);
    expect(await owner(t)).toEqual({ user_id: u.id, platform: 'web', app_version: null });
  });

  it('validates the token and platform; keeps at most 10 tokens per user', async () => {
    const u = await createUser();
    const h = await bearer(u);
    expect((await call('PUT', `/me/push-tokens/short`, { headers: h, body: { platform: 'ios' } })).status).toBe(404); // bad path param (SDD §9.1)
    expect((await call('PUT', `/me/push-tokens/${tok()}`, { headers: h, body: { platform: 'desktop' } })).status).toBe(400);
    expect((await call('PUT', `/me/push-tokens/${tok()}`, { body: { platform: 'ios' } })).status).toBe(401);
    for (let i = 0; i < 12; i++) await call('PUT', `/me/push-tokens/${tok()}`, { headers: h, body: { platform: 'ios' } });
    const n = await d1.prepare(`SELECT COUNT(*) AS n FROM device_tokens WHERE user_id = ?`).bind(u.id).first<{ n: number }>();
    expect(n?.n).toBe(10);
  });
});
