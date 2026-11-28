/** v1.1 roster: paste import (T-ROS-05), email domain (T-ROS-06), seat order (T-ROS-07), default groups (T-ROS-10). */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { API, APP_ORIGIN, call, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

interface Preview {
  import_id: string;
  summary: Record<string, number>;
  groups: { name: string; rows: number; exists: boolean }[];
  rows: { line: number; email: string; name: string; student_no: string | null; group: string | null; status: string; error?: string }[];
}

async function setup() {
  const t = await createUser({ role: 'teacher' });
  const cid = await createCourse(t);
  return { t, cid, h: await bearer(t) };
}
const tag = () => crypto.randomUUID().slice(0, 8);

async function seats(cid: string) {
  return (
    await env.UNICOU_DB.prepare(
      `SELECT cm.user_id, u.email, cm.seat_no, cm.student_no FROM course_members cm JOIN users u ON u.id = cm.user_id
        WHERE cm.course_id = ? AND cm.course_role = 'student' AND cm.status = 'active' ORDER BY cm.seat_no`,
    )
      .bind(cid)
      .all<{ user_id: string; email: string; seat_no: number; student_no: string | null }>()
  ).results;
}

async function groupsOf(cid: string) {
  return (
    await env.UNICOU_DB.prepare(
      `SELECT g.name, u.email FROM group_members gm JOIN groups g ON g.id = gm.group_id JOIN users u ON u.id = gm.user_id
        WHERE gm.course_id = ? AND g.deleted_at IS NULL ORDER BY g.sort, u.email`,
    )
      .bind(cid)
      .all<{ name: string; email: string }>()
  ).results;
}

describe('paste import (T-ROS-05) with email domain (T-ROS-06)', () => {
  it('turns pasted "學號<TAB>姓名" lines into accounts at the school domain', async () => {
    const { cid, h } = await setup();
    const x = tag();
    const paste = `學號\t姓名\nA${x}1\t王小明\n\nA${x}2\t李小華\nb${x}3@other.edu\t陳同學\n`;
    const res = await call('POST', `/courses/${cid}/roster-imports`, { body: { paste, email_domain: '@School.EDU.tw' }, headers: h });
    expect(res.status).toBe(201);
    const p = await res.json<Preview>();
    expect(p.rows.map((r) => [r.line, r.email, r.name, r.student_no, r.status])).toEqual([
      [2, `a${x}1@school.edu.tw`, '王小明', `A${x}1`, 'new_account'],
      [4, `a${x}2@school.edu.tw`, '李小華', `A${x}2`, 'new_account'],
      [5, `b${x}3@other.edu`, '陳同學', null, 'new_account'],
    ]);
    const commit = await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h });
    expect(await commit.json()).toMatchObject({ created_accounts: 3, added: 3 });
    expect((await seats(cid)).map((s) => [s.email, s.seat_no, s.student_no])).toEqual([
      [`a${x}1@school.edu.tw`, 1, `A${x}1`],
      [`a${x}2@school.edu.tw`, 2, `A${x}2`],
      [`b${x}3@other.edu`, 3, null],
    ]);
  });

  it('accepts space-separated lines and asks for a domain when a line has only a student number', async () => {
    const { cid, h } = await setup();
    const x = tag();
    const ok = await call('POST', `/courses/${cid}/roster-imports`, {
      body: { paste: `S${x} Mary Lee`, email_domain: 'school.edu' },
      headers: h,
    });
    expect((await ok.json<Preview>()).rows[0]).toMatchObject({ email: `s${x}@school.edu`, name: 'Mary Lee', student_no: `S${x}` });
    const missing = await call('POST', `/courses/${cid}/roster-imports`, { body: { paste: `S${x}\tMary` }, headers: h });
    expect(await missing.json()).toMatchObject({
      error: { code: 'common.errValidation', fields: { email_domain: 'roster.validation.emailDomainRequired' } },
    });
    const badDomain = await call('POST', `/courses/${cid}/roster-imports`, {
      body: { paste: 'x\ty', email_domain: 'not a domain' },
      headers: h,
    });
    expect(await badDomain.json()).toMatchObject({ error: { fields: { email_domain: 'roster.validation.emailDomainInvalid' } } });
    const both = await call('POST', `/courses/${cid}/roster-imports`, { body: { paste: 'a@b.edu\tA', csv: 'email\na@b.edu' }, headers: h });
    expect(both.status).toBe(400);
  });

  it('CSV with only a student-number column uses the domain; raw text/csv takes ?email_domain=', async () => {
    const { cid, h } = await setup();
    const x = tag();
    const json = await call('POST', `/courses/${cid}/roster-imports`, {
      body: { csv: `姓名,學號\n甲,N${x}1`, email_domain: 'school.edu' },
      headers: h,
    });
    expect((await json.json<Preview>()).rows[0]).toMatchObject({ email: `n${x}1@school.edu`, student_no: `N${x}1`, status: 'new_account' });

    const raw = await app.request(
      `${API}/api/v1/courses/${cid}/roster-imports?email_domain=school.edu`,
      { method: 'POST', body: `name,email\n乙,N${x}2`, headers: { ...h, 'Content-Type': 'text/csv', Origin: APP_ORIGIN } },
      testEnv(),
    );
    expect(raw.status).toBe(201);
    expect((await raw.json<Preview>()).rows[0]).toMatchObject({ email: `n${x}2@school.edu`, student_no: `N${x}2` });
  });
});

