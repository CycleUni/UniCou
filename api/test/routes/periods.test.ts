import { d1 } from '../pg';
/**
 * Class-period tables (SDD §22.10): school default (admin), course table (owner + TA), personal table (user);
 * resolution course|user → school → built-in; derived meeting times follow table changes, caches included.
 */
import { afterEach, describe, expect, it } from 'vitest';
import { BUILTIN_PERIODS, POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';
import { blocked, transaction } from '../helpers/locks';

type P = { label: string; start_time: string; end_time: string };
interface Eff {
  periods: P[];
  source: string;
}
interface Meeting {
  weekday: number;
  period_from: number;
  period_to: number;
  start_time: string;
  end_time: string;
  from_label: string;
  to_label: string;
}
interface Timetable {
  periods: Eff;
  meetings: Meeting[];
}

/** n periods of 50 minutes from 08:00, 10-minute breaks; labels A, B, C… */
function table(n: number, startHour = 8): P[] {
  return Array.from({ length: n }, (_, i) => {
    const s = startHour * 60 + i * 60;
    const hm = (m: number) => `${String(Math.floor(m / 60)).padStart(2, '0')}:${String(m % 60).padStart(2, '0')}`;
    return { label: String.fromCharCode(65 + i), start_time: hm(s), end_time: hm(s + 50) };
  });
}

async function admin() {
  return bearer(await createUser({ role: 'admin', adminScope: 'super' }));
}

async function fields(res: Response): Promise<Record<string, string>> {
  return (await res.json<{ error: { fields: Record<string, string> } }>()).error.fields;
}

async function setup() {
  const owner = await createUser({ role: 'teacher' });
  const cid = await createCourse(owner);
  const ta = await createUser({ role: 'ta' });
  await addMember(cid, ta, 'ta');
  const student = await createUser();
  await addMember(cid, student, 'student', 1);
  return { cid, owner, student, oh: await bearer(owner), th: await bearer(ta), sh: await bearer(student) };
}

// The school table is deployment-wide: every test leaves it unset (meetings here stay within the built-in table).
afterEach(async () => {
  await call('DELETE', '/admin/settings/periods', { headers: await admin() });
});

describe('school default (platform admin)', () => {
  it('unset → built-in; PUT sets it, GET reads it, DELETE falls back; audited', async () => {
    const h = await admin();
    const empty = await call('GET', '/admin/settings/periods', { headers: h });
    expect(empty.headers.get('Cache-Control')).toBe('private, no-store');
    expect(await empty.json()).toEqual({ periods: BUILTIN_PERIODS, source: 'default', own: false, updated_at: null, updated_by: null });

    const t = table(10);
    const put = await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: t } });
    expect(put.status).toBe(200);
    expect(await put.json()).toMatchObject({ periods: t, source: 'school', updated_at: expect.any(Number) as number });
    expect(await (await call('GET', '/admin/settings/periods', { headers: h })).json()).toMatchObject({ periods: t, source: 'school' });

    const del = await call('DELETE', '/admin/settings/periods', { headers: h });
    expect(await del.json()).toMatchObject({ periods: BUILTIN_PERIODS, source: 'default' });

    const audits = await d1.prepare(`SELECT details_json FROM audit_events WHERE action = 'settings.periods' ORDER BY created_at, id`).all<{
      details_json: string;
    }>();
    expect(audits.results.map((r) => JSON.parse(r.details_json) as unknown).slice(-2)).toEqual([{ count: 10 }, { cleared: true }]);
  });

  it('only admins may read or change it', async () => {
    for (const role of ['student', 'ta', 'teacher'] as const) {
      const h = await bearer(await createUser({ role }));
      expect((await call('GET', '/admin/settings/periods', { headers: h })).status).toBe(403);
      expect((await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(3) } })).status).toBe(403);
      expect((await call('DELETE', '/admin/settings/periods', { headers: h })).status).toBe(403);
    }
    expect((await call('GET', '/admin/settings/periods')).status).toBe(401);
  });

  it('GET /periods (public) serves the school table or the built-in one, fresh after a change', async () => {
    const pub = await call('GET', '/periods');
    expect(pub.status).toBe(200);
    expect(pub.headers.get('Cache-Control')).toMatch(/^public, max-age=60/);
    expect(await pub.json()).toEqual({ periods: BUILTIN_PERIODS, source: 'default' });
    await call('PUT', '/admin/settings/periods', { headers: await admin(), body: { periods: table(4) } });
    expect(await (await call('GET', '/periods')).json()).toEqual({ periods: table(4), source: 'school' });
  });

  it('cannot shrink below a meeting of a course that inherits it; courses with their own table do not count', async () => {
    const { cid, oh } = await setup();
    const own = await setup();
    await call('PUT', `/courses/${own.cid}/periods`, {
      headers: own.oh,
      body: { periods: table(12), meetings: [{ weekday: 1, period_from: 11, period_to: 11 }] },
    });
    expect(
      (await call('PUT', `/courses/${cid}/meetings`, { headers: oh, body: { meetings: [{ weekday: 1, period_from: 4, period_to: 5 }] } }))
        .status,
    ).toBe(200);
    const h = await admin();
    const res = await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(5) } });
    expect(res.status).toBe(400);
    const body = await res.json<{ error: { fields: Record<string, string>; course_count: number } }>();
    expect(body.error.fields.periods).toBe('courses.validation.periodsMeetingOutOfRange');
    expect(body.error.course_count).toBe(1);
    expect((await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(6) } })).status).toBe(200);
    // Leave no inheriting meeting past period 3 behind for later tests.
    await call('PUT', `/courses/${cid}/meetings`, { headers: oh, body: { meetings: [] } });
  });
});

