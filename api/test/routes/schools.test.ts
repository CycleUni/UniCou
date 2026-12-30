import { d1 } from '../pg';
/**
 * Schools (docs/04-admin.md §4.3): platform-managed list, per-school class-period tables, self-selected membership,
 * resolution course|user → school → platform default → built-in, and the guards that keep stored meetings valid.
 */
import { afterEach, describe, expect, it } from 'vitest';
import { BUILTIN_PERIODS } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';

type P = { label: string; start_time: string; end_time: string };
interface Eff {
  periods: P[];
  source: string;
}

/** n periods of 50 minutes from 08:00, 10-minute breaks; labels A, B, C… */
function table(n: number, startHour = 8): P[] {
  return Array.from({ length: n }, (_, i) => {
    const s = startHour * 60 + i * 60;
    const hm = (m: number) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
    return { label: String.fromCharCode(65 + i), start_time: hm(s), end_time: hm(s + 50) };
  });
}

const platform = async () => bearer(await createUser({ role: 'admin', adminScope: 'super' }));
const schoolAdmin = async (schoolId: string | null) => {
  const u = await createUser({ role: 'admin', adminScope: 'school', schoolId });
  return { u, h: await bearer(u) };
};
const fields = async (res: Response) => (await res.json<{ error: { fields: Record<string, string>; course_count?: number } }>()).error;
const uname = () => `Sch ${crypto.randomUUID().slice(0, 8)}`;

// The platform default is deployment-wide and meetings guard it: every test leaves both empty.
afterEach(async () => {
  await d1.prepare(`DELETE FROM course_meetings`).run();
  await call('DELETE', '/admin/settings/periods', { headers: await platform() });
});

describe('school list and CRUD (platform admin)', () => {
  it('public list shows id and name only, sorted by name', async () => {
    const a = await createSchool('Zeta University');
    const b = await createSchool('alpha college');
    const res = await call('GET', '/schools');
    expect(res.status).toBe(200);
    const names = (await res.json<{ results: { id: string; name: string }[] }>()).results;
    expect(names.map((s) => s.id)).toEqual(expect.arrayContaining([a, b]));
    expect(Object.keys(names[0] ?? {}).sort()).toEqual(['id', 'name']);
    const order = names.map((s) => s.name.toLowerCase());
    expect(order).toEqual([...order].sort());
  });

  it('create → rename → delete, audited; names are unique ignoring case', async () => {
    const h = await platform();
    const name = uname();
    const made = await call('POST', '/admin/schools', { headers: h, body: { name } });
    expect(made.status).toBe(201);
    const school = await made.json<{ id: string; name: string; member_count: number; has_periods: boolean }>();
    expect(school).toMatchObject({ name, member_count: 0, has_periods: false });

    expect(await errCode(await call('POST', '/admin/schools', { headers: h, body: { name: name.toUpperCase() } }))).toBe(
      'admin.errSchoolNameTaken',
    );
    expect((await call('POST', '/admin/schools', { headers: h, body: { name: '   ' } })).status).toBe(400);

    const other = uname();
    const renamed = await call('PATCH', `/admin/schools/${school.id}`, { headers: h, body: { name: other } });
    expect(await renamed.json()).toMatchObject({ id: school.id, name: other });
    const clash = await createSchool(uname());
    expect(await errCode(await call('PATCH', `/admin/schools/${clash}`, { headers: h, body: { name: other } }))).toBe(
      'admin.errSchoolNameTaken',
    );

    expect((await call('DELETE', `/admin/schools/${school.id}`, { headers: h })).status).toBe(204);
    expect((await call('DELETE', `/admin/schools/${school.id}`, { headers: h })).status).toBe(404);
    const actions = await d1
      .prepare(`SELECT action FROM audit_events WHERE target_id = ? ORDER BY created_at, id`)
      .bind(school.id)
      .all<{ action: string }>();
    expect(actions.results.map((r) => r.action)).toEqual(['school.create', 'school.update', 'school.delete']);
  });

  it('a school with live members cannot be deleted; soft-deleted members do not block and are detached', async () => {
    const h = await platform();
    const sid = await createSchool(uname());
    const member = await createUser({ schoolId: sid });
    expect(await errCode(await call('DELETE', `/admin/schools/${sid}`, { headers: h }))).toBe('admin.errSchoolInUse');
    const list = await (await call('GET', '/admin/schools', { headers: h })).json<{ results: { id: string; member_count: number }[] }>();
    expect(list.results.find((s) => s.id === sid)?.member_count).toBe(1);

    await d1.prepare(`UPDATE users SET deleted_at = ? WHERE id = ?`).bind(Date.now(), member.id).run();
    expect((await call('DELETE', `/admin/schools/${sid}`, { headers: h })).status).toBe(204);
    const row = await d1.prepare(`SELECT school_id FROM users WHERE id = ?`).bind(member.id).first<{ school_id: string | null }>();
    expect(row?.school_id).toBeNull();
  });
});

