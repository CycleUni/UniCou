/** Mark the rest on time and take it back (POST /attendance/{atid}/records:bulk, :bulk-undo), and what every write to a closed sheet keeps true. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { consistencyCheck } from '../../src/jobs/consistency';
import { POLICY } from '../../src/lib/policy';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import {
  checkIn,
  clock,
  closeAndSettle,
  connect,
  d1Records,
  d1Sheet,
  hello,
  type LiveCourse,
  liveCourse,
  openSheet,
  unitPhase,
} from '../helpers/live';
import { d1, withClient } from '../pg';

type Marked = { user_id: string; rev: number };
const id = (lc: LiveCourse, i: number) => lc.students[i]?.id ?? '';
const mark = (lc: LiveCourse, sheet: string, headers = lc.staffHeaders) =>
  call('POST', `/attendance/${sheet}/records:bulk`, { body: { status: 'on_time' }, headers });
const undo = (lc: LiveCourse, sheet: string, records: Marked[], headers = lc.staffHeaders) =>
  call('POST', `/attendance/${sheet}/records:bulk-undo`, { body: { records }, headers });
const patch = (lc: LiveCourse, sheet: string, user: string, body: Record<string, unknown>) =>
  call('PATCH', `/attendance/${sheet}/records/${user}`, { body, headers: lc.staffHeaders });
const markedOf = async (res: Response) => (await res.json<{ changed: Marked[] }>()).changed;
const statsRev = async (lc: LiveCourse) => d1.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(lc.cid).first<number>('stats_rev');
const audits = async (lc: LiveCourse, sheet: string) =>
  (
    await d1
      .prepare(
        `SELECT actor_id, action, details_json FROM audit_events WHERE course_id = ? AND target_type = 'attendance' AND target_id = ?
           AND action = 'attendance.override' ORDER BY created_at, id`,
      )
      .bind(lc.cid, sheet)
      .all<{ actor_id: string; action: string; details_json: string }>()
  ).results.map((r) => ({ ...r, details_json: JSON.parse(r.details_json) as unknown }));
const record = (sheet: string, user: string) =>
  d1
    .prepare(
      `SELECT status, source, rev, leave_type, checked_in_at, updated_by FROM attendance_records WHERE attendance_id = ? AND user_id = ?`,
    )
    .bind(sheet, user)
    .first();
/** record_count is the rows with rev >= 1, and the daily check has nothing to say. */
async function countIsTrue(sheet: string, expected: number): Promise<void> {
  expect((await d1Records(sheet)).filter((r) => r.rev >= 1)).toHaveLength(expected);
  expect((await d1Sheet(sheet))?.record_count).toBe(expected);
  expect((await consistencyCheck(env)).mismatches).not.toContain(sheet);
}