describe('resolution and derived times', () => {
  it('course: own → school → built-in; derived times follow the school table through warm caches', async () => {
    const { cid, oh, sh } = await setup();
    await call('PUT', `/courses/${cid}/meetings`, { headers: oh, body: { meetings: [{ weekday: 2, period_from: 1, period_to: 2 }] } });
    const read = async () => (await call('GET', `/courses/${cid}`, { headers: sh })).json<Timetable>();
    const listRow = async () =>
      (await (await call('GET', '/courses', { headers: sh })).json<{ results: ({ id: string } & Timetable)[] }>()).results.find(
        (c) => c.id === cid,
      );

    // Built-in (warms both caches).
    expect((await read()).meetings[0]).toMatchObject({ start_time: '09:10', end_time: '11:10', from_label: '2', to_label: '3' });
    expect((await listRow())?.periods.source).toBe('default');

    // School table: every inheriting course moves, despite the warm caches (versioned key component).
    await call('PUT', '/admin/settings/periods', { headers: await admin(), body: { periods: table(8) } });
    const school = await read();
    expect(school.periods).toEqual({ periods: table(8), source: 'school' });
    expect(school.meetings[0]).toMatchObject({
      period_from: 1,
      period_to: 2,
      start_time: '09:00',
      end_time: '10:50',
      from_label: 'B',
      to_label: 'C',
    });
    expect((await listRow())?.meetings).toEqual(school.meetings);

    // Course table wins over the school.
    const own = table(6, 13);
    expect((await call('PUT', `/courses/${cid}/periods`, { headers: oh, body: { periods: own } })).status).toBe(200);
    const course = await read();
    expect(course.periods).toEqual({ periods: own, source: 'course' });
    expect(course.meetings[0]).toMatchObject({ start_time: '14:00', end_time: '15:50' });
    expect((await listRow())?.periods.source).toBe('course');

    // Back to the school table.
    const del = await call('DELETE', `/courses/${cid}/periods`, { headers: oh });
    expect(del.status).toBe(200);
    expect((await del.json<Timetable>()).periods.source).toBe('school');
    expect((await read()).periods.source).toBe('school');
  });

  it('user: GET /me carries the effective personal table; PUT/DELETE /me/periods', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const me = async () => (await (await call('GET', '/me', { headers: h })).json<{ periods: Eff }>()).periods;
    expect(await me()).toEqual({ periods: BUILTIN_PERIODS, source: 'default' });

    await call('PUT', '/admin/settings/periods', { headers: await admin(), body: { periods: table(9) } });
    expect(await me()).toEqual({ periods: table(9), source: 'school' });

    const mine = [
      { label: '午休', start_time: '12:00', end_time: '13:00' },
      { label: 'A', start_time: '13:00', end_time: '14:00' },
    ];
    const put = await call('PUT', '/me/periods', { headers: h, body: { periods: mine } });
    expect(put.status).toBe(200);
    expect(put.headers.get('Cache-Control')).toBe('private, no-store');
    expect(await put.json()).toEqual({ periods: mine, source: 'user' });
    expect(await me()).toEqual({ periods: mine, source: 'user' });

    // The personal table never changes a course's times.
    const { cid } = await setup();
    await addMember(cid, u, 'student', 2);
    expect((await (await call('GET', `/courses/${cid}`, { headers: h })).json<Timetable>()).periods.source).toBe('school');

    expect(await (await call('DELETE', '/me/periods', { headers: h })).json()).toEqual({ periods: table(9), source: 'school' });
    expect((await call('PUT', '/me/periods', { body: { periods: mine } })).status).toBe(401);
  });

  it('PATCH /me also carries periods', async () => {
    const h = await bearer(await createUser());
    const res = await call('PATCH', '/me', { headers: h, body: { locale: 'en' } });
    expect((await res.json<{ periods: Eff }>()).periods.source).toBe('default');
  });
});