describe('school admins', () => {
  it('see and edit only their own school; others get 403, an unassigned school admin gets admin.errNoSchool', async () => {
    const mine = await createSchool(uname());
    const theirs = await createSchool(uname());
    const { h } = await schoolAdmin(mine);

    const list = await (await call('GET', '/admin/schools', { headers: h })).json<{ results: { id: string }[] }>();
    expect(list.results.map((s) => s.id)).toEqual([mine]);

    const t = table(6);
    const put = await call('PUT', `/admin/schools/${mine}/periods`, { headers: h, body: { periods: t } });
    expect(put.status).toBe(200);
    expect(await put.json()).toMatchObject({ periods: t, source: 'school', own: true });
    expect((await call('GET', `/admin/schools/${mine}/periods`, { headers: h })).status).toBe(200);
    expect((await call('DELETE', `/admin/schools/${mine}/periods`, { headers: h })).status).toBe(200);

    for (const [method, body] of [['GET'], ['PUT', { periods: t }], ['DELETE']] as const) {
      const res = await call(method, `/admin/schools/${theirs}/periods`, { headers: h, ...(body ? { body } : {}) });
      expect(res.status, method).toBe(403);
      expect(await errCode(res)).toBe('admin.errForbiddenTarget');
    }

    const none = await schoolAdmin(null);
    expect(await errCode(await call('GET', '/admin/schools', { headers: none.h }))).toBe('admin.errNoSchool');
    expect(await errCode(await call('GET', `/admin/schools/${mine}/periods`, { headers: none.h }))).toBe('admin.errNoSchool');
  });

  it('cannot manage the school list or the platform default', async () => {
    const sid = await createSchool(uname());
    const { h } = await schoolAdmin(sid);
    expect((await call('POST', '/admin/schools', { headers: h, body: { name: uname() } })).status).toBe(403);
    expect((await call('PATCH', `/admin/schools/${sid}`, { headers: h, body: { name: uname() } })).status).toBe(403);
    expect((await call('DELETE', `/admin/schools/${sid}`, { headers: h })).status).toBe(403);
    for (const method of ['GET', 'DELETE'] as const)
      expect((await call(method, '/admin/settings/periods', { headers: h })).status).toBe(403);
    expect((await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(5) } })).status).toBe(403);
  });

  it('platform admins reach every school; unknown ids are 404', async () => {
    const h = await platform();
    const sid = await createSchool(uname());
    expect((await call('PUT', `/admin/schools/${sid}/periods`, { headers: h, body: { periods: table(7) } })).status).toBe(200);
    expect((await call('GET', `/admin/schools/${crypto.randomUUID()}/periods`, { headers: h })).status).toBe(404);
    expect((await call('PUT', `/admin/schools/${crypto.randomUUID()}/periods`, { headers: h, body: { periods: table(7) } })).status).toBe(
      404,
    );
  });

  it('a school table is audited as school.periods; inherited tables report own = false', async () => {
    const h = await platform();
    const sid = await createSchool(uname());
    expect(await (await call('GET', `/admin/schools/${sid}/periods`, { headers: h })).json()).toMatchObject({
      periods: BUILTIN_PERIODS,
      source: 'default',
      own: false,
    });
    await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(9) } });
    expect(await (await call('GET', `/admin/schools/${sid}/periods`, { headers: h })).json()).toMatchObject({
      periods: table(9),
      source: 'school',
      own: false,
    });
    await call('PUT', `/admin/schools/${sid}/periods`, { headers: h, body: { periods: table(4) } });
    const audit = await d1
      .prepare(`SELECT details_json FROM audit_events WHERE action = 'school.periods' AND target_id = ?`)
      .bind(sid)
      .all<{ details_json: string }>();
    expect(audit.results.map((r) => JSON.parse(r.details_json) as unknown)).toEqual([{ count: 4 }]);
  });
});

