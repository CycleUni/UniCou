import { d1 } from '../pg';
/** Friends and usernames (SDD §22.13): usernames, requests by username or friend pass, privacy, public profiles. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { issueFriendPass } from '../../src/lib/friendPass';
import { uuidv7 } from '../../src/lib/ids';
import { addPersonalEntries, call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';

type Person = { user_id: string; username: string | null; display_name: string };
type Friends = {
  friends: (Person & { timetable_visible: boolean })[];
  incoming: Person[];
  outgoing: Person[];
  incoming_count: number;
};
type Profile = {
  user_id: string;
  username: string;
  display_name: string;
  friend_requests_open: boolean;
  relationship: string | null;
  timetable: { user_id: string; courses: unknown[]; entries: { title: string }[] } | null;
};

/** A unique, valid username for this run. */
const uname = (p = 'u') => `${p}_${uuidv7().replace(/-/g, '').slice(-12)}`;

async function friendsOf(h: Record<string, string>) {
  return (await call('GET', '/me/friends', { headers: h })).json<Friends>();
}

async function person(patch: Record<string, unknown> = {}) {
  const u = await createUser();
  const h = await bearer(u);
  const username = uname();
  const res = await call('PATCH', '/me', { headers: h, body: { username, ...patch } });
  expect(res.status).toBe(200);
  return { u, h, username };
}

async function befriend(a: { h: Record<string, string>; u: TestUser }, b: { h: Record<string, string>; u: TestUser; username: string }) {
  await call('POST', '/me/friends/requests', { headers: a.h, body: { username: b.username } });
  expect((await call('POST', `/me/friends/${a.u.id}/accept`, { headers: b.h })).status).toBe(204);
}

const profile = (username: string, h?: Record<string, string>) => call('GET', `/users/@${username}`, h ? { headers: h } : {});

describe('usernames (PATCH /me)', () => {
  it('normalises, shows on GET /me with the privacy defaults, and can be cleared', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const before = await (await call('GET', '/me', { headers: h })).json<Record<string, unknown>>();
    // The visibility of this raw-inserted account is the column's default; accounts the app creates start private
    // (rosterImport.test.ts).
    expect(before).toMatchObject({ username: null, friend_requests_open: true });
    const name = uname('Ke.C');
    const res = await call('PATCH', '/me', { headers: h, body: { username: ` @${name} ` } });
    expect(res.status).toBe(200);
    expect((await res.json<{ username: string }>()).username).toBe(name.toLowerCase());
    const set = await call('PATCH', '/me', { headers: h, body: { timetable_visibility: 'public', friend_requests_open: false } });
    expect(await set.json()).toMatchObject({ username: name.toLowerCase(), timetable_visibility: 'public', friend_requests_open: false });
    // Keeping one's own name is not a conflict.
    expect((await call('PATCH', '/me', { headers: h, body: { username: name } })).status).toBe(200);
    const cleared = await call('PATCH', '/me', { headers: h, body: { username: null } });
    expect((await cleared.json<{ username: unknown }>()).username).toBeNull();
  });

  it('is unique regardless of case; a released name can be taken', async () => {
    const a = await person();
    const b = await bearer(await createUser());
    const taken = await call('PATCH', '/me', { headers: b, body: { username: a.username.toUpperCase() } });
    expect(taken.status).toBe(409);
    expect(await errCode(taken)).toBe('users.errUsernameTaken');
    await call('PATCH', '/me', { headers: a.h, body: { username: null } });
    expect((await call('PATCH', '/me', { headers: b, body: { username: a.username } })).status).toBe(200);
  });

  it.each(['admin', 'API', '@Help', 'unicou', 'settings', 'support'])('refuses the reserved name %s', async (name) => {
    const h = await bearer(await createUser());
    expect(await errCode(await call('PATCH', '/me', { headers: h, body: { username: name } }))).toBe('users.errUsernameReserved');
  });

  it.each(['ab', 'a'.repeat(21), '.abc', 'abc.', 'ab..cd', 'has space', 'dash-ed', '中文名字', '', '@'])(
    'refuses the badly formed %j',
    async (name) => {
      const h = await bearer(await createUser());
      const res = await call('PATCH', '/me', { headers: h, body: { username: name } });
      expect(res.status).toBe(400);
      expect((await res.json<{ error: { fields: Record<string, string> } }>()).error.fields.username).toBe(
        'users.validation.usernameFormat',
      );
    },
  );

  it('accepts the edges of the rules', async () => {
    for (const name of [uname('a.b').slice(0, 20), `x_${uuidv7().slice(-3)}`, uname('9')]) {
      const h = await bearer(await createUser());
      expect((await call('PATCH', '/me', { headers: h, body: { username: name } })).status).toBe(200);
    }
    const h = await bearer(await createUser());
    expect((await call('PATCH', '/me', { headers: h, body: { timetable_visibility: 'everyone' } })).status).toBe(400);
  });
});

