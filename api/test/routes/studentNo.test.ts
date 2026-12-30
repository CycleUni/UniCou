import { d1 } from '../pg';
/** Student-number trust (SDD §22.69) and removal on account deletion: claimed / confirmed / conflict, set-based. */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import worker from '../../src/index';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';
import { blocked, transaction } from '../helpers/locks';
import { deleteExpiredInvitation } from '../../src/services/accounts/invitations';
import { mergeData } from '../../src/services/accounts/linking';

type Preview = {
  import_id: string;
  summary: Record<string, number>;
  rows: { email: string; status: string; error?: string; claim_conflict?: { user_id: string; display_name: string } }[];
};
type Member = { user_id: string; student_no: string | null; student_no_state: string | null };

async function setup() {
  const t = await createUser({ role: 'teacher' });
  const code = Array.from({ length: 6 }, () => 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789'[Math.floor(Math.random() * 32)]).join('');
  const cid = await createCourse(t, { joinCode: code });
  return { t, cid, code, h: await bearer(t) };
}
/** A student with a default student number joins by code (the self-entered, unmatched path). */
async function joiner(code: string, no: string | null) {
  const u = await createUser();
  if (no !== null) await d1.prepare('UPDATE users SET default_student_no = ? WHERE id = ?').bind(no, u.id).run();
  expect((await call('POST', '/courses/join', { body: { code }, headers: await bearer(u) })).status).toBe(201);
  return u;
}
const row = (cid: string, uid: string) =>
  d1
    .prepare('SELECT student_no, student_no_state, status FROM course_members WHERE course_id = ? AND user_id = ?')
    .bind(cid, uid)
    .first<{ student_no: string | null; student_no_state: string | null; status: string }>();
const members = async (cid: string, h: Record<string, string>, qs = '') =>
  (await (await call('GET', `/courses/${cid}/members${qs}`, { headers: h })).json<{ results: Member[] }>()).results;
const importCsv = async (cid: string, h: Record<string, string>, csv: string) => {
  const p = await (await call('POST', `/courses/${cid}/roster-imports`, { body: { csv }, headers: h })).json<Preview>();
  const commit = await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h });
  return { p, commit };
};
const userId = async (email: string) =>
  (await d1.prepare('SELECT id FROM users WHERE email = ?').bind(email).first<{ id: string }>())?.id ?? '';
const fresh = () => `s-${crypto.randomUUID()}@school.edu`;

