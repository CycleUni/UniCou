import { d1 } from '../pg';
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { parseCsv } from '../../src/lib/csv';
import { runAlone } from '../../src/lib/jobLock';
import { API, APP_ORIGIN, call, errCode, testEnv } from '../helpers/app';
import { app } from '../../src/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

type Preview = {
  import_id: string;
  summary: Record<string, number>;
  rows: { line: number; email: string; status: string; error?: string }[];
};

async function setup() {
  const t = await createUser({ role: 'teacher' });
  const cid = await createCourse(t);
  return { t, cid, h: await bearer(t) };
}
const preview = (cid: string, h: Record<string, string>, csv: string, e = testEnv()) =>
  call('POST', `/courses/${cid}/roster-imports`, { body: { csv }, headers: h, env: e });

describe('parseCsv', () => {
  it('handles BOM, quotes, escaped quotes, CRLF and blank lines', () => {
    expect(parseCsv('﻿name,email\r\n"Lin, A","a@x.edu"\r\n\r\n"He said ""hi""",b@x.edu\n')).toEqual([
      ['name', 'email'],
      ['Lin, A', 'a@x.edu'],
      ['He said "hi"', 'b@x.edu'],
    ]);
  });
});

describe('roster import (T-ROS-02)', () => {
  it('previews per-row status, then commits once', async () => {
    const { cid, h } = await setup();
    const existing = await createUser();
    const member = await createUser();
    await addMember(cid, member, 'student', 1);
    const teacher = await createUser({ role: 'teacher' });
    const n1 = `n1-${crypto.randomUUID()}@school.edu`;
    const n2 = `n2-${crypto.randomUUID()}@school.edu`;
    const csv = [
      '姓名,Email,學號',
      `新同學,${n1},B2001`,
      `舊帳號,${existing.email.toUpperCase()},B2002`,
      `已在班上,${member.email},`,
      `重複,${n1},B2003`,
      `壞信箱,not-an-email,`,
      `老師,${teacher.email},`,
      `撞學號,${n2},B2001`,
      `同一人,${n1},B2001`,
    ].join('\n');
    const res = await preview(cid, h, csv);
    expect(res.status).toBe(201);
    const p = await res.json<Preview>();
    expect(p.rows.map((r) => [r.line, r.status, r.error])).toEqual([
      [2, 'new_account', undefined],
      [3, 'existing_account', undefined],
      [4, 'already_member', undefined],
      [5, 'error', 'roster.validation.duplicateEmail'],
      [6, 'error', 'roster.validation.invalidEmail'],
      [7, 'error', 'roster.validation.notStudentAccount'],
      [8, 'error', 'roster.validation.duplicateStudentNo'],
      [9, 'error', 'roster.validation.duplicateStudentNo'],
    ]);
    expect(p.summary).toEqual({ total: 8, new_accounts: 1, existing_accounts: 1, already_members: 1, errors: 5, claim_conflicts: 0 });

    const commit = await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h });
    expect(commit.status).toBe(200);
    expect(await commit.json()).toEqual({ created_accounts: 1, added: 2, pending_invitations: 1, grouped: 0, promoted: 0 });
    // The new account is a pending invitation (nothing mailed) that expires INVITE_TTL from now.
    const pending = await d1
      .prepare(
        `SELECT COUNT(*) AS n FROM course_members cm JOIN users u ON u.id = cm.user_id
        WHERE cm.course_id = ? AND u.activated_at IS NULL AND u.invite_expires_at > ?`,
      )
      .bind(cid, Date.now() + POLICY.INVITE_TTL - 60_000)
      .first<{ n: number }>();
    expect(pending?.n).toBe(1);

    // New accounts start with a private timetable, on the import's raw insert and on a single add alike (SDD §22.46).
    const n3 = `n3-${crypto.randomUUID()}@school.edu`;
    expect((await call('POST', `/courses/${cid}/members`, { body: { email: n3, display_name: '單筆' }, headers: h })).status).toBe(201);
    const visibility = await d1.prepare(`SELECT timetable_visibility AS v FROM users WHERE email IN (?, ?)`).bind(n1, n3).all();
    expect(visibility.results).toEqual([{ v: 'private' }, { v: 'private' }]);
    await d1
      .prepare(`DELETE FROM course_members WHERE course_id = ? AND user_id = (SELECT id FROM users WHERE email = ?)`)
      .bind(cid, n3)
      .run();

    const seats = await d1
      .prepare(
        `SELECT u.email, cm.seat_no, cm.student_no, cm.joined_via FROM course_members cm JOIN users u ON u.id = cm.user_id WHERE cm.course_id = ? AND cm.course_role = 'student' ORDER BY cm.seat_no`,
      )
      .bind(cid)
      .all();
    expect(seats.results).toEqual([
      { email: member.email, seat_no: 1, student_no: null, joined_via: 'manual' },
      { email: n1, seat_no: 2, student_no: 'B2001', joined_via: 'import' },
      { email: existing.email, seat_no: 3, student_no: 'B2002', joined_via: 'import' },
    ]);

    const again = await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h });
    expect(await errCode(again)).toBe('roster.errImportNotPending');
  });

  it('rolls back entirely if a conflicting write happened between preview and commit', async () => {
    const { cid, h } = await setup();
    const a = `a-${crypto.randomUUID()}@school.edu`;
    const p = await (await preview(cid, h, `email,student_no\n${a},B3001`)).json<Preview>();
    const sneaky = await createUser();
    await d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, student_no, joined_via, created_at) VALUES (?, ?, 'student', 50, 'B3001', 'manual', 1)`,
      )
      .bind(cid, sneaky.id)
      .run();
    expect(await errCode(await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h }))).toBe('roster.errImportConflict');
    expect(await d1.prepare(`SELECT status FROM roster_imports WHERE id = ?`).bind(p.import_id).first()).toEqual({
      status: 'preview',
    });
    expect(await d1.prepare(`SELECT COUNT(*) AS n FROM users WHERE email = ?`).bind(a).first()).toEqual({ n: 0 });
  });

  it('waits its turn: while another import of the course is being written it is refused, and can be sent again', async () => {
    const { cid, h } = await setup();
    const p = await (await preview(cid, h, `name,email\nA,lock-${crypto.randomUUID()}@school.edu`)).json<Preview>();
    const commit = () => call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h });
    const students = async () =>
      (
        await d1
          .prepare(`SELECT COUNT(*) AS n FROM course_members WHERE course_id = ? AND course_role = 'student'`)
          .bind(cid)
          .first<{ n: number }>()
      )?.n;
    const other = await runAlone(testEnv(), `roster-import:${cid}`, async () => {
      const res = await commit();
      expect(res.status).toBe(409);
      expect(await errCode(res)).toBe('roster.errImportInProgress');
      expect(await students()).toBe(0);
    });
    expect(other.ran).toBe(true);
    expect((await commit()).status).toBe(200);
    expect(await students()).toBe(1);
  });

  it('accepts a raw text/csv upload', async () => {
    const { cid, h } = await setup();
    const res = await app.request(
      `${API}/api/v1/courses/${cid}/roster-imports`,
      {
        method: 'POST',
        body: `email\nraw-${crypto.randomUUID()}@school.edu`,
        headers: { ...h, 'Content-Type': 'text/csv', Origin: APP_ORIGIN },
      },
      testEnv(),
    );
    expect(res.status).toBe(201);
  });

  it('rejects files without an email column, empty files and more than ROSTER_MAX rows', async () => {
    const { cid, h } = await setup();
    expect((await (await preview(cid, h, 'name\nx')).json<{ error: { fields: Record<string, string> } }>()).error.fields.csv).toBe(
      'roster.validation.csvMissingEmailColumn',
    );
    expect((await preview(cid, h, 'email\n')).status).toBe(400);
    const many = ['email', ...Array.from({ length: POLICY.ROSTER_MAX + 1 }, (_, i) => `s${i}@x.edu`)].join('\n');
    expect((await preview(cid, h, many)).status).toBe(400);
  });

  it('expired previews cannot be committed; other courses cannot commit them', async () => {
    const { cid, h } = await setup();
    const p = await (await preview(cid, h, `email\nexp-${crypto.randomUUID()}@school.edu`)).json<Preview>();
    const other = await createUser({ role: 'teacher' });
    await createCourse(other);
    expect((await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: await bearer(other) })).status).toBe(404);
    await d1.prepare(`UPDATE roster_imports SET expires_at = 1 WHERE id = ?`).bind(p.import_id).run();
    expect(await errCode(await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h }))).toBe('roster.errImportNotPending');
  });

  it('a full-roster import (ROSTER_MAX rows) commits in one batch with contiguous seats', async () => {
    const { cid, h } = await setup();
    const tag = crypto.randomUUID().slice(0, 8);
    const csv = ['email,學號', ...Array.from({ length: POLICY.ROSTER_MAX }, (_, i) => `bulk${i}-${tag}@school.edu,S${tag}${i}`)].join('\n');
    const p = await (await preview(cid, h, csv)).json<Preview>();
    expect(p.summary.new_accounts).toBe(POLICY.ROSTER_MAX);
    const res = await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h });
    expect(await res.json()).toEqual({
      created_accounts: POLICY.ROSTER_MAX,
      added: POLICY.ROSTER_MAX,
      pending_invitations: POLICY.ROSTER_MAX,
      grouped: 0,
      promoted: 0,
    });
    const seats = await d1
      .prepare(
        `SELECT MIN(seat_no) AS lo, MAX(seat_no) AS hi, COUNT(DISTINCT seat_no) AS n FROM course_members WHERE course_id = ? AND course_role = 'student'`,
      )
      .bind(cid)
      .first();
    expect(seats).toEqual({ lo: 1, hi: POLICY.ROSTER_MAX, n: POLICY.ROSTER_MAX });
  });
});