describe('membership', () => {
  it('PATCH /me picks, changes and clears the school; GET /me shows it; unknown ids are rejected', async () => {
    const sid = await createSchool('Pick U', table(6));
    const u = await createUser();
    const h = await bearer(u);
    expect((await (await call('GET', '/me', { headers: h })).json<{ school: unknown }>()).school).toBeNull();

    const picked = await call('PATCH', '/me', { headers: h, body: { school_id: sid } });
    expect(picked.status).toBe(200);
    expect(await picked.json()).toMatchObject({ school: { id: sid, name: 'Pick U' }, periods: { periods: table(6), source: 'school' } });

    const bad = await call('PATCH', '/me', { headers: h, body: { school_id: crypto.randomUUID() } });
    expect(bad.status).toBe(400);
    expect((await fields(bad)).fields.school_id).toBe('schools.validation.unknown');
    expect((await call('PATCH', '/me', { headers: h, body: { school_id: 'nope' } })).status).toBe(400);

    const cleared = await call('PATCH', '/me', { headers: h, body: { school_id: null } });
    expect(await cleared.json()).toMatchObject({ school: null, periods: { periods: BUILTIN_PERIODS, source: 'default' } });
  });

  it("a user's personal table still wins over the school's", async () => {
    const sid = await createSchool(uname(), table(6));
    const u = await createUser({ schoolId: sid });
    const h = await bearer(u);
    const mine = table(3, 14);
    await call('PUT', '/me/periods', { headers: h, body: { periods: mine } });
    expect((await (await call('GET', '/me', { headers: h })).json<{ periods: Eff }>()).periods).toEqual({ periods: mine, source: 'user' });
  });

  it('admin PATCH /admin/users assigns a school (platform only) and honours the optimistic lock', async () => {
    const sid = await createSchool(uname());
    const target = await createUser();
    const platformH = await platform();
    const current = async () =>
      (await d1.prepare(`SELECT updated_at FROM users WHERE id = ?`).bind(target.id).first<{ updated_at: number }>())?.updated_at ?? 0;

    const res = await call('PATCH', `/admin/users/${target.id}`, {
      headers: platformH,
      body: { expected_updated_at: await current(), school_id: sid },
    });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ school: { id: sid, name: expect.any(String) as string } });

    const stale = await call('PATCH', `/admin/users/${target.id}`, {
      headers: platformH,
      body: { expected_updated_at: 1, school_id: null },
    });
    expect(stale.status).toBe(409);
    expect(
      (await d1.prepare(`SELECT school_id FROM users WHERE id = ?`).bind(target.id).first<{ school_id: string | null }>())?.school_id,
    ).toBe(sid);

    const { h } = await schoolAdmin(sid);
    expect(
      await errCode(
        await call('PATCH', `/admin/users/${target.id}`, { headers: h, body: { expected_updated_at: await current(), school_id: null } }),
      ),
    ).toBe('admin.errForbiddenTarget');

    const list = await (
      await call('GET', `/admin/users?school_id=${sid}`, { headers: platformH })
    ).json<{ results: { id: string; school: { id: string } }[] }>();
    expect(list.results.map((u) => u.id)).toContain(target.id);
    expect(list.results.every((u) => u.school.id === sid)).toBe(true);
  });
});

