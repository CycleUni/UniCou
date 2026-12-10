/** DELETE /me (SDD §22.15): personal data goes, sessions end, course records stay anonymised. */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createUser } from '../helpers/fixtures';

describe('DELETE /me', () => {
  it('removes personal data and every session; the course keeps an anonymous seat', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher);
    const s = await createUser();
    await addMember(cid, s, 'student', 1);
    const h = await bearer(s);
    await call('PUT', '/me/timetable', { headers: h, body: { entries: [{ title: '社團', weekday: 1, period_from: 0, period_to: 0 }] } });
    expect((await call('DELETE', '/me', { headers: h })).status).toBe(204);
    expect((await call('GET', '/me', { headers: h })).status).toBe(401);
    const row = await env.UNICOU_DB.prepare('SELECT email, display_name, deleted_at FROM users WHERE id = ?')
      .bind(s.id)
      .first<{ email: string; display_name: string; deleted_at: number | null }>();
    expect(row).toMatchObject({ display_name: '已刪除的使用者' });
    expect(row?.email).toMatch(/^deleted\+/);
    expect(row?.deleted_at).not.toBeNull();
    const left = await env.UNICOU_DB.prepare('SELECT COUNT(*) AS n FROM personal_timetable_entries WHERE user_id = ?')
      .bind(s.id)
      .first<{ n: number }>();
    expect(left?.n).toBe(0);
    const seat = await env.UNICOU_DB.prepare('SELECT status FROM course_members WHERE course_id = ? AND user_id = ?')
      .bind(cid, s.id)
      .first<{ status: string }>();
    expect(seat?.status).toBe('removed');
  });

  it('removes passkeys and the other sign-in rows, and only their own export layouts', async () => {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher);
    const s = await createUser();
    const t = Date.now();
    await env.UNICOU_DB.batch([
      env.UNICOU_DB.prepare(
        `INSERT INTO user_passkeys (id, user_id, public_key, counter, name, created_at) VALUES (?, ?, 'k', 0, 'Phone', ?)`,
      ).bind(crypto.randomUUID(), s.id, t),
      env.UNICOU_DB.prepare(
        `INSERT INTO webauthn_challenges (id, user_id, kind, challenge, expires_at) VALUES (?, ?, 'register', 'c', ?)`,
      ).bind(crypto.randomUUID(), s.id, t + 60_000),
      env.UNICOU_DB.prepare(`INSERT INTO session_second_factors (family_id, user_id, verified_at) VALUES (?, ?, ?)`).bind(
        crypto.randomUUID(),
        s.id,
        t,
      ),
      ...[s.id, ''].map((owner) =>
        env.UNICOU_DB.prepare(
          `INSERT INTO export_layouts (course_id, kind, user_id, config_json, updated_by, updated_at) VALUES (?, 'grade_summary', ?, '{}', ?, ?)`,
        ).bind(cid, owner, s.id, t),
      ),
    ]);
    expect((await call('DELETE', '/me', { headers: await bearer(s) })).status).toBe(204);
    for (const table of ['user_passkeys', 'webauthn_challenges', 'session_second_factors', 'export_layouts']) {
      const row = await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM ${table} WHERE user_id = ?`).bind(s.id).first<{ n: number }>();
      expect(row?.n, table).toBe(0);
    }
    const shared = await env.UNICOU_DB.prepare(`SELECT COUNT(*) AS n FROM export_layouts WHERE course_id = ?`).bind(cid).first();
    expect(shared).toEqual({ n: 1 });
  });

  it('a primary teacher must hand over or delete their courses first', async () => {
    const teacher = await createUser({ role: 'teacher' });
    await createCourse(teacher);
    expect(await errCode(await call('DELETE', '/me', { headers: await bearer(teacher) }))).toBe('auth.errDeleteOwnsCourses');
    expect((await call('DELETE', '/me')).status).toBe(401);
  });
});