describe('closed tips (PATCH /me dismiss_hint)', () => {
  it('is kept on the account, once each, and comes back with every GET /me', async () => {
    const h = await bearer(await createUser({ role: 'teacher' }));
    expect((await (await call('GET', '/me', { headers: h })).json<{ dismissed_hints: string[] }>()).dismissed_hints).toEqual([]);
    await call('PATCH', '/me', { headers: h, body: { dismiss_hint: 'onboarding' } });
    const res = await call('PATCH', '/me', { headers: h, body: { dismiss_hint: 'onboarding' } });
    expect((await res.json<{ dismissed_hints: string[] }>()).dismissed_hints).toEqual(['onboarding']);
    await call('PATCH', '/me', { headers: h, body: { dismiss_hint: 'notice:n1' } });
    expect((await (await call('GET', '/me', { headers: h })).json<{ dismissed_hints: string[] }>()).dismissed_hints).toEqual([
      'onboarding',
      'notice:n1',
    ]);
    expect((await call('PATCH', '/me', { headers: h, body: { dismiss_hint: 'Not Valid!' } })).status).toBe(400);
  });
});

describe('course table (owner + TA)', () => {
  it('TA may set it; students 403; outsiders 404; audited as course.periods', async () => {
    const { cid, owner, th, sh } = await setup();
    expect((await call('PUT', `/courses/${cid}/periods`, { headers: sh, body: { periods: table(3) } })).status).toBe(403);
    expect((await call('DELETE', `/courses/${cid}/periods`, { headers: sh })).status).toBe(403);
    const outsider = await bearer(await createUser({ role: 'teacher' }));
    expect((await call('PUT', `/courses/${cid}/periods`, { headers: outsider, body: { periods: table(3) } })).status).toBe(404);
    expect((await call('PUT', `/courses/${cid}/periods`, { headers: th, body: { periods: table(3) } })).status).toBe(200);
    const a = await d1
      .prepare(`SELECT actor_id, details_json FROM audit_events WHERE course_id = ? AND action = 'course.periods'`)
      .bind(cid)
      .first<{ actor_id: string; details_json: string }>();
    expect(a?.actor_id).not.toBe(owner.id);
    expect(JSON.parse(a?.details_json ?? '{}')).toEqual({ count: 3 });
  });

  it('a table shorter than an existing meeting is rejected unless replacement meetings come along', async () => {
    const { cid, oh } = await setup();
    await call('PUT', `/courses/${cid}/meetings`, { headers: oh, body: { meetings: [{ weekday: 1, period_from: 8, period_to: 9 }] } });
    const res = await call('PUT', `/courses/${cid}/periods`, { headers: oh, body: { periods: table(9) } });
    expect(res.status).toBe(400);
    expect((await fields(res)).periods).toBe('courses.validation.periodsMeetingOutOfRange');

    // Replacement meetings are checked against the NEW table.
    const bad = await call('PUT', `/courses/${cid}/periods`, {
      headers: oh,
      body: { periods: table(4), meetings: [{ weekday: 1, period_from: 3, period_to: 4 }] },
    });
    expect((await fields(bad))['meetings.0.period_to']).toBe('courses.validation.meetingPeriodRange');

    const ok = await call('PUT', `/courses/${cid}/periods`, {
      headers: oh,
      body: { periods: table(4), meetings: [{ weekday: 1, period_from: 2, period_to: 3, location: 'R' }] },
    });
    expect(ok.status).toBe(200);
    const body = await ok.json<Timetable>();
    expect(body.periods.source).toBe('course');
    expect(body.meetings).toMatchObject([
      { weekday: 1, period_from: 2, period_to: 3, start_time: '10:00', end_time: '11:50', from_label: 'C', to_label: 'D' },
    ]);

    // With the course on 4 periods, meetings past them are rejected.
    const past = await call('PUT', `/courses/${cid}/meetings`, {
      headers: oh,
      body: { meetings: [{ weekday: 1, period_from: 4, period_to: 4 }] },
    });
    expect((await fields(past))['meetings.0.period_from']).toBe('courses.validation.meetingPeriodRange');

    // DELETE checks against the inherited table (school, 3 periods here).
    await call('PUT', '/admin/settings/periods', { headers: await admin(), body: { periods: table(3) } });
    const del = await call('DELETE', `/courses/${cid}/periods`, { headers: oh });
    expect((await fields(del)).periods).toBe('courses.validation.periodsMeetingOutOfRange');
  });
});

