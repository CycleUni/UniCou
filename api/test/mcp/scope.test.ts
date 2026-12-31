/** The MCP allowlist as a table (docs/11-mcp-server.md §4): what each scope reaches, and what none may ever reach. */
import { describe, expect, it } from 'vitest';
import { app } from '../../src/app';
import { MCP_KINDS, MCP_SCOPES, type McpScope } from '../../src/mcp/contract';
import { MCP_CALLS } from '../../src/mcp/rules';
import { mcpCallFor, mcpCallsOf, mcpCourseAllows, mcpOfClaim, mcpQueryAllowed, mcpScopeAllows, mcpScopesOf } from '../../src/mcp/scope';

const ID = '0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b';
const ALL: McpScope[] = MCP_KINDS.flatMap((k) => [...MCP_SCOPES[k]]);
const fill = (path: string) => path.replaceAll('{id}', ID).replaceAll('{username}', 'amy.lin');

/** The document's rows, written out again so that a change of the list has to be made on purpose in both places. */
const DOC: Record<McpScope, string> = {
  'me:timetable':
    'GET /me/timetable, GET /me/timetable/history, POST /me/timetable/entries, PUT /me/timetable/entries/{id}, DELETE /me/timetable/entries/{id}, POST /me/timetable/history/{id}/restore',
  'me:library':
    'GET /me/question-sets, GET /me/question-sets/{id}, GET /me/review/queue, GET /me/review/book, GET /me/study-plan, GET /me/study-reminder, POST /me/question-sets, PATCH /me/question-sets/{id}, POST /me/question-sets/{id}/items, POST /uploads, DELETE /me/question-sets/{id}, PUT /me/question-sets/{id}/progress, DELETE /me/question-sets/{id}/share, POST /me/review/items/{id}, DELETE /me/study-exams/{id}, PUT /me/study-reminder',
  'me:settings':
    'GET /me, GET /schools, GET /notifications, GET /notifications/preferences, GET /me/teacher-application, PATCH /me, PUT /me/periods, DELETE /me/periods, PUT /notifications/preferences, POST /notifications/{id}/read, POST /notifications/read-all',
  'me:social':
    'GET /me/friends, GET /me/friends/{id}/timetable, GET /me/blocks, GET /users/@{username}, POST /me/friends/requests, POST /me/friends/{id}/accept, DELETE /me/friends/{id}, POST /me/blocks, DELETE /me/blocks/{id}, POST /reports',
  'student:read':
    'GET /courses, GET /courses/{id}, GET /me/timetable, GET /courses/{id}/assignments, GET /courses/{id}/announcements, GET /announcements/{id}',
  'student:records': 'GET /courses/{id}/me/grade, GET /courses/{id}/me/attendance, GET /courses/{id}/me/stats, GET /me/study-plan',
  'student:plan': 'POST /me/study-exams',
  'student:work':
    'GET /courses/{id}/activities, GET /activities/{id}, GET /activities/{id}/my-response, PUT /assignments/{id}/my-feedback/open, PUT /assignments/{id}/my-feedback/response, POST /courses/join:preview, POST /courses/join, POST /courses/{id}/leave',
  'student:messages':
    'GET /courses/{id}/discussions, GET /discussions/{id}, GET /discussions/{id}/replies/{id}/deleted, GET /courses/{id}/messages/me, POST /courses/{id}/messages/me, POST /discussions/{id}/replies, DELETE /discussions/{id}/replies/{id}, POST /discussions/{id}/replies/{id}/restore',
  'teacher:read':
    'GET /courses, GET /courses/{id}, GET /me/timetable, GET /courses/{id}/folders, GET /courses/{id}/activities, GET /activities/{id}, GET /activities/{id}/stats, GET /activities/{id}/exam-stats, GET /activities/{id}/item-analysis, GET /courses/{id}/assignments, GET /courses/{id}/announcements, GET /courses/{id}/stats/folders, GET /courses/{id}/review-hotspots',
  'teacher:students':
    'GET /courses/{id}/members, GET /courses/{id}/attendance/summary, GET /courses/{id}/grades, GET /courses/{id}/stats/students, GET /activities/{id}/responses, GET /assignments/{id}/submissions, GET /courses/{id}/early-warning',
  'teacher:draft':
    'POST /courses/{id}/activities, POST /courses/{id}/assignments, POST /me/question-sets/{id}/add-to-course, POST /uploads',
  'teacher:content':
    'GET /courses/terms, GET /courses/{id}/question-sources, GET /courses/{id}/slides, GET /courses/{id}/calibration, GET /activities/{id}/learning, GET /activities/{id}/reasons, GET /activities/{id}/transfer/suggestions, GET /assignments/{id}/feedback-first, GET /activities/{id}/deleted, GET /assignments/{id}/deleted, GET /folders/{id}/deleted, POST /uploads, POST /courses/{id}/activities, PUT /activities/{id}, POST /activities/{id}/duplicate, DELETE /activities/{id}, POST /activities/{id}/restore, PUT /activities/{id}/schedule, DELETE /activities/{id}/schedule, PUT /activities/{id}/misconceptions, PUT /activities/{id}/learning, PUT /activities/{id}/reasons, POST /courses/{id}/copy-activities, POST /courses/{id}/question-picks, PATCH /assignments/{id}, DELETE /assignments/{id}, POST /assignments/{id}/restore, PUT /assignments/{id}/feedback-first, DELETE /assignments/{id}/feedback-first, POST /courses/{id}/folders, PATCH /folders/{id}, DELETE /folders/{id}, POST /folders/{id}/restore, POST /courses, POST /courses/{id}/copy, PATCH /courses/{id}, PUT /courses/{id}/meetings, PUT /courses/{id}/periods, DELETE /courses/{id}/periods, POST /courses/{id}/archive, POST /courses/{id}/unarchive',
  'teacher:live':
    'GET /courses/{id}, GET /courses/{id}/live, GET /activities/{id}, GET /activities/{id}/windows, GET /activities/{id}/monitor, GET /courses/{id}/attendance, GET /attendance/{id}, GET /attendance/{id}/records, GET /attendance/{id}/records/{id}, GET /courses/{id}/attendance-schedules, GET /attendance-schedules/{id}, GET /courses/{id}/class-sessions, GET /courses/{id}/class-sessions/{id}/report, POST /activities/{id}/open, POST /activities/{id}/close, POST /activities/{id}/reset, PATCH /activities/{id}/live, POST /activities/{id}/rounds, POST /activities/{id}/transfer/push, POST /courses/{id}/quick, POST /activities/{id}/keep-images, PUT /activities/{id}/windows/{id}, DELETE /activities/{id}/windows/{id}, POST /activities/{id}/windows:bulk, POST /courses/{id}/attendance, PATCH /attendance/{id}, DELETE /attendance/{id}, POST /attendance/{id}/open, POST /attendance/{id}/close, PATCH /attendance/{id}/records/{id}, POST /courses/{id}/attendance-schedules, PATCH /attendance-schedules/{id}, DELETE /attendance-schedules/{id}, POST /courses/{id}/class-sessions/current/end, POST /courses/{id}/draws, PUT /courses/{id}/live-feedback, POST /courses/{id}/live-feedback/reset, POST /courses/{id}/live-feedback/pulse, POST /courses/{id}/live-feedback/pulse/end, PUT /courses/{id}/live-qa, POST /courses/{id}/live-qa/clear, PATCH /courses/{id}/live-qa/questions/{id}',
  'teacher:grades':
    'GET /activities/{id}, GET /activities/{id}/responses, GET /activities/{id}/corrections, GET /courses/{id}/assignments, GET /assignments/{id}/submissions, GET /courses/{id}/grade-scheme, GET /courses/{id}/alert-settings, GET /courses/{id}/alerts, GET /courses/{id}/early-warning, PATCH /responses/{id}/grade, PUT /assignments/{id}/submissions/{id}/grade, PATCH /assignments/{id}, POST /activities/{id}/items/{id}/corrections:preview, POST /activities/{id}/items/{id}/corrections, PUT /courses/{id}/grade-scheme, PUT /courses/{id}/alert-settings, PATCH /courses/{id}/alerts/{id}, POST /courses/{id}/alerts/{id}/care, PUT /courses/{id}/early-warning/{id}',
  'teacher:roster':
    'GET /courses/{id}, GET /courses/{id}/members, GET /courses/{id}/staff, GET /courses/{id}/roster-freeze, GET /courses/{id}/roster-diffs, GET /courses/{id}/groups, POST /courses/{id}/members, DELETE /courses/{id}/members/{id}, POST /courses/{id}/members/{id}/restore, PATCH /courses/{id}/members/{id}, PATCH /courses/{id}/members/{id}/student-no, POST /courses/{id}/members/reorder, POST /courses/{id}/invites/renew, POST /courses/{id}/tas, DELETE /courses/{id}/tas/{id}, POST /courses/{id}/teachers, DELETE /courses/{id}/teachers/{id}, POST /courses/{id}/join-code, DELETE /courses/{id}/join-code, POST /courses/{id}/roster-freeze, DELETE /courses/{id}/roster-freeze, POST /courses/{id}/groups, POST /courses/{id}/groups/auto, DELETE /courses/{id}/groups, PATCH /groups/{id}, DELETE /groups/{id}, PUT /groups/{id}/members',
  'teacher:messages':
    'GET /courses/{id}/discussions, GET /discussions/{id}, GET /discussions/{id}/replies/{id}/deleted, GET /discussions/{id}/deleted, GET /announcements/{id}/deleted, GET /courses/{id}/messages, GET /courses/{id}/messages/{id}, GET /announcements/{id}, PATCH /announcements/{id}, DELETE /announcements/{id}, POST /announcements/{id}/restore, POST /courses/{id}/discussions, PATCH /discussions/{id}, DELETE /discussions/{id}, POST /discussions/{id}/restore, POST /discussions/{id}/replies, DELETE /discussions/{id}/replies/{id}, POST /discussions/{id}/replies/{id}/restore, POST /courses/{id}/messages/{id}, PUT /courses/{id}/messages/open',
  'teacher:announce': 'POST /courses/{id}/announcements',
  'admin:read':
    'GET /admin/overview, GET /admin/stats/active-users, GET /admin/stats/timeseries, GET /admin/stats/engagement, GET /admin/stats/retention, GET /admin/stats/alerts, GET /admin/schools, GET /admin/courses, GET /admin/courses/{id}',
  'admin:people': 'GET /admin/users, GET /admin/teacher-applications',
  'admin:audit': 'GET /admin/audit',
  'admin:manage':
    'GET /admin/users/{id}, GET /admin/teacher-applications/{id}, GET /admin/reports, GET /admin/reports/{id}, GET /admin/courses/{id}, GET /admin/schools, GET /admin/site-notice, GET /admin/schools/{id}/periods, GET /admin/settings/periods, POST /admin/teacher-applications/{id}/approve, POST /admin/teacher-applications/{id}/reject, POST /admin/reports/{id}/resolve, DELETE /admin/reports/{id}/share, PATCH /admin/users/{id}, PATCH /admin/courses/{id}, POST /admin/courses/{id}/teacher, POST /admin/schools, PATCH /admin/schools/{id}, DELETE /admin/schools/{id}, PUT /admin/schools/{id}/periods, DELETE /admin/schools/{id}/periods, PUT /admin/settings/periods, DELETE /admin/settings/periods, PUT /admin/site-notice, DELETE /admin/site-notice',
};
/** Its calls. The order says nothing. */
const documented = (scope: McpScope) => (DOC[scope] === '' ? [] : DOC[scope].split(', '));
const ROWS = ALL.flatMap((scope) => documented(scope).map((call) => [scope, ...(call.split(' ') as [string, string])] as const));