describe('mark the rest on time', () => {
  it('changes only untouched absences of active students: no check-in, leave, staff edit or removed student', async () => {
    const lc = await liveCourse(7);
    const [self = lc.teacher] = lc.students;
    const s = await openSheet(lc);
    await checkIn(lc, self, s.id);
    await patch(lc, s.id, id(lc, 1), { rev: 0, status: 'leave', leave_type: '公假' });
    await patch(lc, s.id, id(lc, 2), { rev: 0, status: 'late' });
    await patch(lc, s.id, id(lc, 3), { rev: 0, status: 'absent' }); // somebody looked and said absent
    await closeAndSettle(lc, s.id);
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(lc.cid, id(lc, 4))
      .run();
    await d1.prepare(`UPDATE course_members SET auditing = 1 WHERE course_id = ? AND user_id = ?`).bind(lc.cid, id(lc, 5)).run();
    const before = await Promise.all([0, 1, 2, 3, 4].map((i) => record(s.id, id(lc, i))));

    // The list says who is no longer in the class, so what it offers to mark is exactly what is marked.
    const listed = await (
      await call('GET', `/attendance/${s.id}/records?limit=100`, { headers: lc.staffHeaders })
    ).json<{
      results: { user_id: string; status: string; source: string; in_class: boolean }[];
    }>();
    // Exactly true or false: the app refuses a 0 or a 1.
    expect(new Map(listed.results.map((r) => [r.user_id, r.in_class]))).toEqual(new Map(lc.students.map((u, i) => [u.id, i !== 4])));
    const offered = listed.results.filter((r) => r.in_class && r.source === 'system' && r.status === 'absent').map((r) => r.user_id);

    const rev = (await statsRev(lc)) ?? 0;
    const res = await mark(lc, s.id);
    expect(res.status).toBe(200);
    const changed = await markedOf(res);
    expect(changed.map((r) => r.user_id).sort()).toEqual(offered.sort());
    // An auditing student is in the room, so is marked too.
    expect([...changed].sort((a, b) => a.user_id.localeCompare(b.user_id))).toEqual(
      [id(lc, 5), id(lc, 6)].sort((a, b) => a.localeCompare(b)).map((user_id) => ({ user_id, rev: 1 })),
    );
    expect(await Promise.all([0, 1, 2, 3, 4].map((i) => record(s.id, id(lc, i))))).toEqual(before);
    // A quick sheet: nobody checked in, so there is no time to show.
    expect(await record(s.id, id(lc, 6))).toEqual({
      status: 'on_time',
      source: 'staff',
      rev: 1,
      leave_type: null,
      checked_in_at: null,
      updated_by: lc.teacher.id,
    });
    expect(await statsRev(lc)).toBe(rev + 1);
    expect(await audits(lc, s.id)).toEqual([
      { actor_id: lc.teacher.id, action: 'attendance.override', details_json: { op: 'bulk', status: 'on_time', count: 2 } },
    ]);
    await countIsTrue(s.id, 6);

    // Again: nothing is left to change, so nothing is written.
    expect(await markedOf(await mark(lc, s.id))).toEqual([]);
    expect(await statsRev(lc)).toBe(rev + 1);
    expect(await audits(lc, s.id)).toHaveLength(1);
  });

  it('manual sheets keep the time of marking', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc, { mode: 'manual' });
    await mark(lc, s.id);
    expect(await record(s.id, id(lc, 0))).toMatchObject({ status: 'on_time', checked_in_at: clock() });
    await countIsTrue(s.id, 1);
  });

  it('undo takes back what is still as it was marked, and leaves a row somebody edited afterwards', async () => {
    const lc = await liveCourse(4);
    const s = await openSheet(lc, { mode: 'manual' });
    const changed = await markedOf(await mark(lc, s.id));
    expect(changed).toHaveLength(4);
    expect((await patch(lc, s.id, id(lc, 0), { rev: 1, status: 'late' })).status).toBe(200);
    // Confirmed on time by hand: still on_time, but no longer the row that was marked.
    expect((await patch(lc, s.id, id(lc, 1), { rev: 1, status: 'on_time' })).status).toBe(200);
    const rev = (await statsRev(lc)) ?? 0;

    expect(await (await undo(lc, s.id, changed)).json()).toEqual({ reverted: 2 });
    expect(await record(s.id, id(lc, 0))).toMatchObject({ status: 'late', source: 'staff', rev: 2 });
    expect(await record(s.id, id(lc, 1))).toMatchObject({ status: 'on_time', source: 'staff', rev: 2 });
    for (const i of [2, 3])
      expect(await record(s.id, id(lc, i))).toMatchObject({ status: 'absent', source: 'system', rev: 2, checked_in_at: null });
    expect(await statsRev(lc)).toBe(rev + 1);
    expect((await audits(lc, s.id)).map((a) => a.details_json)).toEqual([
      { op: 'bulk', status: 'on_time', count: 4 },
      { op: 'bulk_undo', count: 2 },
    ]);
    await countIsTrue(s.id, 4);

    expect(await (await undo(lc, s.id, changed)).json()).toEqual({ reverted: 0 });
    expect(await statsRev(lc)).toBe(rev + 1);
    expect(await audits(lc, s.id)).toHaveLength(2);

    // Taken back is untouched again: it can be marked once more.
    const again = await markedOf(await mark(lc, s.id));
    expect(again.map((r) => r.rev)).toEqual([3, 3]);
    await countIsTrue(s.id, 4);
  });

  it('undo does not reach a check-in, a leave, or another sheet', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await patch(lc, s.id, id(lc, 1), { rev: 0, status: 'leave' });
    await closeAndSettle(lc, s.id);
    const other = await openSheet(lc, { mode: 'manual' });
    const marked = await markedOf(await mark(lc, other.id));
    expect(await (await undo(lc, s.id, marked)).json()).toEqual({ reverted: 0 });
    expect(await record(s.id, id(lc, 0))).toMatchObject({ status: 'on_time', source: 'self', rev: 1 });
    expect(await record(s.id, id(lc, 1))).toMatchObject({ status: 'leave', rev: 1 });
    expect((await record(other.id, id(lc, 0)))?.status).toBe('on_time');
  });

  it('undo leaves a check-in that staff put on time, whatever version is sent', async () => {
    const lc = await liveCourse(1);
    const [self = lc.teacher] = lc.students;
    const s = await openSheet(lc);
    await checkIn(lc, self, s.id);
    await patch(lc, s.id, self.id, { rev: 1, status: 'on_time' });
    await closeAndSettle(lc, s.id);
    const before = await record(s.id, self.id);
    expect(before).toMatchObject({ status: 'on_time', source: 'staff', rev: 2, checked_in_at: expect.any(Number) as number });
    expect(await (await undo(lc, s.id, [{ user_id: self.id, rev: 2 }])).json()).toEqual({ reverted: 0 });
    expect(await record(s.id, self.id)).toEqual(before);
  });

  it('an edit that commits while the bulk mark waits for the row is not overwritten', async () => {
    const lc = await liveCourse(3);
    const s = await openSheet(lc, { mode: 'manual' });
    let marking: Promise<Response> | undefined;
    await withClient((sql) =>
      sql.begin(async (tx) => {
        await tx.unsafe(
          `UPDATE attendance_records SET status = 'leave', source = 'staff', rev = rev + 1 WHERE attendance_id = '${s.id}' AND user_id = '${id(lc, 1)}'`,
        );
        marking = mark(lc, s.id);
        // Until it waits for this transaction.
        for (let i = 0, waiting = 0; i < 100 && waiting === 0; i++) {
          await new Promise((r) => setTimeout(r, 20));
          waiting = await withClient(async (c) => {
            const [row] = await c.unsafe<{ n: number }[]>(
              `SELECT COUNT(*) AS n FROM pg_stat_activity WHERE wait_event_type = 'Lock' AND query LIKE '%attendance_records%' AND datname = current_database()`,
            );
            return row?.n ?? 0;
          });
          if (i === 99) throw new Error('the bulk mark never waited');
        }
      }),
    );
    const changed = await markedOf((await marking) as Response);
    expect(changed.map((r) => r.user_id).sort()).toEqual([id(lc, 0), id(lc, 2)].sort());
    expect(await record(s.id, id(lc, 1))).toMatchObject({ status: 'leave', rev: 1 });
  });

  it('single edits, bulk marks and undos at once: every edit that was accepted stands, and the count is right', async () => {
    const lc = await liveCourse(8);
    const s = await openSheet(lc, { mode: 'manual' });
    const [edits, bulk] = await Promise.all([
      Promise.all(lc.students.map((u) => patch(lc, s.id, u.id, { rev: 0, status: 'late' }))),
      Promise.all([mark(lc, s.id), mark(lc, s.id)]),
    ]);
    expect(bulk.map((r) => r.status)).toEqual([200, 200]);
    const marked = (await Promise.all(bulk.map(markedOf))).flat().map((r) => r.user_id);
    expect(new Set(marked).size).toBe(marked.length);
    for (const [i, res] of edits.entries()) {
      const user = id(lc, i);
      expect(res.status, user).toBe(marked.includes(user) ? 409 : 200);
      expect((await record(s.id, user))?.status).toBe(marked.includes(user) ? 'on_time' : 'late');
    }
    await countIsTrue(s.id, 8);
  });

  it('is refused unless the sheet is closed', async () => {
    const lc = await liveCourse(1);
    const both = async (sheet: string) => [
      await errCode(await mark(lc, sheet)),
      await errCode(await undo(lc, sheet, [{ user_id: id(lc, 0), rev: 1 }])),
    ];
    const scheduled = await openSheet(lc, { open: false });
    expect(await both(scheduled.id)).toEqual(['attendance.errNotStarted', 'attendance.errNotStarted']);
    const s = await openSheet(lc);
    expect(await both(s.id)).toEqual(['attendance.errSettling', 'attendance.errSettling']);
    await call('POST', `/attendance/${s.id}/close`, { headers: lc.staffHeaders });
    expect(await unitPhase(lc.stub, s.id)).not.toBe('open');
    expect(await both(s.id)).toEqual(['attendance.errSettling', 'attendance.errSettling']);
    expect(await d1Records(s.id)).toMatchObject([{ status: 'absent', rev: 0 }]);
  });

  it('takes on_time only, and at most a full class to take back; students may do neither', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc, { mode: 'manual' });
    const bulk = (body: unknown) => call('POST', `/attendance/${s.id}/records:bulk`, { body, headers: lc.staffHeaders });
    expect((await bulk({ status: 'late' })).status).toBe(400);
    expect((await bulk({})).status).toBe(400);
    const many = (n: number) => Array.from({ length: n }, () => ({ user_id: crypto.randomUUID(), rev: 1 }));
    expect((await undo(lc, s.id, many(POLICY.ROSTER_MAX + 1))).status).toBe(400);
    expect((await undo(lc, s.id, [])).status).toBe(400);
    expect(await (await undo(lc, s.id, many(POLICY.ROSTER_MAX))).json()).toEqual({ reverted: 0 });
    const sh = await bearer(lc.students[0] ?? lc.teacher);
    expect((await mark(lc, s.id, sh)).status).toBe(403);
    expect((await undo(lc, s.id, many(1), sh)).status).toBe(403);
  });

  it('one hint each for the sheet and the statistics; none when nothing changed', async () => {
    const lc = await liveCourse(3);
    const s = await openSheet(lc, { mode: 'manual' });
    const staff = (await connect(lc, lc.teacher)).socket;
    await hello(staff);
    // Hints of one scope inside this window are sent as one, so wait it out each time.
    const window = () => new Promise((r) => setTimeout(r, POLICY.LIVE_CHANGED_COALESCE_MS + 500));
    await window();
    const scopes = () => (staff?.messages ?? []).filter((m) => m.type === 'course.changed').map((m) => m.data.scope);
    const before = scopes().length;
    await mark(lc, s.id);
    await window();
    expect(scopes().slice(before).sort()).toEqual(['attendance', 'stats']);
    await mark(lc, s.id);
    await window();
    expect(scopes()).toHaveLength(before + 2);
  });
});

