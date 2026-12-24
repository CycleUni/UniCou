/** The class list staff keep, to compare students who join later (SDD §22.89). Every person below is made up. */
import { describe, expect, it } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import { POLICY } from '../../src/lib/policy';
import { call, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';
import { d1 } from '../pg';

const DAY = 86_400_000;
type SavedRow = { student_no: string; name: string; group: string | null };
const LIST: SavedRow[] = [
  { student_no: '10900001', name: '王小明', group: '第 1 組' },
  { student_no: '1090002X', name: '李小華', group: null },
  { student_no: '10900003', name: '王〓', group: null },
];

async function setup() {
  const t = await createUser({ role: 'teacher' });
  const cid = await createCourse(t);
  const h = await bearer(t);
  const path = `/courses/${cid}/roster-list`;
  let seat = 0;
  return {
    cid,
    h,
    save: (rows: unknown = LIST) => call('PUT', path, { headers: h, body: { rows } }),
    info: async () => (await call('GET', path, { headers: h })).json(),
    remove: () => call('DELETE', path, { headers: h }),
    compare: () => call('POST', `/courses/${cid}/roster-imports`, { headers: h, body: { saved: true } }),
    course: (set: string, ...args: (string | number | null)[]) =>
      d1
        .prepare(`UPDATE courses SET ${set} WHERE id = ?`)
        .bind(...args, cid)
        .run(),
    savedAt: (ms: number) =>
      d1.prepare('UPDATE course_rosters SET saved_at = to_timestamp(?::float8 / 1000) WHERE course_id = ?').bind(ms, cid).run(),
    stored: async () =>
      Number((await d1.prepare('SELECT COUNT(*) AS n FROM course_rosters WHERE course_id = ?').bind(cid).first<{ n: number }>())?.n),
    join: async (name: string, no: string) => {
      const u = await createUser({ role: 'student' });
      await d1.prepare('UPDATE users SET display_name = ? WHERE id = ?').bind(name, u.id).run();
      await d1
        .prepare(
          `INSERT INTO course_members (course_id, user_id, course_role, seat_no, student_no, student_no_state, joined_via, status, created_at)
           VALUES (?, ?, 'student', ?, ?, 'claimed', 'join_code', 'active', 1)`,
        )
        .bind(cid, u.id, ++seat, no)
        .run();
      return u.id;
    },
  };
}

describe('the kept class list', () => {
  it('is saved before anyone joins, and compares those who join later without the file', async () => {
    const s = await setup();
    expect(await s.info()).toEqual({ saved: false });
    expect((await s.compare()).status).toBe(404);
    expect((await s.save()).status).toBe(204);
    expect(await s.info()).toMatchObject({ saved: true, rows: 3, to_confirm: 0 });

    const ming = await s.join('王小明', '10900001');
    const other = await s.join('Mary', '1090002x');
    expect(await s.info()).toMatchObject({ rows: 3, to_confirm: 2 });
    const res = await s.compare();
    expect(res.status).toBe(201);
    const p = await res.json<{ import_id: string; mode: string; rows: { status: string; user_id?: string; name_unclear?: true }[] }>();
    expect(p.mode).toBe('match');
    expect(p.rows.map((r) => [r.status, r.user_id, r.name_unclear])).toEqual([
      ['confirm', ming, undefined],
      ['name_differs', other, undefined],
      ['not_joined', undefined, true],
    ]);
    // Nothing is confirmed until staff do it, through the same commit as a file.
    const commit = await call('POST', `/roster-imports/${p.import_id}/confirm-numbers`, { headers: s.h, body: { user_ids: [ming] } });
    expect(await commit.json()).toMatchObject({ confirmed: 1, grouped: 1 });
    expect(await s.info()).toMatchObject({ to_confirm: 1 });
  });

  it('is replaced as a whole and deleted by staff; the audit log holds no names or numbers', async () => {
    const s = await setup();
    await s.save();
    await s.save([{ student_no: '10900009', name: '丙', group: null }]);
    expect(await s.info()).toMatchObject({ rows: 1 });
    expect((await s.remove()).status).toBe(204);
    expect((await s.remove()).status).toBe(204);
    expect(await s.stored()).toBe(0);
    const log = await d1
      .prepare(`SELECT action, details_json FROM audit_events WHERE course_id = ? AND action LIKE 'roster.list%' ORDER BY created_at, id`)
      .bind(s.cid)
      .all<{ action: string; details_json: string | null }>();
    expect(log.results).toEqual([
      { action: 'roster.list_save', details_json: '{"rows":3}' },
      { action: 'roster.list_save', details_json: '{"rows":1}' },
      { action: 'roster.list_delete', details_json: null },
    ]);
  });

  it.each([
    ['no rows', []],
    ['a blank number', [{ student_no: ' ', name: 'A', group: null }]],
    ['an e-mail address', [{ student_no: 'a@example.edu', name: 'A', group: null }]],
    ['a long number', [{ student_no: '1'.repeat(21), name: 'A', group: null }]],
    ['a long name', [{ student_no: '1', name: 'A'.repeat(51), group: null }]],
    ['a long group', [{ student_no: '1', name: 'A', group: 'g'.repeat(31) }]],
    ['one number twice', ['1a', '1A'].map((student_no) => ({ student_no, name: 'A', group: null }))],
    ['a character JSONB cannot hold', [{ student_no: '1', name: 'A\0', group: null }]],
    ['half of a surrogate pair', [{ student_no: '1', name: 'A\ud800', group: null }]],
    ['other columns', [{ student_no: '1', name: 'A', group: null, email: 'a@example.edu' }]],
    ['too many groups', Array.from({ length: POLICY.GROUPS_MAX + 1 }, (_, i) => ({ student_no: `${i}`, name: 'A', group: `g${i}` }))],
  ])('refuses %s', async (_, rows) => {
    const s = await setup();
    expect((await s.save(rows)).status).toBe(400);
    expect(await s.stored()).toBe(0);
  });

  it('a full class of long names fits', async () => {
    const s = await setup();
    const rows = Array.from({ length: POLICY.ROSTER_MAX }, (_, i) => ({
      student_no: `${i}`.padStart(20, '0'),
      name: '王'.repeat(50),
      group: '組'.repeat(30),
    }));
    expect((await s.save(rows)).status).toBe(204);
    expect(await s.info()).toMatchObject({ rows: POLICY.ROSTER_MAX });
  });
});

describe('when the list stops being usable', () => {
  const now = Date.now();
  type S = Awaited<ReturnType<typeof setup>>;
  it.each<[string, boolean, (s: S) => Promise<unknown>]>([
    ['the term goes on', true, (s) => s.course('term_ends_at = ?', now + DAY)],
    [
      'the term ended after it was saved',
      false,
      async (s) => [await s.savedAt(now - 2 * DAY), await s.course('term_ends_at = ?', now - DAY)],
    ],
    ['it was saved after the term ended', true, (s) => s.course('term_ends_at = ?', now - DAY)],
    ['the course is archived', false, (s) => s.course('archived_at = ?', now)],
    ['the course is deleted', false, (s) => s.course('deleted_at = ?', now)],
    [
      'no term, just short of the limit',
      true,
      async (s) => [await s.course('term_ends_at = NULL'), await s.savedAt(now - POLICY.SAVED_ROSTER_RETENTION + DAY)],
    ],
    [
      'no term, past the limit',
      false,
      async (s) => [await s.course('term_ends_at = NULL'), await s.savedAt(now - POLICY.SAVED_ROSTER_RETENTION - 1)],
    ],
  ])('%s: usable = %s', async (what, usable, change) => {
    const s = await setup();
    await s.save();
    await change(s);
    if (what !== 'the course is deleted') {
      expect(await s.info()).toMatchObject({ saved: usable });
      expect((await s.compare()).status).toBe(usable ? 201 : 404);
    }
    await cleanup(testEnv());
    expect(await s.stored()).toBe(usable ? 1 : 0);
  });

  it('nothing can be saved in an archived course', async () => {
    const s = await setup();
    await s.course('archived_at = ?', now);
    expect((await s.save()).status).toBe(409);
  });
});
