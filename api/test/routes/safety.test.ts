import { d1 } from '../pg';
/** Reporting and blocking (SDD §22.63; App Store Guideline 1.2). */
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/lib/ids';
import { cleanup } from '../../src/jobs/cleanup';
import { POLICY } from '../../src/lib/policy';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

const uname = (p = 'u') => `${p}_${uuidv7().replace(/-/g, '').slice(-12)}`;

async function person() {
  const u = await createUser();
  const h = await bearer(u);
  const username = uname();
  expect((await call('PATCH', '/me', { headers: h, body: { username, timetable_visibility: 'public' } })).status).toBe(200);
  return { u, h, username };
}

async function course() {
  const teacher = await createUser({ role: 'teacher' });
  const cid = await createCourse(teacher, { title: 'Ethics' });
  const a = await person();
  const b = await person();
  await addMember(cid, a.u, 'student', 1);
  await addMember(cid, b.u, 'student', 2);
  const th = await bearer(teacher);
  const t = await call('POST', `/courses/${cid}/discussions`, { headers: th, body: { title: '心得', body: '' } });
  expect(t.status).toBe(201);
  const topicId = (await t.json<{ id: string }>()).id;
  const reply = await call('POST', `/discussions/${topicId}/replies`, { headers: b.h, body: { body: '不好聽的話' } });
  expect(reply.status).toBe(201);
  return { teacher, th, cid, a, b, topicId, replyId: (await reply.json<{ id: string }>()).id };
}

const replyIds = async (topicId: string, h: Record<string, string>) =>
  (await (await call('GET', `/discussions/${topicId}`, { headers: h })).json<{ replies: { id: string }[] }>()).replies.map((r) => r.id);

describe('blocking', () => {
  it('ends the friendship, refuses their requests both ways, and lists and lifts the block', async () => {
    const a = await person();
    const b = await person();
    await call('POST', '/me/friends/requests', { headers: a.h, body: { username: b.username } });
    expect((await call('POST', `/me/friends/${a.u.id}/accept`, { headers: b.h })).status).toBe(204);

    expect((await call('POST', '/me/blocks', { headers: a.h, body: { user_id: b.u.id } })).status).toBe(204);
    // Twice is fine.
    expect((await call('POST', '/me/blocks', { headers: a.h, body: { user_id: b.u.id } })).status).toBe(204);
    const friends = await (await call('GET', '/me/friends', { headers: a.h })).json<{ friends: unknown[] }>();
    expect(friends.friends).toHaveLength(0);
    const list = await (await call('GET', '/me/blocks', { headers: a.h })).json<{ results: { user_id: string }[] }>();
    expect(list.results.map((r) => r.user_id)).toEqual([b.u.id]);

    const fromB = await call('POST', '/me/friends/requests', { headers: b.h, body: { username: a.username } });
    expect(await errCode(fromB)).toBe('friends.errUserNotFound');
    const fromA = await call('POST', '/me/friends/requests', { headers: a.h, body: { username: b.username } });
    expect(await errCode(fromA)).toBe('friends.errUserNotFound');

    expect((await call('DELETE', `/me/blocks/${b.u.id}`, { headers: a.h })).status).toBe(204);
    expect((await call('POST', '/me/friends/requests', { headers: b.h, body: { username: a.username } })).status).toBe(200);
  });

  it('hides the blocker from the blocked; the blocker sees the profile without the week', async () => {
    const a = await person();
    const b = await person();
    await call('POST', '/me/blocks', { headers: a.h, body: { user_id: b.u.id } });
    expect((await call('GET', `/users/@${a.username}`, { headers: b.h })).status).toBe(404);
    const seen = await (await call('GET', `/users/@${b.username}`, { headers: a.h })).json<{ blocked: boolean; timetable: unknown }>();
    expect(seen).toMatchObject({ blocked: true, timetable: null });
    // Signed out, nothing changes.
    expect((await call('GET', `/users/@${a.username}`)).status).toBe(200);
  });

  it('refuses yourself and accounts that do not exist', async () => {
    const a = await person();
    expect(await errCode(await call('POST', '/me/blocks', { headers: a.h, body: { user_id: a.u.id } }))).toBe('friends.errSelf');
    expect(await errCode(await call('POST', '/me/blocks', { headers: a.h, body: { user_id: uuidv7() } }))).toBe('common.errNotFound');
  });

  it('hides the blocked person’s discussion replies from the blocker, not from staff or classmates', async () => {
    const s = await course();
    await call('POST', '/me/blocks', { headers: s.a.h, body: { user_id: s.b.u.id } });
    expect(await replyIds(s.topicId, s.a.h)).toEqual([]);
    expect(await replyIds(s.topicId, s.th)).toEqual([s.replyId]);
    expect(await replyIds(s.topicId, s.b.h)).toEqual([s.replyId]);
  });
});

