/** Friends (SDD §22.13): codes, requests, accepting, removing, and the friend timetable. */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

type Friends = {
  code: string;
  friends: { user_id: string; display_name: string }[];
  incoming: { user_id: string }[];
  outgoing: { user_id: string }[];
};

async function friendsOf(h: Record<string, string>) {
  return (await call('GET', '/me/friends', { headers: h })).json<Friends>();
}

describe('/me/friends', () => {
  it('request by code → the other side accepts → both see each other; remove ends it', async () => {
    const a = await createUser();
    const b = await createUser();
    const ha = await bearer(a);
    const hb = await bearer(b);
    const codeB = (await friendsOf(hb)).code;
    expect(codeB).toMatch(/^[A-Z2-9]{8}$/);
    expect((await friendsOf(hb)).code).toBe(codeB); // stable

    const req = await call('POST', '/me/friends/requests', { headers: ha, body: { code: codeB.toLowerCase() } });
    expect(await req.json()).toMatchObject({ status: 'pending', user: { user_id: b.id } });
    expect((await friendsOf(ha)).outgoing.map((x) => x.user_id)).toEqual([b.id]);
    expect((await friendsOf(hb)).incoming.map((x) => x.user_id)).toEqual([a.id]);
    // Not friends yet: no timetable.
    expect(await errCode(await call('GET', `/me/friends/${b.id}/timetable`, { headers: ha }))).toBe('friends.errNotFriends');
    // Only the receiver can accept.
    expect((await call('POST', `/me/friends/${b.id}/accept`, { headers: ha })).status).toBe(404);
    expect((await call('POST', `/me/friends/${a.id}/accept`, { headers: hb })).status).toBe(204);
    expect((await friendsOf(ha)).friends.map((x) => x.user_id)).toEqual([b.id]);
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: ha, body: { code: codeB } }))).toBe(
      'friends.errAlreadyFriends',
    );

    expect((await call('DELETE', `/me/friends/${a.id}`, { headers: hb })).status).toBe(204);
    expect((await friendsOf(ha)).friends).toEqual([]);
  });

  it('asking someone who already asked you accepts at once; bad codes and yourself are refused', async () => {
    const a = await createUser();
    const b = await createUser();
    const ha = await bearer(a);
    const hb = await bearer(b);
    await call('POST', '/me/friends/requests', { headers: ha, body: { code: (await friendsOf(hb)).code } });
    const back = await call('POST', '/me/friends/requests', { headers: hb, body: { code: (await friendsOf(ha)).code } });
    expect((await back.json<{ status: string }>()).status).toBe('accepted');
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: ha, body: { code: 'ZZZZZZZZ' } }))).toBe(
      'friends.errCodeInvalid',
    );
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: ha, body: { code: (await friendsOf(ha)).code } }))).toBe(
      'friends.errSelf',
    );
    expect((await call('POST', '/me/friends/requests', { headers: ha, body: { code: 'short' } })).status).toBe(400);
    // Resetting the code makes the old one useless.
    const old = (await friendsOf(ha)).code;
    const fresh = await (await call('POST', '/me/friends/code/reset', { headers: ha })).json<{ code: string }>();
    expect(fresh.code).not.toBe(old);
    const c = await bearer(await createUser());
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: c, body: { code: old } }))).toBe('friends.errCodeInvalid');
  });

  it('a friend timetable has their visible courses and own classes, nothing else', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const a = await createUser();
    const b = await createUser();
    const ha = await bearer(a);
    const hb = await bearer(b);
    const cid = await createCourse(teacher);
    await call('PUT', `/courses/${cid}/meetings`, {
      headers: await bearer(teacher),
      body: { meetings: [{ weekday: 2, period_from: 1, period_to: 2 }] },
    });
    await addMember(cid, b, 'student');
    await call('PUT', '/me/timetable', { headers: hb, body: { entries: [{ title: '社團', weekday: 4, period_from: 8, period_to: 9 }] } });
    await call('POST', '/me/friends/requests', { headers: ha, body: { code: (await friendsOf(hb)).code } });
    await call('POST', `/me/friends/${a.id}/accept`, { headers: hb });

    const res = await call('GET', `/me/friends/${b.id}/timetable`, { headers: ha });
    expect(res.status).toBe(200);
    const tt = await res.json<{ courses: { id: string; meetings: unknown[] }[]; entries: { title: string }[] }>();
    expect(tt.courses.map((x) => x.id)).toEqual([cid]);
    expect(tt.courses[0]?.meetings).toHaveLength(1);
    expect(tt.entries.map((e) => e.title)).toEqual(['社團']);
    expect(JSON.stringify(tt)).not.toContain('join_code');
  });
});
