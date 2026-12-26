/** The sign-in check and the guards behind it in one statement (SDD §22.77): the answers are what separate reads gave. */
import { describe, expect, it } from 'vitest';
import { firstReadOf, protectedActivity } from '../../src/middleware/firstRead';
import { d1 } from '../pg';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';
import { createQuestion, liveCourse, openSheet, playQuestion } from '../helpers/live';

const id = '01a9f7d6-8aba-7365-9d92-f562227ad022';

describe('what a path asks for', () => {
  it('names the resource of a course route, and nothing for any other path', () => {
    expect(firstReadOf('GET', `/api/v1/courses/${id}/announcements`)).toEqual({ resource: 'courses', id, seb: false });
    expect(firstReadOf('POST', `/api/v1/attendance/${id}/check-in`)).toEqual({ resource: 'attendance', id, seb: false });
    expect(firstReadOf('PUT', `/api/v1/groups/${id}/members`)).toEqual({ resource: 'groups', id, seb: false });
    expect(firstReadOf('PATCH', `/api/v1/attendance-schedules/${id}`)).toEqual({ resource: 'attendance-schedules', id, seb: false });
    for (const path of ['/api/v1/me/home', '/api/v1/courses/join', `/api/v1/public/activities/${id}`, `/api/v1/courses/${id}x`])
      expect(firstReadOf('GET', path)).toBeNull();
  });

  it('asks for the SEB settings on exactly the requests the gate guards', () => {
    const at = (method: string, tail: string) => {
      const path = `/api/v1/activities/${id}${tail}`;
      expect(firstReadOf(method, path)?.seb).toBe(protectedActivity(method, path) !== null);
      return protectedActivity(method, path) !== null;
    };
    expect([at('GET', ''), at('HEAD', ''), at('POST', '/responses'), at('POST', '/submission'), at('GET', '/my-response')]).toEqual(
      Array(5).fill(true),
    );
    expect([at('GET', '/draft'), at('HEAD', '/draft'), at('PUT', '/draft')]).toEqual(Array(3).fill(true));
    expect([at('POST', '/draft'), at('PUT', ''), at('GET', '/exam-entry')]).toEqual(Array(3).fill(false));
    expect([at('PATCH', ''), at('GET', '/responses'), at('POST', '/open'), at('GET', '/stats')]).toEqual(Array(4).fill(false));
  });
});

describe('guards after the merged read', () => {
  it('each kind of refusal keeps its answer, on the very next request', async () => {
    const lc = await liveCourse(1);
    const [student = lc.teacher] = lc.students;
    const h = await bearer(student);
    const q = await createQuestion(lc);
    await playQuestion(lc, q);
    const sheet = await openSheet(lc);
    const get = (path: string, headers: Record<string, string>) => call('GET', path, { headers });
    expect((await get(`/activities/${q.id}`, h)).status).toBe(200);
    expect((await get(`/activities/${q.id}`, {})).status).toBe(401);
    // Wrong role 403, outsider and a missing resource 404.
    expect((await get(`/attendance/${sheet.id}`, h)).status).toBe(403);
    const outsider = await bearer(await createUser());
    expect((await get(`/activities/${q.id}`, outsider)).status).toBe(404);
    expect((await get(`/activities/${id}`, h)).status).toBe(404);
    // An activity's id is no course's.
    expect((await get(`/courses/${q.id}`, h)).status).toBe(404);

    // Removed from the course, then let back in.
    const member = (status: string) =>
      d1
        .prepare(`UPDATE course_members SET status = ?, removed_at = ? WHERE course_id = ? AND user_id = ?`)
        .bind(status, status === 'removed' ? 1 : null, lc.cid, student.id)
        .run();
    await member('removed');
    expect((await get(`/activities/${q.id}`, h)).status).toBe(404);
    await member('active');
    expect((await get(`/activities/${q.id}`, h)).status).toBe(200);

    // Banned: the sign-in is refused before any course answer, also for a resource that does not exist.
    await d1.prepare(`UPDATE users SET is_banned = 1 WHERE id = ?`).bind(student.id).run();
    for (const path of [`/activities/${q.id}`, `/activities/${id}`, `/courses/${lc.cid}`, '/me', '/me/home'])
      expect(await errCode(await get(path, h)), path).toBe('auth.errAccountDisabled');
  });

  it('a teaching assistant made a student loses the staff routes at once', async () => {
    const lc = await liveCourse(0);
    const ta = await createUser();
    await addMember(lc.cid, ta, 'ta');
    const h = await bearer(ta);
    const members = () => call('GET', `/courses/${lc.cid}/attendance`, { headers: h });
    expect((await members()).status).toBe(200);
    await d1.prepare(`UPDATE course_members SET course_role = 'student' WHERE course_id = ? AND user_id = ?`).bind(lc.cid, ta.id).run();
    expect((await members()).status).toBe(403);
  });
});