describe('correcting one record', () => {
  it('a correction on a closed sheet tells staff about the sheet and about the statistics', async () => {
    const lc = await liveCourse(1);
    const s = await openSheet(lc, { mode: 'manual' });
    const staff = (await connect(lc, lc.teacher)).socket;
    await hello(staff);
    // The hints of making the sheet are merged inside this window: wait it out.
    const window = () => new Promise((r) => setTimeout(r, POLICY.LIVE_CHANGED_COALESCE_MS + 500));
    await window();
    const hints = () => (staff?.messages ?? []).filter((m) => m.type === 'course.changed').map((m) => m.data);
    const before = hints().length;
    expect((await patch(lc, s.id, id(lc, 0), { rev: 0, status: 'late' })).status).toBe(200);
    await window();
    const heard = hints().slice(before);
    expect(heard.map((h) => h.scope).sort()).toEqual(['attendance', 'stats']);
    expect(heard.find((h) => h.scope === 'attendance')?.id).toBe(s.id);
  });

  it('keeps record_count true on closed and manual sheets, also for several edits at once', async () => {
    const lc = await liveCourse(6);
    const s = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, s.id);
    await closeAndSettle(lc, s.id);
    await countIsTrue(s.id, 1);
    await patch(lc, s.id, id(lc, 0), { rev: 1, status: 'late' }); // had a record already
    await countIsTrue(s.id, 1);
    const all = await Promise.all([1, 2, 3, 4, 5].map((i) => patch(lc, s.id, id(lc, i), { rev: 0, status: 'late' })));
    expect(all.map((r) => r.status)).toEqual([200, 200, 200, 200, 200]);
    await countIsTrue(s.id, 6);
    const manual = await openSheet(lc, { mode: 'manual' });
    await patch(lc, manual.id, id(lc, 0), { rev: 0, status: 'on_time' });
    expect((await patch(lc, manual.id, id(lc, 0), { rev: 0, status: 'late' })).status).toBe(409);
    await countIsTrue(manual.id, 1);
  });

  it('a closed quick sheet gets no made-up check-in time and keeps a real one; a manual sheet has the time of marking', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc);
    const at = (await (await checkIn(lc, lc.students[0] ?? lc.teacher, s.id)).json<{ checked_in_at: number }>()).checked_in_at;
    await closeAndSettle(lc, s.id);
    const checkedInAt = async (sheet: string, i: number, body: Record<string, unknown>) =>
      (await (await patch(lc, sheet, id(lc, i), body)).json<{ checked_in_at: number | null }>()).checked_in_at;
    expect(await checkedInAt(s.id, 0, { rev: 1, status: 'late' })).toBe(at);
    expect(await checkedInAt(s.id, 1, { rev: 0, status: 'on_time' })).toBeNull();
    const manual = await openSheet(lc, { mode: 'manual' });
    expect(await checkedInAt(manual.id, 0, { rev: 0, status: 'on_time' })).toBe(clock());
    expect(await checkedInAt(manual.id, 1, { rev: 0, status: 'leave' })).toBeNull();
  });

  it('404 for a person who is neither on the sheet nor in the class, live and closed; nothing is created', async () => {
    const lc = await liveCourse(2);
    const s = await openSheet(lc);
    const strangers = [crypto.randomUUID(), lc.teacher.id];
    const refused = async () => {
      for (const u of strangers) {
        const res = await patch(lc, s.id, u, { rev: 0, status: 'on_time' });
        expect(res.status).toBe(404);
        expect(await errCode(res)).toBe('common.errNotFound');
      }
    };
    await refused();
    // Somebody who left the class keeps the row they had on the sheet; it can still be corrected.
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(lc.cid, id(lc, 1))
      .run();
    expect((await patch(lc, s.id, id(lc, 1), { rev: 0, status: 'leave' })).status).toBe(200);
    // Somebody who joined after the sheet opened is in the class.
    await d1.prepare(`DELETE FROM attendance_records WHERE attendance_id = ? AND user_id = ?`).bind(s.id, id(lc, 0)).run();
    expect((await patch(lc, s.id, id(lc, 0), { rev: 0, status: 'on_time' })).status).toBe(200);
    // Once the object holds a record of theirs, leaving the class does not put it out of reach.
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(lc.cid, id(lc, 0))
      .run();
    expect((await patch(lc, s.id, id(lc, 0), { rev: 1, status: 'late' })).status).toBe(200);
    await closeAndSettle(lc, s.id);
    expect((await d1Records(s.id)).map((r) => r.user_id).sort()).toEqual([id(lc, 0), id(lc, 1)].sort());
    await refused();
  });
});

