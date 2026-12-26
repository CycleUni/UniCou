/** Notification center (migration 0011): inbox write, list/read filters, the unread dot, preferences, push gating. */
import { describe, expect, it } from 'vitest';
import {
  linkFor,
  NOTIFICATION_KINDS,
  notify,
  notifyCourseStaff,
  notifyCourseStudents,
  notifyMany,
  purgeOldNotifications,
  shouldPush,
} from '../../src/services/notify/inbox';
import { call, fakeQueue, pushItems, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';
import { openSocket } from '../helpers/live';
import { now } from '../../src/lib/time';
import { d1 } from '../pg';

interface Item {
  id: string;
  kind: string;
  course_id: string | null;
  course_name: string | null;
  course_color: string | null;
  ref_id: string | null;
  title: string;
  body: string | null;
  created_at: number;
  read_at: number | null;
  link: string;
}
interface List {
  items: Item[];
  next_cursor: string | null;
}

async function setup() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher, { title: 'Physics' });
  const student = await createUser();
  await addMember(cid, student, 'student', 1);
  return { teacher, cid, student, th: await bearer(teacher), sh: await bearer(student) };
}

const list = async (headers: Record<string, string>, qs = ''): Promise<List> =>
  (await call('GET', `/notifications${qs}`, { headers })).json<List>();

/** The first row a test just created or listed; missing means the write or the list broke, so fail loudly. */
function must<T>(value: T | undefined, what: string): T {
  if (value === undefined) throw new Error(`missing ${what}`);
  return value;
}

/** The user's personal live socket (UserLive), as homeLive.test.ts opens it. */
async function homeSocket(user: { id: string }) {
  const t = await call('POST', '/me/live/ticket', { headers: await bearer(user) });
  expect(t.status).toBe(200);
  const { ticket } = await t.json<{ ticket: string }>();
  const { socket } = await openSocket('/me/live/ws', ticket);
  if (!socket) throw new Error('socket');
  return socket;
}