describe('the allowlist', () => {
  it('is the document’s, row for row', () => {
    for (const scope of ALL)
      expect(
        mcpCallsOf(scope)
          .map((r) => r.join(' '))
          .sort(),
        scope,
      ).toEqual(documented(scope).sort());
  });

  it.each(ROWS)('%s: %s %s', (scope, method, path) => {
    const p = fill(path);
    expect(mcpScopeAllows([scope], method, p)).toBe(true);
    // Only with a scope that lists it.
    const others = ALL.filter((s) => !documented(s).includes(`${method} ${path}`));
    expect(mcpScopeAllows(others, method, p)).toBe(false);
    expect(mcpScopeAllows([], method, p)).toBe(false);
    // Neither another method nor anything around the path.
    for (const m of ['GET', 'POST', 'PUT', 'PATCH', 'DELETE']) {
      expect(mcpScopeAllows(ALL, m, p), m).toBe(ROWS.some(([, m2, path2]) => m2 === m && path2 === path));
    }
    for (const m of ['HEAD', 'OPTIONS', method.toLowerCase()]) expect(mcpScopeAllows(ALL, m, p)).toBe(false);
    for (const x of [`${p}/`, `${p}/x`, `/x${p}`, `${p}?a=1`, `${p}\n`, p.toUpperCase(), `/api/v1${p}`]) {
      expect(mcpScopeAllows(ALL, method, x), x).toBe(false);
    }
    // The route exists.
    const route = path.replaceAll('{id}', ':[a-zA-Z]+').replaceAll('@{username}', ':handle\\{.*');
    const pattern = new RegExp(`^/api/v1${route}/?$`);
    expect(app.routes.some((r) => r.method === method && pattern.test(r.path))).toBe(true);
  });

  it.each(
    `POST /attendance/{id}/check-in
     GET /attendance/{id}/code
     GET /attendance/{id}/locations
     PUT /attendance/{id}/records/{id}
     POST /attendance/{id}/records:bulk
     POST /attendance/{id}/records:bulk-undo
     GET /courses/{id}/attendance/matrix
     GET /courses/{id}/attendance/export
     POST /activities/{id}/responses
     POST /activities/{id}/submission
     GET /activities/{id}/draft
     PUT /activities/{id}/draft
     GET /activities/{id}/exam-entry
     PUT /activities/{id}/exam-students/{id}
     PATCH /activities/{id}/exam-limits
     GET /activities/{id}/peer
     PUT /activities/{id}/peer/reviews
     POST /activities/{id}/peer/reviews
     PUT /assignments/{id}/my-submission
     PATCH /activities/{id}/public
     POST /activities/{id}/grades:bulk
     DELETE /courses/{id}
     POST /courses/{id}/roster-imports
     POST /courses/{id}/early-warning/handoff
     POST /courses/{id}/live/ticket
     POST /me/live/ticket
     GET /me/home
     GET /me/messages
     DELETE /me
     GET /me/data-export
     POST /me/data-export
     PUT /me/timetable
     GET /me/passkeys
     POST /auth/logout
     POST /auth/logout-all
     POST /auth/refresh
     POST /auth/reauth
     POST /auth/login
     POST /auth/uniauth/exchange
     PUT /uploads/{id}
     POST /uploads/{id}/download-url
     GET /files/{id}
     DELETE /me/question-sets/{id}/items
     POST /shared-question-sets/picture
     GET /admin/schools/{id}/sso
     PUT /admin/schools/{id}/sso
     GET /admin/schools/{id}/roster-source
     PUT /admin/schools/{id}/roster-source
     GET /admin/trust-pack
     PUT /admin/schools/{id}/teacher-rules
     PUT /admin/schools/{id}/uniauth
     POST /admin/schools/registry-sync
     POST /admin/schools/{id}/roster-sync
     POST /admin/schools/{id}/roster-source/run
     DELETE /admin/schools/{id}/sso
     POST /admin/sso/discover
     GET /admin/stats/alerts/export
     POST /me/question-sets/{id}/share
     PUT /me/question-sets/{id}
     GET /me/friends/pass
     POST /shared-question-sets/open
     POST /shared-question-sets/save`
      .split('\n')
      .map((l) => l.trim().split(' ') as [string, string]),
  )('never, with every scope there is: %s %s', (method, path) => {
    expect(mcpScopeAllows(ALL, method, fill(path))).toBe(false);
  });

  it('every call that writes says what is written down about it, and is listed once', () => {
    const writes = MCP_CALLS.filter((c) => c.method !== 'GET');
    for (const c of writes) expect(c.write, `${c.method} ${c.path}`).toBeDefined();
    const names = writes.map((c) => `${c.method} ${c.path}`);
    expect(new Set(names).size).toBe(names.length);
  });

  it('an id is one UUID', () => {
    for (const id of ['x', '', '..', `${ID}${ID}`, `${ID}/me`, `${ID}%2f`, ID.replace('-', '')]) {
      expect(mcpScopeAllows(ALL, 'GET', `/courses/${id}`), id).toBe(false);
    }
  });

  it('refuses the query parameters that add a live ticket, the friends list or addresses', () => {
    expect(mcpQueryAllowed({ cursor: 'a', limit: '50', archived: 'true' })).toBe(true);
    expect(mcpQueryAllowed({ open: 'true' })).toBe(false);
    expect(mcpQueryAllowed({ friends: '0' })).toBe(false);
    expect(mcpQueryAllowed({ show_email: 'true' })).toBe(false);
  });
});