describe('counts in the list of sheets', () => {
  type Item = { id: string; counts: Record<string, number> | null };
  const list = async (lc: LiveCourse, query = '') =>
    (await call('GET', `/courses/${lc.cid}/attendance${query}`, { headers: lc.staffHeaders })).json<{
      results: Item[];
      next_cursor: string | null;
    }>();

  it('are over the rows of the sheet, and null unless it is closed', async () => {
    const lc = await liveCourse(5);
    const closed = await openSheet(lc);
    await checkIn(lc, lc.students[0] ?? lc.teacher, closed.id);
    await patch(lc, closed.id, id(lc, 1), { rev: 0, status: 'late' });
    await patch(lc, closed.id, id(lc, 2), { rev: 0, status: 'leave' });
    const countsOf = async (sheet: string) => (await list(lc)).results.find((r) => r.id === sheet)?.counts;
    expect(await countsOf(closed.id)).toBeNull();
    await call('POST', `/attendance/${closed.id}/close`, { headers: lc.staffHeaders });
    expect(await countsOf(closed.id)).toBeNull();
    await closeAndSettle(lc, closed.id);
    // One who left still has a row.
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(lc.cid, id(lc, 4))
      .run();
    expect(await countsOf(closed.id)).toEqual({ on_time: 1, late: 1, absent: 2, leave: 1 });
    const scheduled = await openSheet(lc, { open: false });
    const [upcoming] = (await list(lc, '?view=upcoming')).results.filter((r) => r.id === scheduled.id);
    expect(upcoming?.counts).toBeNull();
  });

  it('belong to their own sheet on every page; a sheet without rows has zeros', async () => {
    const lc = await liveCourse(2);
    const sheets = [];
    for (let i = 0; i < 3; i++) sheets.push((await openSheet(lc, { mode: 'manual', title: `S${i}` })).id);
    await mark(lc, sheets[0] ?? '');
    await patch(lc, sheets[1] ?? '', id(lc, 0), { rev: 0, status: 'late' });
    await d1
      .prepare(`DELETE FROM attendance_records WHERE attendance_id = ?`)
      .bind(sheets[2] ?? '')
      .run();
    const p1 = await list(lc, '?limit=2');
    expect(p1.results.map((r) => [r.id, r.counts])).toEqual([
      [sheets[2], { on_time: 0, late: 0, absent: 0, leave: 0 }],
      [sheets[1], { on_time: 0, late: 1, absent: 1, leave: 0 }],
    ]);
    const p2 = await list(lc, `?limit=2&cursor=${p1.next_cursor ?? ''}`);
    expect(p2.results.map((r) => [r.id, r.counts])).toEqual([[sheets[0], { on_time: 2, late: 0, absent: 0, leave: 0 }]]);
  });
});
