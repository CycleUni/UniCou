/**
 * Statements the account side sends to Postgres: sessions, sign-in through UniAuth, the caller's own pages, notifications, push,
 * the admin console and the jobs (perf-budget.test.ts explains why each one counts). A change that sends more fails here and has to
 * raise the number on purpose; the numbers are printed too (`statements …`).
 */
import { env } from 'cloudflare:workers';
import { createExecutionContext, createMessageBatch, getQueueResult } from 'cloudflare:test';
import { describe, expect, it } from 'vitest';
import { setQueryProbe, withDb } from '../../src/db';
import type { Env } from '../../src/env';
import worker from '../../src/index';
import { assignmentDueReminders } from '../../src/jobs/notifications';
import { studyRemindersJob } from '../../src/jobs/studyReminders';
import { POLICY } from '../../src/lib/policy';
import type { UniAuthRpc, UniAuthUser } from '../../src/lib/uniauth';
import { issueSession } from '../../src/services/accounts/sessions';
import { hashPassword } from '../../src/services/accounts/passwords';
import { notifyMany } from '../../src/services/notify/inbox';
import { call, fakeQueue, testEnv, type CallOpts } from '../helpers/app';
import { bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';
import { clock, createQuestion, liveCourse, playQuestion } from '../helpers/live';
import { linkedSchool, staffDirectory } from '../helpers/staff';
import { settled, shortHints } from '../helpers/statements';
import { d1 } from '../pg';

shortHints();
/** A course tells Home of what happened in it a few seconds later: waited for, or a later test on a busy machine counts it. */
const homeTold = () => new Promise((r) => setTimeout(r, POLICY.LIVE_HOME_HINT_WINDOW_MS + 1000));

async function counted<T>(name: string, send: () => Promise<T>): Promise<{ out: T; statements: number; sent: string[] }> {
  const sent: string[] = [];
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
  try {
    const out = await send();
    console.log(`statements ${name}: ${sent.length}`);
    return { out, statements: sent.length, sent };
  } finally {
    setQueryProbe(undefined);
  }
}

type Run = [method: string, path: string, status: number, budget: number, opts?: CallOpts];

async function within(runs: Run[], headers: Record<string, string>): Promise<void> {
  for (const [method, path, status, budget, opts] of runs) {
    const name = `${method} ${path}`;
    const { out, statements, sent } = await counted(name, () => call(method, path, { ...opts, headers: { ...headers, ...opts?.headers } }));
    expect.soft({ name, status: out.status, statements }, sent.join('\n')).toEqual({ name, status, statements: budget });
  }
}

const inScope = <T>(fn: () => Promise<T>) => withDb(undefined, fn);

const au = (id: string, over: Partial<UniAuthUser> = {}): UniAuthUser => ({
  id,
  email: `${id}@example.com`,
  emailVerified: true,
  username: null,
  displayName: 'Ua',
  givenName: null,
  familyName: null,
  avatarUrl: null,
  locale: 'zh-TW',
  tokenVersion: 0,
  profileVersion: 1,
  hasPassword: true,
  passkeyRequired: false,
  ...over,
});

const uniauth = (rpc: Record<string, unknown>): Env => testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: rpc as unknown as UniAuthRpc });
const says = (data: unknown) => () => Promise.resolve({ ok: true, data });

