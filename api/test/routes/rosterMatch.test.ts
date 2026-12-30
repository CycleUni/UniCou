/** Roster import by student number, for students who use accounts of their own (SDD §22.88). */
import { describe, expect, it } from 'vitest';
import { API, APP_ORIGIN, call, errCode, testEnv } from '../helpers/app';
import { app } from '../../src/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';
import { d1 } from '../pg';

interface Preview {
  import_id: string;
  mode: string;
  summary: Record<string, number>;
  groups: { name: string; rows: number; exists: boolean }[];
  rows: { student_no: string | null; status: string; no_name?: true; user_id?: string; display_name?: string; error?: string }[];
  missing: { user_id: string }[];
}
type Row = [no: string | null, name: string, group?: string];

const member = (cid: string, userId: string, no: string | null, state: string | null, seat: number, auditing = 0) =>
  d1
    .prepare(
      `INSERT INTO course_members (course_id, user_id, course_role, seat_no, student_no, student_no_state, joined_via, status, created_at, auditing)
       VALUES (?, ?, 'student', ?, ?, ?, 'join_code', 'active', 1, ?)`,
    )
    .bind(cid, userId, seat, no, state, auditing)
    .run();

async function setup() {
  const t = await createUser({ role: 'teacher' });
  const cid = await createCourse(t);
  const h = await bearer(t);
  let seat = 0;
  const join = async (name: string, no: string | null, state: string | null = no === null ? null : 'claimed', auditing = 0) => {
    const u = await createUser({ role: 'student' });
    await d1.prepare('UPDATE users SET display_name = ? WHERE id = ?').bind(name, u.id).run();
    await member(cid, u.id, no, state, ++seat, auditing);
    return u.id;
  };
  const upload = (rows: Row[]) =>
    call('POST', `/courses/${cid}/roster-imports`, {
      headers: h,
      body: {
        source: 'chihlee',
        rows: rows.map(([student_no, name, group], i) => ({ line: i + 2, name, student_no, account: '', group: group ?? null })),
      },
    });
  const preview = async (rows: Row[]) => {
    const res = await upload(rows);
    expect(res.status).toBe(201);
    return res.json<Preview>();
  };
  const confirm = (p: Preview, user_ids: string[]) =>
    call('POST', `/roster-imports/${p.import_id}/confirm-numbers`, { headers: h, body: { user_ids } });
  const states = async () =>
    Object.fromEntries(
      (
        await d1
          .prepare(`SELECT user_id, student_no_state FROM course_members WHERE course_role = 'student' AND course_id = ?`)
          .bind(cid)
          .all<{ user_id: string; student_no_state: string | null }>()
      ).results.map((r) => [r.user_id, r.student_no_state]),
    );
  return { t, cid, h, join, upload, preview, confirm, states };
}
const count = async (sql: string, ...args: string[]) =>
  Number(
    (
      await d1
        .prepare(sql)
        .bind(...args)
        .first<{ n: number }>()
    )?.n,
  );