describe('student number state (SDD §22.69)', () => {
  it('a number typed by the student at joining is a claim; staff-entered numbers are confirmed', async () => {
    const { cid, code, h } = await setup();
    const a = await joiner(code, 'S100');
    expect(await row(cid, a.id)).toMatchObject({ student_no: 'S100', student_no_state: 'claimed' });
    const none = await joiner(code, null);
    expect(await row(cid, none.id)).toMatchObject({ student_no: null, student_no_state: null });
    const added = await call('POST', `/courses/${cid}/members`, { body: { email: fresh(), student_no: 'S200' }, headers: h });
    const uid = (await added.json<{ user_id: string }>()).user_id;
    expect(await row(cid, uid)).toMatchObject({ student_no: 'S200', student_no_state: 'confirmed' });
    const list = await members(cid, h);
    expect(list.find((m) => m.user_id === a.id)).toMatchObject({ student_no_state: 'claimed' });
    expect((await members(cid, h, '?student_no_state=claimed')).map((m) => m.user_id)).toEqual([a.id]);
  });

  it('joining with a number someone already holds joins without it', async () => {
    const { cid, code } = await setup();
    const first = await joiner(code, 'S300');
    const second = await joiner(code, 'S300');
    expect(await row(cid, first.id)).toMatchObject({ student_no: 'S300' });
    expect(await row(cid, second.id)).toMatchObject({ student_no: null, student_no_state: null });
  });

  it('import: a row matching the same person own claim confirms it', async () => {
    const { cid, code, h } = await setup();
    const a = await joiner(code, 'S400');
    const { p, commit } = await importCsv(cid, h, `name,email,student_no\nA,${a.email},S400`);
    expect(p.rows[0]?.status).toBe('already_member');
    expect(commit.status).toBe(200);
    expect(await row(cid, a.id)).toMatchObject({ student_no: 'S400', student_no_state: 'confirmed' });
  });

  it('import: a number a student claimed is a conflict for staff, not duplicateStudentNo; confirm keeps the claim', async () => {
    const { cid, code, h } = await setup();
    const squatter = await joiner(code, 'S500');
    const email = fresh();
    const { p, commit } = await importCsv(cid, h, `name,email,student_no\nReal,${email},S500\nOther,${fresh()},S501`);
    expect(p.rows[0]).toMatchObject({ status: 'new_account', claim_conflict: { user_id: squatter.id } });
    expect(p.rows[0]?.error).toBeUndefined();
    expect(p.rows[1]?.claim_conflict).toBeUndefined();
    expect(p.summary.claim_conflicts).toBe(1);
    expect(commit.status).toBe(200);
    expect(await commit.json()).toMatchObject({ added: 2 });
    const realId = await userId(email);
    expect(await row(cid, squatter.id)).toMatchObject({ student_no: 'S500', student_no_state: 'conflict' });
    expect(await row(cid, realId)).toMatchObject({ student_no: 'S500', student_no_state: 'conflict' });
    expect((await members(cid, h, '?student_no_state=conflict')).map((m) => m.user_id).sort()).toEqual([squatter.id, realId].sort());
    const page = await (await call('GET', `/courses/${cid}/members`, { headers: h })).json<{ student_no_conflicts: number }>();
    expect(page.student_no_conflicts).toBe(2);

    // Staff keep the claim: the roster row loses the number, the claimant is confirmed.
    const res = await call('PATCH', `/courses/${cid}/members/${squatter.id}/student-no`, { body: {}, headers: h });
    expect(res.status).toBe(200);
    expect(await row(cid, squatter.id)).toMatchObject({ student_no: 'S500', student_no_state: 'confirmed' });
    expect(await row(cid, realId)).toMatchObject({ student_no: null, student_no_state: null });
    const audit = await d1
      .prepare(`SELECT details_json FROM audit_events WHERE action = 'roster.student_no' AND course_id = ?`)
      .bind(cid)
      .first<{ details_json: string }>();
    expect(audit?.details_json).toBe('{"state":"confirmed"}');
  });

  it('import conflict: confirming the roster row reassigns the number and the claimant loses it', async () => {
    const { cid, code, h } = await setup();
    const squatter = await joiner(code, 'S600');
    const email = fresh();
    await importCsv(cid, h, `name,email,student_no\nReal,${email},S600`);
    const realId = await userId(email);
    expect((await call('PATCH', `/courses/${cid}/members/${realId}/student-no`, { body: {}, headers: h })).status).toBe(200);
    expect(await row(cid, realId)).toMatchObject({ student_no: 'S600', student_no_state: 'confirmed' });
    expect(await row(cid, squatter.id)).toMatchObject({ student_no: null, student_no_state: null });
  });

  it('a confirmed number still fails the import row (duplicateStudentNo); the unique rule holds', async () => {
    const { cid, h } = await setup();
    await call('POST', `/courses/${cid}/members`, { body: { email: fresh(), student_no: 'S700' }, headers: h });
    const res = await call('POST', `/courses/${cid}/roster-imports`, {
      body: { csv: `name,email,student_no\nX,${fresh()},S700` },
      headers: h,
    });
    const p = await res.json<Preview>();
    expect(p.rows[0]).toMatchObject({ status: 'error', error: 'roster.validation.duplicateStudentNo' });
  });

  it('PATCH sets, rejects a taken number, clears; 404 for non-students; students cannot use it', async () => {
    const { cid, code, h, t } = await setup();
    const a = await joiner(code, 'S800');
    const b = await joiner(code, null);
    const url = (uid: string) => `/courses/${cid}/members/${uid}/student-no`;
    expect(await errCode(await call('PATCH', url(b.id), { body: { student_no: 'S800' }, headers: h }))).toBe('common.errValidation');
    expect((await call('PATCH', url(b.id), { body: { student_no: 'S801' }, headers: h })).status).toBe(200);
    expect(await row(cid, b.id)).toMatchObject({ student_no: 'S801', student_no_state: 'confirmed' });
    expect(await errCode(await call('PATCH', url(a.id), { body: { student_no: '' }, headers: h }))).toBe('common.errValidation');
    expect((await call('PATCH', url(b.id), { body: { student_no: null }, headers: h })).status).toBe(200);
    expect(await row(cid, b.id)).toMatchObject({ student_no: null, student_no_state: null });
    expect(await errCode(await call('PATCH', url(b.id), { body: {}, headers: h }))).toBe('common.errValidation'); // nothing to confirm
    expect(await errCode(await call('PATCH', url(t.id), { body: {}, headers: h }))).toBe('common.errNotFound');
    expect((await call('PATCH', url(a.id), { body: {}, headers: await bearer(b) })).status).toBe(403);
  });
});