describe('/me/friends requests by username', () => {
  it('pending until accepted; lists carry usernames and the incoming count; remove ends it', async () => {
    const a = await person();
    const b = await person();
    const req = await call('POST', '/me/friends/requests', { headers: a.h, body: { username: `@${b.username.toUpperCase()}` } });
    expect(await req.json()).toMatchObject({ status: 'pending', user: { user_id: b.u.id, username: b.username } });
    const sent = (await friendsOf(a.h)).outgoing;
    expect(sent).toEqual([expect.objectContaining({ user_id: b.u.id, username: b.username })]);
    expect(typeof sent[0]?.display_name).toBe('string');
    const inbox = await friendsOf(b.h);
    expect(inbox.incoming).toEqual([expect.objectContaining({ user_id: a.u.id, username: a.username })]);
    expect(inbox.incoming_count).toBe(1);
    expect(inbox).not.toHaveProperty('code');
    // Asking again: no change.
    expect(await (await call('POST', '/me/friends/requests', { headers: a.h, body: { username: b.username } })).json()).toMatchObject({
      status: 'pending',
    });
    expect(await errCode(await call('GET', `/me/friends/${b.u.id}/timetable`, { headers: a.h }))).toBe('friends.errNotFriends');
    expect((await call('POST', `/me/friends/${b.u.id}/accept`, { headers: a.h })).status).toBe(404);
    expect((await call('POST', `/me/friends/${a.u.id}/accept`, { headers: b.h })).status).toBe(204);
    expect((await friendsOf(a.h)).friends).toEqual([
      expect.objectContaining({ user_id: b.u.id, username: b.username, timetable_visible: true }),
    ]);
    expect((await friendsOf(b.h)).incoming_count).toBe(0);
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: a.h, body: { username: b.username } }))).toBe(
      'friends.errAlreadyFriends',
    );
    expect((await call('DELETE', `/me/friends/${a.u.id}`, { headers: b.h })).status).toBe(204);
    expect((await friendsOf(a.h)).friends).toEqual([]);
  });

  it('closed requests refuse strangers but still let them answer your own request; unknown and self are refused', async () => {
    const a = await person();
    const b = await person({ friend_requests_open: false });
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: a.h, body: { username: b.username } }))).toBe(
      'friends.errRequestsClosed',
    );
    expect((await friendsOf(b.h)).incoming).toEqual([]);
    // b asked a first: a's request by username accepts it even though b is closed.
    await call('POST', '/me/friends/requests', { headers: b.h, body: { username: a.username } });
    const back = await call('POST', '/me/friends/requests', { headers: a.h, body: { username: b.username } });
    expect((await back.json<{ status: string }>()).status).toBe('accepted');

    expect(await errCode(await call('POST', '/me/friends/requests', { headers: a.h, body: { username: uname('nobody') } }))).toBe(
      'friends.errUserNotFound',
    );
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: a.h, body: { username: a.username } }))).toBe(
      'friends.errSelf',
    );
    // Banned accounts cannot be reached.
    const c = await person();
    await d1.prepare('UPDATE users SET is_banned = 1 WHERE id = ?').bind(c.u.id).run();
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: a.h, body: { username: c.username } }))).toBe(
      'friends.errUserNotFound',
    );
  });

  it('needs exactly one of username or pass; the old code flow is gone', async () => {
    const a = await person();
    const b = await person();
    for (const body of [{}, { username: b.username, pass: 'x' }, { code: 'ABCDEFGH' }]) {
      expect((await call('POST', '/me/friends/requests', { headers: a.h, body })).status).toBe(400);
    }
    expect((await call('POST', '/me/friends/code/reset', { headers: a.h })).status).toBe(404);
  });
});