describe('notifications inbox', () => {
  it('a course announcement lands in student inboxes, not the author inbox', async () => {
    const s = await setup();
    const res = await call('POST', `/courses/${s.cid}/announcements`, {
      headers: s.th,
      body: { title: 'Midterm', body: 'Room 101' },
    });
    expect(res.status, await res.clone().text()).toBe(201);

    const mine = await list(s.sh);
    expect(mine.items).toHaveLength(1);
    expect(mine.items[0]).toMatchObject({
      kind: 'announcement',
      course_id: s.cid,
      course_name: 'Physics',
      course_color: null,
      title: 'Midterm',
      body: 'Room 101',
      read_at: null,
      link: expect.stringMatching(`^/courses/${s.cid}/announcements/[0-9a-f-]{36}$`) as string,
    });
    expect(mine.next_cursor).toBeNull();
    expect((await list(s.th)).items).toHaveLength(0);
  });

  it('has_unread is a dot, and read filters combine with course_id', async () => {
    const s = await setup();
    const other = await createCourse(s.teacher, { title: 'Chemistry' });
    await addMember(other, s.student, 'student', 1);
    const env = testEnv();
    await notify(env, s.student.id, { kind: 'announcement', courseId: s.cid, text: { template: 'announcement', title: 'A' }, push: false });
    await notify(env, s.student.id, { kind: 'announcement', courseId: other, text: { template: 'announcement', title: 'B' }, push: false });

    expect(await (await call('GET', '/notifications/unread-count', { headers: s.sh })).json()).toEqual({ has_unread: true });
    expect(await (await call('GET', '/notifications/has-unread', { headers: s.sh })).json()).toEqual({ has_unread: true });
    expect((await list(s.sh, '?read=unread')).items.map((i) => i.title).sort()).toEqual(['A', 'B']);
    expect((await list(s.sh, '?read=read')).items).toHaveLength(0);
    expect((await list(s.sh, `?course_id=${s.cid}`)).items.map((i) => i.title)).toEqual(['A']);

    const first = must((await list(s.sh, `?course_id=${s.cid}`)).items[0], 'notification');
    expect((await call('POST', `/notifications/${first.id}/read`, { headers: s.sh })).status).toBe(200);
    expect((await list(s.sh, '?read=read')).items.map((i) => i.title)).toEqual(['A']);
    expect((await list(s.sh, '?read=unread')).items.map((i) => i.title)).toEqual(['B']);
    // Marking again keeps the first read_at.
    expect((await call('POST', `/notifications/${first.id}/read`, { headers: s.sh })).status).toBe(200);

    expect((await call('POST', '/notifications/read-all', { headers: s.sh })).status).toBe(200);
    expect(await (await call('GET', '/notifications/unread-count', { headers: s.sh })).json()).toEqual({ has_unread: false });
    expect((await list(s.sh, '?read=all')).items).toHaveLength(2);
  });

  it('only the owner can read or mark a notification', async () => {
    const s = await setup();
    await notify(testEnv(), s.student.id, { kind: 'site_notice', text: { template: 'announcement', title: 'Hi' }, push: false });
    const item = must((await list(s.sh)).items[0], 'notification');
    expect((await list(s.th)).items).toHaveLength(0);
    expect((await call('POST', `/notifications/${item.id}/read`, { headers: s.th })).status).toBe(404);
    expect((await call('GET', '/notifications')).status).toBe(401);
  });

  it('paginates newest first with the cursor', async () => {
    const s = await setup();
    for (const title of ['a', 'b', 'c'])
      await notify(testEnv(), s.student.id, { kind: 'site_notice', text: { template: 'announcement', title }, push: false });
    const p1 = await list(s.sh, '?limit=2');
    expect(p1.items.map((i) => i.title)).toEqual(['c', 'b']);
    expect(p1.next_cursor).not.toBeNull();
    const p2 = await list(s.sh, `?limit=2&cursor=${p1.next_cursor}`);
    expect(p2.items.map((i) => i.title)).toEqual(['a']);
    expect(p2.next_cursor).toBeNull();
  });

  it('defaults to 30 per page and caps limit at 100', async () => {
    const s = await setup();
    for (let i = 0; i < 31; i++)
      await notify(testEnv(), s.student.id, { kind: 'site_notice', text: { template: 'announcement', title: `n${i}` }, push: false });
    const p1 = await list(s.sh);
    expect(p1.items).toHaveLength(30);
    expect(p1.next_cursor).not.toBeNull();
    const p2 = await list(s.sh, `?cursor=${p1.next_cursor}`);
    expect(p2.items).toHaveLength(1);
    expect(p2.next_cursor).toBeNull();
    expect((await list(s.sh, '?limit=100')).items).toHaveLength(31);
    expect((await call('GET', '/notifications?limit=101', { headers: s.sh })).status).toBe(400);
    expect((await call('GET', '/notifications?limit=0', { headers: s.sh })).status).toBe(400);
  });

  it('preferences default on and round-trip', async () => {
    const s = await setup();
    expect(await (await call('GET', '/notifications/preferences', { headers: s.sh })).json()).toEqual({ push_enabled: true });
    const put = await call('PUT', '/notifications/preferences', { headers: s.sh, body: { push_enabled: false } });
    expect(await put.json()).toEqual({ push_enabled: false });
    expect(await (await call('GET', '/notifications/preferences', { headers: s.sh })).json()).toEqual({ push_enabled: false });
  });

  it('dedupe_key inserts once per recipient, and fan-out reaches everyone else', async () => {
    const s = await setup();
    const env = testEnv();
    const input = {
      kind: 'export_done' as const,
      courseId: s.cid,
      text: { template: 'announcement' as const, title: 'Done' },
      dedupeKey: 'export_done:x',
      push: false,
    };
    expect(await notifyMany(env, [s.student.id, s.teacher.id], input)).toHaveLength(2);
    expect(await notifyMany(env, [s.student.id, s.teacher.id], input)).toHaveLength(0);
    expect((await list(s.sh)).items).toHaveLength(1);
  });

  it('purge keeps rows for 180 days, then removes them', async () => {
    const s = await setup();
    const env = testEnv();
    // Purge is global and the database is restored per file, not per test, so earlier tests' rows are
    // still here and older than the row below: at exactly +180 days they are over 180 days old and
    // rightly purged. Clear them so the counts below are about this row alone.
    await d1.prepare('DELETE FROM notifications').run();
    await notify(env, s.student.id, { kind: 'site_notice', text: { template: 'announcement', title: 'Hi' }, push: false });
    const day = 24 * 60 * 60 * 1000;
    // From the row's own created_at, not Date.now(): the server clock (lib/time) is what stamped it,
    // and a test clock swapped in elsewhere must not move the 180-day boundary.
    const created = must((await list(s.sh)).items[0], 'notification').created_at;
    expect(await purgeOldNotifications(env, created + 179 * day)).toBe(0);
    expect((await list(s.sh)).items).toHaveLength(1);
    expect(await purgeOldNotifications(env, created + 180 * day)).toBe(0); // exactly 180 days old is not older than 180 days
    expect((await list(s.sh)).items).toHaveLength(1);
    expect(await purgeOldNotifications(env, created + 181 * day)).toBe(1);
    expect((await list(s.sh)).items).toHaveLength(0);
  });
});