describe('account deletion clears the student number ', () => {
  it('nulls it in every course (removed rows too), users.default_student_no, and it is gone from staff exports and lists', async () => {
    const { cid, code, h } = await setup();
    const other = await setup();
    const s = await joiner(code, 'D900');
    await call('POST', `/courses/join`, { body: { code: other.code }, headers: await bearer(s) });
    await call('POST', `/courses/${other.cid}/leave`, { headers: await bearer(s) }); // removed, number still stored
    expect(await row(other.cid, s.id)).toMatchObject({ student_no: 'D900', status: 'removed' });

    const exportCsv = async () => {
      const made = await call('POST', `/courses/${cid}/exports`, {
        body: { kind: 'attendance' },
        headers: h,
        env: testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue }),
      });
      const created = await made.json<{ id: string }>();
      const batch = createMessageBatch('unicou-export', [
        { id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body: { type: 'export', job_id: created.id } },
      ]);
      await worker.queue(batch, env, createExecutionContext());
      return (await call('GET', `/exports/${created.id}/download`, { headers: h })).text();
    };
    expect(await exportCsv()).toContain('D900');
    const rev = async () => (await d1.prepare('SELECT stats_rev AS r FROM courses WHERE id = ?').bind(cid).first<{ r: number }>())?.r ?? 0;
    const revBefore = await rev();

    expect((await call('DELETE', '/me', { headers: await bearer(s) })).status).toBe(204);

    for (const c of [cid, other.cid]) expect(await row(c, s.id)).toMatchObject({ student_no: null, student_no_state: null });
    const dflt = await d1.prepare('SELECT default_student_no AS d FROM users WHERE id = ?').bind(s.id).first<{ d: string | null }>();
    expect(dflt?.d).toBeNull();
    expect(await rev()).toBeGreaterThan(revBefore);
    expect(await exportCsv()).not.toContain('D900');
    expect(JSON.stringify(await members(cid, h))).not.toContain('D900');
    const left = await d1.prepare(`SELECT COUNT(*) AS n FROM course_members WHERE student_no = 'D900'`).first<{ n: number }>();
    expect(left?.n).toBe(0);
  });
});

describe('re-joining keeps the state of an unchanged number', () => {
  it('a confirmed number that is re-sent as a claim by the same member stays confirmed', async () => {
    const { cid, code, h } = await setup();
    const a = await joiner(code, 'S950');
    await call('PATCH', `/courses/${cid}/members/${a.id}/student-no`, { body: {}, headers: h });
    expect((await call('POST', `/courses/${cid}/leave`, { headers: await bearer(a) })).status).toBe(204);
    expect((await call('POST', '/courses/join', { body: { code }, headers: await bearer(a) })).status).toBe(201);
    expect(await row(cid, a.id)).toMatchObject({ student_no: 'S950', student_no_state: 'confirmed', status: 'active' });
  });

  it('a number given to someone else while the student was away does not block the rejoin', async () => {
    const { cid, code, h } = await setup();
    const a = await joiner(code, 'S960');
    expect((await call('POST', `/courses/${cid}/leave`, { headers: await bearer(a) })).status).toBe(204);
    const b = await createUser();
    const commit = (await importCsv(cid, h, `name,email,student_no\nB,${b.email},S960`)).commit;
    expect(commit.status).toBe(200);
    // Joining again: S960 is B's now, so A comes back without a number instead of failing.
    expect((await call('POST', '/courses/join', { body: { code }, headers: await bearer(a) })).status).toBe(201);
    expect(await row(cid, a.id)).toMatchObject({ student_no: null, student_no_state: null, status: 'active' });
    expect(await row(cid, b.id)).toMatchObject({ student_no: 'S960', student_no_state: 'confirmed' });
  });
});

describe('a number in conflict gets no third holder', () => {
  it('manual add with a number two rows share in conflict is refused', async () => {
    const { cid, code, h } = await setup();
    await joiner(code, 'S970');
    expect((await importCsv(cid, h, `name,email,student_no\nReal,${fresh()},S970`)).commit.status).toBe(200);
    const res = await call('POST', `/courses/${cid}/members`, { body: { email: fresh(), student_no: 'S970' }, headers: h });
    expect(res.status).toBe(400);
    expect(await errCode(res)).toBe('common.errValidation');
  });

  it('only the first page carries the conflict count', async () => {
    const { cid, code, h } = await setup();
    await joiner(code, 'S980');
    await joiner(code, 'S981');
    expect((await importCsv(cid, h, `name,email,student_no\nX,${fresh()},S980`)).commit.status).toBe(200);
    const first = await (
      await call('GET', `/courses/${cid}/members?limit=1`, { headers: h })
    ).json<{ next_cursor: string; student_no_conflicts: number }>();
    expect(first.student_no_conflicts).toBe(2);
    const next = await (
      await call('GET', `/courses/${cid}/members?limit=1&cursor=${encodeURIComponent(first.next_cursor)}`, { headers: h })
    ).json<{ student_no_conflicts: number }>();
    expect(next.student_no_conflicts).toBe(0);
  });
});

/** A claimant and a roster row (never signed in) in conflict over [no]. */
async function conflicted(no: string, fileNo = no) {
  const c = await setup();
  const claimant = await joiner(c.code, no);
  const email = fresh();
  expect((await importCsv(c.cid, c.h, `name,email,student_no\nReal,${email},${fileNo}`)).commit.status).toBe(200);
  const listed = await userId(email);
  for (const id of [claimant.id, listed]) expect(await row(c.cid, id)).toMatchObject({ student_no_state: 'conflict' });
  return { ...c, claimant, listed, email };
}
const patchNo = (cid: string, uid: string, h: Record<string, string>, body: unknown) =>
  call('PATCH', `/courses/${cid}/members/${uid}/student-no`, { body, headers: h });