describe('/me/friends/pass (QR)', () => {
  it('issues a pass; a request by pass is pending even when the holder is closed', async () => {
    const a = await person();
    const b = await person({ friend_requests_open: false });
    const res = await call('GET', '/me/friends/pass', { headers: b.h });
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const pass = await res.json<{ token: string; step_seconds: number; expires_in_ms: number; username: string }>();
    expect(pass).toMatchObject({ step_seconds: 30, username: b.username });
    expect(pass.token.startsWith(`${b.u.id}.`)).toBe(true);
    expect(pass.expires_in_ms).toBeGreaterThan(0);
    expect(pass.expires_in_ms).toBeLessThanOrEqual(30_000);
    const req = await call('POST', '/me/friends/requests', { headers: a.h, body: { pass: pass.token } });
    expect(await req.json()).toMatchObject({ status: 'pending', user: { user_id: b.u.id } });
    expect((await friendsOf(b.h)).incoming_count).toBe(1);
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: b.h, body: { pass: pass.token } }))).toBe('friends.errSelf');
  });

  it('a stale pass is good while the holder is open, expired when closed; forged passes are invalid', async () => {
    const a = await person();
    const open = await person();
    const closed = await person({ friend_requests_open: false });
    const old = Date.now() - 10 * 60_000;
    const stale = (u: TestUser) => issueFriendPass(env.SECRET_KEY, u.id, old).then((p) => p.token);
    const neighbour = (u: TestUser) => issueFriendPass(env.SECRET_KEY, u.id, Date.now() - 30_000).then((p) => p.token);

    expect(
      (await (await call('POST', '/me/friends/requests', { headers: a.h, body: { pass: await stale(open.u) } })).json<{ status: string }>())
        .status,
    ).toBe('pending');
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: a.h, body: { pass: await stale(closed.u) } }))).toBe(
      'friends.errPassExpired',
    );
    expect((await call('POST', '/me/friends/requests', { headers: a.h, body: { pass: await neighbour(closed.u) } })).status).toBe(200);

    const good = await issueFriendPass(env.SECRET_KEY, open.u.id);
    const [uid, step, sig] = good.token.split('.') as [string, string, string];
    const flipped = sig.slice(0, -1) + (sig.endsWith('0') ? '1' : '0');
    const other = await createUser();
    for (const pass of [`${uid}.${step}.${flipped}`, `${other.id}.${step}.${sig}`, 'not-a-pass', `${uid}.${step}`]) {
      expect(await errCode(await call('POST', '/me/friends/requests', { headers: a.h, body: { pass } }))).toBe('friends.errPassInvalid');
    }
    // A genuine pass whose holder was banned since.
    await d1.prepare('UPDATE users SET is_banned = 1 WHERE id = ?').bind(closed.u.id).run();
    expect(await errCode(await call('POST', '/me/friends/requests', { headers: a.h, body: { pass: await neighbour(closed.u) } }))).toBe(
      'friends.errPassInvalid',
    );
  });
});