describe("resolution through the owner's school", () => {
  async function courseOf(ownerSchool: string | null) {
    const owner = await createUser({ role: 'teacher', schoolId: ownerSchool });
    const cid = await createCourse(owner);
    const oh = await bearer(owner);
    const read = async () => (await call('GET', `/courses/${cid}`, { headers: oh })).json<{ periods: Eff }>();
    const listRow = async () =>
      (await (await call('GET', '/courses', { headers: oh })).json<{ results: { id: string; periods: Eff }[] }>()).results.find(
        (c) => c.id === cid,
      );
    return { owner, cid, oh, read, listRow };
  }

  it("course → owner's school → platform default → built-in, through warm caches", async () => {
    const h = await platform();
    const sid = await createSchool(uname());
    const inSchool = await courseOf(sid);
    const loner = await courseOf(null);

    expect((await inSchool.read()).periods.source).toBe('default'); // warm both caches
    expect((await loner.listRow())?.periods.source).toBe('default');

    await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(9) } });
    expect((await inSchool.read()).periods).toEqual({ periods: table(9), source: 'school' }); // inherits the default
    expect((await loner.read()).periods).toEqual({ periods: table(9), source: 'school' });

    await call('PUT', `/admin/schools/${sid}/periods`, { headers: h, body: { periods: table(5, 9) } });
    expect((await inSchool.read()).periods).toEqual({ periods: table(5, 9), source: 'school' });
    expect((await inSchool.listRow())?.periods.periods).toEqual(table(5, 9));
    expect((await loner.read()).periods.periods).toEqual(table(9)); // other schools unaffected

    await call('DELETE', `/admin/schools/${sid}/periods`, { headers: h });
    expect((await inSchool.read()).periods.periods).toEqual(table(9)); // back to the default
  });

  it('moving the owner to another school re-keys their courses', async () => {
    const a = await createSchool(uname(), table(5));
    const b = await createSchool(uname(), table(7, 9));
    const c = await courseOf(a);
    expect((await c.read()).periods.periods).toEqual(table(5));
    expect((await call('PATCH', '/me', { headers: c.oh, body: { school_id: b } })).status).toBe(200);
    expect((await c.read()).periods.periods).toEqual(table(7, 9));
    expect((await c.listRow())?.periods.periods).toEqual(table(7, 9));
  });

  it('a school table shorter than an inheriting meeting is rejected; the owner cannot move to such a school either', async () => {
    const h = await platform();
    const sid = await createSchool(uname());
    const other = await createSchool(uname(), table(3));
    const c = await courseOf(sid);
    expect(
      (
        await call('PUT', `/courses/${c.cid}/meetings`, {
          headers: c.oh,
          body: { meetings: [{ weekday: 1, period_from: 4, period_to: 5 }] },
        })
      ).status,
    ).toBe(200);

    const short = await call('PUT', `/admin/schools/${sid}/periods`, { headers: h, body: { periods: table(4) } });
    expect(short.status).toBe(400);
    const err = await fields(short);
    expect(err.fields.periods).toBe('courses.validation.periodsMeetingOutOfRange');
    expect(err.course_count).toBe(1);
    expect((await call('PUT', `/admin/schools/${sid}/periods`, { headers: h, body: { periods: table(6) } })).status).toBe(200);

    const move = await call('PATCH', '/me', { headers: c.oh, body: { school_id: other } });
    expect(move.status).toBe(400);
    expect((await fields(move)).fields.school_id).toBe('courses.validation.periodsMeetingOutOfRange');
    expect((await d1.prepare(`SELECT school_id FROM users WHERE id = ?`).bind(c.owner.id).first<{ school_id: string }>())?.school_id).toBe(
      sid,
    );

    // Courses of other schools never block this school's table.
    const unrelated = await courseOf(await createSchool(uname()));
    await call('PUT', `/courses/${unrelated.cid}/meetings`, {
      headers: unrelated.oh,
      body: { meetings: [{ weekday: 2, period_from: 8, period_to: 9 }] },
    });
    expect((await call('PUT', `/admin/schools/${sid}/periods`, { headers: h, body: { periods: table(6) } })).status).toBe(200);
  });

  it('the default table is blocked only by courses that actually use it', async () => {
    const h = await platform();
    const ownTable = await createSchool(uname(), table(12));
    const inherits = await createSchool(uname());
    const withOwn = await courseOf(ownTable);
    const usesDefault = await courseOf(inherits);
    await call('PUT', `/courses/${withOwn.cid}/meetings`, {
      headers: withOwn.oh,
      body: { meetings: [{ weekday: 1, period_from: 10, period_to: 11 }] },
    });

    // Only the course on the default table (built-in length 14 here) has a short meeting; the school with its own table is untouched.
    await call('PUT', `/courses/${usesDefault.cid}/meetings`, {
      headers: usesDefault.oh,
      body: { meetings: [{ weekday: 1, period_from: 4, period_to: 5 }] },
    });
    expect((await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(6) } })).status).toBe(200);
    const blocked = await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(4) } });
    expect(blocked.status).toBe(400);
    expect((await fields(blocked)).course_count).toBe(1);
    await call('PUT', `/courses/${usesDefault.cid}/meetings`, { headers: usesDefault.oh, body: { meetings: [] } });
  });
});