describe('notifications push gating', () => {
  it('must-deliver kinds push, inbox-only kinds do not', () => {
    expect(shouldPush('grade_published')).toBe(true);
    expect(shouldPush('assignment_due_soon')).toBe(true);
    expect(shouldPush('assignment_published')).toBe(false);
    expect(shouldPush('discussion_reply')).toBe(false);
    expect(shouldPush('grade_published', false)).toBe(false);
  });

  it('enqueue carries the notification id and link; push_enabled=false holds it', async () => {
    const s = await setup();
    const fake = fakeQueue();
    const env = testEnv({ UNICOU_PUSH_QUEUE: fake.queue, FCM_SERVICE_ACCOUNT: 'test' });
    const row = must(
      (
        await notify(env, s.student.id, {
          kind: 'grade_published',
          courseId: s.cid,
          refId: s.cid,
          text: { template: 'grade_published', name: 'Midterm' },
        })
      )[0],
      'notification row',
    );
    const items = pushItems(fake.sent).filter((i) => i.event === 'inbox');
    expect(items).toHaveLength(1);
    expect(items[0]).toMatchObject({
      user_id: s.student.id,
      notification_id: row.id,
      inbox_kind: 'grade_published',
      link: `/courses/${s.cid}/exam/${s.cid}`,
    });

    await call('PUT', '/notifications/preferences', { headers: s.sh, body: { push_enabled: false } });
    const before = fake.sent.length;
    await notify(env, s.student.id, {
      kind: 'grade_published',
      courseId: s.cid,
      text: { template: 'grade_published', name: 'Final' },
    });
    expect(fake.sent.length).toBe(before); // inbox row written, push held
    expect((await list(s.sh)).items).toHaveLength(2);
  });
});