describe('timetables and privacy', () => {
  it('a friend timetable has their visible courses and own classes, nothing else; private hides it', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const a = await person();
    const b = await person();
    const cid = await createCourse(teacher);
    await call('PUT', `/courses/${cid}/meetings`, {
      headers: await bearer(teacher),
      body: { meetings: [{ weekday: 2, period_from: 1, period_to: 2 }] },
    });
    await addMember(cid, b.u, 'student');
    await addPersonalEntries(b.h, [{ title: '社團', weekday: 4, period_from: 8, period_to: 9 }]);
    await befriend(a, b);

    const res = await call('GET', `/me/friends/${b.u.id}/timetable`, { headers: a.h });
    expect(res.status).toBe(200);
    const tt = await res.json<{ courses: { id: string; region: string | null; meetings: unknown[] }[]; entries: { title: string }[] }>();
    expect(tt.courses.map((x) => x.id)).toEqual([cid]);
    expect(tt.courses[0]).toHaveProperty('region', null); // the clock of its times; none said: Taiwan's
    expect(tt.courses[0]?.meetings).toHaveLength(1);
    expect(tt.entries.map((e) => e.title)).toEqual(['社團']);
    expect(JSON.stringify(tt)).not.toContain('join_code');
    // Whether they have something to put back is theirs alone (`has_history` of GET /me/timetable).
    expect(JSON.stringify(tt)).not.toContain('has_history');

    await call('PATCH', '/me', { headers: b.h, body: { timetable_visibility: 'private' } });
    expect(await errCode(await call('GET', `/me/friends/${b.u.id}/timetable`, { headers: a.h }))).toBe('friends.errTimetableHidden');
    expect((await friendsOf(a.h)).friends[0]?.timetable_visible).toBe(false);
  });

  describe('public profile GET /users/@{username}', () => {
    const viewers = ['signedOut', 'stranger', 'friend', 'self'] as const;
    const visible: Record<string, (typeof viewers)[number][]> = {
      private: ['self'],
      friends: ['friend', 'self'],
      public: ['signedOut', 'stranger', 'friend', 'self'],
    };

    it.each(['private', 'friends', 'public'] as const)('%s timetable × every viewer', async (visibility) => {
      const owner = await person({ timetable_visibility: visibility });
      await addPersonalEntries(owner.h, [{ title: '自習', weekday: 1, period_from: 1, period_to: 1 }]);
      const friend = await person();
      await befriend(friend, owner);
      const stranger = await person();
      const headers = { signedOut: undefined, stranger: stranger.h, friend: friend.h, self: owner.h };
      const rel = { signedOut: null, stranger: 'none', friend: 'friends', self: 'self' };
      for (const v of viewers) {
        const res = await profile(owner.username, headers[v]);
        expect(res.status, v).toBe(200);
        expect(res.headers.get('Cache-Control')).toBe('private, no-store');
        const p = await res.json<Profile>();
        expect(p, v).toMatchObject({ user_id: owner.u.id, username: owner.username, friend_requests_open: true, relationship: rel[v] });
        if (visible[visibility]?.includes(v))
          expect(
            p.timetable?.entries.map((e) => e.title),
            v,
          ).toEqual(['自習']);
        else expect(p.timetable, v).toBeNull();
        expect(JSON.stringify(p)).not.toContain('@example.edu');
      }
    });

    it('the picture is for its owner, their friends or everyone, as chosen in the account center', async () => {
      const url = 'https://lh3.googleusercontent.com/a/face=s96-c';
      const owner = await person();
      const [stranger, asked, asking, friend, blocker] = [await person(), await person(), await person(), await person(), await person()];
      const ask = (from: typeof owner, to: typeof owner) =>
        call('POST', '/me/friends/requests', { headers: from.h, body: { username: to.username } });
      await ask(owner, asked);
      await ask(asking, owner);
      await ask(friend, owner);
      await call('POST', `/me/friends/${friend.u.id}/accept`, { headers: owner.h });
      await call('POST', '/me/blocks', { headers: blocker.h, body: { user_id: owner.u.id } });
      const viewers = {
        signedOut: undefined,
        stranger: stranger.h,
        asked: asked.h,
        asking: asking.h,
        blocker: blocker.h,
        friend: friend.h,
      };
      const nobody = { signedOut: null, stranger: null, asked: null, asking: null, blocker: null, friend: null };
      const everyone = { signedOut: url, stranger: url, asked: url, asking: url, blocker: null, friend: url };
      for (const [visibility, expected] of [
        ['self', nobody],
        ['friends', { ...nobody, friend: url }],
        ['everyone', everyone],
      ] as const) {
        await d1.prepare('UPDATE users SET avatar_url = ?, avatar_visibility = ? WHERE id = ?').bind(url, visibility, owner.u.id).run();
        const seen: Record<string, string | null> = {};
        for (const [who, h] of Object.entries(viewers))
          seen[who] = (await (await profile(owner.username, h)).json<{ avatar_url: string | null }>()).avatar_url;
        expect(seen, visibility).toEqual(expected);
        expect(await (await profile(owner.username, owner.h)).json()).toMatchObject({ avatar_url: url });
        // The lists follow the same rule.
        expect((await friendsOf(asked.h)).incoming).toMatchObject([{ user_id: owner.u.id, avatar_url: expected.asked }]);
        expect((await friendsOf(asking.h)).outgoing).toMatchObject([{ user_id: owner.u.id, avatar_url: expected.asking }]);
        expect((await friendsOf(friend.h)).friends).toMatchObject([{ user_id: owner.u.id, avatar_url: expected.friend }]);
      }
    });

    it('shows pending requests both ways, accepts any case and an encoded @', async () => {
      const a = await person();
      const b = await person({ friend_requests_open: false });
      await call('POST', '/me/friends/requests', { headers: b.h, body: { username: a.username } });
      expect((await (await profile(a.username, b.h)).json<Profile>()).relationship).toBe('outgoing');
      expect(await (await profile(b.username.toUpperCase(), a.h)).json<Profile>()).toMatchObject({
        relationship: 'incoming',
        friend_requests_open: false,
      });
      expect((await call('GET', `/users/%40${a.username}`)).status).toBe(200);
    });

    it('404 for unknown, banned, deleted and unclaimed accounts; malformed names too', async () => {
      expect((await profile(uname('ghost'))).status).toBe(404);
      for (const sqlSet of ['is_banned = 1', 'deleted_at = 1', 'activated_at = NULL', 'is_active = 0']) {
        const p = await person();
        await d1.prepare(`UPDATE users SET ${sqlSet} WHERE id = ?`).bind(p.u.id).run();
        expect((await profile(p.username)).status, sqlSet).toBe(404);
      }
      // A malformed name in the path is indistinguishable from a missing one (SDD §9.1).
      expect((await profile('a..b')).status).toBe(404);
      expect((await call('GET', '/users/no-at-sign')).status).toBe(404);
    });
  });
});