describe('a changed course table keeps classes at their period (SDD §22.10)', () => {
  const early = { label: '0', start_time: '07:00', end_time: '07:50' };

  async function onOwnTable() {
    const c = await setup();
    const res = await call('PUT', `/courses/${c.cid}/periods`, {
      headers: c.oh,
      body: { periods: table(5), meetings: [{ weekday: 1, period_from: 1, period_to: 2 }] },
    });
    expect(res.status).toBe(200);
    return c;
  }

  it('an inserted period moves the class; one removed under it refuses the change', async () => {
    const { cid, oh } = await onOwnTable();
    const put = await call('PUT', `/courses/${cid}/periods`, { headers: oh, body: { periods: [early, ...table(5)] } });
    const moved = { period_from: 2, period_to: 3, from_label: 'B', to_label: 'C', start_time: '09:00' };
    expect((await put.json<Timetable>()).meetings).toMatchObject([moved]);
    expect((await (await call('GET', `/courses/${cid}`, { headers: oh })).json<Timetable>()).meetings).toMatchObject([moved]);

    const res = await call('PUT', `/courses/${cid}/periods`, { headers: oh, body: { periods: [early, ...table(2)] } });
    expect(res.status).toBe(400);
    expect((await fields(res)).periods).toBe('courses.validation.periodsMeetingOutOfRange');
    expect((await (await call('GET', `/courses/${cid}`, { headers: oh })).json<Timetable>()).meetings).toMatchObject([moved]);
  });

  it('meetings sent with the table are stored as sent', async () => {
    const { cid, oh } = await onOwnTable();
    const res = await call('PUT', `/courses/${cid}/periods`, {
      headers: oh,
      body: { periods: [early, ...table(5)], meetings: [{ weekday: 1, period_from: 1, period_to: 1 }] },
    });
    expect((await res.json<Timetable>()).meetings).toMatchObject([{ period_from: 1, period_to: 1, from_label: 'A' }]);
  });

  it('DELETE moves the class back onto the inherited table', async () => {
    await call('PUT', '/admin/settings/periods', { headers: await admin(), body: { periods: table(3) } });
    const { cid, oh } = await setup();
    await call('PUT', `/courses/${cid}/periods`, {
      headers: oh,
      body: { periods: [early, ...table(3)], meetings: [{ weekday: 1, period_from: 2, period_to: 3 }] },
    });
    const del = await call('DELETE', `/courses/${cid}/periods`, { headers: oh });
    expect((await del.json<Timetable>()).meetings).toMatchObject([{ period_from: 1, period_to: 2, from_label: 'B', to_label: 'C' }]);
  });

  it('codes are 1 to 16 characters and unique, a period without one counting as its label', async () => {
    const h = await bearer(await createUser());
    const [a, b] = table(2) as [P, P];
    const refused = async (periods: unknown[]) => fields(await call('PUT', '/me/periods', { headers: h, body: { periods } }));
    expect((await refused([{ ...a, code: ' ' }, b]))['periods.0.code']).toBe('periods.validation.codeFormat');
    expect((await refused([{ ...a, code: 'x'.repeat(17) }, b]))['periods.0.code']).toBe('periods.validation.codeFormat');
    expect((await refused([{ ...a, code: 'B' }, b]))['periods.1.code']).toBe('periods.validation.codeDuplicate');
    const ok = await call('PUT', '/me/periods', { headers: h, body: { periods: [{ ...a, code: ' p1 ' }, b] } });
    expect((await ok.json<Eff>()).periods).toEqual([{ ...a, code: 'p1' }, b]);
  });
});

