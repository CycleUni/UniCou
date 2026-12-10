/** Sample course (SDD §22.44): one tap makes it, one tap removes it, and it never holds made-up people. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { scheduledAttendanceOpen } from '../../src/jobs/scheduledAttendance';
import { call, errCode, testEnv } from '../helpers/app';
import { addMember, bearer, createUser } from '../helpers/fixtures';

interface Course {
  id: string;
  title: string;
  is_sample: boolean;
  join_code_enabled: boolean;
}

const count = async (sql: string, ...args: unknown[]) =>
  (
    await env.UNICOU_DB.prepare(sql)
      .bind(...args)
      .first<{ n: number }>()
  )?.n ?? 0;

async function make(h: Record<string, string>, status = 201): Promise<Course> {
  const res = await call('POST', '/courses/sample', { headers: h });
  if (res.status !== status) throw new Error(`${res.status} ${await res.text()}`);
  return res.json<Course>();
}

describe('sample course', () => {
  it('has a roll call, questions and an unopened exam, and nobody but the teacher', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const h = await bearer(teacher);
    const course = await make(h);
    expect(course).toMatchObject({ title: '範例課程', is_sample: true, join_code_enabled: false });

    const sheets = await env.UNICOU_DB.prepare('SELECT status, mode FROM attendance_sessions WHERE course_id = ?').bind(course.id).all();
    expect(sheets.results).toEqual([{ status: 'closed', mode: 'manual' }]);
    const acts = await env.UNICOU_DB.prepare('SELECT kind, status FROM activities WHERE course_id = ? ORDER BY id').bind(course.id).all();
    expect(acts.results).toEqual([
      { kind: 'question', status: 'ready' },
      { kind: 'question', status: 'ready' },
      { kind: 'exam', status: 'ready' },
    ]);
    expect(await count('SELECT COUNT(*) AS n FROM course_members WHERE course_id = ?', course.id)).toBe(1);
    expect(await count('SELECT COUNT(*) AS n FROM attendance_records')).toBe(0);
    await scheduledAttendanceOpen(testEnv());
    expect(await count(`SELECT COUNT(*) AS n FROM attendance_sessions WHERE status = 'open'`)).toBe(0);

    // The list and the detail both say it is a sample.
    const list = await (await call('GET', '/courses', { headers: h })).json<{ results: Course[] }>();
    expect(list.results).toMatchObject([{ id: course.id, is_sample: true }]);
    expect(await (await call('GET', `/courses/${course.id}`, { headers: h })).json()).toMatchObject({ is_sample: true });
  });

  it('asking again returns the same one; the content follows the account language', async () => {
    const teacher = await createUser({ role: 'teacher' });
    await env.UNICOU_DB.prepare(`UPDATE users SET locale = 'en' WHERE id = ?`).bind(teacher.id).run();
    const h = await bearer(teacher);
    const first = await make(h);
    expect(first.title).toBe('Sample course');
    expect((await make(h, 200)).id).toBe(first.id);
    expect(await count('SELECT COUNT(*) AS n FROM courses WHERE owner_id = ?', teacher.id)).toBe(1);
  });

  it('is deleted with one tap, even with an old sign-in, and can then be made again', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const h = await bearer(teacher);
    const { id } = await make(h);
    const old = await bearer(teacher, { authTime: Math.floor(Date.now() / 1000) - 3600 });
    expect((await call('DELETE', `/courses/${id}/sample`, { headers: old })).status).toBe(204);
    expect((await call('GET', `/courses/${id}`, { headers: h })).status).toBe(404);
    expect((await make(h)).id).not.toBe(id);
  });

  it('refuses the one-tap delete once someone else is in it, and for ordinary courses', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const h = await bearer(teacher);
    const { id } = await make(h);
    await addMember(id, await createUser(), 'student', 1);
    const res = await call('DELETE', `/courses/${id}/sample`, { headers: h });
    expect(res.status).toBe(409);
    expect(await errCode(res)).toBe('courses.errSampleHasMembers');

    const real = await (await call('POST', '/courses', { headers: h, body: { title: 'Real' } })).json<Course>();
    expect(real.is_sample).toBe(false);
    const refused = await call('DELETE', `/courses/${real.id}/sample`, { headers: h });
    expect(await errCode(refused)).toBe('courses.errNotSample');
  });

  it('a student cannot make one', async () => {
    expect((await call('POST', '/courses/sample', { headers: await bearer(await createUser()) })).status).toBe(403);
  });
});