describe('sessions', () => {
  it('a token refresh', async () => {
    const u = await createUser();
    const s = await issueSession(env, u.id, 0, 'native');
    const refresh = (token: string, e?: Env) =>
      call('POST', '/auth/refresh', { body: { refresh_token: token }, browser: false, ...(e ? { env: e } : {}) });
    // The token with its account and profile; the rotation.
    const local = await counted('POST /auth/refresh', () => refresh(s.refreshToken));
    expect.soft([local.out.status, local.statements]).toEqual([200, 2]);
    const replay = await counted('POST /auth/refresh (replay)', () => refresh(s.refreshToken));
    expect.soft([replay.out.status, replay.statements]).toEqual([200, 2]);

    const [row] = (
      await d1.prepare('SELECT email, display_name FROM users WHERE id = ?').bind(u.id).all<{ email: string; display_name: string }>()
    ).results;
    const same = au(u.id, { email: row?.email ?? '', displayName: row?.display_name ?? '' });
    const e = uniauth({ checkSession: says({ status: 'ok', tokenVersion: 0, user: same, consentsOutdated: false }) });
    const { refresh_token: next } = await local.out.json<{ refresh_token: string }>();
    const shared = await counted('POST /auth/refresh (UniAuth)', () => refresh(next, e));
    expect.soft([shared.out.status, shared.statements]).toEqual([200, 2]);
  });

  it('sign-in through UniAuth', async () => {
    const id = crypto.randomUUID();
    const signIn = (e: Env) => () =>
      call('POST', '/auth/google', { body: { credential: 'id-token-0123456789-abcdef', client: 'native' }, env: e });
    const plain = uniauth({
      signInWithIdToken: says({ user: au(id), consentsRequired: [], ctx: { authTime: Date.now(), amr: ['google'] } }),
      matchSchoolByEmail: says(null),
    });
    const first = await counted('sign-up', signIn(plain));
    expect.soft([first.out.status, first.statements]).toEqual([201, 6]);
    // The account with its profile; the session with its audit row and second factor.
    const again = await counted('sign-in', signIn(plain));
    expect.soft([again.out.status, again.statements]).toEqual([200, 2]);

    const school = await createSchool();
    await d1.prepare('UPDATE schools SET uniauth_id = ?, uniauth_active = 1 WHERE id = ?').bind(`ua-${school}`, school).run();
    const schoolCtx = { authTime: Date.now(), amr: ['school'], schoolId: `ua-${school}`, schoolClaims: { studentNo: 'S1' } };
    const viaSchool = uniauth({ signInWithIdToken: says({ user: au(id), consentsRequired: [], ctx: schoolCtx }) });
    await signIn(viaSchool)();
    const back = await counted('sign-in by school', signIn(viaSchool));
    // What the school said and the school itself are one more.
    expect.soft([back.out.status, back.statements]).toEqual([200, 3]);
  });

  it('password sign-in, proving it again and signing out', async () => {
    const { hash, params } = await hashPassword('correct horse battery');
    const u = await createUser({ passwordHash: hash });
    await d1.prepare('UPDATE users SET password_params = ? WHERE id = ?').bind(params, u.id).run();
    const login = await counted('POST /auth/login', () =>
      call('POST', '/auth/login', { body: { email: u.email, password: 'correct horse battery', client: 'native' }, browser: false }),
    );
    expect.soft([login.out.status, login.statements]).toEqual([200, 3]);
    const { access_token: at, refresh_token: rt } = await login.out.json<{ access_token: string; refresh_token: string }>();
    const headers = { Authorization: `Bearer ${at}` };
    await within([['POST', '/auth/reauth', 200, 4, { body: { provider: 'sso', password: 'correct horse battery' } }]], headers);
    const s = await issueSession(env, u.id, 0, 'native');
    const own = { Authorization: `Bearer ${s.accessToken}` };
    await within([['POST', '/auth/logout', 204, 2, { body: { refresh_token: s.refreshToken } }]], own);
    expect(rt).toBeTruthy();
    await within([['POST', '/auth/logout-all', 204, 2]], await bearer(u));
  });
});