describe('scopes and the claim', () => {
  it('only scopes we know, each once', () => {
    expect(mcpScopesOf(['student:read', 'student:read'])).toEqual(['student:read']);
    expect(mcpScopesOf(['student:read', 'teacher:read'])).toEqual(['student:read', 'teacher:read']);
    expect(mcpScopesOf(['student:read', 'offline_access'])).toBeNull();
    expect(mcpScopesOf([])).toBeNull();
  });

  it('a claim that is not one we write is no access', () => {
    expect(mcpOfClaim({ scopes: ['teacher:read'] })).toEqual({ scopes: ['teacher:read'] });
    for (const bad of [null, true, 'teacher:read', {}, { scopes: 'teacher:read' }, { scopes: ['root'] }, { scopes: [] }]) {
      expect(mcpOfClaim(bad)).toBeNull();
    }
  });

  it('in a course only the scopes of the role held there count', () => {
    const roles = ['owner', 'ta', 'student'] as const;
    const allowed = (scopes: McpScope[], path: string) => roles.map((r) => mcpCourseAllows({ scopes }, r, 'GET', fill(path)));
    expect(allowed(ALL, '/activities/{id}/stats')).toEqual([true, true, false]);
    expect(allowed(ALL, '/courses/{id}/me/grade')).toEqual([false, false, true]);
    expect(allowed(ALL, '/courses/{id}/assignments')).toEqual([true, true, true]);
    expect(allowed(['teacher:read'], '/courses/{id}/assignments')).toEqual([true, true, false]);
    expect(allowed(['student:read'], '/courses/{id}/assignments')).toEqual([false, false, true]);
    expect(allowed(['admin:read'], '/courses/{id}')).toEqual([false, false, false]);
  });
});