describe('reports', () => {
  it('reaches the course staff with the reply, once per reporter, and resolving clears every report of it', async () => {
    const s = await course();
    const report = { kind: 'reply', target_id: s.replyId, reason: 'harassment', note: '  罵人  ' };
    expect((await call('POST', '/reports', { headers: s.a.h, body: report })).status).toBe(204);
    expect((await call('POST', '/reports', { headers: s.a.h, body: report })).status).toBe(204);
    const third = await person();
    await addMember(s.cid, third.u, 'student', 3);
    expect((await call('POST', '/reports', { headers: third.h, body: { ...report, reason: 'spam' } })).status).toBe(204);

    const res = await call('GET', `/courses/${s.cid}/reports`, { headers: s.th });
    expect(res.headers.get('Cache-Control')).toContain('no-store');
    const list = await res.json<{ results: Record<string, unknown>[] }>();
    expect(list.results).toHaveLength(2);
    expect(list.results.find((r) => r.reason === 'harassment')).toMatchObject({
      kind: 'reply',
      note: '罵人',
      status: 'open',
      target: { topic_id: s.topicId, body: '不好聽的話', removed: false, author: { id: s.b.u.id } },
    });
    // Who reported stays with the platform.
    expect(JSON.stringify(list)).not.toContain(s.a.u.id);

    // A student cannot read or handle them.
    expect((await call('GET', `/courses/${s.cid}/reports`, { headers: s.a.h })).status).toBe(403);
    const rid = String(list.results[0]?.id);
    expect((await call('POST', `/courses/${s.cid}/reports/${rid}/resolve`, { headers: s.th })).status).toBe(204);
    const after = await (await call('GET', `/courses/${s.cid}/reports`, { headers: s.th })).json<{ results: unknown[] }>();
    expect(after.results).toHaveLength(0);
    const auditRow = await d1
      .prepare(`SELECT action, target_id FROM audit_events WHERE action = 'report.resolve' AND target_id = ?`)
      .bind(s.replyId)
      .first();
    expect(auditRow).toMatchObject({ action: 'report.resolve' });
  });

  it('only covers what the reporter can see', async () => {
    const s = await course();
    const outsider = await person();
    const reply = { kind: 'reply', target_id: s.replyId, reason: 'spam' };
    expect(await errCode(await call('POST', '/reports', { headers: outsider.h, body: reply }))).toBe('common.errNotFound');
    const question = { kind: 'question', target_id: uuidv7(), course_id: s.cid, reason: 'spam' };
    expect(await errCode(await call('POST', '/reports', { headers: outsider.h, body: question }))).toBe('common.errNotFound');
    expect((await call('POST', '/reports', { headers: s.a.h, body: question })).status).toBe(204);
    // A question needs its course.
    const bare = await call('POST', '/reports', { headers: s.a.h, body: { kind: 'question', target_id: uuidv7(), reason: 'spam' } });
    expect(bare.status).toBe(400);
    // Another course's staff can't resolve this one.
    const list = await (await call('GET', `/courses/${s.cid}/reports`, { headers: s.th })).json<{ results: { id: string }[] }>();
    const otherTeacher = await createUser({ role: 'teacher' });
    const otherCid = await createCourse(otherTeacher, { title: 'Other' });
    const res = await call('POST', `/courses/${otherCid}/reports/${String(list.results[0]?.id)}/resolve`, {
      headers: await bearer(otherTeacher),
    });
    expect(res.status).toBe(404);
  });

  it('a person can be reported; the course is not involved', async () => {
    const a = await person();
    const b = await person();
    expect((await call('POST', '/reports', { headers: a.h, body: { kind: 'user', target_id: b.u.id, reason: 'harassment' } })).status).toBe(
      204,
    );
    const row = await d1
      .prepare(`SELECT course_id FROM content_reports WHERE reporter_id = ? AND target_id = ?`)
      .bind(a.u.id, b.u.id)
      .first<{ course_id: string | null }>();
    expect(row).toEqual({ course_id: null });
    const self = await call('POST', '/reports', { headers: a.h, body: { kind: 'user', target_id: a.u.id, reason: 'spam' } });
    expect(await errCode(self)).toBe('friends.errSelf');
  });

  it('cleanup deletes handled reports after the retention and keeps open ones', async () => {
    const s = await course();
    await call('POST', '/reports', { headers: s.a.h, body: { kind: 'reply', target_id: s.replyId, reason: 'spam' } });
    await call('POST', '/reports', { headers: s.a.h, body: { kind: 'user', target_id: s.b.u.id, reason: 'spam' } });
    const old = Date.now() - POLICY.REPORT_RETENTION - 60_000;
    await d1
      .prepare(`UPDATE content_reports SET status = 'resolved', resolved_at = ? WHERE reporter_id = ? AND kind = 'reply'`)
      .bind(old, s.a.u.id)
      .run();
    await cleanup(testEnv());
    const left = await d1.prepare(`SELECT kind FROM content_reports WHERE reporter_id = ?`).bind(s.a.u.id).all<{ kind: string }>();
    expect(left.results.map((r) => r.kind)).toEqual(['user']);
  });
});

