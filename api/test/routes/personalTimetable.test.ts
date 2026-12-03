/** Personal timetable entries (SDD §22.10, migration 0001). */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';

type Entry = {
  id: string;
  title: string;
  weekday: number;
  period_from: number;
  start_time: string;
  from_label: string;
  teacher: string | null;
};

describe('/me/timetable', () => {
  it('starts empty, replaces the list, derives times from the user table, and stays private', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const empty = await (await call('GET', '/me/timetable', { headers: h })).json<{ entries: Entry[]; periods: { periods: unknown[] } }>();
    expect(empty.entries).toEqual([]);
    expect(empty.periods.periods.length).toBeGreaterThan(0);

    const put = await call('PUT', '/me/timetable', {
      headers: h,
      body: {
        entries: [
          { title: '通識：音樂欣賞', weekday: 3, period_from: 4, period_to: 5, location: 'A101', teacher: '林老師' },
          { title: '  社團  ', weekday: 1, period_from: 0, period_to: 0 },
        ],
      },
    });
    expect(put.status).toBe(200);
    const { entries } = await put.json<{ entries: Entry[] }>();
    expect(entries.map((e) => e.title)).toEqual(['社團', '通識：音樂欣賞']);
    expect(entries[1]).toMatchObject({ weekday: 3, period_from: 4, teacher: '林老師' });
    expect(entries[1]?.start_time).toMatch(/^\d{2}:\d{2}$/);

    // Someone else sees only their own (empty) list.
    const other = await bearer(await createUser());
    expect((await (await call('GET', '/me/timetable', { headers: other })).json<{ entries: Entry[] }>()).entries).toEqual([]);

    // Clearing.
    expect(
      (await (await call('PUT', '/me/timetable', { headers: h, body: { entries: [] } })).json<{ entries: Entry[] }>()).entries,
    ).toEqual([]);
  });

  it('rejects overlaps, ranges past the table and missing titles', async () => {
    const h = await bearer(await createUser());
    const bad = async (entries: unknown[]) => call('PUT', '/me/timetable', { headers: h, body: { entries } });
    const overlap = await bad([
      { title: 'a', weekday: 2, period_from: 1, period_to: 3 },
      { title: 'b', weekday: 2, period_from: 3, period_to: 4 },
    ]);
    expect(await errCode(overlap)).toBe('common.errValidation');
    expect((await bad([{ title: 'a', weekday: 2, period_from: 0, period_to: 30 }])).status).toBe(400);
    expect((await bad([{ title: ' ', weekday: 2, period_from: 0, period_to: 0 }])).status).toBe(400);
    expect((await call('GET', '/me/timetable')).status).toBe(401);
  });
});