describe('a conflict ends when only one holder is left (SDD §22.69)', () => {
  it.each([null, 'T1009'])('the claimant’s number becomes %s: the roster row is confirmed', async (student_no) => {
    const c = await conflicted('T1001');
    expect((await patchNo(c.cid, c.claimant.id, c.h, { student_no })).status).toBe(200);
    expect(await row(c.cid, c.listed)).toMatchObject({ student_no: 'T1001', student_no_state: 'confirmed' });
  });

  it('the roster row’s number changes: the self-typed one is a claim again, for staff to confirm', async () => {
    const c = await conflicted('T1002');
    expect((await patchNo(c.cid, c.listed, c.h, { student_no: 'T1003' })).status).toBe(200);
    expect(await row(c.cid, c.claimant.id)).toMatchObject({ student_no: 'T1002', student_no_state: 'claimed' });
    expect((await patchNo(c.cid, c.claimant.id, c.h, {})).status).toBe(200);
    expect(await row(c.cid, c.claimant.id)).toMatchObject({ student_no_state: 'confirmed' });
  });

  it('removed by staff, or leaving', async () => {
    const a = await conflicted('T1004');
    expect((await call('DELETE', `/courses/${a.cid}/members/${a.listed}`, { headers: a.h })).status).toBe(204);
    expect(await row(a.cid, a.claimant.id)).toMatchObject({ student_no_state: 'claimed' });
    const b = await conflicted('T1005');
    expect((await call('POST', `/courses/${b.cid}/leave`, { headers: await bearer(b.claimant) })).status).toBe(204);
    expect(await row(b.cid, b.listed)).toMatchObject({ student_no_state: 'confirmed' });
  });

  it('two or more left stay in conflict', async () => {
    const c = await conflicted('T1006');
    const third = fresh();
    expect((await importCsv(c.cid, c.h, `name,email,student_no\nThird,${third},T1006`)).commit.status).toBe(200);
    expect((await call('DELETE', `/courses/${c.cid}/members/${c.listed}`, { headers: c.h })).status).toBe(204);
    for (const id of [c.claimant.id, await userId(third)]) expect(await row(c.cid, id)).toMatchObject({ student_no_state: 'conflict' });
  });

  it('two of three leaving at once: the last one is settled', async () => {
    const c = await conflicted('T1007');
    const email = fresh();
    await importCsv(c.cid, c.h, `name,email,student_no\nThird,${email},T1007`);
    const third = await userId(email);
    const done = await Promise.all([c.claimant.id, third].map((id) => call('DELETE', `/courses/${c.cid}/members/${id}`, { headers: c.h })));
    expect(done.map((r) => r.status)).toEqual([204, 204]);
    expect(await row(c.cid, c.listed)).toMatchObject({ student_no_state: 'confirmed' });
  });

  it('a removal that meets an import making the number a conflict still settles it', async () => {
    const { cid, code, h } = await setup();
    const a = await joiner(code, 'T1008');
    const listed = await createUser();
    await d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, status, created_at) VALUES (?, ?, 'student', 9, 'import', 'active', 1)`,
      )
      .bind(cid, listed.id)
      .run();
    // What the import writes, held open while the removal comes.
    const other = await transaction();
    await other.run(`SELECT pg_advisory_xact_lock(hashtextextended($1::text, 0))`, [`roster:${cid}`]);
    await other.run(`UPDATE course_members SET student_no_state = 'conflict' WHERE course_id = $1 AND user_id = $2`, [cid, a.id]);
    await other.run(`UPDATE course_members SET student_no = 'T1008', student_no_state = 'conflict' WHERE course_id = $1 AND user_id = $2`, [
      cid,
      listed.id,
    ]);
    const removal = call('DELETE', `/courses/${cid}/members/${a.id}`, { headers: h });
    await blocked();
    await other.commit();
    expect((await removal).status).toBe(204);
    expect(await row(cid, a.id)).toMatchObject({ status: 'removed' });
    expect(await row(cid, listed.id)).toMatchObject({ student_no_state: 'confirmed' });
  });

  it('an account deletion', async () => {
    const c = await conflicted('T1010');
    expect((await call('DELETE', '/me', { headers: await bearer(c.claimant) })).status).toBe(204);
    expect(await row(c.cid, c.listed)).toMatchObject({ student_no: 'T1010', student_no_state: 'confirmed' });
  });

  it('an invitation nobody claimed in time', async () => {
    const c = await conflicted('T1011');
    await d1.prepare('UPDATE users SET invite_expires_at = 1 WHERE id = ?').bind(c.listed).run();
    expect(await deleteExpiredInvitation(env, c.listed, 'cron')).toBe('deleted');
    expect(await row(c.cid, c.claimant.id)).toMatchObject({ student_no_state: 'claimed' });
  });

  it('the two holders are one person’s accounts and are merged: the roster gave the number', async () => {
    const c = await conflicted('T1012');
    await mergeData(env, c.claimant.id, c.listed, {});
    expect(await row(c.cid, c.claimant.id)).toMatchObject({ student_no: 'T1012', student_no_state: 'confirmed', status: 'active' });
  });

  it('a merge that gives up a number frees the other holder', async () => {
    const c = await conflicted('T1013');
    const second = await joiner(c.code, 'T1014');
    await mergeData(env, second.id, c.claimant.id, {});
    const merged = await row(c.cid, second.id);
    expect(merged).toMatchObject({ student_no: 'T1014', student_no_state: 'claimed' });
    expect(await row(c.cid, c.listed)).toMatchObject({ student_no_state: 'confirmed' });
  });

  it('restored: refused while the number is held, else back with a settled state', async () => {
    const c = await conflicted('T1015');
    await call('DELETE', `/courses/${c.cid}/members/${c.listed}`, { headers: c.h });
    const restore = () => call('POST', `/courses/${c.cid}/members/${c.listed}/restore`, { headers: c.h, body: {} });
    expect((await restore()).status).toBe(400);
    await patchNo(c.cid, c.claimant.id, c.h, { student_no: null });
    expect((await restore()).status).toBe(200);
    expect(await row(c.cid, c.listed)).toMatchObject({ student_no: 'T1015', student_no_state: 'confirmed', status: 'active' });
  });
});

describe('a student sees the state of their own number', () => {
  type Own = { my_student_no?: string | null; my_student_no_state?: string | null };
  const detail = async (cid: string, h: Record<string, string>, qs = '') =>
    (await call('GET', `/courses/${cid}${qs}`, { headers: h })).json<Own>();

  it('live, their own only, and nothing for staff', async () => {
    const c = await conflicted('U1001');
    const [mine, none] = [await bearer(c.claimant), await bearer(await joiner(c.code, null))];
    for (const qs of ['', '?open=true']) {
      expect(await detail(c.cid, mine, qs)).toMatchObject({ my_student_no: 'U1001', my_student_no_state: 'conflict' });
      expect(await detail(c.cid, none, qs)).toMatchObject({ my_student_no: null, my_student_no_state: null });
      const staff = await detail(c.cid, c.h, qs);
      expect(staff).not.toHaveProperty('my_student_no');
      expect(staff).not.toHaveProperty('my_student_no_state');
    }
    // Settled for the other one: both read the new state at once, though the course detail is cached.
    await patchNo(c.cid, c.listed, c.h, {});
    expect(await detail(c.cid, mine)).toMatchObject({ my_student_no: null, my_student_no_state: null });
    await patchNo(c.cid, c.claimant.id, c.h, { student_no: 'U1002' });
    expect(await detail(c.cid, mine)).toMatchObject({ my_student_no: 'U1002', my_student_no_state: 'confirmed' });
  });
});

describe('numbers that differ only in letter case are one number', () => {
  it('joining with a held one joins without it; re-joining keeps the confirmed spelling', async () => {
    const { cid, code, h } = await setup();
    const a = await joiner(code, 'b1');
    const b = await joiner(code, 'B1');
    expect(await row(cid, a.id)).toMatchObject({ student_no: 'b1', student_no_state: 'claimed' });
    expect(await row(cid, b.id)).toMatchObject({ student_no: null });
    await patchNo(cid, a.id, h, {});
    await call('POST', `/courses/${cid}/leave`, { headers: await bearer(a) });
    await call('POST', '/courses/join', { body: { code, student_no: 'B1' }, headers: await bearer(a) });
    expect(await row(cid, a.id)).toMatchObject({ student_no: 'b1', student_no_state: 'confirmed', status: 'active' });
  });

  it('manual add and set refuse a held one; a member’s own takes the new spelling', async () => {
    const { cid, code, h } = await setup();
    const a = await joiner(code, 'b2');
    const b = await joiner(code, null);
    expect((await call('POST', `/courses/${cid}/members`, { body: { email: fresh(), student_no: 'B2' }, headers: h })).status).toBe(400);
    expect((await patchNo(cid, b.id, h, { student_no: 'B2' })).status).toBe(400);
    expect((await patchNo(cid, a.id, h, { student_no: 'B2' })).status).toBe(200);
    expect(await row(cid, a.id)).toMatchObject({ student_no: 'B2', student_no_state: 'confirmed' });
  });

  it('import: another person’s is a conflict, and confirming one clears the other', async () => {
    const c = await conflicted('b3', 'B3');
    expect(await row(c.cid, c.claimant.id)).toMatchObject({ student_no: 'b3' });
    expect((await patchNo(c.cid, c.listed, c.h, {})).status).toBe(200);
    expect(await row(c.cid, c.listed)).toMatchObject({ student_no: 'B3', student_no_state: 'confirmed' });
    expect(await row(c.cid, c.claimant.id)).toMatchObject({ student_no: null, student_no_state: null });
  });

  it('import: a member’s own is confirmed, in the file’s spelling', async () => {
    const { cid, code, h } = await setup();
    const a = await joiner(code, 'b4');
    expect((await importCsv(cid, h, `name,email,student_no\nA,${a.email},B4`)).commit.status).toBe(200);
    expect(await row(cid, a.id)).toMatchObject({ student_no: 'B4', student_no_state: 'confirmed' });
  });

  it('import: twice in the file, or already confirmed, is a duplicate', async () => {
    const { cid, h } = await setup();
    await call('POST', `/courses/${cid}/members`, { body: { email: fresh(), student_no: 'b5' }, headers: h });
    const { p } = await importCsv(cid, h, `name,email,student_no\nA,${fresh()},b6\nB,${fresh()},B6\nC,${fresh()},B5`);
    expect(p.rows.map((r) => r.error)).toEqual([undefined, 'roster.validation.duplicateStudentNo', 'roster.validation.duplicateStudentNo']);
  });

  it('the index refuses a second one, whatever the case, except in conflict', async () => {
    const { cid, code } = await setup();
    const [a, b] = [await joiner(code, 'b7'), await joiner(code, null)];
    const set = (state: string) =>
      d1
        .prepare(`UPDATE course_members SET student_no = 'B7', student_no_state = ? WHERE course_id = ? AND user_id = ?`)
        .bind(state, cid, b.id)
        .run();
    await expect(set('claimed')).rejects.toThrow();
    await set('conflict');
    expect(await row(cid, a.id)).toMatchObject({ student_no: 'b7' });
  });
});

describe('a number the file holds twice (SDD §22.69)', () => {
  const DUP = 'roster.validation.duplicateStudentNo';
  const shown = (p: Preview) => p.rows.map((r) => [r.status, r.error, r.claim_conflict?.user_id]);

  it.each(['member first', 'new person first'])(
    'a member’s row and a new person’s: the new row fails, the rest is added (%s)',
    async (order) => {
      const { cid, code, h } = await setup();
      const m = await joiner(code, 'w1001');
      const [twin, other] = [fresh(), fresh()];
      const both = [`M,${m.email},W1001`, `Twin,${twin},w1001`];
      if (order !== 'member first') both.reverse();
      const { p, commit } = await importCsv(cid, h, ['name,email,student_no', ...both, `Other,${other},W1002`].join('\n'));
      const expected = [
        ['already_member', undefined, undefined],
        ['error', DUP, undefined],
      ];
      if (order !== 'member first') expected.reverse();
      expect(shown(p)).toEqual([...expected, ['new_account', undefined, undefined]]);
      expect(p.summary).toMatchObject({ already_members: 1, errors: 1, new_accounts: 1, claim_conflicts: 0 });
      expect(commit.status).toBe(200);
      expect(await commit.json()).toMatchObject({ added: 1 });
      expect(await row(cid, m.id)).toMatchObject({ student_no: 'W1001', student_no_state: 'confirmed' });
      expect(await userId(twin)).toBe('');
      expect(await row(cid, await userId(other))).toMatchObject({ student_no: 'W1002', student_no_state: 'confirmed' });
    },
  );

  it('a member’s claim is still a conflict when their own row has no number, or another one', async () => {
    const { cid, code, h } = await setup();
    const [a, b] = [await joiner(code, 'W1003'), await joiner(code, 'W1004')];
    const { p, commit } = await importCsv(
      cid,
      h,
      `name,email,student_no\nA,${a.email},\nB,${b.email},W1005\nC,${fresh()},W1003\nD,${fresh()},W1004`,
    );
    expect(shown(p)).toEqual([
      ['already_member', undefined, undefined],
      ['already_member', undefined, undefined],
      ['new_account', undefined, a.id],
      ['new_account', undefined, b.id],
    ]);
    expect(commit.status).toBe(200);
  });

  it('the other row may be in error itself; the same person’s second row does not fail their first', async () => {
    const { t, cid, h } = await setup();
    const [x, y, z] = [fresh(), fresh(), fresh()];
    const { p } = await importCsv(
      cid,
      h,
      [
        'name,email,student_no',
        `X,${x},W1006`,
        `Bad,not-an-email,w1006`,
        `Y,${y},W1007`,
        `T,${t.email},W1007`,
        `Z,${z},W1008`,
        `Z,${z},W1008`,
        `Z,${z},W1009`,
      ].join('\n'),
    );
    expect(shown(p).map(([status, error]) => [status, error])).toEqual([
      ['error', DUP],
      ['error', 'roster.validation.invalidEmail'],
      ['error', DUP],
      ['error', 'roster.validation.isStaff'],
      ['new_account', undefined],
      ['error', DUP],
      ['error', 'roster.validation.duplicateEmail'],
    ]);
  });

  it('a claim that appears after the preview does not refuse the commit', async () => {
    const { cid, code, h } = await setup();
    const m = await joiner(code, null);
    const real = fresh();
    const p = await (
      await call('POST', `/courses/${cid}/roster-imports`, {
        body: { csv: `name,email,student_no\nM,${m.email},W1010\nTwin,${fresh()},W1010\nReal,${real},W1011` },
        headers: h,
      })
    ).json<Preview>();
    expect(p.rows.map((r) => r.status)).toEqual(['already_member', 'error', 'new_account']);
    await d1
      .prepare(`UPDATE course_members SET student_no = 'w1010', student_no_state = 'claimed' WHERE course_id = ? AND user_id = ?`)
      .bind(cid, m.id)
      .run();
    const late = await joiner(code, 'w1011');
    expect((await call('POST', `/roster-imports/${p.import_id}/commit`, { headers: h })).status).toBe(200);
    expect(await row(cid, m.id)).toMatchObject({ student_no: 'W1010', student_no_state: 'confirmed' });
    expect(await row(cid, late.id)).toMatchObject({ student_no_state: 'conflict' });
    expect(await row(cid, await userId(real))).toMatchObject({ student_no: 'W1011', student_no_state: 'conflict' });
  });
});

describe('where a number came from (SDD §22.69)', () => {
  const origin = async (cid: string, uid: string) =>
    (
      await d1
        .prepare('SELECT student_no_from_roster AS r FROM course_members WHERE course_id = ? AND user_id = ?')
        .bind(cid, uid)
        .first<{ r: number | null }>()
    )?.r;
  const add = async (cid: string, h: Record<string, string>, student_no: string | null) => {
    const res = await call('POST', `/courses/${cid}/members`, {
      body: { email: fresh(), ...(student_no === null ? {} : { student_no }) },
      headers: h,
    });
    expect(res.status).toBe(201);
    return (await res.json<{ user_id: string }>()).user_id;
  };
  const leave = async (cid: string, u: Awaited<ReturnType<typeof joiner>>) => {
    expect((await call('POST', `/courses/${cid}/leave`, { headers: await bearer(u) })).status).toBe(204);
  };
  const rejoin = async (code: string, u: Awaited<ReturnType<typeof joiner>>) => {
    expect((await call('POST', '/courses/join', { body: { code }, headers: await bearer(u) })).status).toBe(201);
  };

  it('typed at joining, given by staff, by a file; none without a number', async () => {
    const { cid, code, h } = await setup();
    const typed = await joiner(code, 'X1001');
    expect(await origin(cid, typed.id)).toBe(0);
    expect(await origin(cid, (await joiner(code, null)).id)).toBeNull();
    expect(await origin(cid, await add(cid, h, 'X1002'))).toBe(1);
    expect(await origin(cid, await add(cid, h, null))).toBeNull();
    const [withNo, without] = [fresh(), fresh()];
    await importCsv(cid, h, `name,email,student_no\nA,${withNo},X1003\nB,${without},`);
    expect(await origin(cid, await userId(withNo))).toBe(1);
    expect(await origin(cid, await userId(without))).toBeNull();
    // The file says the same as the student.
    await importCsv(cid, h, `name,email,student_no\nT,${typed.email},X1001`);
    expect(await origin(cid, typed.id)).toBe(1);
  });

  it('staff confirm, set and clear; the claimant who gives way has none', async () => {
    const c = await conflicted('X1004');
    expect([await origin(c.cid, c.claimant.id), await origin(c.cid, c.listed)]).toEqual([0, 1]);
    await patchNo(c.cid, c.claimant.id, c.h, {});
    expect([await origin(c.cid, c.claimant.id), await origin(c.cid, c.listed)]).toEqual([1, null]);
    await patchNo(c.cid, c.listed, c.h, { student_no: 'X1005' });
    expect(await origin(c.cid, c.listed)).toBe(1);
    await patchNo(c.cid, c.listed, c.h, { student_no: null });
    expect(await origin(c.cid, c.listed)).toBeNull();
  });

  it('re-joining: a confirmed number stays the roster’s, another one is typed, none is none', async () => {
    const { cid, code, h } = await setup();
    const u = await joiner(code, 'X1006');
    await patchNo(cid, u.id, h, {});
    await leave(cid, u);
    await rejoin(code, u);
    expect(await origin(cid, u.id)).toBe(1);
    await leave(cid, u);
    await d1.prepare(`UPDATE users SET default_student_no = 'X1007' WHERE id = ?`).bind(u.id).run();
    await rejoin(code, u);
    expect(await origin(cid, u.id)).toBe(0);
    await leave(cid, u);
    // Back through a file: its number, or none.
    await importCsv(cid, h, `name,email,student_no\nU,${u.email},X1008`);
    expect(await origin(cid, u.id)).toBe(1);
    await leave(cid, u);
    await importCsv(cid, h, `name,email,student_no\nU,${u.email},`);
    expect(await origin(cid, u.id)).toBeNull();
  });

  it('an account deletion clears it', async () => {
    const { cid, code } = await setup();
    const u = await joiner(code, 'X1009');
    expect((await call('DELETE', '/me', { headers: await bearer(u) })).status).toBe(204);
    expect(await origin(cid, u.id)).toBeNull();
  });

  it('a merge that puts a typed number on the roster’s row: left alone in a conflict, it is a claim again', async () => {
    const { cid, code, h } = await setup();
    const person = await joiner(code, 'X1010');
    const schoolMail = `s-${crypto.randomUUID()}@school.edu.tw`;
    await importCsv(cid, h, `name,email,student_no\nP,${schoolMail},`);
    const school = await userId(schoolMail);
    await mergeData(env, person.id, school, {});
    expect(await row(cid, person.id)).toMatchObject({ student_no: 'X1010', student_no_state: 'claimed' });
    expect(await origin(cid, person.id)).toBe(0);
    const email = fresh();
    await importCsv(cid, h, `name,email,student_no\nReal,${email},X1010`);
    const real = await userId(email);
    expect(await row(cid, person.id)).toMatchObject({ student_no_state: 'conflict' });
    await patchNo(cid, real, h, { student_no: 'X1011' });
    expect(await row(cid, person.id)).toMatchObject({ student_no: 'X1010', student_no_state: 'claimed' });
  });

  it('a merge of two rows with one number: the roster’s if either was', async () => {
    const c = await conflicted('X1012');
    await mergeData(env, c.claimant.id, c.listed, {});
    expect(await origin(c.cid, c.claimant.id)).toBe(1);
  });

  it.each([
    ['confirmed', 'join_code', 1],
    ['claimed', 'import', 0],
    ['conflict', 'import', 1],
    ['conflict', 'join_code', 0],
  ])('a merge records it where it was unknown: %s, joined by %s', async (state, via, expected) => {
    const { cid, code } = await setup();
    const [a, b] = [await joiner(code, 'X1018'), await joiner(code, null)];
    await d1
      .prepare(
        'UPDATE course_members SET student_no_from_roster = NULL, student_no_state = ?, joined_via = ? WHERE course_id = ? AND user_id = ?',
      )
      .bind(state, via, cid, a.id)
      .run();
    await mergeData(env, b.id, a.id, {});
    expect(await row(cid, b.id)).toMatchObject({ student_no: 'X1018' });
    expect(await origin(cid, b.id)).toBe(expected);
  });

  it('restored alone: a merged row’s typed number is a claim', async () => {
    const c = await conflicted('X1013');
    // As a merge leaves it: the roster's row, the student's number.
    await d1
      .prepare(`UPDATE course_members SET joined_via = 'import' WHERE course_id = ? AND user_id = ?`)
      .bind(c.cid, c.claimant.id)
      .run();
    await call('DELETE', `/courses/${c.cid}/members/${c.claimant.id}`, { headers: c.h });
    await patchNo(c.cid, c.listed, c.h, { student_no: null });
    expect((await call('POST', `/courses/${c.cid}/members/${c.claimant.id}/restore`, { headers: c.h, body: {} })).status).toBe(200);
    expect(await row(c.cid, c.claimant.id)).toMatchObject({ student_no: 'X1013', student_no_state: 'claimed', status: 'active' });
  });

  it('unknown (a row from before, or the previous Worker): how the member joined decides', async () => {
    const [x, y] = [await conflicted('X1014'), await conflicted('X1015')];
    for (const c of [x, y])
      await d1.prepare('UPDATE course_members SET student_no_from_roster = NULL WHERE course_id = ?').bind(c.cid).run();
    await patchNo(x.cid, x.claimant.id, x.h, { student_no: null });
    expect(await row(x.cid, x.listed)).toMatchObject({ student_no_state: 'confirmed' });
    await patchNo(y.cid, y.listed, y.h, { student_no: null });
    expect(await row(y.cid, y.claimant.id)).toMatchObject({ student_no_state: 'claimed' });
    // A claim is always typed, so a row merged before the column existed is told apart when its conflict begins.
    const { cid, code, h } = await setup();
    const old = await joiner(code, 'X1016');
    await d1
      .prepare(`UPDATE course_members SET student_no_from_roster = NULL, joined_via = 'import' WHERE course_id = ? AND user_id = ?`)
      .bind(cid, old.id)
      .run();
    await importCsv(cid, h, `name,email,student_no\nReal,${fresh()},X1016`);
    expect(await origin(cid, old.id)).toBe(0);
  });

  it('is in no answer', async () => {
    const c = await conflicted('X1017');
    for (const [path, h] of [
      [`/courses/${c.cid}/members`, c.h],
      [`/courses/${c.cid}`, await bearer(c.claimant)],
    ] as const) {
      const res = await call('GET', path, { headers: h });
      expect(res.status).toBe(200);
      expect(await res.text()).not.toContain('from_roster');
    }
  });
});
