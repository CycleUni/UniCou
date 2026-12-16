/** One student, two accounts (SDD §22.37): joining by code beside an invitation, suspected duplicates, refused merges. */
import { env } from 'cloudflare:workers';
import { describe, expect, it, vi } from 'vitest';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { handleUniAuthEvents, type UniAuthEventMessage } from '../../src/queues/uniauthEvents';
import { configDocument } from '../../src/routes/system';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createCourse, createUser, type TestUser } from '../helpers/fixtures';

let codes = 0;
const newCode = () => `DUPQA${'ABCDEFGHJK'[codes++] ?? 'Z'}`;

async function course() {
  const teacher = await createUser({ role: 'teacher' });
  const code = newCode();
  const cid = await createCourse(teacher, { joinCode: code });
  return { teacher, cid, code, headers: await bearer(teacher) };
}

const run = (q: string, ...args: unknown[]) =>
  env.UNICOU_DB.prepare(q)
    .bind(...args)
    .run();

async function enrol(cid: string, user: TestUser, seat: number, studentNo: string | null, name?: string) {
  await addMember(cid, user, 'student', seat);
  await run('UPDATE course_members SET student_no = ? WHERE course_id = ? AND user_id = ?', studentNo, cid, user.id);
  if (name !== undefined) await run('UPDATE users SET display_name = ? WHERE id = ?', name, user.id);
}

const join = async (
  user: TestUser,
  code: string,
  body: Record<string, unknown> = {},
  headers: Record<string, string> = {},
  e = testEnv(),
) => call('POST', '/courses/join', { body: { code, ...body }, headers: { ...(await bearer(user)), ...headers }, env: e });

const memberRow = (cid: string, uid: string) =>
  env.UNICOU_DB.prepare('SELECT student_no FROM course_members WHERE course_id = ? AND user_id = ?')
    .bind(cid, uid)
    .first<{ student_no: string | null }>();

interface Member {
  user_id: string;
  duplicates: { user_id: string; reason: string; email: string; activated: boolean }[];
  merge_refused: { reason: string; at: number } | null;
}
async function roster(cid: string, headers: Record<string, string>, query = '') {
  const body = await (await call('GET', `/courses/${cid}/members${query}`, { headers })).json<{ results: Member[] }>();
  return new Map(body.results.map((m) => [m.user_id, m]));
}

describe('joining by code with a student number', () => {
  it('a number with an unclaimed invitation is not joined beside it; only the mail domain is given', async () => {
    const { cid, code } = await course();
    const invited = await createUser({ activated: false, email: `secret.name-${crypto.randomUUID()}@school.edu.tw` });
    await enrol(cid, invited, 1, 'B1090001');
    const personal = await createUser();

    const res = await join(personal, code, { student_no: ' b1090001 ' });
    expect(res.status).toBe(409);
    const text = await res.clone().text();
    expect(await res.json()).toEqual({ error: { code: 'courses.errClaimInvitation', email_domain: 'school.edu.tw' } });
    expect(text).not.toContain('secret.name');
    expect(await memberRow(cid, personal.id)).toBeNull();
  });

  it('the profile’s default number is checked too, so an older App cannot make the duplicate', async () => {
    const { cid, code } = await course();
    await enrol(cid, await createUser({ activated: false }), 1, 'S42');
    const personal = await createUser();
    await run("UPDATE users SET default_student_no = 'S42' WHERE id = ?", personal.id);
    expect(await errCode(await join(personal, code))).toBe('courses.errClaimInvitation');
  });

  it('probing numbers is limited like guessing codes', async () => {
    const { cid, code } = await course();
    await enrol(cid, await createUser({ activated: false }), 1, 'P1');
    const prober = await createUser();
    const limited = testEnv({ RATE_LIMIT_IN_TEST: '1' });
    for (let i = 0; i < 10; i++) expect((await join(prober, code, { student_no: 'P1' }, {}, limited)).status).toBe(409);
    expect((await join(prober, code, { student_no: 'P2' }, {}, limited)).status).toBe(429);
  });

  it('joins with the number and remembers it; a number already in use joins without it', async () => {
    const { cid, code } = await course();
    const holder = await createUser();
    await enrol(cid, holder, 1, 'A1');
    const fresh = await createUser();
    expect((await join(fresh, code, { student_no: 'A2' })).status).toBe(201);
    expect(await memberRow(cid, fresh.id)).toEqual({ student_no: 'A2' });
    expect(await env.UNICOU_DB.prepare('SELECT default_student_no FROM users WHERE id = ?').bind(fresh.id).first()).toEqual({
      default_student_no: 'A2',
    });

    const second = await createUser();
    expect((await join(second, code, { student_no: 'A1' })).status).toBe(201);
    expect(await memberRow(cid, second.id)).toEqual({ student_no: null });

    // A number already on the profile (e.g. from school sign-in) is not replaced by what was typed.
    const third = await createUser();
    await run("UPDATE users SET default_student_no = 'KEEP1' WHERE id = ?", third.id);
    expect((await join(third, code, { student_no: 'A1' })).status).toBe(201);
    expect(await env.UNICOU_DB.prepare('SELECT default_student_no FROM users WHERE id = ?').bind(third.id).first()).toEqual({
      default_student_no: 'KEEP1',
    });
  });

  it('is required from the configured App version on; older Apps and teachers join without', async () => {
    const { code } = await course();
    const e = testEnv({ JOIN_STUDENT_NO_MIN_APP_VERSION: '0.2.0' });
    const current = { 'X-UniCou-App': 'ios/0.2.0+7' };
    const res = await join(await createUser(), code, {}, current, e);
    expect(res.status).toBe(400);
    expect(await res.json()).toMatchObject({ error: { fields: { student_no: 'courses.validation.studentNoRequired' } } });
    expect((await join(await createUser(), code, { student_no: 'R1' }, current, e)).status).toBe(201);
    expect((await join(await createUser(), code, {}, { 'X-UniCou-App': 'ios/0.1.9+6' }, e)).status).toBe(201);
    expect((await join(await createUser(), code, {}, {}, e)).status).toBe(201);
    expect((await join(await createUser({ role: 'teacher' }), code, {}, current, e)).status).toBe(201);
    expect((await join(await createUser(), code, {}, current, testEnv({ JOIN_STUDENT_NO_MIN_APP_VERSION: '' }))).status).toBe(201);
  });
});