/** Another writer holds the row while the request comes to write it: the request's read is then out of date. */
describe('a table that changed between the read and the write (409)', () => {
  const changed = JSON.stringify(table(6, 9));

  async function overtaken(lock: [string, string[]], write: [string, string[]], request: () => Promise<Response>) {
    const other = await transaction();
    await other.run(...lock);
    const sent = request();
    await blocked();
    await other.run(...write);
    await other.commit();
    const res = await sent;
    expect([res.status, await errCode(res)]).toEqual([409, 'common.errConflict']);
  }

  const stored = async (cid: string) =>
    (
      await d1
        .prepare(`SELECT period_from, period_to FROM course_meetings WHERE course_id = ?`)
        .bind(cid)
        .all<{ period_from: number; period_to: number }>()
    ).results;

  async function inSchool() {
    const sid = await createSchool(undefined, table(5));
    const owner = await createUser({ role: 'teacher', schoolId: sid });
    const cid = await createCourse(owner);
    const oh = await bearer(owner);
    await call('PUT', `/courses/${cid}/meetings`, { headers: oh, body: { meetings: [{ weekday: 1, period_from: 1, period_to: 2 }] } });
    return { sid, cid, oh };
  }
  const inserted = [{ label: '0', start_time: '07:00', end_time: '07:50' }, ...table(5)];

  it("a school's table", async () => {
    const { sid, cid } = await inSchool();
    const h = await admin();
    await overtaken(
      [`SELECT 1 FROM schools WHERE id = $1 FOR UPDATE`, [sid]],
      [`UPDATE schools SET periods_json = $2 WHERE id = $1`, [sid, changed]],
      () => call('PUT', `/admin/schools/${sid}/periods`, { headers: h, body: { periods: inserted } }),
    );
    expect(await stored(cid)).toEqual([{ period_from: 1, period_to: 2 }]);
  });

  it('the platform default', async () => {
    const h = await admin();
    await call('PUT', '/admin/settings/periods', { headers: h, body: { periods: table(5) } });
    const { cid, oh } = await setup();
    await call('PUT', `/courses/${cid}/meetings`, { headers: oh, body: { meetings: [{ weekday: 1, period_from: 1, period_to: 2 }] } });
    await overtaken(
      [`SELECT 1 FROM platform_settings WHERE key = $1 FOR UPDATE`, ['school.periods']],
      [`UPDATE platform_settings SET value_json = $2 WHERE key = $1`, ['school.periods', changed]],
      () => call('PUT', '/admin/settings/periods', { headers: h, body: { periods: inserted } }),
    );
    expect(await stored(cid)).toEqual([{ period_from: 1, period_to: 2 }]);
  });

  it("a course's table, and its classes, when the course's or the inherited table changed", async () => {
    for (const own of [true, false]) {
      const { sid, cid, oh } = await inSchool();
      const change: [string, string[]] = own
        ? [`UPDATE courses SET periods_json = $2 WHERE id = $1`, [cid, changed]]
        : [`UPDATE schools SET periods_json = $2 WHERE id = $1`, [sid, changed]];
      const lock: [string, string[]] = [`SELECT 1 FROM courses WHERE id = $1 FOR UPDATE`, [cid]];
      await overtaken(lock, change, () => call('PUT', `/courses/${cid}/periods`, { headers: oh, body: { periods: inserted } }));
      expect(await stored(cid)).toEqual([{ period_from: 1, period_to: 2 }]);
    }
    for (const own of [true, false]) {
      const { sid, cid, oh } = await inSchool();
      const change: [string, string[]] = own
        ? [`UPDATE courses SET periods_json = $2 WHERE id = $1`, [cid, changed]]
        : [`UPDATE schools SET periods_json = $2 WHERE id = $1`, [sid, changed]];
      const lock: [string, string[]] = [`SELECT 1 FROM courses WHERE id = $1 FOR UPDATE`, [cid]];
      const meetings = [{ weekday: 2, period_from: 0, period_to: 0 }];
      await overtaken(lock, change, () => call('PUT', `/courses/${cid}/meetings`, { headers: oh, body: { meetings } }));
      expect(await stored(cid)).toEqual([{ period_from: 1, period_to: 2 }]);
    }
  });

  it('classes saved while a table waits for the course move with it', async () => {
    const { cid, oh } = await inSchool();
    const other = await transaction();
    await other.run(`SELECT 1 FROM courses WHERE id = $1 FOR UPDATE`, [cid]);
    const sent = call('PUT', `/courses/${cid}/periods`, { headers: oh, body: { periods: inserted } });
    await blocked();
    await other.run(
      `INSERT INTO course_meetings (id, course_id, weekday, period_from, period_to, sort, created_at) VALUES ($1, $2, 5, 0, 3, 1, 0)`,
      [crypto.randomUUID(), cid],
    );
    await other.commit();
    expect((await sent).status).toBe(200);
    expect((await stored(cid)).sort((x, y) => x.period_from - y.period_from)).toEqual([
      { period_from: 1, period_to: 4 },
      { period_from: 2, period_to: 3 },
    ]);
  });
});

