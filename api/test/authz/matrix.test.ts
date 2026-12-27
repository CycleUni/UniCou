import { d1 } from '../pg';
/**
 * Permission matrix (SDD §6.6, §17.1): every /api/v1 route × every persona, table-driven.
 * A route registered in the app but missing from ROUTES fails the coverage test, so new routes must
 * declare their expectations here. `allow` means a 2xx with a valid request; a number is the exact
 * denial status. `pub` rows are public endpoints whose behaviour is covered by their own tests.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { uuidv7 } from '../../src/lib/ids';
import { BUILTIN_PERIODS, POLICY } from '../../src/lib/policy';
import { hashPassword } from '../../src/services/accounts/passwords';
import { previewImport } from '../../src/services/roster/roster';
import { openAttendance } from '../../src/services/attendance/attendance';
import { createActivity } from '../../src/services/activities/activities';
import { openActivity } from '../../src/services/activities/live';
import { setPeerTargets } from '../../src/services/peer/peer';
import { attendCode, codeStep } from '../../src/lib/attendCode';
import { liveStub, unwrap } from '../../src/services/live/liveClient';
import { call, testEnv } from '../helpers/app';
import { xlsxBase64 } from '../helpers/xlsx';
import { accessToken } from '../helpers/fixtures';

const PERSONAS = ['anon', 'user', 'cstudent', 'ta', 'owner', 'otherOwner', 'admin'] as const;
type Persona = (typeof PERSONAS)[number];
/** 400: passes auth, refused by validation (routes whose valid body needs an external token). */
type Expect = 'allow' | 400 | 401 | 403 | 404 | 409;

interface Fixture {
  ids: Record<
    | 'cid'
    | 'fid'
    | 'iid'
    | 'targetStudent'
    | 'adminTarget'
    | 'scheduledSheet'
    | 'openSheet'
    | 'readyAid'
    | 'openAid'
    | 'itemId'
    | 'optionId'
    | 'staffFile'
    | 'studentHwFile'
    | 'hid'
    | 'eid'
    | 'gid'
    | 'sid'
    | 'nid'
    | 'did'
    | 'replyId'
    | 'rid'
    | 'schoolId'
    | 'appId'
    | 'notifId',
    string
  > & { peerAid?: string; peerGroup?: string; peerCriterion?: string; qid?: string };
  users: Record<Exclude<Persona, 'anon'>, { id: string }>;
  joinCode: string;
  adminTargetUpdatedAt: number;
}

interface Row {
  method: string;
  path: string;
  expect: Record<Persona, Expect> | 'pub';
  body?: (f: Fixture) => unknown;
  /** Resolve path params from the fixture (defaults handle :cid, :fid, :iid, :uid). */
  uid?: 'targetStudent' | 'adminTarget' | 'cstudent' | 'ta';
  /** Which attendance sheet :atid points to (default: the open one). */
  sheet?: 'open' | 'scheduled';
  /** Which activity :aid points to (default: the open one); `peer` = an open inter-group peer review. */
  activity?: 'open' | 'ready' | 'peer';
  /** :fid means an uploaded file (not a folder) on upload routes. */
  file?: boolean;
  /** :qid is the course student's own Q&A question (default: another student's). */
  qa?: 'own';
  /** :id is the course student's own notification (default: a missing passkey). */
  notification?: boolean;
  /** :iid is a comparison by student number (default: a roster import that adds accounts). */
  iid?: 'match';
  headers?: () => Record<string, string>;
}

const all = (e: Expect): Record<Persona, Expect> => Object.fromEntries(PERSONAS.map((p) => [p, e])) as Record<Persona, Expect>;
const authed = { ...all('allow'), anon: 401 } as const;
const member = { anon: 401, user: 404, cstudent: 'allow', ta: 'allow', owner: 'allow', otherOwner: 404, admin: 404 } as const;
const staff = { ...member, cstudent: 403 } as const;
// The platform default class periods are the super admin's; the admin persona is a platform admin.
const superOnly = { anon: 401, user: 403, cstudent: 403, ta: 403, owner: 403, otherOwner: 403, admin: 403 } as const;
const adminOnly = { anon: 401, user: 403, cstudent: 403, ta: 403, owner: 403, otherOwner: 403, admin: 'allow' } as const;
const GRADEBOOK = xlsxBase64([['學號', '成績'], ['B001']]);
const MAPPING = { sheet: 'Sheet1', header_row: 1, id_column: 'A', fills: [{ column: 'B', source: 'total' }] };
const SSO_SETTINGS = {
  enabled: false,
  authorization_endpoint: 'https://idp.example.edu/authorize',
  token_endpoint: 'https://idp.example.edu/token',
  client_id: 'matrix',
};
/** Creating courses: teachers and admins (requireGlobalRole('teacher', 'admin')). */
const courseCreator = { anon: 401, user: 403, cstudent: 403, ta: 403, owner: 'allow', otherOwner: 'allow', admin: 'allow' } as const;
const courseStudentOnly = { anon: 401, user: 404, cstudent: 'allow', ta: 403, owner: 403, otherOwner: 404, admin: 404 } as const;
const ownerOnly = { ...staff, ta: 403 } as const;
/** Student-side join: everyone but a global ta (a teacher or an admin may take someone else's course). */
const studentAccount = {
  anon: 401,
  user: 'allow',
  cstudent: 'allow',
  ta: 403,
  owner: 'allow',
  otherOwner: 'allow',
  admin: 'allow',
} as const;
/** Older apps' switch to teacher (SDD §22.33): students must apply (409), teachers are a no-op, global ta / admin refused. */
const becomeTeacher = { anon: 401, user: 409, cstudent: 409, ta: 403, owner: 'allow', otherOwner: 'allow', admin: 403 } as const;
/** Teacher application: students apply (`user` already has a pending one), teachers 409, global ta / admin refused. */
const teacherApply = { anon: 401, user: 409, cstudent: 'allow', ta: 403, owner: 409, otherOwner: 409, admin: 403 } as const;
/** Withdrawing: only `user` has a pending application. */
const teacherWithdraw = { anon: 401, user: 'allow', cstudent: 404, ta: 404, owner: 404, otherOwner: 404, admin: 404 } as const;
/** The fixture notification is the course student's: only its owner may mark it read; everyone else gets 404. */
const ownNotification = { anon: 401, user: 404, cstudent: 'allow', ta: 404, owner: 404, otherOwner: 404, admin: 404 } as const;

const PW = 'matrix password 1';
/** Same length as the built-in table, so a school / course change never conflicts with matrix meetings. */
const PERIODS = BUILTIN_PERIODS.map((p) => ({ ...p }));

