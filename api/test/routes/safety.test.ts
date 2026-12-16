/** Reporting and blocking (SDD §22.63; App Store Guideline 1.2). */
import { env } from 'cloudflare:workers';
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
    const auditRow = await env.UNICOU_DB.prepare(
      `SELECT action, target_id FROM audit_events WHERE action = 'report.resolve' AND target_id = ?`,
    )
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
    const row = await env.UNICOU_DB.prepare(`SELECT course_id FROM content_reports WHERE reporter_id = ? AND target_id = ?`)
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
    await env.UNICOU_DB.prepare(`UPDATE content_reports SET status = 'resolved', resolved_at = ? WHERE reporter_id = ? AND kind = 'reply'`)
      .bind(old, s.a.u.id)
      .run();
    await cleanup(testEnv());
    const left = await env.UNICOU_DB.prepare(`SELECT kind FROM content_reports WHERE reporter_id = ?`)
      .bind(s.a.u.id)
      .all<{ kind: string }>();
    expect(left.results.map((r) => r.kind)).toEqual(['user']);
  });
});