describe('period table validation', () => {
  const ok = table(3);
  it.each([
    [{}, 'periods', 'periods.validation.required'],
    [{ periods: [] }, 'periods', 'periods.validation.required'],
    [{ periods: table(POLICY.PERIODS_MAX + 1, 0).map((p, i) => ({ ...p, label: String(i) })) }, 'periods', 'periods.validation.tooMany'],
    [{ periods: [{ ...ok[0], label: ' ' }] }, 'periods.0.label', 'periods.validation.labelRequired'],
    [{ periods: [{ start_time: '08:00', end_time: '09:00' }] }, 'periods.0.label', 'periods.validation.labelRequired'],
    [{ periods: [{ ...ok[0], label: '123456789' }] }, 'periods.0.label', 'periods.validation.labelTooLong'],
    [{ periods: [ok[0], { ...ok[1], label: ok[0]?.label }] }, 'periods.1.label', 'periods.validation.labelDuplicate'],
    [{ periods: [{ ...ok[0], start_time: '8:00' }] }, 'periods.0.start_time', 'periods.validation.timeFormat'],
    [{ periods: [{ ...ok[0], end_time: '24:00' }] }, 'periods.0.end_time', 'periods.validation.timeFormat'],
    [{ periods: [{ label: 'X', start_time: '09:00', end_time: '09:00' }] }, 'periods.0.end_time', 'periods.validation.endBeforeStart'],
    [{ periods: [ok[1], ok[0]] }, 'periods.1', 'periods.validation.overlap'],
    [{ periods: [ok[0], { label: 'Z', start_time: '08:30', end_time: '09:30' }] }, 'periods.1', 'periods.validation.overlap'],
  ])('rejects %j', async (body, field, key) => {
    const res = await call('PUT', '/me/periods', { headers: await bearer(await createUser()), body });
    expect(res.status).toBe(400);
    expect(await errCode(res)).toBe('common.errValidation');
    expect((await fields(res))[field]).toBe(key);
  });

  it('touching periods and an 8-character label are fine', async () => {
    const periods = [
      { label: '12345678', start_time: '08:00', end_time: '09:00' },
      { label: '午休', start_time: '09:00', end_time: '10:00' },
    ];
    expect((await call('PUT', '/me/periods', { headers: await bearer(await createUser()), body: { periods } })).status).toBe(200);
  });
});
