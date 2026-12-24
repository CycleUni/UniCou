import { d1 } from '../pg';
/** Course meetings as class-period ranges (SDD §22.10): PUT /courses/{cid}/meetings, meetings on course reads. */
import { describe, expect, it } from 'vitest';
import { BUILTIN_PERIODS, POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

interface Meeting {
  id: string;
  weekday: number;
  period_from: number;
  period_to: number;
  start_time: string;
  end_time: string;
  from_label: string;
  to_label: string;
  location: string | null;
}
interface Timetable {
  periods: { periods: { label: string; start_time: string; end_time: string }[]; source: string };
  meetings: Meeting[];
}

async function setup() {
  const owner = await createUser({ role: 'teacher' });
  const cid = await createCourse(owner);
  const ta = await createUser({ role: 'ta' });
  await addMember(cid, ta, 'ta');
  const student = await createUser();
  await addMember(cid, student, 'student', 1);
  return { cid, owner, ta, student, oh: await bearer(owner), th: await bearer(ta), sh: await bearer(student) };
}

const put = (cid: string, headers: Record<string, string>, meetings: unknown[]) =>
  call('PUT', `/courses/${cid}/meetings`, { body: { meetings }, headers });

async function fields(res: Response): Promise<Record<string, string>> {
  return (await res.json<{ error: { fields: Record<string, string> } }>()).error.fields;
}

const strip = ({ id: _id, ...m }: Meeting) => m;

describe('PUT /courses/{cid}/meetings', () => {
  it('saves at the same time leave the meetings of one of them, never of both', async () => {
    const { cid, oh } = await setup();
    const slots = [0, 1, 2, 3, 4, 5];
    const all = await Promise.all(
      slots.map((p) =>
        p % 2 === 0
          ? put(cid, oh, [{ weekday: 1, period_from: p, period_to: p }])
          : call('PUT', `/courses/${cid}/periods`, {
              headers: oh,
              body: { periods: BUILTIN_PERIODS, meetings: [{ weekday: 2, period_from: p, period_to: p }] },
            }),
      ),
    );
    expect(all.map((r) => r.status)).toEqual(slots.map(() => 200));
    const kept = await d1.prepare(`SELECT id FROM course_meetings WHERE course_id = ?`).bind(cid).all();
    expect(kept.results).toHaveLength(1);
  });

  it('staff replace the set; sorted by weekday then period, with derived times and labels', async () => {
    const { cid, oh, th } = await setup();
    const res = await put(cid, oh, [
      { weekday: 3, period_from: 5, period_to: 6, location: ' E301 ' },
      { weekday: 1, period_from: 2, period_to: 3 },
      { weekday: 1, period_from: 0, period_to: 1, location: '' },
    ]);
    expect(res.status).toBe(200);
    const body = await res.json<Timetable>();
    expect(body.periods).toEqual({ periods: BUILTIN_PERIODS, source: 'default' });
    expect(body.meetings.map(strip)).toEqual([
      { weekday: 1, period_from: 0, period_to: 1, start_time: '08:10', end_time: '10:00', from_label: '1', to_label: '2', location: null },
      { weekday: 1, period_from: 2, period_to: 3, start_time: '10:20', end_time: '12:10', from_label: '3', to_label: '4', location: null },
      {
        weekday: 3,
        period_from: 5,
        period_to: 6,
        start_time: '13:20',
        end_time: '15:10',
        from_label: '6',
        to_label: '7',
        location: 'E301',
      },
    ]);
    expect(body.meetings[0]?.id).toMatch(/^[0-9a-f-]{36}$/);

    // A TA may edit too; a new PUT replaces everything.
    const again = await put(cid, th, [{ weekday: 5, period_from: 13, period_to: 13, location: 'Lab' }]);
    expect(again.status).toBe(200);
    const rows = await d1
      .prepare(`SELECT weekday, period_from, period_to, location FROM course_meetings WHERE course_id = ?`)
      .bind(cid)
      .all();
    expect(rows.results).toEqual([{ weekday: 5, period_from: 13, period_to: 13, location: 'Lab' }]);

    // Empty list clears.
    expect((await (await put(cid, oh, [])).json<Timetable>()).meetings).toEqual([]);
  });

  it('is audited as course.meetings', async () => {
    const { cid, owner, oh } = await setup();
    await put(cid, oh, [{ weekday: 2, period_from: 0, period_to: 0 }]);
    const a = await d1
      .prepare(`SELECT actor_id, details_json FROM audit_events WHERE course_id = ? AND action = 'course.meetings'`)
      .bind(cid)
      .first<{ actor_id: string; details_json: string }>();
    expect(a?.actor_id).toBe(owner.id);
    expect(JSON.parse(a?.details_json ?? '{}')).toEqual({ count: 1 });
  });

  it('students get 403, outsiders 404', async () => {
    const { cid, sh } = await setup();
    const m = [{ weekday: 1, period_from: 0, period_to: 1 }];
    expect((await put(cid, sh, m)).status).toBe(403);
    expect((await put(cid, await bearer(await createUser({ role: 'teacher' })), m)).status).toBe(404);
  });

  it.each([
    [{ weekday: 1, period_from: -1, period_to: 0 }, 'meetings.0.period_from', 'courses.validation.meetingPeriodRange'],
    [{ weekday: 1, period_from: 0, period_to: 1.5 }, 'meetings.0.period_to', 'courses.validation.meetingPeriodRange'],
    [{ weekday: 1, period_from: 0, period_to: POLICY.PERIODS_MAX }, 'meetings.0.period_to', 'courses.validation.meetingPeriodRange'],
    // Beyond the course's effective table (built-in: 14 periods) — checked by the service.
    [{ weekday: 1, period_from: 12, period_to: 14 }, 'meetings.0.period_to', 'courses.validation.meetingPeriodRange'],
    [{ weekday: 1, period_from: 14, period_to: 15 }, 'meetings.0.period_from', 'courses.validation.meetingPeriodRange'],
    [{ weekday: 1, period_from: 3, period_to: 2 }, 'meetings.0.period_to', 'courses.validation.meetingPeriodOrder'],
    [{ weekday: 7, period_from: 0, period_to: 0 }, 'meetings.0.weekday', 'courses.validation.meetingWeekday'],
    [
      { weekday: 1, period_from: 0, period_to: 0, location: 'x'.repeat(51) },
      'meetings.0.location',
      'courses.validation.meetingLocationTooLong',
    ],
  ])('rejects %j', async (m, field, key) => {
    const { cid, oh } = await setup();
    const res = await put(cid, oh, [m]);
    expect(res.status).toBe(400);
    expect(await errCode(res)).toBe('common.errValidation');
    expect((await fields(res))[field]).toBe(key);
  });

  it('the old start_time/end_time shape is rejected', async () => {
    const { cid, oh } = await setup();
    const res = await put(cid, oh, [{ weekday: 1, start_time: '09:00', end_time: '10:00' }]);
    expect(res.status).toBe(400);
    expect((await fields(res))['meetings.0.period_from']).toBe('courses.validation.meetingPeriodRange');
  });

  it('rejects overlapping period ranges on the same weekday; adjacent or other weekdays are fine', async () => {
    const { cid, oh } = await setup();
    const overlap = await put(cid, oh, [
      { weekday: 1, period_from: 0, period_to: 2 },
      { weekday: 1, period_from: 2, period_to: 3 },
    ]);
    expect(overlap.status).toBe(400);
    expect((await fields(overlap))['meetings.1']).toBe('courses.validation.meetingsOverlap');

    const ok = await put(cid, oh, [
      { weekday: 1, period_from: 0, period_to: 1 },
      { weekday: 1, period_from: 2, period_to: 3 },
      { weekday: 2, period_from: 1, period_to: 2 },
    ]);
    expect(ok.status).toBe(200);
  });

  it(`allows at most ${POLICY.COURSE_MEETINGS_MAX} meetings`, async () => {
    const { cid, oh } = await setup();
    const many = Array.from({ length: POLICY.COURSE_MEETINGS_MAX + 1 }, (_, i) => ({
      weekday: i % 7,
      period_from: Math.floor(i / 7) * 2,
      period_to: Math.floor(i / 7) * 2,
    }));
    const res = await put(cid, oh, many);
    expect(res.status).toBe(400);
    expect((await fields(res)).meetings).toBe('courses.validation.meetingsTooMany');
    expect((await put(cid, oh, many.slice(0, POLICY.COURSE_MEETINGS_MAX))).status).toBe(200);
  });
});

describe('meetings on course reads', () => {
  it('GET /courses/{cid} and GET /courses carry periods and meetings for every member role, fresh after a PUT', async () => {
    const { cid, oh, th, sh } = await setup();
    // Warm the KV caches before the change.
    for (const h of [oh, th, sh]) {
      const detail = await (await call('GET', `/courses/${cid}`, { headers: h })).json<Timetable>();
      expect(detail.meetings).toEqual([]);
      expect(detail.periods.source).toBe('default');
      const list = await (await call('GET', '/courses', { headers: h })).json<{ results: ({ id: string } & Timetable)[] }>();
      expect(list.results.find((c) => c.id === cid)?.meetings).toEqual([]);
    }
    await put(cid, oh, [
      { weekday: 4, period_from: 6, period_to: 7, location: 'A101' },
      { weekday: 2, period_from: 1, period_to: 1 },
    ]);
    for (const h of [oh, th, sh]) {
      const detail = await (await call('GET', `/courses/${cid}`, { headers: h })).json<Timetable>();
      expect(detail.meetings.map((m) => [m.weekday, m.period_from, m.start_time, m.end_time, m.location])).toEqual([
        [2, 1, '09:10', '10:00', null],
        [4, 6, '14:20', '16:20', 'A101'],
      ]);
      const list = await (await call('GET', '/courses', { headers: h })).json<{ results: ({ id: string } & Timetable)[] }>();
      const row = list.results.find((c) => c.id === cid);
      expect(row?.meetings).toEqual(detail.meetings);
      expect(row?.periods).toEqual(detail.periods);
    }
  });

  it('PATCH and POST /courses responses carry periods and meetings too', async () => {
    const { cid, oh } = await setup();
    await put(cid, oh, [{ weekday: 1, period_from: 0, period_to: 0 }]);
    const patched = await (await call('PATCH', `/courses/${cid}`, { body: { rev: 0, title: 'New' }, headers: oh })).json<Timetable>();
    expect(patched.meetings).toHaveLength(1);
    expect(patched.periods.source).toBe('default');
    const created = await (await call('POST', '/courses', { body: { title: 'Fresh' }, headers: oh })).json<Timetable>();
    expect(created.meetings).toEqual([]);
    expect(created.periods.periods).toHaveLength(BUILTIN_PERIODS.length);
  });
});