describe('the caller’s own pages', () => {
  it('each page that needs only the signed-in user is one statement', async () => {
    const lc = await liveCourse(1);
    const [student = lc.teacher] = lc.students;
    const headers = await bearer(student);
    const token = `tok_${crypto.randomUUID().replaceAll('-', '')}`;
    await within(
      [
        ['GET', '/notifications', 200, 1],
        ['GET', '/notifications?read=unread&limit=5', 200, 1],
        ['GET', '/notifications/preferences', 200, 1],
        ['PUT', '/notifications/preferences', 200, 2, { body: { push_enabled: false } }],
        ['POST', '/notifications/read-all', 200, 2],
        ['GET', '/me/friends', 200, 1],
        ['GET', '/me/friends/pass', 200, 1],
        ['GET', '/me/blocks', 200, 1],
        ['GET', '/me/passkeys', 200, 1],
        ['GET', '/me/identities', 200, 1],
        ['GET', '/me/calendar-feed', 200, 1],
        ['GET', '/me/question-sets', 200, 1],
        ['GET', '/me/study-reminder', 200, 1],
        ['PUT', '/me/study-reminder', 200, 2, { body: { enabled: true, hour: 20 } }],
        ['GET', '/me/teacher-application', 200, 1],
        ['GET', '/me/study-plan', 200, 2],
        ['GET', '/me/study-plan', 200, 1],
        ['GET', '/me/review/queue', 200, 1],
        ['GET', '/me/review/book', 200, 1],
        ['PATCH', '/me', 200, 3, { body: { default_student_no: 'S1' } }],
        ['PUT', '/me/push-tokens/' + token, 200, 2, { body: { platform: 'ios', app_version: '1.0' } }],
        // The same device again: nothing to write.
        ['PUT', '/me/push-tokens/' + token, 200, 1, { body: { platform: 'ios', app_version: '1.0' } }],
        ['PUT', '/me/push-tokens/' + token, 200, 2, { body: { platform: 'ios', app_version: '1.1' } }],
        ['DELETE', '/me/push-tokens/' + token, 204, 2],
      ],
      headers,
    );
  });

  it('question sets: opening one, and writes without pictures', async () => {
    const [owner, other] = [await bearer(await createUser()), await bearer(await createUser())];
    const items = [{ type: 'text', prompt: 'Q' }];
    const made = await call('POST', '/me/question-sets', { headers: owner, body: { title: 'S', items } });
    const set = `/me/question-sets/${(await made.json<{ id: string }>()).id}`;
    const { token } = await (await call('POST', `${set}/share`, { headers: owner, body: {} })).json<{ token: string }>();
    await within(
      [
        ['GET', set, 200, 1],
        ['PATCH', set, 200, 5, { body: { rev: 0, items } }],
        ['POST', `${set}/items`, 201, 5, { body: { items } }],
        ['PUT', `${set}/progress`, 204, 2, { body: { items: {} } }],
      ],
      owner,
    );
    await within([['POST', '/shared-question-sets/open', 200, 2, { body: { token } }]], other);
  });

  it('a malformed id is refused before it reaches the database', async () => {
    const headers = await bearer(await createUser());
    await within(
      [
        ['GET', '/me/question-sets/a%00b', 404, 1],
        ['POST', '/me/review/items/a%00b', 404, 1, { body: { options: [] } }],
        ['PUT', '/me/push-tokens/a%00b', 404, 1, { body: { platform: 'ios' } }],
      ],
      headers,
    );
  });

  it('a device showing an open question on its lock screen', async () => {
    const lc = await liveCourse(1);
    const [student = lc.teacher] = lc.students;
    const headers = await bearer(student);
    const token = `tok_${crypto.randomUUID().replaceAll('-', '')}`;
    await call('PUT', `/me/push-tokens/${token}`, { headers, body: { platform: 'android' } });
    const q = await createQuestion(lc);
    const { run_no: runNo } = await playQuestion(lc, q);
    await settled();
    await within([['PUT', `/activities/${q.id}/live-activity/${token}`, 200, 3, { body: { run_no: runNo } }]], headers);
    await homeTold();
  });
});