describe('default groups from the import file (T-ROS-10)', () => {
  it('creates missing groups, reuses existing ones and groups new and existing members', async () => {
    const { cid, h } = await setup();
    const member = await createUser();
    await addMember(cid, member, 'student', 1);
    const existing = await (
      await call('POST', `/courses/${cid}/groups`, { body: { name: '第 01 組' }, headers: h })
    ).json<{ id: string }>();
    const x = tag();
    const a = `a${x}@school.edu`;
    const b = `b${x}@school.edu`;
    const c = `c${x}@school.edu`;
    const csv = ['姓名,email,組別,組別', `甲,${a},第 01 組,`, `乙,${b},,第 02 組`, `丙,${c},,`, `舊生,${member.email},第 02 組,`].join(
      '\n',
    );
    const p = await (await call('POST', `/courses/${cid}/roster-imports`, { body: { csv }, headers: h })).json<Preview>();
    expect(p.rows.map((r) => r.group)).toEqual(['第 01 組', '第 02 組', null, '第 02 組']);
    expect(p.groups).toEqual([
      { name: '第 01 組', rows: 1, exists: true },
      { name: '第 02 組', rows: 2, exists: false },
    ]);
    const commit = await (
      await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h })
    ).json<{ added: number; grouped: number }>();
    expect(commit).toMatchObject({ added: 3, grouped: 3 });
    expect(await groupsOf(cid)).toEqual(
      [
        { name: '第 01 組', email: a },
        { name: '第 02 組', email: b },
        { name: '第 02 組', email: member.email },
      ].sort((l, r) => (l.name === r.name ? l.email.localeCompare(r.email) : l.name.localeCompare(r.name))),
    );
    const g1 = await env.UNICOU_DB.prepare(
      `SELECT COUNT(*) AS n FROM groups WHERE course_id = ? AND name = '第 01 組' AND deleted_at IS NULL`,
    )
      .bind(cid)
      .first<{ n: number }>();
    expect(g1?.n).toBe(1);
    expect(existing.id).toBeTruthy();
  });

  it('paste lines may carry a third column with the group; overlong names are row errors', async () => {
    const { cid, h } = await setup();
    const x = tag();
    const paste = `P${x}1\t甲\tA 組\nP${x}2\t乙\t${'組'.repeat(31)}`;
    const p = await (
      await call('POST', `/courses/${cid}/roster-imports`, { body: { paste, email_domain: 'school.edu' }, headers: h })
    ).json<Preview>();
    expect(p.rows.map((r) => [r.group, r.status, r.error])).toEqual([
      ['A 組', 'new_account', undefined],
      ['組'.repeat(31), 'error', 'roster.validation.groupNameTooLong'],
    ]);
  });
});

describe('seat order (T-ROS-07)', () => {
  async function klass(n: number) {
    const s = await setup();
    const students = [];
    for (let i = 0; i < n; i++) {
      const u = await createUser();
      await addMember(s.cid, u, 'student', i + 1);
      students.push(u.id);
    }
    return { ...s, students };
  }

  it('renumbers the whole class from a full order', async () => {
    const { cid, h, students } = await klass(4);
    const order = [...students].reverse();
    const res = await call('POST', `/courses/${cid}/members/reorder`, { body: { user_ids: order }, headers: h });
    expect(res.status).toBe(200);
    expect(await res.json()).toEqual({ students: order.map((user_id, i) => ({ user_id, seat_no: i + 1 })) });
    expect((await seats(cid)).map((s) => s.user_id)).toEqual(order);
  });

  it('moves one student right after another (or to the front)', async () => {
    const { cid, h, students } = await klass(4);
    const [s1, s2, s3, s4] = students as [string, string, string, string];
    await call('POST', `/courses/${cid}/members/reorder`, { body: { user_id: s4, after_user_id: s1 }, headers: h });
    expect((await seats(cid)).map((s) => s.user_id)).toEqual([s1, s4, s2, s3]);
    await call('POST', `/courses/${cid}/members/reorder`, { body: { user_id: s3, after_user_id: null }, headers: h });
    expect((await seats(cid)).map((s) => [s.user_id, s.seat_no])).toEqual([
      [s3, 1],
      [s1, 2],
      [s4, 3],
      [s2, 4],
    ]);
  });

  it('rejects an order that does not list every active student exactly once', async () => {
    const { cid, h, students } = await klass(3);
    const res = await call('POST', `/courses/${cid}/members/reorder`, { body: { user_ids: students.slice(0, 2) }, headers: h });
    expect(await res.json()).toMatchObject({ error: { fields: { user_ids: 'roster.validation.reorderMismatch' } } });
    const dup = await call('POST', `/courses/${cid}/members/reorder`, {
      body: { user_ids: [students[0], students[0], students[1]] },
      headers: h,
    });
    expect(dup.status).toBe(400);
  });

  it('bumps stats_rev so cached statistics re-sort', async () => {
    const { cid, h, students } = await klass(2);
    const before = await env.UNICOU_DB.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(cid).first<{ stats_rev: number }>();
    await call('POST', `/courses/${cid}/members/reorder`, { body: { user_ids: [...students].reverse() }, headers: h });
    const after = await env.UNICOU_DB.prepare(`SELECT stats_rev FROM courses WHERE id = ?`).bind(cid).first<{ stats_rev: number }>();
    expect(after?.stats_rev).toBe((before?.stats_rev ?? 0) + 1);
  });
});