describe('public /periods', () => {
  it("?school_id= serves that school's level (own → default → built-in); unknown 404, malformed 400", async () => {
    const h = await platform();
    const own = await createSchool(uname(), table(5));
    const bare = await createSchool(uname());
    const get = (q: string) => call('GET', `/periods${q}`);
    expect(await (await get(`?school_id=${own}`)).json()).toEqual({ periods: table(5), source: 'school' });
    expect(await (await get(`?school_id=${bare}`)).json()).toEqual({ periods: BUILTIN_PERIODS, source: 'default' });

    // Warm both entries, then change: the shared version re-keys them.
    await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(6) } });
    expect(await (await get(`?school_id=${bare}`)).json()).toEqual({ periods: table(6), source: 'school' });
    await call('PUT', `/admin/schools/${own}/periods`, { headers: h, body: { periods: table(3) } });
    expect(await (await get(`?school_id=${own}`)).json()).toEqual({ periods: table(3), source: 'school' });

    expect((await get(`?school_id=${crypto.randomUUID()}`)).status).toBe(404);
    expect((await get('?school_id=nope')).status).toBe(400);
  });

  it('serves the platform default only (read before sign-in)', async () => {
    const h = await platform();
    await createSchool(uname(), table(3));
    await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(6) } });
    const res = await call('GET', '/periods');
    expect(await res.json()).toEqual({ periods: table(6), source: 'school' });
  });
});

/** A school signed in through UniAuth (uniauth_id) and a person bound to it (SDD §22.42). */
async function boundSchool(periods?: P[]) {
  const id = await createSchool(uname(), periods);
  await d1.prepare('UPDATE schools SET uniauth_id = ?, uniauth_active = 1 WHERE id = ?').bind(`ua-${id}`, id).run();
  return id;
}
const bind = (userId: string, schoolId: string) =>
  d1.prepare('INSERT INTO user_school_identities (user_id, uniauth_school_id) VALUES (?, ?)').bind(userId, `ua-${schoolId}`).run();
const schoolOf = async (id: string) =>
  (await d1.prepare('SELECT school_id FROM users WHERE id = ?').bind(id).first<{ school_id: string | null }>())?.school_id;
const managed = async (h: Record<string, string>) =>
  (await (await call('GET', '/me', { headers: h })).json<{ school_managed: boolean }>()).school_managed;

describe('a school the person does not choose', () => {
  it('a school admin cannot move themselves to another school or out of theirs', async () => {
    const mine = await createSchool(uname());
    const other = await createSchool(uname());
    const { u, h } = await schoolAdmin(mine);
    for (const school_id of [other, null, crypto.randomUUID()]) {
      const res = await call('PATCH', '/me', { headers: h, body: { school_id } });
      expect(res.status).toBe(409);
      expect(await errCode(res)).toBe('users.errSchoolManaged');
    }
    expect(await schoolOf(u.id)).toBe(mine);
    expect((await call('PUT', `/admin/schools/${other}/periods`, { headers: h, body: { periods: table(4) } })).status).toBe(403);
    expect((await call('PATCH', '/me', { headers: h, body: { school_id: mine } })).status).toBe(200);
    expect(await managed(h)).toBe(true);
    expect(await managed((await schoolAdmin(null)).h)).toBe(true);
  });

  it('a bound person only takes the bound school; an unbound one picks freely', async () => {
    const bound = await boundSchool();
    const other = await createSchool(uname());
    const u = await createUser({ schoolId: other });
    await bind(u.id, bound);
    const h = await bearer(u);
    // Bound but not in that school yet (their courses did not fit): the picker still shows.
    expect(await managed(h)).toBe(false);
    for (const school_id of [null, await createSchool(uname())]) {
      const res = await call('PATCH', '/me', { headers: h, body: { school_id } });
      expect(res.status).toBe(409);
      expect(await errCode(res)).toBe('users.errSchoolManaged');
    }
    const res = await call('PATCH', '/me', { headers: h, body: { school_id: bound } });
    expect(res.status).toBe(200);
    expect(await res.json()).toMatchObject({ school: { id: bound }, school_managed: true });
    expect(await managed(h)).toBe(true);
    expect((await call('PATCH', '/me', { headers: h, body: { school_id: other } })).status).toBe(409);

    const free = await createUser({ schoolId: other });
    const fh = await bearer(free);
    expect(await managed(fh)).toBe(false);
    expect((await call('PATCH', '/me', { headers: fh, body: { school_id: bound } })).status).toBe(200);
    expect(await managed(fh)).toBe(false);
  });

  it('a binding to a school UniCou does not have binds nobody', async () => {
    const u = await createUser();
    await bind(u.id, 'gone');
    const h = await bearer(u);
    expect((await call('PATCH', '/me', { headers: h, body: { school_id: await createSchool(uname()) } })).status).toBe(200);
    expect(await managed(h)).toBe(false);
  });
});