describe('suspected duplicates on the roster', () => {
  it('flags the same student number, and the same name when a number is missing; across pages', async () => {
    const { cid, code, headers } = await course();
    const holder = await createUser();
    await enrol(cid, holder, 1, 'A1', 'Wang');
    const twin = await createUser();
    expect((await join(twin, code, { student_no: 'a1' })).status).toBe(201);
    const named = await createUser({ activated: false });
    await enrol(cid, named, 3, 'C3', 'Chen Mei');
    const blank = await createUser();
    await enrol(cid, blank, 4, null, 'chen mei ');
    // Same name, different numbers: two people.
    const a = await createUser();
    const b = await createUser();
    await enrol(cid, a, 5, 'D1', 'Lin');
    await enrol(cid, b, 6, 'D2', 'Lin');

    const all = await roster(cid, headers);
    expect(all.get(holder.id)?.duplicates).toEqual([expect.objectContaining({ user_id: twin.id, reason: 'student_no' })]);
    expect(all.get(twin.id)?.duplicates).toEqual([expect.objectContaining({ user_id: holder.id, reason: 'student_no' })]);
    expect(all.get(blank.id)?.duplicates).toEqual([
      expect.objectContaining({ user_id: named.id, reason: 'name', activated: false, email: named.email }),
    ]);
    expect(all.get(a.id)?.duplicates).toEqual([]);
    expect(all.get(b.id)?.duplicates).toEqual([]);

    const first = await roster(cid, headers, '?limit=1');
    expect(first.size).toBe(1);
    expect(first.get(holder.id)?.duplicates).toHaveLength(1);
  });

  it('students cannot read the roster', async () => {
    const { cid } = await course();
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    expect((await call('GET', `/courses/${cid}/members`, { headers: await bearer(s) })).status).toBe(403);
  });
});

describe('a refused account merge', () => {
  const merged = (requestId: string, from: string, to: string): MessageBatch => {
    const body: UniAuthEventMessage = {
      type: 'account.merged',
      requestId,
      fromUserId: from,
      toUserId: to,
      eventId: crypto.randomUUID(),
      at: Date.now(),
    };
    return {
      queue: 'uniauth-events-unicou',
      messages: [{ body, ack: () => undefined, retry: () => undefined }],
    } as unknown as MessageBatch;
  };

  it('is shown to course staff with its reason', async () => {
    const { cid, headers } = await course();
    const one = await createUser();
    const two = await createUser();
    await enrol(cid, one, 1, 'M1');
    await enrol(cid, two, 2, null);
    // Refused: one of them is staff in a course where the other is a student.
    const elsewhere = await createCourse(await createUser({ role: 'teacher' }), { joinCode: null });
    await addMember(elsewhere, one, 'student');
    await addMember(elsewhere, two, 'ta');
    const ackMerge = vi.fn().mockResolvedValue({ ok: true, data: { status: 'failed' } });
    const e = testEnv({ UNICOU_AUTH: { ackMerge } as unknown as UniAuthRpc });
    const requestId = crypto.randomUUID();
    await handleUniAuthEvents(merged(requestId, two.id, one.id), e);
    await handleUniAuthEvents(merged(requestId, two.id, one.id), e);

    const all = await roster(cid, headers);
    expect(all.get(one.id)?.merge_refused).toMatchObject({ reason: 'auth.errMergeRoleConflict' });
    expect(all.get(two.id)?.merge_refused).toMatchObject({ reason: 'auth.errMergeRoleConflict' });
    expect(await env.UNICOU_DB.prepare('SELECT COUNT(*) AS n FROM merge_refusals WHERE request_id = ?').bind(requestId).first()).toEqual({
      n: 1,
    });
  });

  it('the account centre is linked only when UniAuth holds the accounts', () => {
    const url = 'https://cycleuni.com/account/';
    expect(configDocument(testEnv({ AUTH_BACKEND: 'uniauth', ACCOUNT_CENTER_URL: url })).account_center_url).toBe(url);
    expect(configDocument(testEnv({ AUTH_BACKEND: 'local', ACCOUNT_CENTER_URL: url })).account_center_url).toBe('');
  });
});