describe('reports in the admin console', () => {
  interface Row {
    id: string;
    kind: string;
    target_id: string;
    status: string;
    created_at: number;
    target: unknown;
  }
  interface ListPage {
    results: Row[];
    next_cursor: string | null;
  }
  const read = async (h: Record<string, string>, path: string) => {
    const res = await call('GET', path, { headers: h });
    expect(res.status, path).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    return res;
  };
  const listOf = async (h: Record<string, string>, query = '') => (await read(h, `/admin/reports${query}`)).json<ListPage>();
  const report = async (h: Record<string, string>, body: Record<string, unknown>) => {
    expect((await call('POST', '/reports', { headers: h, body: { reason: 'spam', ...body } })).status).toBe(204);
  };

  it('filters by state and kind, pages, cuts long replies, and never says who reported in the list', async () => {
    const s = await course();
    const admin = await createUser({ role: 'admin' });
    const h = await bearer(admin);
    const long = '長'.repeat(POLICY.REPORT_EXCERPT_CHARS + 50);
    const made = await call('POST', `/discussions/${s.topicId}/replies`, { headers: s.b.h, body: { body: long } });
    const longId = (await made.json<{ id: string }>()).id;
    const qid = uuidv7();
    await report(s.a.h, { kind: 'reply', target_id: s.replyId, note: 'rude' });
    await report(s.a.h, { kind: 'reply', target_id: longId });
    await report(s.a.h, { kind: 'question', target_id: qid, course_id: s.cid });
    await report(s.a.h, { kind: 'user', target_id: s.b.u.id });
    const ours = new Set([s.replyId, longId, qid, s.b.u.id]);

    const all: Row[] = [];
    let cursor: string | null = '';
    while (cursor !== null) {
      const page: ListPage = await listOf(h, `?limit=1${cursor === '' ? '' : `&cursor=${cursor}`}`);
      expect(page.results.length).toBeLessThanOrEqual(1);
      all.push(...page.results);
      cursor = page.next_cursor;
    }
    expect(new Set(all.map((r) => r.id)).size).toBe(all.length);
    expect(all.map((r) => r.created_at)).toEqual(all.map((r) => r.created_at).sort((x, y) => y - x));
    const rows = all.filter((r) => ours.has(r.target_id));
    expect(rows).toHaveLength(4);
    const by = (id: string) => rows.find((r) => r.target_id === id);
    const author = { id: s.b.u.id, display_name: `User ${s.b.u.id.slice(-4)}` };
    expect(by(s.replyId)).toMatchObject({
      note: 'rude',
      status: 'open',
      course: { id: s.cid, title: 'Ethics' },
      resolved_by: null,
      target: { topic_id: s.topicId, body: '不好聽的話', removed: false, author },
    });
    expect(by(longId)).toMatchObject({ target: { body: long.slice(0, POLICY.REPORT_EXCERPT_CHARS) } });
    // The wall is anonymous: nothing about the question or its author.
    expect(by(qid)).toMatchObject({ kind: 'question', course: { title: 'Ethics' }, target: null });
    expect(by(s.b.u.id)).toMatchObject({ course: null, target: { display_name: author.display_name, username: s.b.username } });
    for (const absent of [s.a.u.id, s.a.u.email, s.b.u.email, 'reporter']) expect(JSON.stringify(rows)).not.toContain(absent);

    expect((await listOf(h, '?kind=user&limit=100')).results.every((r) => r.kind === 'user')).toBe(true);
    for (const bad of ['?status=all', '?kind=course', '?cursor=x'])
      expect((await call('GET', `/admin/reports${bad}`, { headers: h })).status).toBe(400);
  });

  it('one report names who made it and who handled it, without addresses; every read is audited', async () => {
    const s = await course();
    const admin = await createUser({ role: 'admin' });
    const h = await bearer(admin);
    await report(s.a.h, { kind: 'reply', target_id: s.replyId });
    const row = (await listOf(h, '?kind=reply&limit=100')).results.find((r) => r.target_id === s.replyId);
    const path = `/admin/reports/${row?.id}`;
    const opened = await (await read(h, path)).json<Record<string, unknown>>();
    expect(opened).toMatchObject({
      reporter: { id: s.a.u.id, display_name: `User ${s.a.u.id.slice(-4)}` },
      person: { id: s.b.u.id, username: s.b.username, suspended: false },
      topic_title: '心得',
      target: { body: '不好聽的話' },
      snapshot: null,
      items: null,
      resolved_by: null,
    });
    for (const email of [s.a.u.email, s.b.u.email]) expect(JSON.stringify(opened)).not.toContain(email);

    await d1.prepare('UPDATE users SET is_banned = 1 WHERE id = ?').bind(s.b.u.id).run();
    const at = Date.now();
    expect((await call('POST', `${path}/resolve`, { headers: h })).status).toBe(204);
    const handled = await (await read(h, path)).json<{ resolved_at: number }>();
    expect(handled).toMatchObject({ status: 'resolved', resolved_by: { id: admin.id }, person: { suspended: true } });
    expect(handled.resolved_at).toBeGreaterThanOrEqual(at);
    // A deleted account keeps its row under a placeholder name: there is nobody to open any more.
    await d1.prepare('UPDATE users SET deleted_at = ? WHERE id = ?').bind(at, s.b.u.id).run();
    expect(await (await read(h, path)).json()).toMatchObject({ person: null, target: { body: '不好聽的話' } });
    expect((await listOf(h, '?kind=reply&limit=100')).results.map((r) => r.id)).not.toContain(row?.id);
    expect((await listOf(h, '?status=resolved&kind=reply&limit=100')).results.map((r) => r.id)).toContain(row?.id);

    const audits = await d1
      .prepare(
        `SELECT actor_id, course_id, target_type, details_json FROM audit_events WHERE action = 'admin.report_view' AND target_id = ?`,
      )
      .bind(row?.id)
      .all();
    const entry = { actor_id: admin.id, course_id: s.cid, target_type: 'report', details_json: '{"kind":"reply"}' };
    expect(audits.results).toEqual([entry, entry, entry]);
  });

  it('the overview counts open reports for platform admins only', async () => {
    const h = await bearer(await createUser({ role: 'admin' }));
    const count = async () => (await (await call('GET', '/admin/overview', { headers: h })).json<{ open_reports: number }>()).open_reports;
    const a = await person();
    const b = await person();
    const before = await count();
    await report(a.h, { kind: 'user', target_id: b.u.id });
    expect(await count()).toBe(before + 1);
  });
});
