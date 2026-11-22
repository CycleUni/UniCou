/** Course meeting times for the timetable (SDD §22.10): PUT /courses/{cid}/meetings, meetings on course reads. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

interface Meeting {
  id: string;
  weekday: number;
  start_time: string;
  end_time: string;
  location: string | null;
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

describe('PUT /courses/{cid}/meetings', () => {
  it('staff replace the set; the result is sorted by weekday then start time', async () => {
    const { cid, oh, th } = await setup();
    const res = await put(cid, oh, [
      { weekday: 3, start_time: '13:10', end_time: '15:00', location: ' E301 ' },
      { weekday: 1, start_time: '10:10', end_time: '12:00' },
      { weekday: 1, start_time: '08:10', end_time: '10:00', location: '' },
    ]);
    expect(res.status).toBe(200);
    const body = await res.json<{ meetings: Meeting[] }>();
    expect(body.meetings.map(({ id: _id, ...m }) => m)).toEqual([
      { weekday: 1, start_time: '08:10', end_time: '10:00', location: null },
      { weekday: 1, start_time: '10:10', end_time: '12:00', location: null },
      { weekday: 3, start_time: '13:10', end_time: '15:00', location: 'E301' },
    ]);
    expect(body.meetings[0]?.id).toMatch(/^[0-9a-f-]{36}$/);

    // A TA may edit too; a new PUT replaces everything.
    const again = await put(cid, th, [{ weekday: 5, start_time: '09:00', end_time: '10:00', location: 'Lab' }]);
    expect(again.status).toBe(200);
    const rows = await env.DB.prepare(`SELECT weekday, location FROM course_meetings WHERE course_id = ?`).bind(cid).all();
    expect(rows.results).toEqual([{ weekday: 5, location: 'Lab' }]);

    // Empty list clears.
    expect(await (await put(cid, oh, [])).json()).toEqual({ meetings: [] });
  });

  it('is audited as course.meetings', async () => {
    const { cid, owner, oh } = await setup();
    await put(cid, oh, [{ weekday: 2, start_time: '09:00', end_time: '10:00' }]);
    const a = await env.DB.prepare(`SELECT actor_id, details_json FROM audit_events WHERE course_id = ? AND action = 'course.meetings'`)
      .bind(cid)
      .first<{ actor_id: string; details_json: string }>();
    expect(a?.actor_id).toBe(owner.id);
    expect(JSON.parse(a?.details_json ?? '{}')).toEqual({ count: 1 });
  });

  it('students get 403, outsiders 404', async () => {
    const { cid, sh } = await setup();
    const m = [{ weekday: 1, start_time: '09:00', end_time: '10:00' }];
    expect((await put(cid, sh, m)).status).toBe(403);
    expect((await put(cid, await bearer(await createUser({ role: 'teacher' })), m)).status).toBe(404);
  });

  it.each([
    [{ weekday: 1, start_time: '9:00', end_time: '10:00' }, 'meetings.0.start_time', 'courses.validation.meetingTimeFormat'],
    [{ weekday: 1, start_time: '09:00', end_time: '24:00' }, 'meetings.0.end_time', 'courses.validation.meetingTimeFormat'],
    [{ weekday: 1, start_time: '10:00', end_time: '10:00' }, 'meetings.0.end_time', 'courses.validation.meetingEndBeforeStart'],
    [{ weekday: 1, start_time: '11:00', end_time: '10:00' }, 'meetings.0.end_time', 'courses.validation.meetingEndBeforeStart'],
    [{ weekday: 7, start_time: '09:00', end_time: '10:00' }, 'meetings.0.weekday', 'courses.validation.meetingWeekday'],
    [
      { weekday: 1, start_time: '09:00', end_time: '10:00', location: 'x'.repeat(51) },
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

  it('rejects overlaps on the same weekday; touching or other weekdays are fine', async () => {
    const { cid, oh } = await setup();
    const overlap = await put(cid, oh, [
      { weekday: 1, start_time: '09:00', end_time: '11:00' },
      { weekday: 1, start_time: '10:30', end_time: '12:00' },
    ]);
    expect(overlap.status).toBe(400);
    expect((await fields(overlap))['meetings.1']).toBe('courses.validation.meetingsOverlap');

    const ok = await put(cid, oh, [
      { weekday: 1, start_time: '09:00', end_time: '11:00' },
      { weekday: 1, start_time: '11:00', end_time: '12:00' },
      { weekday: 2, start_time: '09:30', end_time: '10:30' },
    ]);
    expect(ok.status).toBe(200);
  });

  it(`allows at most ${POLICY.COURSE_MEETINGS_MAX} meetings`, async () => {
    const { cid, oh } = await setup();
    const many = Array.from({ length: POLICY.COURSE_MEETINGS_MAX + 1 }, (_, i) => ({
      weekday: i % 7,
      start_time: `${String(8 + Math.floor(i / 7) * 2).padStart(2, '0')}:00`,
      end_time: `${String(9 + Math.floor(i / 7) * 2).padStart(2, '0')}:00`,
    }));
    const res = await put(cid, oh, many);
    expect(res.status).toBe(400);
    expect((await fields(res)).meetings).toBe('courses.validation.meetingsTooMany');
    expect((await put(cid, oh, many.slice(0, POLICY.COURSE_MEETINGS_MAX))).status).toBe(200);
  });
});

describe('meetings on course reads', () => {
  it('GET /courses/{cid} and GET /courses carry the meetings for every member role, fresh after a PUT', async () => {
    const { cid, oh, th, sh } = await setup();
    // Warm the KV caches before the change.
    for (const h of [oh, th, sh]) {
      expect((await (await call('GET', `/courses/${cid}`, { headers: h })).json<{ meetings: Meeting[] }>()).meetings).toEqual([]);
      const list = await (await call('GET', '/courses', { headers: h })).json<{ results: { id: string; meetings: Meeting[] }[] }>();
      expect(list.results.find((c) => c.id === cid)?.meetings).toEqual([]);
    }
    await put(cid, oh, [
      { weekday: 4, start_time: '14:00', end_time: '16:00', location: 'A101' },
      { weekday: 2, start_time: '09:00', end_time: '10:00' },
    ]);
    for (const h of [oh, th, sh]) {
      const detail = await (await call('GET', `/courses/${cid}`, { headers: h })).json<{ meetings: Meeting[] }>();
      expect(detail.meetings.map((m) => [m.weekday, m.start_time, m.location])).toEqual([
        [2, '09:00', null],
        [4, '14:00', 'A101'],
      ]);
      const list = await (await call('GET', '/courses', { headers: h })).json<{ results: { id: string; meetings: Meeting[] }[] }>();
      expect(list.results.find((c) => c.id === cid)?.meetings).toEqual(detail.meetings);
    }
  });

  it('PATCH and POST /courses responses carry meetings too', async () => {
    const { cid, oh } = await setup();
    await put(cid, oh, [{ weekday: 1, start_time: '09:00', end_time: '10:00' }]);
    const patched = await (
      await call('PATCH', `/courses/${cid}`, { body: { rev: 0, title: 'New' }, headers: oh })
    ).json<{
      meetings: Meeting[];
    }>();
    expect(patched.meetings).toHaveLength(1);
    const created = await (await call('POST', '/courses', { body: { title: 'Fresh' }, headers: oh })).json<{ meetings: Meeting[] }>();
    expect(created.meetings).toEqual([]);
  });
});