describe('the members of a course as recipients', () => {
  const input = { kind: 'grade_published' as const, text: { template: 'grade_published' as const, name: 'Midterm' } };
  const set = (q: string, ...v: unknown[]) =>
    d1
      .prepare(q)
      .bind(...v)
      .run();

  it('active members of the role only: not the removed, the banned, or the actor; nobody of a hidden, archived or deleted course', async () => {
    const s = await setup();
    const [ta, gone, banned] = [await createUser({ role: 'ta' }), await createUser(), await createUser()];
    await addMember(s.cid, ta, 'ta');
    await addMember(s.cid, gone, 'student', 2);
    await addMember(s.cid, banned, 'student', 3);
    await set(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`, s.cid, gone.id);
    await set('UPDATE users SET is_banned = 1 WHERE id = ?', banned.id);
    const env = testEnv();
    const told = async (rows: Promise<{ user_id: string }[]>) => (await rows).map((r) => r.user_id).sort();
    const staff = [s.teacher.id, ta.id].sort();
    expect(await told(notifyCourseStudents(env, s.cid, input))).toEqual([s.student.id]);
    expect(await told(notifyCourseStudents(env, s.cid, { ...input, actorId: s.student.id }))).toEqual([]);
    expect(await told(notifyCourseStaff(env, s.cid, input))).toEqual(staff);
    expect(await told(notifyCourseStaff(env, s.cid, { ...input, actorId: ta.id }))).toEqual([s.teacher.id]);
    await set('UPDATE courses SET visible_to_students = 0 WHERE id = ?', s.cid);
    expect(await told(notifyCourseStudents(env, s.cid, input))).toEqual([]);
    expect(await told(notifyCourseStaff(env, s.cid, input))).toEqual(staff);
    for (const column of ['archived_at', 'deleted_at']) {
      await set(`UPDATE courses SET visible_to_students = 1, archived_at = NULL, deleted_at = NULL WHERE id = ?`, s.cid);
      await set(`UPDATE courses SET ${column} = 1 WHERE id = ?`, s.cid);
      expect(await told(notifyCourseStudents(env, s.cid, input))).toEqual([]);
      expect(await told(notifyCourseStaff(env, s.cid, input))).toEqual([]);
    }
  });

  it('a student who is sitting an exam (their paper, or an exam-only session) or turned push off gets the row, not the push', async () => {
    const s = await setup();
    const [writing, inSeb, off] = [await createUser(), await createUser(), await createUser()];
    for (const [i, u] of [writing, inSeb, off].entries()) await addMember(s.cid, u, 'student', i + 2);
    const exam = crypto.randomUUID();
    await set(
      `INSERT INTO activities (id, course_id, kind, title, status, opened_at, hard_close_at, status_changed_at, created_by, created_at, updated_at)
       VALUES (?, ?, 'exam', 'E', 'open', 1, ?, 1, ?, 1, 1)`,
      exam,
      s.cid,
      now() + 3_600_000,
      s.teacher.id,
    );
    await set(
      `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status) VALUES (?, ?, 1, ?, ?, 'in_progress')`,
      crypto.randomUUID(),
      exam,
      `u:${writing.id}`,
      writing.id,
    );
    await set(
      `INSERT INTO refresh_tokens (jti, user_id, family_id, client_kind, issued_at, expires_at, exam_activity_id) VALUES (?, ?, ?, 'web', 1, ?, ?)`,
      crypto.randomUUID(),
      inSeb.id,
      crypto.randomUUID(),
      now() + 3_600_000,
      exam,
    );
    const prefs = await call('PUT', '/notifications/preferences', { headers: await bearer(off), body: { push_enabled: false } });
    expect(prefs.status).toBe(200);
    const fake = fakeQueue();
    const env = testEnv({ UNICOU_PUSH_QUEUE: fake.queue, FCM_SERVICE_ACCOUNT: 'test' });
    expect(await notifyCourseStudents(env, s.cid, input)).toHaveLength(4);
    const pushed = pushItems(fake.sent).filter((i) => i.event === 'inbox');
    const names = new Map([s.student, writing, inSeb, off].map((u, i) => [u.id, ['plain', 'writing', 'in SEB', 'push off'][i]]));
    expect(pushed.map((i) => [names.get(i.user_id), i.course_title])).toEqual([['plain', 'Physics']]);
  });
});

describe('notifications locale rendering', () => {
  it('one notifyMany batch renders in each recipient locale', async () => {
    const enUser = await createUser({ locale: 'en' });
    const zhUser = await createUser({ locale: 'zh-TW' });
    const inserted = await notifyMany(testEnv(), [enUser.id, zhUser.id], {
      kind: 'assignment_published',
      text: { template: 'assignment_published', name: 'HW1' },
      push: false,
    });
    expect(inserted).toHaveLength(2);

    const enItems = (await list(await bearer(enUser))).items;
    expect(enItems).toHaveLength(1);
    expect(enItems[0]).toMatchObject({ kind: 'assignment_published', title: 'New assignment: HW1', body: null });
    const zhItems = (await list(await bearer(zhUser))).items;
    expect(zhItems).toHaveLength(1);
    expect(zhItems[0]).toMatchObject({ kind: 'assignment_published', title: '新作業：HW1', body: null });
  });

  it('site_notice picks the message matching the recipient locale, with no body', async () => {
    const enUser = await createUser({ locale: 'en' });
    const zhUser = await createUser({ locale: 'zh-TW' });
    const inserted = await notifyMany(testEnv(), [enUser.id, zhUser.id], {
      kind: 'site_notice',
      text: { template: 'site_notice', zh: '系統維護通知', en: 'Scheduled maintenance' },
      push: false,
    });
    expect(inserted).toHaveLength(2);

    const enItems = (await list(await bearer(enUser))).items;
    expect(enItems).toHaveLength(1);
    expect(enItems[0]).toMatchObject({ kind: 'site_notice', title: 'Scheduled maintenance', body: null });
    const zhItems = (await list(await bearer(zhUser))).items;
    expect(zhItems).toHaveLength(1);
    expect(zhItems[0]).toMatchObject({ kind: 'site_notice', title: '系統維護通知', body: null });
  });

  it('the queued push for an en user carries the English ref_title', async () => {
    const enUser = await createUser({ locale: 'en' });
    const fake = fakeQueue();
    const env = testEnv({ UNICOU_PUSH_QUEUE: fake.queue, FCM_SERVICE_ACCOUNT: 'test' });
    const row = must(
      (
        await notify(env, enUser.id, {
          kind: 'grade_published',
          text: { template: 'grade_published', name: 'Midterm' },
        })
      )[0],
      'notification row',
    );
    const items = pushItems(fake.sent).filter((i) => i.event === 'inbox');
    expect(items).toHaveLength(1);
    expect(items[0]).toMatchObject({
      user_id: enUser.id,
      notification_id: row.id,
      inbox_kind: 'grade_published',
      locale: 'en',
      ref_title: 'Grades published: Midterm',
    });
  });
});

describe('notifications live push', () => {
  it('a new inbox row reaches the open home socket, and marking read tells it too', async () => {
    const s = await setup();
    const sock = await homeSocket(s.student);
    // Push off and an inbox-only kind: the live tell is the App updating itself, so neither holds it.
    await call('PUT', '/notifications/preferences', { headers: s.sh, body: { push_enabled: false } });
    // Announcement text renders verbatim, so the live item carries a title and a body to compare with the listed row.
    const row = must(
      (
        await notify(testEnv(), s.student.id, {
          kind: 'assignment_published',
          courseId: s.cid,
          refId: s.cid,
          text: { template: 'announcement', title: 'HW1', body: 'Due Friday' },
        })
      )[0],
      'notification row',
    );
    const created = await sock.next('notification.created');
    expect(created.data).toEqual({
      item: expect.objectContaining({
        id: row.id,
        kind: 'assignment_published',
        course_id: s.cid,
        course_name: 'Physics',
        course_color: null,
        ref_id: s.cid,
        title: 'HW1',
        body: 'Due Friday',
        read_at: null,
        link: `/courses/${s.cid}/assignments/${s.cid}`,
      }) as unknown,
    });
    // The pushed row is exactly what GET /notifications lists, created_at included.
    const [listed] = (await list(s.sh)).items;
    expect((created.data as { item: Item }).item).toEqual(listed);

    expect((await call('POST', `/notifications/${row.id}/read`, { headers: s.sh })).status).toBe(200);
    expect((await sock.next('notification.read')).data).toEqual({ id: row.id, all: false });

    await notify(testEnv(), s.student.id, { kind: 'site_notice', text: { template: 'announcement', title: 'Hi' }, push: false });
    expect((await sock.next('notification.created')).data).toMatchObject({
      item: { kind: 'site_notice', course_id: null, course_name: null, title: 'Hi' },
    });
    expect((await call('POST', '/notifications/read-all', { headers: s.sh })).status).toBe(200);
    expect((await sock.next('notification.read')).data).toEqual({ id: null, all: true });
  });
});

describe('notification links', () => {
  it('open pages the App has', () => {
    expect(linkFor('announcement', 'c1', 'n1')).toBe('/courses/c1/announcements/n1');
    expect(linkFor('announcement', 'c1', null)).toBe('/courses/c1/announcements');
    const kinds = NOTIFICATION_KINDS.map((k) => linkFor(k, 'c1', 'x1'));
    expect(kinds.filter((l) => /\/courses\/c1\/(members|exports)$/.test(l))).toEqual([]);
  });
});
