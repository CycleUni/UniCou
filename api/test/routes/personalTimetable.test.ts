/** Personal timetable entries (SDD §22.10, migration 0001). */
import { describe, expect, it } from 'vitest';
import { addPersonalEntries, call } from '../helpers/app';
import { POLICY } from '../../src/lib/policy';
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
  it('starts empty, derives times from the user table, and stays private', async () => {
    const u = await createUser();
    const h = await bearer(u);
    const empty = await (await call('GET', '/me/timetable', { headers: h })).json<{ entries: Entry[]; periods: { periods: unknown[] } }>();
    expect(empty.entries).toEqual([]);
    expect(empty.periods.periods.length).toBeGreaterThan(0);

    await addPersonalEntries(h, [
      { title: '通識：音樂欣賞', weekday: 3, period_from: 4, period_to: 5, location: 'A101', teacher: '林老師' },
      { title: '  社團  ', weekday: 1, period_from: 0, period_to: 0 },
    ]);
    const { entries } = await (await call('GET', '/me/timetable', { headers: h })).json<{ entries: Entry[] }>();
    expect(entries.map((e) => e.title)).toEqual(['社團', '通識：音樂欣賞']);
    expect(entries[1]).toMatchObject({ weekday: 3, period_from: 4, teacher: '林老師' });
    expect(entries[1]?.start_time).toMatch(/^\d{2}:\d{2}$/);

    // Someone else sees only their own (empty) list.
    const other = await bearer(await createUser());
    expect((await (await call('GET', '/me/timetable', { headers: other })).json<{ entries: Entry[] }>()).entries).toEqual([]);
  });

  it('rejects missing titles and periods past the limit, and needs a sign-in', async () => {
    const h = await bearer(await createUser());
    const bad = (body: unknown) => call('POST', '/me/timetable/entries', { headers: h, body });
    expect((await bad({ title: 'a', weekday: 2, period_from: 0, period_to: 30 })).status).toBe(400);
    expect((await bad({ title: ' ', weekday: 2, period_from: 0, period_to: 0 })).status).toBe(400);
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

    const left = POLICY.PERSONAL_ENTRIES_MAX - (await list()).length;
    const day = (i: number) => [0, 2, 3, 5, 6][i % 5];
    for (let i = 0; i < left; i++) {
      const period = Math.floor(i / 5);
      expect((await add({ title: `c${i}`, weekday: day(i), period_from: period, period_to: period })).status).toBe(201);
    }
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

    expect((await at('DELETE', `/entries/${choir}`)).status).toBe(204);
    expect((await history())[0]).toMatchObject({ entry_id: choir, action: 'delete', weekday: 2 });

    // Too old: gone, whether or not the clean-up has been by.
    await d1.prepare("UPDATE personal_timetable_history SET removed_at = now() - interval '31 days' WHERE entry_id = ?").bind(choir).run();
    const rest = await history();
    expect(rest.some((v) => v.entry_id === choir)).toBe(false);
  });
});

describe('GET /me/timetable has_history', () => {
  const piano = { title: 'Piano', weekday: 1, period_from: 1, period_to: 2, location: 'B2', teacher: null };
  const hasHistory = async (headers: Record<string, string>, query = '') =>
    (await (await call('GET', `/me/timetable${query}`, { headers })).json<{ has_history: boolean }>()).has_history;
  const added = async (headers: Record<string, string>) =>
    (await (await call('POST', '/me/timetable/entries', { headers, body: piano })).json<Entry>()).id;

  it('is false until something was edited, and only for the one who edited', async () => {
    const h = await bearer(await createUser());
    const other = await bearer(await createUser());
    expect(await hasHistory(h)).toBe(false);
    const id = await added(h);
    expect(await hasHistory(h)).toBe(false);
    await call('PUT', `/me/timetable/entries/${id}`, { headers: h, body: piano });
    expect(await hasHistory(h)).toBe(false);
    await call('PUT', `/me/timetable/entries/${id}`, { headers: h, body: { ...piano, title: 'Piano II' } });
    expect(await hasHistory(h)).toBe(true);
    expect(await hasHistory(h, '?friends=1')).toBe(true);
    expect(await hasHistory(other)).toBe(false);
  });

  it('is true after a deletion, and false again once that is put back or too old', async () => {
    const h = await bearer(await createUser());
    const remove = async (id: string) => call('DELETE', `/me/timetable/entries/${id}`, { headers: h });
    await remove(await added(h));
    expect(await hasHistory(h)).toBe(true);
    const { versions } = await (await call('GET', '/me/timetable/history', { headers: h })).json<{ versions: { id: string }[] }>();
    const back = await (await call('POST', `/me/timetable/history/${versions[0]?.id}/restore`, { headers: h })).json<Entry>();
    expect(await hasHistory(h)).toBe(false);

    await remove(back.id);
    await d1
      .prepare("UPDATE personal_timetable_history SET removed_at = now() - interval '31 days' WHERE entry_id = ?")
      .bind(back.id)
      .run();
    expect(await hasHistory(h)).toBe(false);
  });
});