describe('friends, the calendar and files', () => {
  it('friends, their timetable and the public profile', async () => {
    const [a, b] = [await createUser(), await createUser()];
    const name = `u${b.id.replaceAll('-', '').slice(-12)}`;
    await d1.prepare('UPDATE users SET username = ? WHERE id = ?').bind(name, b.id).run();
    const [ha, hb] = [await bearer(a), await bearer(b)];
    await within([['POST', '/me/friends/requests', 200, 4, { body: { username: name } }]], ha);
    expect((await call('POST', `/me/friends/${a.id}/accept`, { headers: hb })).status).toBe(204);
    await within(
      [
        ['GET', `/me/friends/${b.id}/timetable`, 200, 4],
        // Their courses are cached now.
        ['GET', `/me/friends/${b.id}/timetable`, 200, 3],
        ['GET', `/users/@${name}`, 200, 4],
      ],
      ha,
    );
    // Nobody signed in, and one's own profile: no block or friendship to look up.
    await within([['GET', `/users/@${name}`, 200, 1]], {});
    await within([['GET', `/users/@${name}`, 200, 3]], hb);
  });

  it('the calendar link', async () => {
    const u = await createUser();
    const headers = await bearer(u);
    const { out, statements } = await counted('POST /me/calendar-feed', () => call('POST', '/me/calendar-feed', { headers, body: {} }));
    expect.soft([out.status, statements]).toEqual([200, 2]);
    const { url } = await out.json<{ url: string }>();
    const path = new URL(url).pathname.replace('/api/v1', '');
    await within([['GET', path, 200, 4]], {});
  });

  it('an upload', async () => {
    const lc = await liveCourse(1);
    const headers = await bearer(lc.students[0] ?? lc.teacher);
    const png = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0, 0, 0, 0, 0]);
    const body = { purpose: 'answer_image', course_id: lc.cid, content_type: 'image/png', size: png.byteLength };
    const { out, statements } = await counted('POST /uploads', () => call('POST', '/uploads', { headers, body }));
    expect.soft([out.status, statements]).toEqual([201, 3]);
  });
});

describe('notifications and push', () => {
  const configured = (over: Partial<Env> = {}) => testEnv({ FCM_SERVICE_ACCOUNT: '{}', ...over });

  it('a notice to a course, and marking one read', async () => {
    const lc = await liveCourse(3);
    const ids = lc.students.map((s) => s.id);
    const q = fakeQueue();
    const e = configured({ UNICOU_PUSH_QUEUE: q.queue });
    // Who they are, whether they sit an exam and the course's title; the rows.
    const made = await counted('notifyMany', () =>
      inScope(() =>
        notifyMany(e, ids, { kind: 'grade_published', courseId: lc.cid, text: { template: 'assignment_due_soon', name: 'A' } }),
      ),
    );
    expect.soft([made.out.length, made.statements]).toEqual([3, 2]);
    expect(q.sent).toHaveLength(1);
    const mine = made.out.find((r) => r.user_id === ids[0])?.id ?? '';
    const headers = await bearer({ id: ids[0] ?? '' });
    await within(
      [
        ['POST', `/notifications/${mine}/read`, 200, 2],
        ['POST', `/notifications/${mine}/read`, 200, 2],
      ],
      headers,
    );
  });

  it('the hourly reminder of a deadline costs one statement once everybody was told', async () => {
    const lc = await liveCourse(2);
    // Due soon only once it is stored: publishing one that is due soon wakes the hourly work, which would remind first.
    const body = { title: 'A', status: 'published', max_score: 10, due_at: clock() + 10 * 86_400_000 };
    const res = await call('POST', `/courses/${lc.cid}/assignments`, { body, headers: lc.staffHeaders });
    expect(res.status).toBe(201);
    const { id } = await res.json<{ id: string }>();
    await d1
      .prepare('UPDATE assignments SET due_at = ? WHERE id = ?')
      .bind(clock() + 3_600_000, id)
      .run();
    await settled(); // the notices of the assignment and its hint to Home
    const first = await counted('assignmentDueReminders', () =>
      inScope(() => assignmentDueReminders(configured({ UNICOU_PUSH_QUEUE: fakeQueue().queue }))),
    );
    expect.soft([first.out.notified, first.statements]).toEqual([2, 3]);
    const again = await counted('assignmentDueReminders (again)', () => inScope(() => assignmentDueReminders(testEnv())));
    expect.soft([again.out.notified, again.statements]).toEqual([0, 1]);
  });

  it('the study reminder of an hour', async () => {
    const lc = await liveCourse(3);
    const hour = new Date(clock() + 8 * 3_600_000).getUTCHours();
    for (const s of lc.students) {
      const headers = await bearer(s);
      await call('PUT', '/me/study-reminder', { headers, body: { enabled: true, hour } });
      await call('PUT', `/me/push-tokens/tok_${s.id.replaceAll('-', '')}`, { headers, body: { platform: 'ios' } });
    }
    // Nobody has anything to review: who they are, and one read of what is due for all.
    const none = await counted('studyRemindersJob (nothing due)', () =>
      inScope(() => studyRemindersJob(configured({ UNICOU_PUSH_QUEUE: fakeQueue().queue }))),
    );
    expect.soft([none.out.sent, none.statements]).toEqual([0, 2]);
    for (const s of lc.students)
      await call('POST', '/me/study-exams', {
        headers: await bearer(s),
        body: { title: 'Exam', exam_at: clock() + 86_400_000 + 3_600_000 },
      });
    const some = await counted('studyRemindersJob', () =>
      inScope(() => studyRemindersJob(configured({ UNICOU_PUSH_QUEUE: fakeQueue().queue }))),
    );
    expect.soft(some.statements).toBeLessThanOrEqual(6);
  });

  it('a push to a course: the fan-out and one deliver message', async () => {
    const lc = await liveCourse(2);
    const { id } = await (
      await call('POST', `/courses/${lc.cid}/announcements`, { body: { title: 'A', body: 'B' }, headers: lc.staffHeaders })
    ).json<{ id: string }>();
    for (const s of lc.students)
      await call('PUT', `/me/push-tokens/tok_${s.id.replaceAll('-', '')}`, { headers: await bearer(s), body: { platform: 'ios' } });
    const q = fakeQueue();
    const e = configured({
      UNICOU_PUSH_QUEUE: q.queue,
      FCM_SERVICE_ACCOUNT: JSON.stringify({ client_email: 'a@b.c', private_key: 'x' }),
      FCM_PROJECT_ID: 'p',
    });
    const run = async (body: unknown) => {
      const batch = createMessageBatch('unicou-push', [{ id: crypto.randomUUID(), timestamp: new Date(), attempts: 1, body }]);
      const ctx = createExecutionContext();
      await worker.queue(batch, e, ctx);
      return getQueueResult(batch, ctx);
    };
    const fanout = { v: 1, kind: 'fanout', at: Date.now(), event: 'announcement', course_id: lc.cid, ref_id: id };
    await settled(); // the announcement's notices and its hint to Home
    const out = await counted('push fanout', () => run(fanout));
    expect.soft([out.out.explicitAcks.length, out.statements, q.sent.length]).toEqual([1, 2, 1]);
    const again = await counted('push fanout (duplicate)', () => run(fanout));
    expect.soft(again.statements).toBe(1);
    // No usable service account here, so the sends wait for a retry: the read, and the record that this message was handled.
    const [message] = q.sent;
    const del = await counted('push deliver', () => run(message));
    expect.soft([del.out.explicitAcks.length, del.statements]).toEqual([1, 2]);
    await homeTold();
  });
});