describe('a changed school table keeps classes at their period (SDD §22.10)', () => {
  const early = { label: '0', start_time: '07:00', end_time: '07:50' };
  interface Spot {
    period_from: number;
    period_to: number;
    start_time: string;
    from_label: string;
    to_label: string;
  }

  /** A course of a teacher of the school, meeting on the periods given (and on its own table, if any). */
  async function meeting(schoolId: string | null, from: number, to: number, own?: P[]) {
    const owner = await createUser({ role: 'teacher', schoolId });
    const cid = await createCourse(owner);
    const oh = await bearer(owner);
    const meetings = [{ weekday: 1, period_from: from, period_to: to }];
    const res = own
      ? await call('PUT', `/courses/${cid}/periods`, { headers: oh, body: { periods: own, meetings } })
      : await call('PUT', `/courses/${cid}/meetings`, { headers: oh, body: { meetings } });
    expect(res.status).toBe(200);
    const read = async () => (await (await call('GET', `/courses/${cid}`, { headers: oh })).json<{ meetings: Spot[] }>()).meetings[0];
    const listed = async () =>
      (await (await call('GET', '/courses', { headers: oh })).json<{ results: { id: string; meetings: Spot[] }[] }>()).results.find(
        (c) => c.id === cid,
      )?.meetings[0];
    return { cid, oh, owner, read, listed };
  }

  async function putSchool(sid: string, periods: P[] | null) {
    const path = `/admin/schools/${sid}/periods`;
    return periods === null
      ? call('DELETE', path, { headers: await platform() })
      : call('PUT', path, { headers: await platform(), body: { periods } });
  }

  it('an inserted period moves the classes of the school, caches included, and nobody else', async () => {
    const sid = await createSchool(uname(), table(5));
    const moved = await meeting(sid, 1, 2);
    const own = await meeting(sid, 1, 2, table(5));
    const elsewhere = await meeting(await createSchool(uname(), table(5)), 1, 2);
    const before = { from_label: 'B', to_label: 'C', start_time: '09:00' };
    expect(await moved.read()).toMatchObject(before); // warm both caches
    expect(await moved.listed()).toMatchObject(before);

    expect((await putSchool(sid, [early, ...table(5)])).status).toBe(200);
    expect(await moved.read()).toMatchObject({ period_from: 2, period_to: 3, ...before });
    expect(await moved.listed()).toMatchObject({ period_from: 2, period_to: 3, ...before });
    expect(await own.read()).toMatchObject({ period_from: 1, period_to: 2, ...before });
    expect(await elsewhere.read()).toMatchObject({ period_from: 1, period_to: 2, ...before });
  });

  it('a removed period that a class starts or ends on refuses the whole change', async () => {
    const sid = await createSchool(uname(), table(5));
    const first = await meeting(sid, 1, 2);
    const last = await meeting(sid, 0, 1);
    // Period B goes: one class starts on it, the other ends on it.
    const res = await putSchool(
      sid,
      table(5).filter((p) => p.label !== 'B'),
    );
    expect(res.status).toBe(400);
    const err = await fields(res);
    expect(err.fields.periods).toBe('courses.validation.periodsMeetingOutOfRange');
    expect(err.course_count).toBe(2);
    expect(await first.read()).toMatchObject({ period_from: 1, period_to: 2 });
    expect(await last.read()).toMatchObject({ period_from: 0, period_to: 1 });
    const stored = await (await call('GET', `/admin/schools/${sid}/periods`, { headers: await platform() })).json<Eff>();
    expect(stored.periods).toEqual(table(5));
  });

  it('a period split or merged inside a class leaves it its first and last period', async () => {
    const sid = await createSchool(uname(), table(5));
    const c = await meeting(sid, 0, 2);
    const [a, b, last, ...rest] = table(5) as [P, P, P, ...P[]];
    const halves = [
      { label: 'B1', start_time: b.start_time, end_time: '09:20' },
      { label: 'B2', start_time: '09:25', end_time: b.end_time },
    ];
    expect((await putSchool(sid, [a, ...halves, last, ...rest])).status).toBe(200);
    expect(await c.read()).toMatchObject({ period_from: 0, period_to: 3, from_label: 'A', to_label: 'C' });
    expect((await putSchool(sid, [a, b, last, ...rest])).status).toBe(200);
    expect(await c.read()).toMatchObject({ period_from: 0, period_to: 2, from_label: 'A', to_label: 'C' });
  });

  it('removing the school table follows the same rules against the inherited one', async () => {
    await call('PUT', '/admin/settings/periods', { headers: await platform(), body: { periods: table(3) } });
    const sid = await createSchool(uname(), [early, ...table(3)]);
    const c = await meeting(sid, 2, 3);
    expect((await putSchool(sid, null)).status).toBe(200);
    expect(await c.read()).toMatchObject({ period_from: 1, period_to: 2, from_label: 'B', to_label: 'C' });

    const other = await createSchool(uname(), [early, ...table(3)]);
    await meeting(other, 0, 1);
    const res = await putSchool(other, null);
    expect(res.status).toBe(400);
    expect((await fields(res)).course_count).toBe(1);
  });

  it('keeps the code of a period saved again without one', async () => {
    const sid = await createSchool(uname());
    const coded = table(3).map((p, i) => ({ ...p, code: `P${i}` }));
    expect((await putSchool(sid, coded)).status).toBe(200);
    const saved = await (await putSchool(sid, [early, ...table(3)])).json<Eff>();
    expect(saved.periods).toEqual([early, ...coded]);
  });

  it('personal entries on the school table move too; one whose period is gone stays inside the table', async () => {
    const sid = await createSchool(uname(), table(5));
    async function person(own?: P[]) {
      const h = await bearer(await createUser({ schoolId: sid }));
      if (own) await call('PUT', '/me/periods', { headers: h, body: { periods: own } });
      const add = async (weekday: number, from: number, to: number) => {
        expect(
          (await call('POST', '/me/timetable/entries', { headers: h, body: { title: 'x', weekday, period_from: from, period_to: to } }))
            .status,
        ).toBe(201);
      };
      const spots = async () =>
        (await (await call('GET', '/me/timetable', { headers: h })).json<{ entries: (Spot & { weekday: number })[] }>()).entries.map(
          (e) => [e.weekday, e.period_from, e.period_to],
        );
      return { add, spots };
    }
    const mine = await person();
    await mine.add(1, 1, 2);
    await mine.add(2, 3, 3);
    await mine.add(3, 4, 4);
    const personal = await person(table(5));
    await personal.add(1, 1, 2);

    expect((await putSchool(sid, [early, ...table(5)])).status).toBe(200);
    expect(await mine.spots()).toEqual([
      [1, 2, 3],
      [2, 4, 4],
      [3, 5, 5],
    ]);
    // D and E go: the entries on them keep their place, or take the last period when that is outside.
    expect((await putSchool(sid, [early, ...table(3)])).status).toBe(200);
    expect(await mine.spots()).toEqual([
      [1, 2, 3],
      [2, 3, 3],
      [3, 3, 3],
    ]);
    expect(await personal.spots()).toEqual([[1, 1, 2]]);
  });

  it('the platform default moves classes of people without a school table only', async () => {
    const h = await platform();
    await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(5) } });
    const inherits = await meeting(await createSchool(uname()), 1, 2);
    const loner = await meeting(null, 1, 2);
    const ownSchool = await meeting(await createSchool(uname(), table(5)), 1, 2);
    expect((await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: [early, ...table(5)] } })).status).toBe(200);
    expect(await inherits.read()).toMatchObject({ period_from: 2, period_to: 3 });
    expect(await loner.read()).toMatchObject({ period_from: 2, period_to: 3 });
    expect(await ownSchool.read()).toMatchObject({ period_from: 1, period_to: 2 });
  });
});