describe('comparing student numbers', () => {
  it('sorts the file into matched, to confirm, other name, conflict and not joined, and lists who is not in it', async () => {
    const s = await setup();
    const same = await s.join('王 小明', '10900001');
    const other = await s.join('Mary', '1090002x');
    const done = await s.join('陳同學', '10900003', 'confirmed');
    await s.join('甲', '10900004', 'conflict');
    // Two spellings of one number: neither may be confirmed from here.
    await s.join('乙', '1090005a', 'conflict');
    await s.join('乙', '1090005A', 'conflict');
    const stranger = await s.join('丙', '99999999');
    const noNumber = await s.join('丁', null);
    await s.join('旁聽', null, null, 1);
    const p = await s.preview([
      ['10900001', '王小明'],
      ['1090002X', '李小華'],
      ['10900003', '陳同學'],
      ['10900004', '甲'],
      ['1090005A', '乙'],
      ['10900006', '還沒加入'],
      ['10900001', '王小明'],
      [null, '沒有學號'],
    ]);
    expect(p.mode).toBe('match');
    expect(p.rows.map((r) => r.status)).toEqual([
      'confirm',
      'name_differs',
      'matched',
      'conflict',
      'conflict',
      'not_joined',
      'error',
      'error',
    ]);
    expect(p.rows.slice(0, 3).map((r) => r.user_id)).toEqual([same, other, done]);
    expect(p.rows[1]?.display_name).toBe('Mary');
    expect(p.rows[6]?.error).toBe('roster.validation.duplicateStudentNo');
    expect(p.summary).toMatchObject({ total: 8, confirm: 1, name_differs: 1, matched: 1, conflicts: 2, not_joined: 1, errors: 2 });
    expect(p.missing.map((m) => m.user_id).sort()).toEqual([stranger, noNumber].sort());
  });

  it('never offers a number somebody else also typed, or whose namesake has no number', async () => {
    const s = await setup();
    const claim = async (id: string, no: string) => d1.prepare('UPDATE users SET default_student_no = ? WHERE id = ?').bind(no, id).run();
    // Someone took 王小明's number and name first; the real one joined second and was left without a number.
    const squatter = await s.join('王小明', '1090001a');
    const real = await s.join('Ming', null);
    await claim(real, '1090001A');
    await s.join('李小華', '10900002');
    await s.join('李 小華', null);
    const fine = await s.join('陳同學', '10900003');
    const rows: Row[] = [
      ['1090001A', '王小明'],
      ['10900002', '李小華'],
      ['10900003', '陳同學'],
      ['10900004', '還沒加入'],
    ];
    const p = await s.preview(rows);
    expect(p.rows.map((r) => r.status)).toEqual(['conflict', 'conflict', 'confirm', 'not_joined']);
    expect((await s.confirm(p, [squatter])).status).toBe(400);
    // Nothing about people who are not in the course is stored.
    const stored = await d1.prepare('SELECT rows_json FROM roster_imports WHERE id = ?').bind(p.import_id).first<{ rows_json: string }>();
    expect(stored?.rows_json).toContain('陳同學');
    expect(stored?.rows_json).not.toMatch(/還沒加入|10900004|王小明/);
    // The rival turns up between the preview and the commit.
    await claim(await s.join('Late', null), '10900003');
    expect(await (await s.confirm(p, [fine])).json()).toMatchObject({ confirmed: 0, changed: 1 });
    expect((await s.states())[fine]).toBe('claimed');
  });

  it('confirms only the members named, creates nobody, and writes no difference report', async () => {
    const s = await setup();
    const a = await s.join('王小明', '10900001');
    const b = await s.join('Mary', '10900002');
    const c = await s.join('Ken', '10900003');
    const users = await count('SELECT COUNT(*) AS n FROM users');
    const p = await s.preview([
      ['10900001', '王小明'],
      ['10900002', '李小華'],
      ['10900003', '陳同學'],
      ['10900004', '還沒加入'],
    ]);
    const res = await s.confirm(p, [a, b]);
    expect(await res.json()).toEqual({ confirmed: 2, grouped: 0, changed: 0 });
    expect(await s.states()).toEqual({ [a]: 'confirmed', [b]: 'confirmed', [c]: 'claimed' });
    expect(await count('SELECT COUNT(*) AS n FROM users')).toBe(users);
    expect(await count('SELECT COUNT(*) AS n FROM roster_diffs WHERE course_id = ?', s.cid)).toBe(0);
    const audit = await d1
      .prepare(`SELECT details_json FROM audit_events WHERE action = 'roster.student_no_match' AND course_id = ?`)
      .bind(s.cid)
      .all<{ details_json: string }>();
    expect(audit.results.map((r) => JSON.parse(r.details_json) as unknown)).toEqual([{ confirmed: 2, grouped: 0 }]);
    // One preview, one commit.
    expect(await errCode(await s.confirm(p, [c]))).toBe('roster.errImportNotPending');
  });

  it('leaves out anyone who changed after the preview', async () => {
    const s = await setup();
    const renamed = await s.join('王小明', '10900001');
    const renumbered = await s.join('李小華', '10900002');
    const left = await s.join('陳同學', '10900003');
    const stays = await s.join('林同學', '10900004');
    const p = await s.preview([
      ['10900001', '王小明'],
      ['10900002', '李小華'],
      ['10900003', '陳同學'],
      ['10900004', '林同學'],
    ]);
    await d1.prepare(`UPDATE users SET display_name = '別人' WHERE id = ?`).bind(renamed).run();
    await d1.prepare(`UPDATE course_members SET student_no = '10900009' WHERE user_id = ?`).bind(renumbered).run();
    await d1.prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE user_id = ?`).bind(left).run();
    const res = await s.confirm(p, [renamed, renumbered, left, stays]);
    expect(await res.json()).toMatchObject({ confirmed: 1, changed: 3 });
    expect(await s.states()).toMatchObject({ [renamed]: 'claimed', [renumbered]: 'claimed', [stays]: 'confirmed' });
  });

  it('refuses members the preview did not offer, and the wrong kind of commit', async () => {
    const s = await setup();
    const a = await s.join('王小明', '10900001');
    const outside = await s.join('丙', '99999999');
    const p = await s.preview([['10900001', '王小明']]);
    expect((await s.confirm(p, [a, outside])).status).toBe(400);
    expect((await s.confirm(p, [a, a])).status).toBe(400);
    expect(await errCode(await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: s.h }))).toBe('roster.errImportNotPending');
    expect((await s.states())[a]).toBe('claimed');

    const accounts = await (
      await call('POST', `/courses/${s.cid}/roster-imports`, { headers: s.h, body: { csv: 'email\nnew@example.edu' } })
    ).json<Preview>();
    expect(accounts.mode).toBeUndefined();
    expect(await errCode(await s.confirm(accounts, []))).toBe('roster.errImportNotPending');
  });

  it('puts confirmed and matched members in the groups of the file, and nobody else', async () => {
    const s = await setup();
    const a = await s.join('王小明', '10900001');
    const b = await s.join('Mary', '10900002');
    const c = await s.join('陳同學', '10900003', 'confirmed');
    const p = await s.preview([
      ['10900001', '王小明', '第 1 組'],
      ['10900002', '李小華', '第 2 組'],
      ['10900003', '陳同學', '第 1 組'],
      ['10900004', '還沒加入', '第 9 組'],
    ]);
    expect(p.groups.map((g) => g.name)).toEqual(['第 1 組', '第 2 組']);
    expect(await (await s.confirm(p, [a])).json()).toMatchObject({ confirmed: 1, grouped: 2 });
    const rows = await d1
      .prepare('SELECT g.name, gm.user_id FROM groups g LEFT JOIN group_members gm ON gm.group_id = g.id WHERE g.course_id = ?')
      .bind(s.cid)
      .all<{ name: string; user_id: string }>();
    expect(rows.results.map((r) => `${r.name} ${r.user_id}`).sort()).toEqual([`第 1 組 ${a}`, `第 1 組 ${c}`].sort());
    expect((await s.states())[b]).toBe('claimed');
  });

  it('marks a claimed member with no name in the file as no_name, never as a match an App selects by itself', async () => {
    const s = await setup();
    const a = await s.join('王小明', '011200002');
    const b = await s.join('李小華', 'B11200001');
    const p = await s.preview([
      ['011200002', ''],
      ['B11200001', '   '],
    ]);
    expect(p.rows).toMatchObject([
      { student_no: '011200002', status: 'name_differs', no_name: true, user_id: a, display_name: '王小明' },
      { student_no: 'B11200001', status: 'name_differs', no_name: true, user_id: b, display_name: '李小華' },
    ]);
    expect(p.summary).toMatchObject({ total: 2, confirm: 0, name_differs: 0, no_name: 2 });
    expect(await (await s.confirm(p, [a])).json()).toEqual({ confirmed: 1, grouped: 0, changed: 0 });
    expect(await s.states()).toEqual({ [a]: 'confirmed', [b]: 'claimed' });
    const origin = await d1
      .prepare('SELECT student_no_from_roster AS r FROM course_members WHERE course_id = ? AND user_id = ?')
      .bind(s.cid, a)
      .first();
    expect(origin).toEqual({ r: 1 });
  });
});

describe('when a comparison is made', () => {
  const kind = async (body: Record<string, unknown>) => {
    const s = await setup();
    const res = await call('POST', `/courses/${s.cid}/roster-imports`, { headers: s.h, body });
    return res.status === 201 ? ((await res.json<Partial<Preview>>()).mode ?? 'accounts') : await res.text();
  };

  it('when no row has an e-mail', async () => {
    const paste = '學號\t姓名\n10900001\t王小明';
    expect(await kind({ paste })).toBe('match');
    expect(await kind({ paste: `${paste}\na@example.edu\t李小華` })).toBe('accounts');
    const csv = '學號,姓名\n10900001,王小明';
    expect(await kind({ csv })).toBe('match');
    expect(await kind({ csv: '姓名\n王小明' })).toContain('csvMissingEmailColumn');
  });

  it('accepts one student number per line via paste or single-column csv (headered or headerless) and keeps leading zeros', async () => {
    const s = await setup();
    const a = await s.join('王小明', '011200002');
    for (const body of [
      { paste: '011200002\nB11200001' },
      { paste: '學號\n011200002\nB11200001' },
      { csv: '學號\n011200002\nB11200001' },
      { csv: '011200002\nB11200001' },
    ]) {
      const res = await call('POST', `/courses/${s.cid}/roster-imports`, { headers: s.h, body });
      expect(res.status).toBe(201);
      const p = await res.json<Preview>();
      expect(p.mode).toBe('match');
      expect(p.rows).toMatchObject([
        { student_no: '011200002', status: 'name_differs', no_name: true, user_id: a },
        { student_no: 'B11200001', status: 'not_joined' },
      ]);
      expect(p.summary).toMatchObject({ total: 2, confirm: 0, name_differs: 0, no_name: 1, not_joined: 1 });
    }
  });

  it('takes JSON only, no raw files', async () => {
    const s = await setup();
    const send = (type: string) =>
      app.request(
        `${API}/api/v1/courses/${s.cid}/roster-imports`,
        { method: 'POST', headers: { ...s.h, Origin: APP_ORIGIN, 'Content-Type': type }, body: '學號,姓名\n10900001,王小明' },
        testEnv(),
      );
    expect((await send('application/octet-stream')).status).toBe(415);
    expect((await send('text/csv')).status).toBe(415);
  });

  it('a number confirmed against the list takes the list’s letter case', async () => {
    const s = await setup();
    const id = await s.join('王小明', 'b700');
    const p = await s.preview([['B700', '王小明']]);
    expect(p.rows[0]?.status).toBe('confirm');
    expect((await s.confirm(p, [id])).status).toBe(200);
    const m = await d1.prepare('SELECT student_no, student_no_state FROM course_members WHERE user_id = ?').bind(id).first();
    expect(m).toEqual({ student_no: 'B700', student_no_state: 'confirmed' });
  });
});
