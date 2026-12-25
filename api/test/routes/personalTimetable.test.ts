/** Personal timetable entries (SDD §22.10, migration 0001). */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { d1 } from '../pg';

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

  it('adds one class and leaves the others: no overlap, no gaps past the table, no more than the limit', async () => {
    const h = await bearer(await createUser());
    const add = (body: Record<string, unknown>) => call('POST', '/me/timetable/entries', { headers: h, body });
    const list = async () => (await (await call('GET', '/me/timetable', { headers: h })).json<{ entries: Entry[] }>()).entries;
    const fields = async (res: Response) => (await res.json<{ error: { fields: Record<string, string> } }>()).error.fields;

    const first = await add({ title: ' Piano ', weekday: 1, period_from: 1, period_to: 2, location: 'B2' });
    expect(first.status).toBe(201);
    const made = await first.json<Entry>();
    expect(made).toMatchObject({ title: 'Piano', weekday: 1, period_from: 1, location: 'B2', teacher: null });
    expect((await add({ title: 'Choir', weekday: 1, period_from: 3, period_to: 3 })).status).toBe(201);
    expect((await list())[0]).toEqual(made);

    const overlap = await add({ title: 'x', weekday: 1, period_from: 2, period_to: 4 });
    expect(overlap.status).toBe(400);
    expect(await fields(overlap)).toEqual({ period_from: 'courses.validation.meetingsOverlap' });
    expect(await fields(await add({ title: 'x', weekday: 2, period_from: 0, period_to: 19 }))).toEqual({
      period_to: 'timetable.validation.periodRange',
    });
    expect((await call('POST', '/me/timetable/entries', { body: {} })).status).toBe(401);
    expect((await list()).map((e) => e.title)).toEqual(['Piano', 'Choir']);

    // Two at the same moment for the same hour: one of them.
    const same = { title: 'Same', weekday: 4, period_from: 0, period_to: 1 };
    expect((await Promise.all([add(same), add(same)])).map((r) => r.status).sort()).toEqual([201, 400]);

    const full = Array.from({ length: 40 }, (_, i) => ({
      title: `c${i}`,
      weekday: i % 7,
      period_from: Math.floor(i / 7),
      period_to: Math.floor(i / 7),
    }));
    expect((await call('PUT', '/me/timetable', { headers: h, body: { entries: full } })).status).toBe(200);
    expect(await fields(await add({ title: 'x', weekday: 6, period_from: 9, period_to: 9 }))).toEqual({
      entries: 'timetable.validation.tooMany',
    });
  });

  it('an edit and a deletion can be put back, by their owner, within the limits of adding', async () => {
    const h = await bearer(await createUser());
    const other = await bearer(await createUser());
    type Version = Entry & { entry_id: string; action: string; removed_at: number; restorable_until: number };
    const at = (method: string, path: string, body?: unknown, headers = h) =>
      call(method, `/me/timetable${path}`, { headers, ...(body === undefined ? {} : { body }) });
    const list = async () => (await (await at('GET', '')).json<{ entries: Entry[] }>()).entries;
    const history = async (headers = h) =>
      (await (await at('GET', '/history', undefined, headers)).json<{ versions: Version[] }>()).versions;
    const piano = { title: 'Piano', weekday: 1, period_from: 1, period_to: 2, location: 'B2', teacher: null };
    const { id } = await (await at('POST', '/entries', piano)).json<Entry>();

    // Nothing changed: no version. Moving within its own periods is no overlap.
    expect((await at('PUT', `/entries/${id}`, piano)).status).toBe(200);
    expect(await history()).toEqual([]);
    const moved = { ...piano, title: 'Piano II', period_from: 2, period_to: 3 };
    expect(await (await at('PUT', `/entries/${id}`, moved)).json()).toMatchObject({ id, title: 'Piano II', period_from: 2 });
    const [v1] = await history();
    expect(v1).toMatchObject({ entry_id: id, action: 'edit', title: 'Piano', period_from: 1, location: 'B2' });
    expect((v1?.restorable_until ?? 0) - (v1?.removed_at ?? 0)).toBe(30 * 86_400_000);

    // Nobody else's business.
    expect((await at('PUT', `/entries/${id}`, moved, other)).status).toBe(404);
    expect((await at('DELETE', `/entries/${id}`, undefined, other)).status).toBe(404);
    expect((await at('POST', `/history/${v1?.id}/restore`, undefined, other)).status).toBe(404);
    expect(await history(other)).toEqual([]);

    // Back to the first version; the second one can be put back in turn. A version is used once.
    expect(await (await at('POST', `/history/${v1?.id}/restore`)).json()).toMatchObject({ id, title: 'Piano' });
    expect((await at('POST', `/history/${v1?.id}/restore`)).status).toBe(404);
    expect((await history()).map((v) => v.title)).toEqual(['Piano II']);

    expect((await at('DELETE', `/entries/${id}`)).status).toBe(204);
    expect((await at('DELETE', `/entries/${id}`)).status).toBe(404);
    expect(await list()).toEqual([]);
    const gone = (await history()).find((v) => v.action === 'delete');

    // Its place is taken meanwhile: refused, and still there to put back afterwards.
    const { id: choir } = await (await at('POST', '/entries', { ...piano, title: 'Choir' })).json<Entry>();
    const taken = await at('POST', `/history/${gone?.id}/restore`);
    expect(taken.status).toBe(400);
    expect((await taken.json<{ error: { fields: unknown } }>()).error.fields).toEqual({
      period_from: 'courses.validation.meetingsOverlap',
    });
    expect((await at('PUT', `/entries/${choir}`, { ...piano, weekday: 2 })).status).toBe(200);
    expect((await at('POST', `/history/${gone?.id}/restore`)).status).toBe(200);
    expect((await list()).map((e) => [e.id, e.title])).toEqual([
      [id, 'Piano'],
      [choir, 'Piano'],
    ]);

    // The whole list from an older app: what comes back unchanged keeps its id, what is missing can be put back.
    expect((await at('PUT', '', { entries: [piano] })).status).toBe(200);
    expect((await list()).map((e) => e.id)).toEqual([id]);
    expect((await history())[0]).toMatchObject({ entry_id: choir, action: 'delete', weekday: 2 });

    // Too old: gone, whether or not the clean-up has been by.
    await d1.prepare("UPDATE personal_timetable_history SET removed_at = now() - interval '31 days' WHERE entry_id = ?").bind(choir).run();
    const rest = await history();
    expect(rest.some((v) => v.entry_id === choir)).toBe(false);
  });
});