describe('the admin console', () => {
  it('two-step verification rides the sign-in check, and each statistic is one read', async () => {
    const admin = await createUser({ role: 'admin', adminScope: 'super' });
    const school = await createSchool();
    const lc = await liveCourse(1);
    await within(
      [
        ['GET', '/admin/overview', 200, 2],
        ['GET', '/admin/stats/timeseries', 200, 2],
        ['GET', '/admin/stats/engagement', 200, 2],
        ['GET', '/admin/stats/retention', 200, 2],
        ['GET', '/admin/stats/alerts', 200, 2],
        ['GET', '/admin/users', 200, 3], // and the audit row
        ['GET', '/admin/audit', 200, 2],
        ['GET', '/admin/courses', 200, 2],
        ['GET', `/admin/courses/${lc.cid}`, 200, 2],
        ['GET', '/admin/schools', 200, 2],
        ['GET', `/admin/schools/${school}/periods`, 200, 2],
        ['GET', '/admin/settings/periods', 200, 2],
        ['GET', '/admin/site-notice', 200, 2],
        ['GET', '/admin/reports', 200, 2],
        ['GET', '/admin/teacher-applications', 200, 2],
      ],
      await bearer(admin),
    );
  });

  // AUTH_BACKEND=uniauth: the grants are asked of UniAuth, which is no statement, and the version of the school links rides the
  // sign-in check, so a school's administrator costs what a platform admin does once the links are cached.
  it('a school administrator through UniAuth', async () => {
    const school = await linkedSchool();
    const teacher = await createUser({ role: 'teacher', schoolId: school });
    const cid = await createCourse(teacher);
    const staff = staffDirectory();
    staff.grant(teacher, school, 'school_owner');
    const headers = await bearer(teacher);
    // The one statement of a miss: which school here each registry school is.
    const cold = await counted('GET /admin/courses (school, cold)', () => call('GET', '/admin/courses', { headers, env: staff.env }));
    expect([cold.out.status, cold.statements]).toEqual([200, 3]);
    const opts = { env: staff.env };
    await within(
      [
        ['GET', '/admin/me', 200, 2, opts],
        ['GET', '/admin/overview', 200, 2, opts],
        ['GET', '/admin/stats/timeseries', 200, 2, opts],
        ['GET', '/admin/users', 200, 3, opts], // and the audit row
        ['GET', `/admin/users/${teacher.id}`, 200, 2, opts],
        ['GET', '/admin/audit', 200, 2, opts],
        ['GET', '/admin/courses', 200, 2, opts],
        ['GET', `/admin/courses/${cid}`, 200, 2, opts],
        ['GET', '/admin/teacher-applications', 200, 2, opts],
        ['GET', `/admin/schools/${school}/periods`, 200, 2, opts],
      ],
      headers,
    );
  });

  it('its writes', async () => {
    const admin = await createUser({ role: 'admin', adminScope: 'super' });
    const headers = await bearer(admin);
    const name = `S ${crypto.randomUUID().slice(0, 8)}`;
    const { out, statements } = await counted('POST /admin/schools', () => call('POST', '/admin/schools', { headers, body: { name } }));
    expect.soft([out.status, statements]).toEqual([201, 3]);
    const { id } = await out.json<{ id: string }>();
    const student = await createUser();
    const applicant = await bearer(student);
    await within([['POST', '/me/teacher-application', 201, 5, { body: { school_id: id } }]], applicant);
    const sso = {
      enabled: false,
      authorization_endpoint: 'https://sso.example.edu/a',
      token_endpoint: 'https://sso.example.edu/t',
      client_id: 'c',
    };
    await within(
      [
        ['PATCH', `/admin/schools/${id}`, 200, 3, { body: { name: `${name} 2` } }],
        ['PUT', `/admin/schools/${id}/sso`, 200, 4, { body: sso }],
        ['DELETE', `/admin/schools/${id}/sso`, 204, 2],
        // The notice, its cache version, then two for each 1,000 people whose inbox it lands in.
        ['PUT', '/admin/site-notice', 200, 6, { body: { level: 'info', message_zh: 'A', message_en: '', ends_at: null } }],
        ['DELETE', '/admin/site-notice', 204, 4],
      ],
      headers,
    );
  });

  it('saving a period table costs the same whether classes move or not', async () => {
    const headers = await bearer(await createUser({ role: 'admin', adminScope: 'super' }));
    const [a, b] = [
      { label: '1', start_time: '08:00', end_time: '08:50' },
      { label: '2', start_time: '09:00', end_time: '09:50' },
    ];
    const early = { label: '0', start_time: '07:00', end_time: '07:50' };
    const school = await createSchool(undefined, [a, b]);
    const owner = await createUser({ role: 'teacher', schoolId: school });
    const cid = await createCourse(owner);
    const meetings = [{ weekday: 1, period_from: 1, period_to: 1 }];
    await call('PUT', `/courses/${cid}/meetings`, { headers: await bearer(owner), body: { meetings } });
    const path = `/admin/schools/${school}/periods`;
    await within(
      [
        ['PUT', path, 200, 5, { body: { periods: [a, b] } }],
        ['PUT', path, 200, 5, { body: { periods: [early, a, b] } }], // the class moves
        ['PUT', '/admin/settings/periods', 200, 5, { body: { periods: [a, b] } }],
        ['PUT', '/admin/settings/periods', 200, 5, { body: { periods: [early, a, b] } }],
        ['DELETE', '/admin/settings/periods', 200, 5],
      ],
      headers,
    );
  });
});