export const ROUTES: Row[] = [
  // system
  { method: 'GET', path: '/api/v1/health', expect: 'pub' },
  { method: 'GET', path: '/api/v1/config', expect: 'pub' },
  { method: 'GET', path: '/api/v1/error-codes', expect: 'pub' },
  { method: 'GET', path: '/api/v1/periods', expect: 'pub' },
  { method: 'GET', path: '/api/v1/schools', expect: 'pub' },
  { method: 'GET', path: '/api/v1/status', expect: 'pub' },
  // auth (public flows: covered by test/routes/auth*.test.ts)
  // Public play: guests are identified by X-Guest-Token (test/routes/publicPlay.test.ts).
  { method: 'POST', path: '/api/v1/public/join', expect: 'pub' },
  { method: 'GET', path: '/api/v1/public/activities/:aid', expect: 'pub' },
  { method: 'POST', path: '/api/v1/public/activities/:aid/responses', expect: 'pub' },
  { method: 'POST', path: '/api/v1/public/activities/:aid/ticket', expect: 'pub' },
  { method: 'GET', path: '/api/v1/public/activities/:aid/ws', expect: 'pub' },
  { method: 'POST', path: '/api/v1/auth/login', expect: 'pub' },
  { method: 'POST', path: '/api/v1/auth/google', expect: 'pub' },
  { method: 'POST', path: '/api/v1/auth/apple', expect: 'pub' },
  { method: 'POST', path: '/api/v1/auth/rebind', expect: 'pub' },
  { method: 'POST', path: '/api/v1/auth/uniauth/exchange', expect: 'pub' },
  { method: 'POST', path: '/api/v1/auth/passkey/options', expect: 'pub' },
  { method: 'POST', path: '/api/v1/auth/passkey', expect: 'pub' },
  { method: 'POST', path: '/api/v1/auth/refresh', expect: 'pub' },
  { method: 'GET', path: '/api/v1/auth/sso/schools', expect: 'pub' },
  { method: 'GET', path: '/api/v1/auth/sso/callback', expect: 'pub' },
  { method: 'POST', path: '/api/v1/auth/sso/exchange', expect: 'pub' },
  { method: 'GET', path: '/api/v1/auth/sso/account/start', expect: 'pub' },
  { method: 'GET', path: '/api/v1/auth/sso/:schoolId/start', expect: 'pub' },
  { method: 'POST', path: '/api/v1/auth/logout', expect: authed },
  { method: 'POST', path: '/api/v1/auth/logout-all', expect: authed },
  { method: 'POST', path: '/api/v1/auth/reauth', expect: authed, body: () => ({ provider: 'sso', password: PW }) },
  { method: 'GET', path: '/api/v1/me', expect: authed },
  { method: 'PATCH', path: '/api/v1/me', expect: authed, body: () => ({ locale: 'en' }) },
  { method: 'POST', path: '/api/v1/me/become-teacher', expect: becomeTeacher },
  // teacher applications (SDD §22.33)
  { method: 'GET', path: '/api/v1/me/teacher-application', expect: authed },
  {
    method: 'POST',
    path: '/api/v1/me/teacher-application',
    expect: teacherApply,
    body: () => ({ school_id: null }),
  },
  { method: 'DELETE', path: '/api/v1/me/teacher-application', expect: teacherWithdraw },
  // terms consent (migration 0001)
  { method: 'POST', path: '/api/v1/me/sync', expect: authed },
  { method: 'POST', path: '/api/v1/me/terms', expect: authed, body: () => ({ version: POLICY.TERMS_VERSION }) },
  // home summary (SDD §22.10)
  { method: 'GET', path: '/api/v1/me/home', expect: authed },
  // notification center (migration 0011): own rows only, every query scoped to the caller
  // (behaviour in test/routes/notifications.test.ts). The list, dot and preferences answer for
  // any signed-in persona with their own (possibly empty) data; marking the fixture row read is
  // the owner's alone.
  { method: 'GET', path: '/api/v1/notifications', expect: authed },
  { method: 'GET', path: '/api/v1/notifications/has-unread', expect: authed },
  { method: 'GET', path: '/api/v1/notifications/unread-count', expect: authed },
  { method: 'GET', path: '/api/v1/notifications/preferences', expect: authed },
  { method: 'PUT', path: '/api/v1/notifications/preferences', expect: authed, body: () => ({ push_enabled: false }) },
  { method: 'POST', path: '/api/v1/notifications/read-all', expect: authed },
  { method: 'POST', path: '/api/v1/notifications/:id/read', expect: ownNotification, notification: true },
  // download my data (SDD §22.50.1): behaviour in test/routes/dataExport.test.ts
  { method: 'POST', path: '/api/v1/me/data-export', expect: authed },
  // personal class-period table (SDD §22.10)
  { method: 'PUT', path: '/api/v1/me/periods', expect: authed, body: () => ({ periods: PERIODS }) },
  { method: 'DELETE', path: '/api/v1/me/periods', expect: authed },
  // push device tokens (M5-B10)
  { method: 'PUT', path: '/api/v1/me/push-tokens/:token', expect: authed, body: () => ({ platform: 'android' }) },
  { method: 'DELETE', path: '/api/v1/me/push-tokens/:token', expect: authed },
  // personal calendar feed (C-FBK-03, SDD §22.29): behaviour in test/routes/calendarFeed.test.ts. PATCH needs a feed (404 without).
  { method: 'GET', path: '/api/v1/me/calendar-feed', expect: authed },
  { method: 'POST', path: '/api/v1/me/calendar-feed', expect: authed, body: () => ({}) },
  { method: 'PATCH', path: '/api/v1/me/calendar-feed', expect: { ...all(404), anon: 401 }, body: () => ({ include_assignments: true }) },
  { method: 'DELETE', path: '/api/v1/me/calendar-feed', expect: authed },
  { method: 'GET', path: '/api/v1/calendar/:file', expect: 'pub' },
  { method: 'POST', path: '/api/v1/me/live/ticket', expect: authed },
  { method: 'GET', path: '/api/v1/me/timetable', expect: authed },
  { method: 'GET', path: '/api/v1/me/friends', expect: authed },
  // Sign-in methods (SDD §22.15): behaviour in test/routes/identities.test.ts.
  { method: 'GET', path: '/api/v1/me/identities', expect: authed },
  // Passkeys (SDD §22.16): behaviour in test/routes/passkeys.test.ts.
  { method: 'GET', path: '/api/v1/me/passkeys', expect: authed },
  { method: 'POST', path: '/api/v1/me/passkeys/register/options', expect: authed },
  { method: 'POST', path: '/api/v1/me/passkeys/register/verify', expect: { ...all(400), anon: 401 }, body: () => ({}) },
  { method: 'DELETE', path: '/api/v1/me/passkeys/:id', expect: authed },
  { method: 'PATCH', path: '/api/v1/me/passkeys/:id', expect: { ...all(400), anon: 401 }, body: () => ({}) },
  { method: 'POST', path: '/api/v1/me/second-factor/options', expect: { ...all(403), anon: 401 } },
  { method: 'POST', path: '/api/v1/me/second-factor/verify', expect: { ...all(400), anon: 401 }, body: () => ({}) },
  // DELETE /me really deletes the persona: covered by test/routes/deleteAccount.test.ts instead.
  { method: 'DELETE', path: '/api/v1/me', expect: 'pub' },
  { method: 'GET', path: '/api/v1/me/friends/pass', expect: authed },
  { method: 'POST', path: '/api/v1/me/friends/requests', expect: { ...all(404), anon: 401 }, body: () => ({ username: 'nobody.here' }) },
  { method: 'POST', path: '/api/v1/me/friends/:uid/accept', expect: { ...all(404), anon: 401 } },
  { method: 'DELETE', path: '/api/v1/me/friends/:uid', expect: authed },
  { method: 'GET', path: '/api/v1/me/friends/:uid/timetable', expect: { ...all(403), anon: 401 } },
  { method: 'GET', path: '/api/v1/me/blocks', expect: authed },
  // Blocking a real persona would change other rows, so the target is no one (404 past auth).
  { method: 'POST', path: '/api/v1/me/blocks', expect: { ...all(404), anon: 401 }, body: () => ({ user_id: uuidv7() }) },
  { method: 'DELETE', path: '/api/v1/me/blocks/:uid', expect: authed },
  {
    method: 'POST',
    path: '/api/v1/reports',
    expect: member,
    body: (f) => ({ kind: 'question', target_id: uuidv7(), course_id: f.ids.cid, reason: 'spam' }),
  },
  { method: 'GET', path: '/api/v1/courses/:cid/reports', expect: staff },
  // :rid is no report of this course: staff get past the role check and find nothing.
  { method: 'POST', path: '/api/v1/courses/:cid/reports/:rid/resolve', expect: { ...staff, ta: 404, owner: 404 } },
  { method: 'PUT', path: '/api/v1/me/timetable', expect: authed, body: () => ({ entries: [] }) },
  {
    method: 'POST',
    path: '/api/v1/me/timetable/entries',
    expect: authed,
    body: () => ({ title: 'Piano', weekday: 1, period_from: 0, period_to: 0 }),
  },
  {
    method: 'PUT',
    path: '/api/v1/me/timetable/entries/:iid',
    expect: { ...all(404), anon: 401 },
    body: () => ({ title: 'Piano', weekday: 1, period_from: 0, period_to: 0 }),
  },
  { method: 'DELETE', path: '/api/v1/me/timetable/entries/:iid', expect: { ...all(404), anon: 401 } },
  { method: 'GET', path: '/api/v1/me/timetable/history', expect: authed },
  // What an AI tool changed: behaviour in test/mcp/changes.test.ts.
  { method: 'GET', path: '/api/v1/ai-changes', expect: authed },
  { method: 'PUT', path: '/api/v1/ai-changes/dismissals', expect: authed, body: () => ({ target: 'timetable', until: 1 }) },
  { method: 'POST', path: '/api/v1/ai-changes/:iid/undo', expect: { ...all(404), anon: 401 } },
  { method: 'POST', path: '/api/v1/me/timetable/history/:iid/restore', expect: { ...all(404), anon: 401 } },
  { method: 'GET', path: '/api/v1/me/live/ws', expect: 'pub' }, // ticket-authenticated; see test/routes/homeLive.test.ts
  // Public profile by username, optional sign-in (SDD §22.13): behaviour in test/routes/friends.test.ts.
  { method: 'GET', path: '/api/v1/users/:handle{(?:@|%40)[^/]+}', expect: 'pub' },
  // courses
  { method: 'GET', path: '/api/v1/courses', expect: authed },
  { method: 'GET', path: '/api/v1/courses/terms', expect: authed },
  { method: 'POST', path: '/api/v1/courses', expect: courseCreator, body: () => ({ title: 'Matrix' }) },
  { method: 'POST', path: '/api/v1/courses/join', expect: studentAccount, body: (f) => ({ code: f.joinCode }) },
  { method: 'POST', path: '/api/v1/courses/join:preview', expect: studentAccount, body: (f) => ({ code: f.joinCode }) },
  // sample course (SDD §22.44); the fixture course is not a sample, so even its owner gets 409.
  { method: 'POST', path: '/api/v1/courses/sample', expect: courseCreator },
  { method: 'DELETE', path: '/api/v1/courses/:cid/sample', expect: { ...ownerOnly, owner: 409 } },
  { method: 'GET', path: '/api/v1/courses/:cid', expect: member },
  { method: 'PATCH', path: '/api/v1/courses/:cid', expect: staff, body: () => ({ rev: 0, title: 'Renamed' }) },
  { method: 'POST', path: '/api/v1/courses/:cid/join-code', expect: staff },
  // timetable (SDD §22.10)
  {
    method: 'PUT',
    path: '/api/v1/courses/:cid/meetings',
    expect: staff,
    body: () => ({ meetings: [{ weekday: 1, period_from: 0, period_to: 1, location: 'R1' }] }),
  },
  { method: 'PUT', path: '/api/v1/courses/:cid/periods', expect: staff, body: () => ({ periods: PERIODS }) },
  { method: 'DELETE', path: '/api/v1/courses/:cid/periods', expect: staff },
  { method: 'DELETE', path: '/api/v1/courses/:cid/join-code', expect: staff },
  { method: 'GET', path: '/api/v1/courses/:cid/folders', expect: member },
  { method: 'POST', path: '/api/v1/courses/:cid/folders', expect: staff, body: () => ({ name: 'Ch' }) },
  { method: 'PATCH', path: '/api/v1/folders/:fid', expect: staff, body: () => ({ name: 'Ch2' }) },
  { method: 'DELETE', path: '/api/v1/folders/:fid', expect: staff },
  // Only what is deleted (mcp/content.test.ts).
  { method: 'POST', path: '/api/v1/folders/:fid/restore', expect: { ...all(404), anon: 401 } },
  // Of what is not deleted, staff get 404 like everyone; test/mcp has who may read what is.
  { method: 'GET', path: '/api/v1/folders/:fid/deleted', expect: { ...all(404), anon: 401 } },
  // courses v1.1 (M5-B02)
  { method: 'DELETE', path: '/api/v1/courses/:cid', expect: ownerOnly },
  // course archive (SDD §22.11)
  { method: 'POST', path: '/api/v1/courses/:cid/archive', expect: ownerOnly },
  { method: 'POST', path: '/api/v1/courses/:cid/unarchive', expect: ownerOnly },
  { method: 'POST', path: '/api/v1/courses/:cid/leave', expect: courseStudentOnly },
  // whole-course copy (SDD §22.34): primary teacher only.
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/copy',
    expect: ownerOnly,
    headers: () => ({ 'Idempotency-Key': crypto.randomUUID() }),
    body: () => ({ title: 'Copy' }),
  },
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/copy-activities',
    expect: staff,
    body: (f) => ({ source_course_id: f.ids.cid, activity_ids: [f.ids.readyAid] }),
  },
  // T-EXAM-08 (SDD §22.31): picking from the same course is refused (422) after authz.
  { method: 'GET', path: '/api/v1/courses/:cid/question-sources', expect: staff },
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/question-picks',
    expect: { ...staff, ta: 400, owner: 400 },
    body: (f) => ({ source_course_id: f.ids.cid, item_ids: [f.ids.itemId] }),
  },
  { method: 'GET', path: '/api/v1/courses/:cid/me/attendance', expect: courseStudentOnly },
  { method: 'GET', path: '/api/v1/courses/:cid/me/stats', expect: courseStudentOnly },
  // TAs (M5-B01, T-AUTH-02)
  { method: 'GET', path: '/api/v1/courses/:cid/tas', expect: ownerOnly },
  { method: 'POST', path: '/api/v1/courses/:cid/tas', expect: ownerOnly, body: () => ({ email: `ta-${uuidv7()}@school.edu` }) },
  { method: 'DELETE', path: '/api/v1/courses/:cid/tas/:uid', expect: ownerOnly, uid: 'ta' },
  // Co-teachers (SDD §22.14): no such account → 404 for the owner; :uid is a TA, not a teacher → 404.
  { method: 'GET', path: '/api/v1/courses/:cid/staff', expect: staff },
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/teachers',
    expect: { ...ownerOnly, owner: 404 },
    body: () => ({ email: `t-${uuidv7()}@school.edu` }),
  },
  { method: 'DELETE', path: '/api/v1/courses/:cid/teachers/:uid', expect: { ...ownerOnly, owner: 404 }, uid: 'ta' },
  // roster
  { method: 'GET', path: '/api/v1/courses/:cid/members', expect: staff },
  { method: 'POST', path: '/api/v1/courses/:cid/members', expect: staff, body: () => ({ email: `m-${uuidv7()}@school.edu` }) },
  { method: 'GET', path: '/api/v1/courses/:cid/members/order', expect: staff },
  { method: 'GET', path: '/api/v1/courses/:cid/members/:uid', expect: staff, uid: 'targetStudent' },
  { method: 'DELETE', path: '/api/v1/courses/:cid/members/:uid', expect: staff, uid: 'targetStudent' },
  // The student is a member: they stay one (putting someone back: test/mcp/roster.test.ts).
  { method: 'POST', path: '/api/v1/courses/:cid/members/:uid/restore', expect: staff, uid: 'targetStudent' },
  { method: 'POST', path: '/api/v1/courses/:cid/invites/renew', expect: staff },
  // The fixture student has signed in, so staff get 409 (renewal itself: test/routes/invites.test.ts).
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/members/:uid/invite/renew',
    expect: { ...staff, owner: 409, ta: 409 },
    uid: 'targetStudent',
  },
  { method: 'POST', path: '/api/v1/courses/:cid/roster-imports', expect: staff, body: () => ({ csv: `email\nr-${uuidv7()}@school.edu` }) },
  { method: 'GET', path: '/api/v1/courses/:cid/roster-imports/template', expect: staff },
  // The class list staff kept (SDD §22.89).
  { method: 'GET', path: '/api/v1/courses/:cid/roster-list', expect: staff },
  {
    method: 'PUT',
    path: '/api/v1/courses/:cid/roster-list',
    expect: staff,
    body: () => ({ rows: [{ student_no: 'B00001', name: 'A', group: null }] }),
  },
  { method: 'DELETE', path: '/api/v1/courses/:cid/roster-list', expect: staff },
  { method: 'POST', path: '/api/v1/roster-imports/:iid/commit', expect: staff },
  { method: 'POST', path: '/api/v1/roster-imports/:iid/confirm-numbers', expect: staff, iid: 'match', body: () => ({ user_ids: [] }) },
  // add/drop (SDD §22.43); freezing is for the course's teachers only.
  { method: 'PATCH', path: '/api/v1/courses/:cid/members/:uid', expect: staff, uid: 'targetStudent', body: () => ({ auditing: true }) },
  {
    method: 'PATCH',
    path: '/api/v1/courses/:cid/members/:uid/student-no',
    expect: staff,
    uid: 'targetStudent',
    body: () => ({ student_no: null }),
  },
  { method: 'GET', path: '/api/v1/courses/:cid/roster-diffs', expect: staff },
  { method: 'GET', path: '/api/v1/courses/:cid/roster-freeze', expect: staff },
  { method: 'POST', path: '/api/v1/courses/:cid/roster-freeze', expect: ownerOnly },
  { method: 'DELETE', path: '/api/v1/courses/:cid/roster-freeze', expect: ownerOnly },
  // roster v1.1 (M5-B03): seat order and groups
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/members/reorder',
    expect: staff,
    body: (f) => ({ user_id: f.users.cstudent.id, after_user_id: f.ids.targetStudent }),
  },
  { method: 'GET', path: '/api/v1/courses/:cid/groups', expect: member },
  { method: 'POST', path: '/api/v1/courses/:cid/groups', expect: staff, body: () => ({ name: `g-${uuidv7().slice(-8)}` }) },
  { method: 'GET', path: '/api/v1/courses/:cid/groups/layout', expect: staff },
  {
    method: 'PUT',
    path: '/api/v1/courses/:cid/groups/layout',
    expect: staff,
    body: (f) => ({ groups: [{ id: f.ids.gid, user_ids: [f.users.cstudent.id] }] }),
  },
  { method: 'POST', path: '/api/v1/courses/:cid/groups/auto', expect: staff, body: () => ({ group_count: 1 }) },
  { method: 'DELETE', path: '/api/v1/courses/:cid/groups', expect: staff },
  { method: 'PATCH', path: '/api/v1/groups/:gid', expect: staff, body: () => ({ name: `r-${uuidv7().slice(-8)}` }) },
  { method: 'DELETE', path: '/api/v1/groups/:gid', expect: staff },
  { method: 'PUT', path: '/api/v1/groups/:gid/members', expect: staff, body: (f) => ({ user_ids: [f.users.cstudent.id] }) },
  // attendance (M2)
  { method: 'GET', path: '/api/v1/courses/:cid/attendance', expect: staff },
  { method: 'POST', path: '/api/v1/courses/:cid/attendance', expect: staff, body: () => ({ mode: 'manual' }) },
  { method: 'GET', path: '/api/v1/courses/:cid/attendance/summary', expect: staff },
  { method: 'GET', path: '/api/v1/courses/:cid/attendance/export', expect: staff },
  { method: 'GET', path: '/api/v1/attendance/:atid', expect: staff },
  { method: 'PATCH', path: '/api/v1/attendance/:atid', expect: staff, sheet: 'scheduled', body: () => ({ rev: 0, title: 'Renamed' }) },
  { method: 'DELETE', path: '/api/v1/attendance/:atid', expect: staff, sheet: 'scheduled' },
  // The fixture's other sheet is already live (A-10), so `open` targets it and is the idempotent 200 path.
  { method: 'POST', path: '/api/v1/attendance/:atid/open', expect: staff },
  // Only a deleted sheet is restored: of one that is there, staff get 404 like everyone.
  { method: 'POST', path: '/api/v1/attendance/:atid/restore', expect: { ...all(404), anon: 401 } },
  { method: 'POST', path: '/api/v1/attendance/:atid/close', expect: staff },
  { method: 'GET', path: '/api/v1/attendance/:atid/records', expect: staff },
  { method: 'GET', path: '/api/v1/attendance/:atid/records/:uid', expect: staff, uid: 'cstudent' },
  {
    method: 'PATCH',
    path: '/api/v1/attendance/:atid/records/:uid',
    expect: staff,
    uid: 'cstudent',
    body: () => ({ rev: 0, status: 'late' }),
  },
  {
    method: 'POST',
    path: '/api/v1/attendance/:atid/check-in',
    expect: courseStudentOnly,
    body: async (f) => ({ code: await attendCode(env.SECRET_KEY, f.ids.openSheet, codeStep(Date.now())) }),
    headers: () => ({ 'Idempotency-Key': crypto.randomUUID() }),
  },
  { method: 'GET', path: '/api/v1/attendance/:atid/code', expect: staff },
  // attendance v1.1 (M5-B09): schedules and GPS map data
  { method: 'GET', path: '/api/v1/attendance/:atid/locations', expect: staff },
  { method: 'GET', path: '/api/v1/courses/:cid/attendance-schedules', expect: staff },
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/attendance-schedules',
    expect: staff,
    body: () => {
      const d = new Date(Date.now() + 8 * 3_600_000 + 2 * 86_400_000).toISOString().slice(0, 10);
      return { mode: 'quick', start_date: d, end_date: d, weekdays: [0, 1, 2, 3, 4, 5, 6], time_of_day: '09:00' };
    },
  },
  { method: 'GET', path: '/api/v1/attendance-schedules/:sid', expect: staff },
  { method: 'POST', path: '/api/v1/attendance-schedules/:sid/restore', expect: { ...all(404), anon: 401 } },
  { method: 'PATCH', path: '/api/v1/attendance-schedules/:sid', expect: staff, body: () => ({ auto_open: true }) },
  { method: 'DELETE', path: '/api/v1/attendance-schedules/:sid', expect: staff },
  // live (M2)
  { method: 'GET', path: '/api/v1/courses/:cid/live', expect: member },
  { method: 'POST', path: '/api/v1/courses/:cid/live/ticket', expect: member },
  { method: 'GET', path: '/api/v1/courses/:cid/live/ws', expect: 'pub' }, // ticket-authenticated; see test/do/courseLive.ws.test.ts
  // projector remote (SDD §22.51.1); behaviour: test/routes/projector.test.ts
  { method: 'GET', path: '/api/v1/courses/:cid/projector', expect: staff },
  { method: 'PUT', path: '/api/v1/courses/:cid/projector', expect: staff, body: (f) => ({ activity_id: f.ids.openAid, item: 0 }) },
  // slides (SDD §22.51.3), flag on in tests; the deck does not exist, so allowed staff get 404 where one is needed.
  // Behaviour: test/routes/slides.test.ts
  { method: 'GET', path: '/api/v1/courses/:cid/slides', expect: staff },
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/slides',
    expect: staff,
    body: () => ({ title: 'S', rights_confirmed: true, pages: [{ content_type: 'image/webp', size: 10 }] }),
  },
  { method: 'PUT', path: '/api/v1/courses/:cid/slides/:deckId/pages/:page', expect: { ...staff, ta: 404, owner: 404 } },
  { method: 'GET', path: '/api/v1/courses/:cid/slides/:deckId', expect: { ...staff, ta: 404, owner: 404 } },
  { method: 'DELETE', path: '/api/v1/courses/:cid/slides/:deckId', expect: { ...staff, ta: 404, owner: 404 } },
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/slides/:deckId/pages/:page/questions',
    expect: { ...staff, ta: 404, owner: 404 },
    body: () => ({ type: 'single' }),
  },
  { method: 'GET', path: '/api/v1/slides/pages/:deckId/:page', expect: 'pub' }, // signed URL
  // activities (M3)
  { method: 'GET', path: '/api/v1/courses/:cid/activities', expect: member },
  { method: 'POST', path: '/api/v1/courses/:cid/activities', expect: staff, body: () => ({ items: [{ type: 'text', prompt: 'Why?' }] }) },
  // parametric question preview (P1-6, SDD §22.53.3)
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/numeric-preview',
    expect: staff,
    body: () => ({ numeric: { variables: [], formula: '1', tolerance: { mode: 'abs', value: 0 } } }),
  },
  // question import (T-QST-14, SDD §22.27)
  { method: 'GET', path: '/api/v1/courses/:cid/question-imports/template', expect: staff },
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/question-imports/preview',
    expect: staff,
    body: () => ({ csv: '題型,題目,選項1,選項2\nsingle,Q,A,B' }),
  },
  { method: 'POST', path: '/api/v1/courses/:cid/question-imports', expect: staff, body: () => ({ csv: '題型,題目\ntext,Why?' }) },
  // QTI export (SDD §22.56.2)
  { method: 'GET', path: '/api/v1/courses/:cid/question-exports/qti', expect: staff },
  { method: 'POST', path: '/api/v1/courses/:cid/class-sessions/current/end', expect: staff },
  // random draws (M5-B08)
  { method: 'POST', path: '/api/v1/courses/:cid/draws', expect: staff, body: () => ({ scope: 'all', count: 1 }) },
  // class feedback (SDD §22.18)
  { method: 'PUT', path: '/api/v1/courses/:cid/live-feedback', expect: staff, body: () => ({ open: true }) },
  { method: 'POST', path: '/api/v1/courses/:cid/live-feedback/reset', expect: staff },
  { method: 'PUT', path: '/api/v1/courses/:cid/live-feedback/mine', expect: courseStudentOnly, body: () => ({ choice: 'lost' }) },
  // 30-second pulse (SDD §22.57)
  { method: 'POST', path: '/api/v1/courses/:cid/live-feedback/pulse', expect: staff },
  { method: 'POST', path: '/api/v1/courses/:cid/live-feedback/pulse/end', expect: staff },
  {
    method: 'PUT',
    path: '/api/v1/courses/:cid/live-feedback/pulse/mine',
    expect: courseStudentOnly,
    body: () => ({ understanding: 'lost', pace: 'ok', volume: 'ok' }),
  },
  // anonymous Q&A wall (SDD §22.21)
  { method: 'PUT', path: '/api/v1/courses/:cid/live-qa', expect: staff, body: () => ({ open: true }) },
  { method: 'POST', path: '/api/v1/courses/:cid/live-qa/clear', expect: staff },
  { method: 'POST', path: '/api/v1/courses/:cid/live-qa/questions', expect: courseStudentOnly, body: () => ({ text: 'Why?' }) },
  { method: 'DELETE', path: '/api/v1/courses/:cid/live-qa/questions/:qid', expect: courseStudentOnly, qa: 'own' },
  { method: 'PUT', path: '/api/v1/courses/:cid/live-qa/questions/:qid/vote', expect: courseStudentOnly, body: () => ({ up: true }) },
  { method: 'PATCH', path: '/api/v1/courses/:cid/live-qa/questions/:qid', expect: staff, body: () => ({ answered: true }) },
  { method: 'GET', path: '/api/v1/activities/:aid', expect: member },
  { method: 'PUT', path: '/api/v1/activities/:aid', expect: staff, activity: 'ready', body: () => ({ rev: 0, title: 'Renamed' }) },
  { method: 'DELETE', path: '/api/v1/activities/:aid', expect: staff, activity: 'ready' },
  // Only what is deleted (mcp/content.test.ts).
  { method: 'POST', path: '/api/v1/activities/:aid/restore', expect: { ...all(404), anon: 401 } },
  { method: 'GET', path: '/api/v1/activities/:aid/deleted', expect: { ...all(404), anon: 401 } },
  { method: 'POST', path: '/api/v1/activities/:aid/duplicate', expect: staff },
  { method: 'POST', path: '/api/v1/activities/:aid/open', expect: staff, activity: 'ready' },
  {
    method: 'PUT',
    path: '/api/v1/activities/:aid/schedule',
    expect: staff,
    activity: 'ready',
    body: () => ({ open_at: Date.now() + 3_600_000 }),
  },
  { method: 'DELETE', path: '/api/v1/activities/:aid/schedule', expect: staff, activity: 'ready' },
  { method: 'POST', path: '/api/v1/activities/:aid/close', expect: staff },
  { method: 'PATCH', path: '/api/v1/activities/:aid/live', expect: staff, body: () => ({ revealed: true }) },
  // Lock-screen pilot: only the course student's own device token; DELETE is idempotent.
  {
    method: 'PUT',
    path: '/api/v1/activities/:aid/live-activity/:device_token',
    expect: courseStudentOnly,
    body: async (f) => {
      const t = Date.now();
      await d1
        .prepare(
          `INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'android', ?, ?) ON CONFLICT DO NOTHING`,
        )
        .bind(matrixLiveToken(f), f.users.cstudent.id, t, t)
        .run();
      const run = await d1.prepare('SELECT run_no FROM activities WHERE id = ?').bind(f.ids.openAid).first<{ run_no: number }>();
      return { run_no: run?.run_no ?? 1 };
    },
  },
  { method: 'DELETE', path: '/api/v1/activities/:aid/live-activity/:device_token', expect: courseStudentOnly },
  { method: 'PATCH', path: '/api/v1/activities/:aid/public', expect: staff, body: () => ({ enabled: false }) },
  {
    method: 'POST',
    path: '/api/v1/activities/:aid/responses',
    expect: courseStudentOnly,
    body: (f) => ({ item_id: f.ids.itemId, answer: { options: [f.ids.optionId] } }),
    headers: () => ({ 'Idempotency-Key': crypto.randomUUID() }),
  },
  { method: 'GET', path: '/api/v1/activities/:aid/my-response', expect: courseStudentOnly },
  { method: 'GET', path: '/api/v1/activities/:aid/exam-entry', expect: courseStudentOnly },
  // students only after `revealed` → 403 live.errNotRevealed in this fixture
  { method: 'GET', path: '/api/v1/activities/:aid/stats', expect: staff },
  { method: 'GET', path: '/api/v1/activities/:aid/responses', expect: staff },
  // activities v1.1 (M5-B05)
  { method: 'POST', path: '/api/v1/courses/:cid/quick', expect: staff },
  // The fixture's open activity is a `question`, so a set submission reaches the DO and is refused there (409).
  {
    method: 'POST',
    path: '/api/v1/activities/:aid/submission',
    expect: { ...courseStudentOnly, cstudent: 409 },
    body: (f) => ({ answers: [{ item_id: f.ids.itemId, answer: { options: [f.ids.optionId] } }] }),
    headers: () => ({ 'Idempotency-Key': crypto.randomUUID() }),
  },
  // Not closed in this fixture → staff get 409 live.errNotClosed / errStillOpen after passing authz.
  { method: 'POST', path: '/api/v1/activities/:aid/reset', expect: { ...staff, ta: 409, owner: 409 }, activity: 'ready' },
  { method: 'GET', path: '/api/v1/activities/:aid/review', expect: { ...staff, ta: 409, owner: 409 } },
  { method: 'POST', path: '/api/v1/activities/:aid/export', expect: { ...staff, ta: 409, owner: 409 } },
  // peer review (M5-B07): an open inter-group review presenting the target student's group
  {
    method: 'PUT',
    path: '/api/v1/activities/:aid/peer/targets',
    expect: staff,
    activity: 'peer',
    body: (f) => ({ group_ids: [f.ids.peerGroup] }),
  },
  {
    method: 'POST',
    path: '/api/v1/activities/:aid/peer-reviews',
    expect: courseStudentOnly,
    activity: 'peer',
    body: (f) => ({ target_group_id: f.ids.peerGroup, scores: [{ criterion_id: f.ids.peerCriterion, score: 3 }] }),
    headers: () => ({ 'Idempotency-Key': crypto.randomUUID() }),
  },
  { method: 'GET', path: '/api/v1/activities/:aid/peer/results', expect: staff, activity: 'peer' },
  // Peer instruction and confidence (SDD §22.49). No transfer question is linked, so a push is refused after authz.
  { method: 'GET', path: '/api/v1/activities/:aid/learning', expect: staff },
  { method: 'PUT', path: '/api/v1/activities/:aid/learning', expect: staff, body: () => ({ confidence: true }) },
  { method: 'POST', path: '/api/v1/activities/:aid/rounds', expect: staff, body: () => ({ action: 'discuss' }) },
  { method: 'POST', path: '/api/v1/activities/:aid/transfer/push', expect: { ...staff, ta: 409, owner: 409 } },
  // Decision card (SDD §22.57.2). No card has been taken, so acting on one is refused after authz.
  { method: 'GET', path: '/api/v1/activities/:aid/decision', expect: staff },
  { method: 'POST', path: '/api/v1/activities/:aid/decision', expect: staff },
  {
    method: 'POST',
    path: '/api/v1/activities/:aid/decision/action',
    expect: { ...staff, ta: 409, owner: 409 },
    body: () => ({ action: 'ignore' }),
  },
  {
    method: 'PUT',
    path: '/api/v1/activities/:aid/decision/reason',
    expect: { ...staff, ta: 409, owner: 409 },
    body: () => ({ reason: 'other' }),
  },
  { method: 'GET', path: '/api/v1/activities/:aid/transfer/suggestions', expect: staff },
  { method: 'GET', path: '/api/v1/courses/:cid/calibration', expect: staff },
  // One-line reasons next to choice answers (SDD §22.54.3).
  { method: 'GET', path: '/api/v1/activities/:aid/reasons', expect: staff },
  { method: 'PUT', path: '/api/v1/activities/:aid/reasons', expect: staff, body: () => ({ enabled: true }) },
  { method: 'GET', path: '/api/v1/courses/:cid/my-calibration', expect: courseStudentOnly },
  // Spaced review (SDD §22.52): /me is the caller's own, so any account may ask; an unknown question is 404.
  { method: 'GET', path: '/api/v1/me/review/queue', expect: authed },
  { method: 'GET', path: '/api/v1/me/review/book', expect: authed },
  {
    method: 'POST',
    path: '/api/v1/me/review/items/:iid',
    expect: { ...all(404), anon: 401 },
    body: () => ({ options: [uuidv7()] }),
  },
  { method: 'GET', path: '/api/v1/me/study-reminder', expect: authed },
  { method: 'PUT', path: '/api/v1/me/study-reminder', expect: authed, body: () => ({ hour: 8 }) },
  { method: 'GET', path: '/api/v1/courses/:cid/review-hotspots', expect: staff },
  // After-class report (§22.52.4). The fixture has no such session and its activities are still open → 404 for staff.
  { method: 'GET', path: '/api/v1/courses/:cid/class-sessions', expect: staff },
  { method: 'GET', path: '/api/v1/courses/:cid/class-sessions/:sid/report', expect: { ...staff, ta: 404, owner: 404 } },
  // Without ?pre=&post= the staff get past authz and are refused by validation.
  { method: 'GET', path: '/api/v1/courses/:cid/learning-gain', expect: { ...staff, ta: 400, owner: 400 } },
  { method: 'GET', path: '/api/v1/me/study-plan', expect: authed },
  { method: 'GET', path: '/api/v1/me/study-plan.ics', expect: authed },
  { method: 'POST', path: '/api/v1/me/study-exams', expect: authed, body: () => ({ title: 'Midterm', exam_at: 4_000_000_000_000 }) },
  // Only the owner of the date can delete it; an unknown id is 404 for everybody.
  { method: 'DELETE', path: '/api/v1/me/study-exams/:iid', expect: { ...all(404), anon: 401 } },
  // Personal question sets (§22.72): any account has its own; an unknown set is 404 for everybody.
  { method: 'GET', path: '/api/v1/me/question-sets', expect: authed },
  { method: 'GET', path: '/api/v1/me/question-sets/template', expect: authed },
  { method: 'POST', path: '/api/v1/me/question-sets/preview', expect: authed, body: () => ({ csv: 'type,prompt\ntext,Q' }) },
  { method: 'POST', path: '/api/v1/me/question-sets', expect: authed, body: () => ({ title: 'Matrix' }) },
  { method: 'GET', path: '/api/v1/me/question-sets/:iid', expect: { ...all(404), anon: 401 } },
  { method: 'PATCH', path: '/api/v1/me/question-sets/:iid', expect: { ...all(404), anon: 401 }, body: () => ({ rev: 0, title: 'x' }) },
  { method: 'DELETE', path: '/api/v1/me/question-sets/:iid', expect: { ...all(404), anon: 401 } },
  // Makes the set under this id when there is none, so an empty body: signed out is 401, everyone else is stopped by validation.
  // Another person's id (404) is in test/mcp/me.test.ts.
  { method: 'PUT', path: '/api/v1/me/question-sets/:iid', expect: { ...all(400), anon: 401 }, body: () => ({}) },
  { method: 'GET', path: '/api/v1/me/question-sets/:iid/share', expect: { ...all(404), anon: 401 } },
  { method: 'PUT', path: '/api/v1/me/question-sets/:iid/progress', expect: { ...all(404), anon: 401 }, body: () => ({ items: {} }) },
  { method: 'POST', path: '/api/v1/me/question-sets/:iid/share', expect: { ...all(404), anon: 401 }, body: () => ({}) },
  { method: 'DELETE', path: '/api/v1/me/question-sets/:iid/share', expect: { ...all(404), anon: 401 } },
  {
    method: 'POST',
    path: '/api/v1/me/question-sets/:iid/items',
    expect: { ...all(404), anon: 401 },
    body: () => ({ items: [{ type: 'text', prompt: 'Q' }] }),
  },
  {
    method: 'DELETE',
    path: '/api/v1/me/question-sets/:iid/items',
    expect: { ...all(404), anon: 401 },
    body: () => ({ item_ids: [uuidv7()] }),
  },
  // Behind a share link (§22.82): anyone signed in, with a token; a wrong one is 404 for everybody (test/routes/sharedQuestionSets.test.ts).
  { method: 'POST', path: '/api/v1/shared-question-sets/open', expect: { ...all(404), anon: 401 }, body: () => ({ token: 'x' }) },
  {
    method: 'POST',
    path: '/api/v1/shared-question-sets/picture',
    expect: { ...all(404), anon: 401 },
    body: () => ({ token: 'x', file_id: uuidv7() }),
  },
  { method: 'POST', path: '/api/v1/shared-question-sets/save', expect: { ...all(404), anon: 401 }, body: () => ({ token: 'x' }) },
  // The course role is checked first (a student of it: 403), then the set is not found.
  {
    method: 'POST',
    path: '/api/v1/me/question-sets/:iid/add-to-course',
    expect: { ...staff, ta: 404, owner: 404 },
    body: (f) => ({ course_id: f.ids.cid, item_ids: [uuidv7()] }),
  },
  // scored exams (M5-B06): the fixture's activities are questions → staff pass authz and get 409 exam.errNotExam.
  {
    method: 'POST',
    path: '/api/v1/activities/:aid/grades:bulk',
    expect: { ...staff, ta: 409, owner: 409 },
    body: (f) => ({ item_id: f.ids.itemId, grades: [{ response_id: f.ids.rid, score: 1, rev: 0 }] }),
  },
  { method: 'GET', path: '/api/v1/activities/:aid/exam-stats', expect: { ...staff, ta: 409, owner: 409 } },
  // question health check (SDD §22.35): settled runs only, so the open activity is 409 for staff.
  { method: 'GET', path: '/api/v1/activities/:aid/item-analysis', expect: { ...staff, ta: 409, owner: 409 } },
  // answers worth a look (SDD §22.55): staff only; the fixture's activity is a question → 409 exam.errNotExam.
  { method: 'GET', path: '/api/v1/activities/:aid/answer-patterns', expect: { ...staff, ta: 409, owner: 409 } },
  // T-EXAM-07 key change (SDD §22.31): a question is not an exam (409).
  {
    method: 'PUT',
    path: '/api/v1/activities/:aid/items/:iid/correct-text',
    expect: { ...staff, ta: 409, owner: 409 },
    body: () => ({ correct_text: 'a', rev: 0 }),
  },
  // SDD §22.58 score corrections: staff only (the fixture's activity is a question → 409); a student reads their own.
  {
    method: 'POST',
    path: '/api/v1/activities/:aid/items/:iid/corrections:preview',
    expect: { ...staff, ta: 409, owner: 409 },
    body: () => ({ change: { op: 'full_credit' } }),
  },
  {
    method: 'POST',
    path: '/api/v1/activities/:aid/items/:iid/corrections',
    expect: { ...staff, ta: 409, owner: 409 },
    headers: () => ({ 'Idempotency-Key': crypto.randomUUID() }),
    body: () => ({ change: { op: 'full_credit' }, reason: 'x', digest: 'x' }),
  },
  { method: 'GET', path: '/api/v1/activities/:aid/corrections', expect: member },
  // SDD §22.48.2 tags of a played question: staff only; the option id is nobody's here, so staff get 404 past authz.
  {
    method: 'PUT',
    path: '/api/v1/activities/:aid/misconceptions',
    expect: { ...staff, ta: 404, owner: 404 },
    body: () => ({ rev: 0, options: [{ option_id: '01900000-0000-7000-8000-000000000000', misconception: 'x' }] }),
  },
  // exam proctoring (SDD §22.28): students report, staff read; a question is not an exam (409).
  {
    method: 'POST',
    path: '/api/v1/activities/:aid/monitor-events',
    expect: { ...courseStudentOnly, cstudent: 409 },
    body: () => ({ device_id: 'matrix-device', events: [{ id: 'e1', kind: 'open', at: 1 }] }),
  },
  { method: 'GET', path: '/api/v1/activities/:aid/monitor', expect: { ...staff, ta: 409, owner: 409 } },
  // SDD §22.70 exam drafts: the student's own copy only; a question is not an exam (409).
  {
    method: 'PUT',
    path: '/api/v1/activities/:aid/draft',
    expect: { ...courseStudentOnly, cstudent: 409 },
    body: () => ({ seq: 1, answers: [] }),
  },
  { method: 'GET', path: '/api/v1/activities/:aid/draft', expect: courseStudentOnly },
  // T-EXAM-14 individual windows (SDD §22.32.3): staff only (TAs too, Q6); a question is not an exam (409).
  { method: 'GET', path: '/api/v1/activities/:aid/windows', expect: { ...staff, ta: 409, owner: 409 } },
  {
    method: 'PUT',
    path: '/api/v1/activities/:aid/windows/:uid',
    expect: { ...staff, ta: 409, owner: 409 },
    body: () => ({ extra_sec: 60, reason: 'accommodation' }),
  },
  { method: 'DELETE', path: '/api/v1/activities/:aid/windows/:uid', expect: { ...staff, ta: 409, owner: 409 } },
  {
    method: 'POST',
    path: '/api/v1/activities/:aid/windows:bulk',
    expect: { ...staff, ta: 409, owner: 409 },
    body: (f) => ({ user_ids: [f.ids.targetStudent], extra_sec: 60, reason: 'accommodation' }),
  },
  { method: 'GET', path: '/api/v1/responses/:rid/grade', expect: staff },
  {
    method: 'PATCH',
    path: '/api/v1/responses/:rid/grade',
    expect: { ...staff, ta: 409, owner: 409 },
    body: () => ({ score: 1, rev: 0 }),
  },
  // Safe Exam Browser (docs/05-seb-api.md): staff settings, the student's launch link, the token download. Behaviour: test/seb/*.test.ts
  { method: 'GET', path: '/api/v1/activities/:aid/seb/settings', expect: staff },
  { method: 'PUT', path: '/api/v1/activities/:aid/seb/settings', expect: staff, body: () => ({ mode: 'off' }) },
  {
    method: 'PUT',
    path: '/api/v1/activities/:aid/seb/template',
    expect: { ...staff, ta: 400, owner: 400 },
    body: () => ({ file: 'bm90IGEgc2Vi' }),
  },
  { method: 'DELETE', path: '/api/v1/activities/:aid/seb/template', expect: staff },
  { method: 'GET', path: '/api/v1/activities/:aid/seb/config', expect: { ...member, cstudent: 403, ta: 409, owner: 409 } },
  { method: 'POST', path: '/api/v1/activities/:aid/seb/launch', expect: { ...courseStudentOnly, cstudent: 409 } },
  { method: 'POST', path: '/api/v1/activities/:aid/seb/short-code', expect: { ...courseStudentOnly, cstudent: 409 } },
  { method: 'POST', path: '/api/v1/activities/:aid/take-a-test/launch', expect: { ...courseStudentOnly, cstudent: 409 } },
  { method: 'GET', path: '/api/v1/activities/:aid/seb/status', expect: member },
  { method: 'GET', path: '/api/v1/activities/:aid/seb/events', expect: staff },
  { method: 'PUT', path: '/api/v1/activities/:aid/seb/exempt/:uid', expect: staff, uid: 'targetStudent', body: () => ({ exempt: true }) },
  { method: 'GET', path: '/api/v1/seb/config/:token', expect: 'pub' },
  { method: 'POST', path: '/api/v1/seb/login', expect: 'pub' },
  { method: 'POST', path: '/api/v1/seb/short-login', expect: 'pub' },
  // statistics and exports (M4)
  { method: 'GET', path: '/api/v1/courses/:cid/stats/students', expect: staff },
  { method: 'GET', path: '/api/v1/courses/:cid/stats/folders', expect: staff },
  { method: 'GET', path: '/api/v1/courses/:cid/stats/summary', expect: staff },
  // weighted grade (T-GRD-08, SDD §22.19)
  { method: 'GET', path: '/api/v1/courses/:cid/grade-scheme', expect: staff },
  {
    method: 'PUT',
    path: '/api/v1/courses/:cid/grade-scheme',
    expect: staff,
    body: () => ({
      rev: 0,
      weights: { attendance: 50, answer_rate: 50, correct_rate: 0, exam: 0, homework: 0, peer: 0 },
      attendance: { late_credit: 50, leave_credit: null },
      visible_to_students: true,
    }),
  },
  { method: 'GET', path: '/api/v1/courses/:cid/grades', expect: staff },
  // learning alerts (SDD §22.23). :aid is not an alert here (404 for staff): handling is in test/routes/alerts.test.ts.
  { method: 'GET', path: '/api/v1/courses/:cid/alert-settings', expect: staff },
  {
    method: 'PUT',
    path: '/api/v1/courses/:cid/alert-settings',
    expect: staff,
    body: () => ({
      rev: 0,
      enabled: true,
      consecutive_absence: { enabled: true, count: 2 },
      absence_rate: { enabled: true, percent: 20, min_sheets: 3 },
      answer_rate: { enabled: true, recent: 5, percent: 50 },
      grade: { enabled: false, below: 60 },
      overdue_homework: { enabled: true, count: 1 },
    }),
  },
  { method: 'GET', path: '/api/v1/courses/:cid/alerts', expect: staff },
  { method: 'PATCH', path: '/api/v1/courses/:cid/alerts/:aid', expect: { ...staff, ta: 404, owner: 404 }, body: () => ({ rev: 0 }) },
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/alerts/:aid/care',
    expect: { ...staff, ta: 404, owner: 404 },
    body: () => ({ message: 'hi' }),
  },
  // early-warning draft (SDD §22.60). The target student has no reason and nobody is confirmed (409 for staff, after
  // authorisation): the working cases are in test/routes/earlyWarning.test.ts.
  { method: 'GET', path: '/api/v1/courses/:cid/early-warning', expect: staff },
  {
    method: 'PUT',
    path: '/api/v1/courses/:cid/early-warning/:uid',
    uid: 'targetStudent',
    expect: { ...staff, ta: 409, owner: 409 },
    body: () => ({ decision: 'confirmed' }),
  },
  { method: 'POST', path: '/api/v1/courses/:cid/early-warning/handoff', expect: { ...staff, ta: 409, owner: 409 } },
  // Hidden by default (grades.errHidden): the visible case is in test/routes/grades.test.ts.
  { method: 'GET', path: '/api/v1/courses/:cid/me/grade', expect: { ...courseStudentOnly, cstudent: 403 } },
  { method: 'POST', path: '/api/v1/courses/:cid/exports', expect: staff, body: () => ({ kind: 'attendance' }) },
  { method: 'GET', path: '/api/v1/courses/:cid/exports', expect: staff },
  { method: 'GET', path: '/api/v1/exports/:eid/download', expect: staff },
  // gradebook fill-back (SDD §22.43); a made-up digest is answered 409 after authorization.
  { method: 'GET', path: '/api/v1/courses/:cid/gradebook/sources', expect: staff },
  { method: 'POST', path: '/api/v1/courses/:cid/gradebook/inspect', expect: staff, body: () => ({ file: GRADEBOOK }) },
  { method: 'POST', path: '/api/v1/courses/:cid/gradebook/preflight', expect: staff, body: () => ({ file: GRADEBOOK, mapping: MAPPING }) },
  {
    method: 'POST',
    path: '/api/v1/courses/:cid/gradebook/fill',
    expect: { ...staff, ta: 409, owner: 409 },
    body: () => ({ file: GRADEBOOK, mapping: MAPPING, digest: '0'.repeat(64) }),
  },
  { method: 'GET', path: '/api/v1/courses/:cid/export-layouts/:kind', expect: staff },
  { method: 'PUT', path: '/api/v1/courses/:cid/export-layouts/:kind', expect: staff, body: () => ({ scope: 'mine', layout: null }) },
  // uploads (M4)
  {
    method: 'POST',
    path: '/api/v1/uploads',
    expect: courseStudentOnly,
    body: (f) => ({ purpose: 'answer_image', course_id: f.ids.cid, content_type: 'image/png', size: 10 }),
  },
  { method: 'PUT', path: '/api/v1/uploads/:fid', expect: 'pub' }, // upload-token authenticated; see test/routes/uploads.test.ts
  { method: 'POST', path: '/api/v1/uploads/:fid/download-url', expect: member, file: true },
  { method: 'GET', path: '/api/v1/files/:fid', expect: 'pub' }, // download-token authenticated
  // assignments (M4)
  { method: 'GET', path: '/api/v1/courses/:cid/assignments', expect: member },
  { method: 'POST', path: '/api/v1/courses/:cid/assignments', expect: staff, body: () => ({ title: 'HW' }) },
  { method: 'PATCH', path: '/api/v1/assignments/:hid', expect: staff, body: () => ({ rev: 0, title: 'HW2' }) },
  { method: 'DELETE', path: '/api/v1/assignments/:hid', expect: staff },
  // Only what is deleted (mcp/content.test.ts).
  { method: 'POST', path: '/api/v1/assignments/:hid/restore', expect: { ...all(404), anon: 401 } },
  { method: 'GET', path: '/api/v1/assignments/:hid/deleted', expect: { ...all(404), anon: 401 } },
  {
    method: 'PUT',
    path: '/api/v1/assignments/:hid/my-submission',
    expect: courseStudentOnly,
    body: (f) => ({ file_id: f.ids.studentHwFile }),
  },
  { method: 'POST', path: '/api/v1/assignments/:hid/keep-files', expect: staff },
  { method: 'POST', path: '/api/v1/activities/:aid/keep-images', expect: { ...staff, ta: 409, owner: 409 } },
  { method: 'GET', path: '/api/v1/assignments/:hid/submissions', expect: staff },
  { method: 'GET', path: '/api/v1/assignments/:hid/submissions/:uid/grade', expect: staff, uid: 'cstudent' },
  {
    method: 'PUT',
    path: '/api/v1/assignments/:hid/submissions/:uid/grade',
    expect: staff,
    uid: 'cstudent',
    body: () => ({ score: null, feedback: 'Good' }),
  },
  // feedback-first (SDD §22.61): the fixture assignment is still open and has not got it on.
  { method: 'GET', path: '/api/v1/assignments/:hid/feedback-first', expect: staff },
  {
    method: 'PUT',
    path: '/api/v1/assignments/:hid/feedback-first',
    expect: { ...staff, ta: 409, owner: 409 },
    body: () => ({ until: Date.now() + 86_400_000 }),
  },
  { method: 'DELETE', path: '/api/v1/assignments/:hid/feedback-first', expect: staff },
  { method: 'POST', path: '/api/v1/assignments/:hid/feedback-first/remind', expect: { ...staff, ta: 409, owner: 409 } },
  {
    method: 'PUT',
    path: '/api/v1/assignments/:hid/feedback-first/replies/:uid',
    expect: { ...staff, ta: 409, owner: 409 },
    uid: 'cstudent',
    body: () => ({ result: 'accepted' }),
  },
  { method: 'PUT', path: '/api/v1/assignments/:hid/my-feedback/open', expect: { ...courseStudentOnly, cstudent: 409 } },
  {
    method: 'PUT',
    path: '/api/v1/assignments/:hid/my-feedback/response',
    expect: { ...courseStudentOnly, cstudent: 409 },
    body: () => ({ point: 'x', note: 'y' }),
  },
  // announcements (M5-B10)
  { method: 'GET', path: '/api/v1/courses/:cid/announcements', expect: member },
  { method: 'POST', path: '/api/v1/courses/:cid/announcements', expect: staff, body: () => ({ title: 'News' }) },
  { method: 'PUT', path: '/api/v1/courses/:cid/announcements/read', expect: member },
  { method: 'GET', path: '/api/v1/courses/:cid/badges', expect: member },
  { method: 'PUT', path: '/api/v1/courses/:cid/discussions/seen', expect: member },
  { method: 'GET', path: '/api/v1/announcements/:nid', expect: member },
  { method: 'PATCH', path: '/api/v1/announcements/:nid', expect: staff, body: () => ({ rev: 0, title: 'News 2' }) },
  { method: 'DELETE', path: '/api/v1/announcements/:nid', expect: staff },
  { method: 'PUT', path: '/api/v1/announcements/:nid/read', expect: member },
  // discussions and messages to the teacher (SDD §22.24)
  { method: 'GET', path: '/api/v1/courses/:cid/discussions', expect: member },
  { method: 'POST', path: '/api/v1/courses/:cid/discussions', expect: staff, body: () => ({ title: 'Topic' }) },
  { method: 'GET', path: '/api/v1/courses/:cid/messages', expect: staff },
  { method: 'PUT', path: '/api/v1/courses/:cid/messages/open', expect: staff, body: () => ({ open: true }) },
  // The student's own thread without their id.
  { method: 'GET', path: '/api/v1/courses/:cid/messages/me', expect: courseStudentOnly },
  { method: 'POST', path: '/api/v1/courses/:cid/messages/me', expect: courseStudentOnly, body: () => ({ body: 'Hi' }) },
  { method: 'GET', path: '/api/v1/courses/:cid/messages/:uid', expect: member, uid: 'cstudent' },
  { method: 'POST', path: '/api/v1/courses/:cid/messages/:uid', expect: member, uid: 'cstudent', body: () => ({ body: 'Hi' }) },
  // Nothing in the fixture is deleted, so there is nothing to put back (behaviour: test/mcp/messages.test.ts).
  { method: 'POST', path: '/api/v1/discussions/:did/restore', expect: { ...all(404), anon: 401 } },
  { method: 'GET', path: '/api/v1/discussions/:did/deleted', expect: { ...all(404), anon: 401 } },
  { method: 'POST', path: '/api/v1/discussions/:did/replies/:replyId/restore', expect: { ...all(404), anon: 401 } },
  { method: 'GET', path: '/api/v1/discussions/:did/replies/:replyId/deleted', expect: { ...all(404), anon: 401 } },
  { method: 'POST', path: '/api/v1/announcements/:nid/restore', expect: { ...all(404), anon: 401 } },
  { method: 'GET', path: '/api/v1/announcements/:nid/deleted', expect: { ...all(404), anon: 401 } },
  { method: 'GET', path: '/api/v1/discussions/:did', expect: member },
  { method: 'PATCH', path: '/api/v1/discussions/:did', expect: staff, body: () => ({ replies_open: false }) },
  { method: 'DELETE', path: '/api/v1/discussions/:did', expect: staff },
  { method: 'POST', path: '/api/v1/discussions/:did/replies', expect: member, body: () => ({ body: 'Reply' }) },
  // The reply is the course student's own: they and staff may remove it.
  { method: 'DELETE', path: '/api/v1/discussions/:did/replies/:replyId', expect: member },
  // admin
  { method: 'GET', path: '/api/v1/admin/users', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/stats/active-users', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/stats/timeseries', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/stats/engagement', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/stats/retention', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/stats/alerts', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/stats/alerts/export', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/users/:uid', expect: adminOnly, uid: 'adminTarget' },
  {
    method: 'PATCH',
    path: '/api/v1/admin/users/:uid',
    expect: adminOnly,
    uid: 'adminTarget',
    body: (f) => ({ expected_updated_at: f.adminTargetUpdatedAt, is_active: true }),
  },
  { method: 'GET', path: '/api/v1/admin/reports', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/reports/:rid', expect: { ...adminOnly, admin: 404 } },
  { method: 'POST', path: '/api/v1/admin/reports/:rid/resolve', expect: { ...adminOnly, admin: 404 } },
  { method: 'DELETE', path: '/api/v1/admin/reports/:rid/share', expect: { ...adminOnly, admin: 404 } },
  { method: 'GET', path: '/api/v1/admin/audit', expect: adminOnly },
  // site notice (SDD §22.50.2): behaviour in test/routes/siteNotice.test.ts
  { method: 'GET', path: '/api/v1/admin/site-notice', expect: adminOnly },
  { method: 'PUT', path: '/api/v1/admin/site-notice', expect: adminOnly, body: () => ({ level: 'info', message_zh: '公告' }) },
  { method: 'DELETE', path: '/api/v1/admin/site-notice', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/trust-pack', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/teacher-applications', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/teacher-applications/:appId', expect: adminOnly },
  { method: 'POST', path: '/api/v1/admin/teacher-applications/:appId/approve', expect: adminOnly },
  {
    method: 'POST',
    path: '/api/v1/admin/teacher-applications/:appId/reject',
    expect: adminOnly,
    body: () => ({ reason: 'Please name your department' }),
  },
  // admin overview / course views (docs/04-admin.md §4.2); school admins are covered by the 'school admin matrix' below
  { method: 'GET', path: '/api/v1/admin/overview', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/courses', expect: adminOnly },
  { method: 'GET', path: '/api/v1/admin/courses/:cid', expect: adminOnly },
  { method: 'PATCH', path: '/api/v1/admin/courses/:cid', expect: adminOnly, body: () => ({ archived: false }) },
  // SDD §22.39: only for a course whose teacher deleted their account (the fixture's has one: 409).
  {
    method: 'POST',
    path: '/api/v1/admin/courses/:cid/teacher',
    expect: { ...adminOnly, admin: 409 },
    body: () => ({ email: 'new.teacher@example.edu' }),
  },
  // schools and their class-period tables (docs/04-admin.md §4.3); school admins are covered by the 'school admin matrix' below
  { method: 'GET', path: '/api/v1/admin/schools', expect: adminOnly },
  { method: 'POST', path: '/api/v1/admin/schools', expect: adminOnly, body: () => ({ name: `Matrix ${uuidv7()}` }) },
  { method: 'PATCH', path: '/api/v1/admin/schools/:schoolId', expect: adminOnly, body: () => ({ name: `Renamed ${uuidv7()}` }) },
  // SDD §22.42, only with shared accounts: past authorisation the answer here is 404 (on: test/routes/schoolRegistry.test.ts).
  { method: 'POST', path: '/api/v1/admin/schools/registry-sync', expect: { ...adminOnly, admin: 404 } },
  {
    method: 'PUT',
    path: '/api/v1/admin/schools/:schoolId/uniauth',
    expect: { ...adminOnly, admin: 404 },
    body: () => ({ uniauth_id: null }),
  },
  {
    method: 'PUT',
    path: '/api/v1/admin/schools/:schoolId/teacher-rules',
    expect: { ...adminOnly, admin: 404 },
    body: () => ({ auto_approve_staff_domain: false, staff_affiliations: null }),
  },
  { method: 'DELETE', path: '/api/v1/admin/schools/:schoolId', expect: adminOnly },
  // No sign-in is set up for the fixture school: the admin's read is 404 (configured: test/routes/auth.schoolSso.test.ts).
  { method: 'GET', path: '/api/v1/admin/schools/:schoolId/sso', expect: { ...adminOnly, admin: 404 } },
  { method: 'PUT', path: '/api/v1/admin/schools/:schoolId/sso', expect: adminOnly, body: () => SSO_SETTINGS },
  { method: 'DELETE', path: '/api/v1/admin/schools/:schoolId/sso', expect: adminOnly },
  // A valid body needs a reachable provider; an http URL proves the request got past authorisation.
  {
    method: 'POST',
    path: '/api/v1/admin/sso/discover',
    expect: { ...adminOnly, admin: 400 },
    body: () => ({ url: 'http://idp.example.edu' }),
  },
  {
    method: 'POST',
    path: '/api/v1/admin/schools/:schoolId/roster-sync',
    expect: adminOnly,
    body: () => ({
      term: '1151',
      rows: [{ course_code: `M${uuidv7()}`, course_title: 'M', role: 'teacher', email: `m${uuidv7()}@example.edu` }],
    }),
  },
  { method: 'GET', path: '/api/v1/admin/schools/:schoolId/roster-syncs', expect: adminOnly },
  {
    method: 'PUT',
    path: '/api/v1/admin/schools/:schoolId/roster-source',
    expect: adminOnly,
    body: () => ({ enabled: false, url: 'https://registrar.example.edu/x', term: '1151' }),
  },
  // No enrolment API is set up for the fixture school: past authorisation, the answer is 404.
  { method: 'GET', path: '/api/v1/admin/schools/:schoolId/roster-source', expect: { ...adminOnly, admin: 404 } },
  { method: 'POST', path: '/api/v1/admin/schools/:schoolId/roster-source/run', expect: { ...adminOnly, admin: 404 } },
  { method: 'GET', path: '/api/v1/admin/schools/:schoolId/periods', expect: adminOnly },
  { method: 'PUT', path: '/api/v1/admin/schools/:schoolId/periods', expect: adminOnly, body: () => ({ periods: PERIODS }) },
  { method: 'DELETE', path: '/api/v1/admin/schools/:schoolId/periods', expect: adminOnly },
  // platform default class-period table (SDD §22.10)
  { method: 'GET', path: '/api/v1/admin/settings/periods', expect: superOnly },
  { method: 'PUT', path: '/api/v1/admin/settings/periods', expect: superOnly, body: () => ({ periods: PERIODS }) },
  { method: 'DELETE', path: '/api/v1/admin/settings/periods', expect: superOnly },
];

let pwCache: Promise<{ hash: string; params: string }> | undefined;

// Every cell's fixture() writes into one D1 that the whole file shares, and courses.join_code is
// UNIQUE. Random 6-letter codes collided now and then across ~2000 fixtures, so count instead.
const JOIN_ALPHABET = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
let joinSeq = 0;
function nextJoinCode(): string {
  let n = joinSeq++;
  let code = '';
  for (let i = 0; i < 6; i++, n = Math.floor(n / 32)) code = JOIN_ALPHABET.charAt(n % 32) + code;
  return code;
}

async function fixture(): Promise<Fixture> {
  const pw = await (pwCache ??= hashPassword(PW));
  const t = Date.now();
  const mk = (role: string) => ({ id: uuidv7(), role });
  const users = {
    user: mk('student'),
    cstudent: mk('student'),
    ta: mk('ta'),
    owner: mk('teacher'),
    otherOwner: mk('teacher'),
    admin: mk('admin'),
  };
  const target = mk('student');
  const adminTarget = mk('student');
  const cid = uuidv7();
  const otherCid = uuidv7();
  const fid = uuidv7();
  const joinCode = nextJoinCode();
  const insUser = (u: { id: string; role: string }) =>
    d1
      .prepare(
        `INSERT INTO users (id, email, display_name, role, password_hash, password_params, activated_at, email_verified_at, created_at, updated_at) VALUES (?, ?, 'M', ?, ?, ?, ?, ?, ?, ?)`,
      )
      .bind(u.id, `${u.id}@x.edu`, u.role, pw.hash, pw.params, t, t, t, t);
  const insMember = (c: string, u: { id: string }, role: string, seat: number | null) =>
    d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, joined_via, created_at) VALUES (?, ?, ?, ?, 'manual', ?)`,
      )
      .bind(c, u.id, role, seat, t);
  await d1.batch([
    ...[...Object.values(users), target, adminTarget].map(insUser),
    ...[...Object.values(users), target, adminTarget].map((u) =>
      d1.prepare(`INSERT INTO user_consents (user_id, version, accepted_at) VALUES (?, ?, ?)`).bind(u.id, POLICY.TERMS_VERSION, t),
    ),
    d1
      .prepare(`INSERT INTO courses (id, owner_id, title, join_code, created_at, updated_at) VALUES (?, ?, 'C', ?, ?, ?)`)
      .bind(cid, users.owner.id, joinCode, t, t),
    d1
      .prepare(`INSERT INTO courses (id, owner_id, title, created_at, updated_at) VALUES (?, ?, 'Other', ?, ?)`)
      .bind(otherCid, users.otherOwner.id, t, t),
    insMember(cid, users.owner, 'owner', null),
    insMember(cid, users.ta, 'ta', null),
    insMember(cid, users.cstudent, 'student', 1),
    insMember(cid, target, 'student', 2),
    insMember(otherCid, users.otherOwner, 'owner', null),
    d1.prepare(`INSERT INTO folders (id, course_id, name, created_at) VALUES (?, ?, 'F', ?)`).bind(fid, cid, t),
  ]);
  const imp = await previewImport(env, cid, users.owner.id, `email\nimp-${uuidv7()}@school.edu`);
  const sheet = (id: string, code: number) =>
    d1.batch([
      d1
        .prepare(
          `INSERT INTO attendance_sessions (id, course_id, title, mode, status, on_time_min, late_min, code_required, status_changed_at, created_by, created_at) VALUES (?, ?, 'A', 'quick', 'scheduled', 3, 5, ?, ?, ?, ?)`,
        )
        .bind(id, cid, code, t, users.owner.id, t),
      d1
        .prepare(
          `INSERT INTO attendance_records (attendance_id, user_id, status, updated_at) SELECT ?, user_id, 'absent', ? FROM course_members WHERE course_id = ? AND course_role = 'student'`,
        )
        .bind(id, t, cid),
    ]);
  const scheduledSheet = uuidv7();
  const openSheetId = uuidv7();
  await sheet(scheduledSheet, 0);
  await sheet(openSheetId, 1);
  await openAttendance(env, openSheetId, {});
  const question = {
    kind: 'question' as const,
    status: 'ready' as const,
    anonymous: false,
    allow_revise: false,
    show_names: false,
    items: [
      {
        type: 'single' as const,
        prompt: 'p',
        options: [
          { label: 'A', is_correct: true },
          { label: 'B', is_correct: false },
        ],
      },
    ],
  };
  const ready = await createActivity(env, cid, users.owner.id, question, {});
  const live = await createActivity(env, cid, users.owner.id, question, {});
  await openActivity(env, live.id, {});
  // Class feedback is on, so a student's vote passes (SDD §22.18).
  await liveStub(env, cid).setFeedback({ courseId: cid, open: true });
  await liveStub(env, cid).startPulse({ courseId: cid }); // SDD §22.57: /pulse/mine needs one running
  // The Q&A wall is on with another student's question (SDD §22.21): a vote on it passes.
  await liveStub(env, cid).setQa({ courseId: cid, actor: { userId: users.owner.id, courseRole: 'owner', displayName: '' }, open: true });
  const fileRow = (owner: string, purpose: string) => {
    const id = uuidv7();
    return [
      id,
      d1
        .prepare(
          `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at) VALUES (?, ?, ?, ?, ?, 'image/png', 1, 'committed', ?, ?)`,
        )
        .bind(id, owner, cid, purpose, `c/${cid}/${purpose}/${id}`, t, t),
    ] as const;
  };
  const [staffFile, staffFileStmt] = fileRow(users.owner.id, 'item_media');
  const [studentHwFile, hwFileStmt] = fileRow(users.cstudent.id, 'assignment_submission');
  const hid = uuidv7();
  const eid = uuidv7();
  const gid = uuidv7();
  const sid = uuidv7();
  const schoolId = uuidv7();
  const nid = uuidv7();
  const notifId = uuidv7();
  const did = uuidv7();
  const replyId = uuidv7();
  const eKey = `exports/${cid}/${eid}.csv`;
  // A settled response of the ready question (grading target for /responses/:rid/grade).
  const rid = uuidv7();
  const subId = uuidv7();
  await d1
    .prepare(`INSERT INTO schools (id, name, created_at, updated_at) VALUES (?, ?, ?, ?)`)
    .bind(schoolId, `Matrix School ${schoolId}`, t, t)
    .run();
  await d1.batch([
    d1
      .prepare(
        `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status, submitted_at) VALUES (?, ?, 1, ?, ?, 'submitted', ?)`,
      )
      .bind(subId, ready.id, `u:${users.cstudent.id}`, users.cstudent.id, t),
    d1
      .prepare(
        `INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, answer_json, submitted_at) VALUES (?, ?, ?, ?, 1, ?, ?, '{"text":"x"}', ?)`,
      )
      .bind(rid, subId, ready.id, ready.items[0]?.id ?? '', `u:${users.cstudent.id}`, users.cstudent.id, t),
  ]);
  await d1.batch([
    staffFileStmt,
    hwFileStmt,
    d1
      .prepare(
        `INSERT INTO assignments (id, course_id, title, status, created_by, created_at, updated_at) VALUES (?, ?, 'HW', 'published', ?, ?, ?)`,
      )
      .bind(hid, cid, users.owner.id, t, t),
    // cstudent has handed it in, so staff can grade it (T-HW-03).
    d1
      .prepare(`INSERT INTO assignment_submissions (assignment_id, user_id, file_id, submitted_at) VALUES (?, ?, ?, ?)`)
      .bind(hid, users.cstudent.id, studentHwFile, t),
    d1
      .prepare(`INSERT INTO announcements (id, course_id, title, author_id, published_at, updated_at) VALUES (?, ?, 'News', ?, ?, ?)`)
      .bind(nid, cid, users.owner.id, t, t),
    // The course student's inbox row, for POST /notifications/:id/read (own rows only).
    d1
      .prepare(
        `INSERT INTO notifications (id, user_id, kind, course_id, ref_id, title, created_at) VALUES (?, ?, 'announcement', ?, ?, 'News', ?)`,
      )
      .bind(notifId, users.cstudent.id, cid, nid, t),
    d1
      .prepare(`INSERT INTO discussion_topics (id, course_id, title, author_id, created_at, updated_at) VALUES (?, ?, 'Topic', ?, ?, ?)`)
      .bind(did, cid, users.owner.id, t, t),
    d1
      .prepare(`INSERT INTO discussion_replies (id, topic_id, author_id, body, created_at) VALUES (?, ?, ?, 'Mine', ?)`)
      .bind(replyId, did, users.cstudent.id, t),
    // Messages to the teacher are open, so the course student's message passes.
    d1.prepare(`UPDATE courses SET messages_open = 1 WHERE id = ?`).bind(cid),
    d1
      .prepare(
        `INSERT INTO export_jobs (id, course_id, requested_by, kind, format, status, r2_key, file_name, created_at, expires_at) VALUES (?, ?, ?, 'attendance', 'csv', 'done', ?, 'x.csv', ?, ?)`,
      )
      .bind(eid, cid, users.owner.id, eKey, t, Date.now() + 86_400_000),
  ]);
  await env.UNICOU_R2_EXPORTS.put(eKey, 'a,b');
  await d1.batch([
    d1.prepare(`INSERT INTO groups (id, course_id, name, sort, created_at) VALUES (?, ?, 'G', 1, ?)`).bind(gid, cid, t),
    d1.prepare(`INSERT INTO group_members (group_id, user_id, course_id) VALUES (?, ?, ?)`).bind(gid, users.cstudent.id, cid),
    d1
      .prepare(
        `INSERT INTO attendance_schedules (id, course_id, mode, start_date, end_date, weekdays, time_of_day, on_time_min, late_min, created_by, created_at)
       VALUES (?, ?, 'quick', '2099-01-01', '2099-01-31', 127, '09:00', 3, 5, ?, ?)`,
      )
      .bind(sid, cid, users.owner.id, t),
  ]);
  // `user` has a pending teacher application naming no school (schoolAdminFixture moves it to the home school).
  const appId = uuidv7();
  await d1
    .prepare(`INSERT INTO teacher_applications (id, user_id, status, created_at, updated_at) VALUES (?, ?, 'pending', ?, ?)`)
    .bind(appId, users.user.id, t, t)
    .run();
  return {
    ids: {
      cid,
      fid,
      iid: imp.import_id,
      targetStudent: target.id,
      adminTarget: adminTarget.id,
      scheduledSheet,
      openSheet: openSheetId,
      readyAid: ready.id,
      openAid: live.id,
      itemId: live.items[0]?.id ?? '',
      optionId: live.items[0]?.options[0]?.id ?? '',
      staffFile,
      studentHwFile,
      hid,
      eid,
      gid,
      sid,
      nid,
      did,
      replyId,
      rid,
      schoolId,
      appId,
      notifId,
    },
    users,
    joinCode,
    adminTargetUpdatedAt: t,
  };
}

/** M5-B07: an open inter-group peer review; cstudent's group (gid) rates the target student's group. */
async function peerFixture(f: Fixture): Promise<{ peerAid: string; peerGroup: string; peerCriterion: string }> {
  const cid = f.ids.cid;
  const peerGroup = uuidv7();
  await d1.batch([
    d1.prepare(`INSERT INTO groups (id, course_id, name, sort, created_at) VALUES (?, ?, 'G2', 2, ?)`).bind(peerGroup, cid, Date.now()),
    d1.prepare(`INSERT INTO group_members (group_id, user_id, course_id) VALUES (?, ?, ?)`).bind(peerGroup, f.ids.targetStudent, cid),
  ]);
  const a = await createActivity(
    env,
    cid,
    f.users.owner.id,
    {
      kind: 'peer',
      status: 'ready',
      anonymous: false,
      allow_revise: false,
      show_names: false,
      items: [],
      peer: { mode: 'inter', criteria: [{ name: 'C', max_score: 5, rating_enabled: true, comment_enabled: true }] },
    },
    {},
  );
  await openActivity(env, a.id, {});
  await setPeerTargets(env, a.id, [peerGroup]);
  return { peerAid: a.id, peerGroup, peerCriterion: (a as { peer?: { criteria: { id: string }[] } }).peer?.criteria[0]?.id ?? '' };
}

/** A roster file that only has student numbers, previewed by the owner. */
async function matchPreview(f: Fixture): Promise<string> {
  const res = await call('POST', `/courses/${f.ids.cid}/roster-imports`, {
    headers: { Authorization: `Bearer ${await accessToken(f.users.owner)}` },
    body: { paste: 'B00001\tA', match: true },
  });
  return (await res.json<{ import_id: string }>()).import_id;
}

/** A Q&A question by `userId` (only for rows with :qid: a question starts the author's cooldown). */
async function qaQuestion(f: Fixture, userId: string): Promise<string> {
  const r = await liveStub(env, f.ids.cid).askQa({
    courseId: f.ids.cid,
    actor: { userId, courseRole: 'student', displayName: '' },
    text: 'Q',
  });
  return unwrap(r).id;
}

function resolvePath(row: Row, f: Fixture): string {
  return row.path
    .replace('/api/v1', '')
    .replace(':appId', f.ids.appId)
    .replace(':deckId', '00000000-0000-7000-8000-000000000000')
    .replace(':page', '1')
    .replace(':cid', f.ids.cid)
    .replace(':provider', 'apple')
    .replace(':kind', 'weighted_grades')
    .replace(':id', row.notification ? f.ids.notifId : 'no-such-passkey')
    .replace(':fid', row.file ? f.ids.staffFile : f.ids.fid)
    .replace(':hid', f.ids.hid)
    .replace(':eid', f.ids.eid)
    .replace(':gid', f.ids.gid)
    .replace(':sid', f.ids.sid)
    .replace(':schoolId', f.ids.schoolId)
    .replace(':nid', f.ids.nid)
    .replace(':replyId', f.ids.replyId)
    .replace(':did', f.ids.did)
    .replace(':rid', f.ids.rid)
    .replace(':qid', f.ids.qid ?? '')
    .replace(':device_token', matrixLiveToken(f))
    .replace(':token', `matrix-device-token-${uuidv7()}`)
    .replace(':iid', f.ids.iid)
    .replace(':atid', row.sheet === 'scheduled' ? f.ids.scheduledSheet : f.ids.openSheet)
    .replace(':aid', row.activity === 'ready' ? f.ids.readyAid : row.activity === 'peer' ? (f.ids.peerAid ?? '') : f.ids.openAid)
    .replace(':uid', row.uid === 'cstudent' ? f.users.cstudent.id : row.uid === 'ta' ? f.users.ta.id : f.ids[row.uid ?? 'targetStudent']);
}

/** The course student's push token for the lock-screen rows (see the PUT row's body). */
function matrixLiveToken(f: Fixture): string {
  return `matrix-live-token-${f.users.cstudent.id}`;
}

describe('route table coverage', () => {
  it('every registered /api/v1 route has a row (and no stale rows)', () => {
    const registered = new Set(
      app.routes.filter((r) => r.method !== 'ALL' && r.path.startsWith('/api/v1')).map((r) => `${r.method} ${r.path}`),
    );
    const declared = new Set(ROUTES.map((r) => `${r.method} ${r.path}`));
    expect([...registered].filter((k) => !declared.has(k)).sort(), 'routes missing from the matrix').toEqual([]);
    expect([...declared].filter((k) => !registered.has(k)).sort(), 'matrix rows without a route').toEqual([]);
  });
});

describe('permission matrix', () => {
  const cells = ROUTES.flatMap((row) => (row.expect === 'pub' ? [] : PERSONAS.map((p) => [row, p] as const)));
  it.each(cells.map(([row, p]) => [`${row.method} ${row.path}`, p, row.expect === 'pub' ? 'allow' : row.expect[p], row] as const))(
    '%s as %s → %s',
    async (_name, persona, expected, row) => {
      const f = await fixture();
      if (row.activity === 'peer') Object.assign(f.ids, await peerFixture(f));
      if (row.iid === 'match') f.ids.iid = await matchPreview(f);
      if (row.path.includes(':qid')) f.ids.qid = await qaQuestion(f, row.qa === 'own' ? f.users.cstudent.id : f.ids.targetStudent);
      const headers: Record<string, string> = {
        ...(row.headers?.() ?? {}),
        ...(persona === 'anon' ? {} : { Authorization: `Bearer ${await accessToken(f.users[persona])}` }),
      };
      const res = await call(row.method, resolvePath(row, f), {
        headers,
        browser: false,
        env: testEnv(),
        ...(row.body ? { body: await row.body(f) } : {}),
      });
      if (expected === 'allow') {
        expect(res.status, await res.clone().text()).toBeGreaterThanOrEqual(200);
        expect(res.status, await res.clone().text()).toBeLessThan(300);
      } else {
        expect(res.status, await res.clone().text()).toBe(expected);
      }
    },
  );
});

/**
 * What a body holds, not only who gets a 200 (SDD §22.76): no GET hands a student a classmate's e-mail address or student number, and
 * nothing outside the public list may be kept by a shared cache. A new route joins by being in ROUTES.
 */
describe('student personal data sweep', () => {
  const gets = ROUTES.filter((r) => r.method === 'GET');
  const NO = 'SENTINEL-4242';
  /** Answers that are the same for everyone, so an intermediary may keep them. */
  const PUBLIC_CACHE = new Set(['config', 'error-codes', 'periods', 'schools', 'status', 'auth/sso/schools'].map((p) => `/api/v1/${p}`));

  async function sweep(f: Fixture, headers: Record<string, string>): Promise<{ ok: number; leaks: string[] }> {
    let ok = 0;
    const leaks: string[] = [];
    const own = `${f.users.cstudent.id}@x.edu`;
    for (const row of gets) {
      const res = await call('GET', resolvePath(row, f), {
        headers: { ...(row.headers?.() ?? {}), ...headers },
        browser: false,
        env: testEnv(),
      });
      if (res.status >= 101 && res.status < 200) continue;
      const body = (await res.text()).replaceAll(own, '');
      if (res.ok) ok++;
      if (body.includes('@x.edu') || body.includes(NO)) leaks.push(`${row.path}: personal data`);
      const cc = res.headers.get('Cache-Control') ?? '';
      if (!/private|no-store/.test(cc) && !PUBLIC_CACHE.has(row.path)) leaks.push(`${row.path}: Cache-Control "${cc}"`);
    }
    return { ok, leaks };
  }

  async function marked(): Promise<Fixture> {
    const f = await fixture();
    Object.assign(f.ids, await peerFixture(f));
    f.ids.qid = await qaQuestion(f, f.ids.targetStudent);
    await d1.batch([
      d1.prepare(`UPDATE users SET default_student_no = ? WHERE id = ?`).bind(NO, f.ids.targetStudent),
      d1
        .prepare(`UPDATE course_members SET student_no = ?, student_no_state = 'confirmed' WHERE course_id = ? AND user_id = ?`)
        .bind(NO, f.ids.cid, f.ids.targetStudent),
    ]);
    return f;
  }

  it('a classmate’s address and number are in no answer to a student', async () => {
    const f = await marked();
    const headers = { Authorization: `Bearer ${await accessToken(f.users.cstudent)}` };
    const { ok, leaks } = await sweep(f, headers);
    expect(leaks).toEqual([]);
    expect(ok).toBeGreaterThan(40);
    // The markers are real: staff do see them.
    const staffView = await call('GET', `/courses/${f.ids.cid}/members`, {
      headers: { Authorization: `Bearer ${await accessToken(f.users.owner)}` },
      browser: false,
    });
    expect(await staffView.text()).toContain(NO);
  });

  it('nor to a removed student, an outsider or a signed-out visitor; course content is closed to all three', async () => {
    const f = await marked();
    await d1
      .prepare(`UPDATE course_members SET status = 'removed', removed_at = 1 WHERE course_id = ? AND user_id = ?`)
      .bind(f.ids.cid, f.users.cstudent.id)
      .run();
    for (const who of [f.users.cstudent, null]) {
      const headers: Record<string, string> = who === null ? {} : { Authorization: `Bearer ${await accessToken(who)}` };
      expect((await sweep(f, headers)).leaks).toEqual([]);
      for (const row of gets.filter((r) => r.path.startsWith('/api/v1/courses/:cid') && r.expect !== 'pub')) {
        const res = await call('GET', resolvePath(row, f), { headers, browser: false, env: testEnv() });
        expect(res.status, row.path).toBe(who === null ? 401 : 404);
      }
    }
  });
});

/**
 * School admins (docs/04-admin.md §2): every /admin/* row × a school admin of the fixture course's school (`same`),
 * of another school (`other`) and one without a school (`none`). The course owner and the user-edit target belong to
 * the `same` school; :schoolId points at it. Filtered reads are `allow` for `other` (they only see their own school;
 * test/routes/admin.isolation.test.ts checks the contents). Rows missing here fail the coverage test.
 */
const SCHOOL_ADMINS = ['same', 'other', 'none'] as const;
type SchoolAdmin = (typeof SCHOOL_ADMINS)[number];
const filtered = { same: 'allow', other: 'allow', none: 403 } as const;
const ownSchoolOnly = { same: 'allow', other: 404, none: 403 } as const;
const ownSchoolId = { same: 'allow', other: 403, none: 403 } as const;
const platformOnly = { same: 403, other: 403, none: 403 } as const;
const SCHOOL_ADMIN_EXPECT: Record<string, Record<SchoolAdmin, Expect>> = {
  'GET /api/v1/admin/overview': filtered,
  'GET /api/v1/admin/stats/active-users': filtered,
  'GET /api/v1/admin/stats/timeseries': filtered,
  'GET /api/v1/admin/stats/engagement': filtered,
  'GET /api/v1/admin/stats/retention': filtered,
  'GET /api/v1/admin/stats/alerts': filtered,
  'GET /api/v1/admin/stats/alerts/export': filtered,
  'GET /api/v1/admin/users': filtered,
  'GET /api/v1/admin/users/:uid': ownSchoolOnly,
  'PATCH /api/v1/admin/users/:uid': ownSchoolOnly,
  'GET /api/v1/admin/courses': filtered,
  'GET /api/v1/admin/courses/:cid': ownSchoolOnly,
  'PATCH /api/v1/admin/courses/:cid': ownSchoolOnly,
  'POST /api/v1/admin/courses/:cid/teacher': platformOnly,
  'GET /api/v1/admin/reports': platformOnly,
  'GET /api/v1/admin/reports/:rid': platformOnly,
  'POST /api/v1/admin/reports/:rid/resolve': platformOnly,
  'DELETE /api/v1/admin/reports/:rid/share': platformOnly,
  'GET /api/v1/admin/audit': platformOnly,
  'GET /api/v1/admin/site-notice': platformOnly,
  'PUT /api/v1/admin/site-notice': platformOnly,
  'DELETE /api/v1/admin/site-notice': platformOnly,
  'GET /api/v1/admin/trust-pack': filtered,
  'GET /api/v1/admin/teacher-applications': filtered,
  'GET /api/v1/admin/teacher-applications/:appId': ownSchoolOnly,
  'POST /api/v1/admin/teacher-applications/:appId/approve': ownSchoolOnly,
  'POST /api/v1/admin/teacher-applications/:appId/reject': ownSchoolOnly,
  'GET /api/v1/admin/schools': filtered,
  'POST /api/v1/admin/schools': platformOnly,
  'PATCH /api/v1/admin/schools/:schoolId': platformOnly,
  'POST /api/v1/admin/schools/registry-sync': platformOnly,
  'PUT /api/v1/admin/schools/:schoolId/uniauth': platformOnly,
  'PUT /api/v1/admin/schools/:schoolId/teacher-rules': platformOnly,
  'DELETE /api/v1/admin/schools/:schoolId': platformOnly,
  'GET /api/v1/admin/schools/:schoolId/sso': { same: 404, other: 403, none: 403 },
  'PUT /api/v1/admin/schools/:schoolId/sso': platformOnly,
  'DELETE /api/v1/admin/schools/:schoolId/sso': platformOnly,
  'POST /api/v1/admin/sso/discover': platformOnly,
  'POST /api/v1/admin/schools/:schoolId/roster-sync': ownSchoolId,
  'GET /api/v1/admin/schools/:schoolId/roster-syncs': ownSchoolId,
  'PUT /api/v1/admin/schools/:schoolId/roster-source': ownSchoolId,
  'GET /api/v1/admin/schools/:schoolId/roster-source': { same: 404, other: 403, none: 403 },
  'POST /api/v1/admin/schools/:schoolId/roster-source/run': { same: 404, other: 403, none: 403 },
  'GET /api/v1/admin/schools/:schoolId/periods': ownSchoolId,
  'PUT /api/v1/admin/schools/:schoolId/periods': ownSchoolId,
  'DELETE /api/v1/admin/schools/:schoolId/periods': ownSchoolId,
  'GET /api/v1/admin/settings/periods': platformOnly,
  'PUT /api/v1/admin/settings/periods': platformOnly,
  'DELETE /api/v1/admin/settings/periods': platformOnly,
};

/** Puts the course owner and the user-edit target into a fresh school and mints the three school admins. */
async function schoolAdminFixture(f: Fixture): Promise<Record<SchoolAdmin, { id: string }>> {
  const t = Date.now();
  const home = uuidv7();
  const away = uuidv7();
  const admins = { same: uuidv7(), other: uuidv7(), none: uuidv7() };
  const insAdmin = (id: string, school: string | null) =>
    d1
      .prepare(
        `INSERT INTO users (id, email, display_name, role, admin_scope, school_id, activated_at, email_verified_at, created_at, updated_at) VALUES (?, ?, 'SA', 'admin', 'school', ?, ?, ?, ?, ?)`,
      )
      .bind(id, `${id}@x.edu`, school, t, t, t, t);
  await d1.batch([
    d1
      .prepare(`INSERT INTO schools (id, name, created_at, updated_at) VALUES (?, ?, ?, ?), (?, ?, ?, ?)`)
      .bind(home, `Home ${home}`, t, t, away, `Away ${away}`, t, t),
    // school_id only: updated_at stays what the PATCH /admin/users row sends as expected_updated_at.
    d1.prepare(`UPDATE users SET school_id = ? WHERE id IN (?, ?)`).bind(home, f.users.owner.id, f.ids.adminTarget),
    d1.prepare(`UPDATE teacher_applications SET school_id = ? WHERE id = ?`).bind(home, f.ids.appId),
    insAdmin(admins.same, home),
    insAdmin(admins.other, away),
    insAdmin(admins.none, null),
    ...Object.values(admins).map((id) =>
      d1.prepare(`INSERT INTO user_consents (user_id, version, accepted_at) VALUES (?, ?, ?)`).bind(id, POLICY.TERMS_VERSION, t),
    ),
  ]);
  f.ids.schoolId = home;
  return { same: { id: admins.same }, other: { id: admins.other }, none: { id: admins.none } };
}

describe('school admin matrix', () => {
  const adminRows = ROUTES.filter((r) => r.path.startsWith('/api/v1/admin/'));

  it('every /admin route has school-admin expectations (and no stale ones)', () => {
    const declared = adminRows.map((r) => `${r.method} ${r.path}`).sort();
    expect(Object.keys(SCHOOL_ADMIN_EXPECT).sort()).toEqual(declared);
  });

  const cells = adminRows.flatMap((row) => SCHOOL_ADMINS.map((p) => [row, p] as const));
  it.each(
    cells.map(
      ([row, p]) => [`${row.method} ${row.path}`, p, SCHOOL_ADMIN_EXPECT[`${row.method} ${row.path}`]?.[p] ?? 'allow', row] as const,
    ),
  )('%s as %s-school admin → %s', async (_name, persona, expected, row) => {
    const f = await fixture();
    const admins = await schoolAdminFixture(f);
    const res = await call(row.method, resolvePath(row, f), {
      headers: { ...(row.headers?.() ?? {}), Authorization: `Bearer ${await accessToken(admins[persona])}` },
      browser: false,
      env: testEnv(),
      ...(row.body ? { body: await row.body(f) } : {}),
    });
    if (expected === 'allow') {
      expect(res.status, await res.clone().text()).toBeGreaterThanOrEqual(200);
      expect(res.status, await res.clone().text()).toBeLessThan(300);
    } else {
      expect(res.status, await res.clone().text()).toBe(expected);
    }
  });
});

/**
 * M5-B04: who may answer / read a group activity and its image answers (T-QST-09, S-LIVE-07/08, SDD §13.3).
 * The route rows above cover course roles; these cells cover the group snapshot and file ownership.
 */
describe('group and image answer matrix (M5-B04)', () => {
  type Who = 'sender' | 'teammate' | 'otherGroup' | 'ungrouped' | 'ta' | 'owner' | 'outsider';
  const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48, 0x44, 0x52]);

  async function groupFixture() {
    const { liveCourse, createQuestion, playQuestion, uploadFile } = await import('../helpers/live');
    const { addMember, bearer: b, createUser } = await import('../helpers/fixtures');
    const lc = await liveCourse(4);
    const [sender, teammate, otherGroup, ungrouped] = lc.students.map((u) => ({ id: u.id })) as [
      { id: string },
      { id: string },
      { id: string },
      { id: string },
    ];
    const ta = await createUser();
    await addMember(lc.cid, ta, 'ta');
    const outsider = await createUser();
    await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: [sender.id, teammate.id] }, headers: lc.staffHeaders });
    await call('POST', `/courses/${lc.cid}/groups`, { body: { user_ids: [otherGroup.id] }, headers: lc.staffHeaders });
    const q = await createQuestion(lc, { answer_mode: 'group' }, { type: 'image', prompt: 'photo', options: [] });
    await playQuestion(lc, q);
    const img = await uploadFile(lc, sender, 'answer_image', PNG, 'image/png', 'a.png');
    const who: Record<Who, { id: string }> = { sender, teammate, otherGroup, ungrouped, ta, owner: lc.teacher, outsider };
    return { lc, q, img, who, uploadFile, h: async (w: Who) => b(who[w]) };
  }

  it('answering a group activity: snapshot members only, own image only', async () => {
    const f = await groupFixture();
    const post = async (w: Who, fileId: string) =>
      call('POST', `/activities/${f.q.id}/responses`, {
        body: { item_id: f.q.items[0]?.id, answer: { file_id: fileId } },
        headers: { ...(await f.h(w)), 'Idempotency-Key': crypto.randomUUID() },
      });
    // Everyone tries the sender's image (sender last): only the sender may use it (imageNotUsable / no group / role).
    const expected: Record<Who, number> = {
      teammate: 400,
      otherGroup: 400,
      ungrouped: 409,
      ta: 403,
      owner: 403,
      outsider: 404,
      sender: 200,
    };
    for (const w of Object.keys(expected) as Who[]) expect((await post(w, f.img)).status, w).toBe(expected[w]);
    // Then the teammate is refused because the group already answered.
    const own = await f.uploadFile(f.lc, f.who.teammate, 'answer_image', PNG, 'image/png', 'b.png');
    expect((await post('teammate', own)).status).toBe(409);
  });

  it('reading the group answer and its image', async () => {
    const f = await groupFixture();
    await call('POST', `/activities/${f.q.id}/responses`, {
      body: { item_id: f.q.items[0]?.id, answer: { file_id: f.img } },
      headers: { ...(await f.h('sender')), 'Idempotency-Key': crypto.randomUUID() },
    });
    const sees: Record<Who, number | 'none'> = {
      sender: 1,
      teammate: 1,
      otherGroup: 0,
      ungrouped: 0,
      ta: 'none',
      owner: 'none',
      outsider: 'none',
    };
    for (const w of Object.keys(sees) as Who[]) {
      const res = await call('GET', `/activities/${f.q.id}/my-response`, { headers: await f.h(w) });
      if (sees[w] === 'none') {
        expect(res.status, w).toBe(w === 'outsider' ? 404 : 403);
        continue;
      }
      const body = await res.json<{ results: { answer: { file_url?: string } }[] }>();
      expect(body.results.length, w).toBe(sees[w]);
      if (body.results[0]?.answer.file_url)
        expect((await call('GET', body.results[0].answer.file_url.replace('/api/v1', ''))).status, w).toBe(200);
    }
    // Direct download tokens for an answer image: owner and staff only (SDD §13.3).
    const direct: Record<Who, number> = { sender: 200, teammate: 404, otherGroup: 404, ungrouped: 404, ta: 200, owner: 200, outsider: 404 };
    for (const w of Object.keys(direct) as Who[])
      expect((await call('POST', `/uploads/${f.img}/download-url`, { headers: await f.h(w) })).status, w).toBe(direct[w]);
  });
});