describe('what may be written', () => {
  const mcpBody = (path: string, body: Record<string, unknown>) => mcpCallFor(['teacher:draft'], 'POST', path)?.call.body?.(body);
  const activities = `/courses/${ID}/activities`;
  it('questions and assignments are drafts whatever is asked', () => {
    expect(mcpBody(activities, { items: [] })).toEqual({ items: [], kind: 'question', status: 'draft' });
    expect(mcpBody(activities, { kind: 'set', status: 'ready' })).toEqual({ kind: 'set', status: 'draft' });
    expect(mcpBody(`/courses/${ID}/assignments`, { title: 'a', status: 'published', due_at: 1 })).toEqual({
      title: 'a',
      status: 'draft',
      due_at: 1,
    });
  });
  it('no exam and no peer review', () => {
    const wrong = [{ kind: 'quick' }, { kind: null, exam: {} }, { exam: {} }, { peer: {} }];
    for (const b of [{ kind: 'exam' }, { kind: 'peer' }, ...wrong]) {
      expect(mcpBody(activities, b)).toBeNull();
      const call = mcpCallFor(['teacher:draft'], 'POST', activities)?.call;
      expect(call?.body?.(b, ['teacher:draft'])).toBeNull();
    }
    // teacher:content makes them, as drafts too.
    const body = mcpCallFor(['teacher:content'], 'POST', activities)?.call.body;
    expect(body?.({ kind: 'exam', status: 'ready' }, ['teacher:content'])).toEqual({ kind: 'exam', status: 'draft' });
    expect(body?.({ kind: 'peer', peer: {} }, ['teacher:content'])).toEqual({ kind: 'peer', peer: {}, status: 'draft' });
    for (const b of wrong) expect(body?.(b, ['teacher:content'])).toBeNull();
  });
  it('a ticket to upload is for a picture of a question, with a scope that writes such questions', () => {
    const ticket = (body: Record<string, unknown>, granted: McpScope[]) =>
      mcpCallFor(granted, 'POST', '/uploads')?.call.body?.({ content_type: 'image/png', size: 1, ...body }, granted) ?? null;
    const writers: Record<string, McpScope[]> = {
      set_media: ['me:library'],
      item_media: ['teacher:draft', 'teacher:content'],
      option_media: ['teacher:draft', 'teacher:content'],
    };
    for (const [purpose, may] of Object.entries(writers)) {
      const body = purpose === 'set_media' ? { purpose } : { purpose, course_id: ID };
      for (const scope of ALL) expect(ticket(body, [scope]) !== null, `${purpose} ${scope}`).toBe(may.includes(scope));
      expect(ticket(body, ALL)).toEqual({ content_type: 'image/png', size: 1, ...body });
      // Neither the other kind's course, nor anything the tool does not send.
      expect(ticket(purpose === 'set_media' ? { purpose, course_id: ID } : { purpose }, ALL)).toBeNull();
      expect(ticket({ ...body, exam: true }, ALL)).toBeNull();
    }
    const others = [
      'answer_image',
      'announcement',
      'assignment_submission',
      'assignment_brief',
      'explanation',
      'constructor',
      null,
      ['set_media'],
    ];
    for (const purpose of others) for (const more of [{}, { course_id: ID }]) expect(ticket({ purpose, ...more }, ALL)).toBeNull();
    expect(ticket({}, ALL)).toBeNull();
  });
  it('an edit of an assignment touches neither its files nor who sees the scores', () => {
    const body = mcpCallFor(['teacher:content'], 'PATCH', `/assignments/${ID}`)?.call.body;
    const content = ['teacher:content'] as const;
    const grades = ['teacher:grades'] as const;
    expect(body?.({ rev: 1, title: 'a' }, content)).toEqual({ rev: 1, title: 'a' });
    expect(body?.({ rev: 1, scores_released: true }, content)).toBeNull();
    // Showing the scores belongs to grades, and nothing else does.
    expect(body?.({ rev: 1, scores_released: true }, grades)).toEqual({ rev: 1, scores_released: true });
    expect(body?.({ rev: 1, scores_released: true, title: 'a' }, grades)).toBeNull();
    expect(body?.({ rev: 1, attachment_ids: [] }, [...content, ...grades])).toBeNull();
  });
});
