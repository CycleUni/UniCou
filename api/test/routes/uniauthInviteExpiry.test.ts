/** With AUTH_BACKEND=uniauth an invitation may be claimed at UniAuth before the person ever opens UniCou. */
import { env } from 'cloudflare:workers';
import { describe, expect, it, vi } from 'vitest';
import { cleanup } from '../../src/jobs/cleanup';
import type { UniAuthRpc } from '../../src/lib/uniauth';
import { testEnv } from '../helpers/app';
import { addMember, createCourse, createUser } from '../helpers/fixtures';

const uniauth = (rpc: Partial<UniAuthRpc>) => testEnv({ AUTH_BACKEND: 'uniauth', UNICOU_AUTH: rpc as UniAuthRpc });

describe('expired invitations with UniAuth accounts', () => {
  async function lapsed() {
    const teacher = await createUser({ role: 'teacher' });
    const cid = await createCourse(teacher, { joinCode: null });
    let seat = 0;
    return async () => {
      const u = await createUser({ activated: false });
      await env.UNICOU_DB.prepare('UPDATE users SET invite_expires_at = ? WHERE id = ?')
        .bind(Date.now() - 1000, u.id)
        .run();
      await addMember(cid, u, 'student', ++seat);
      return u;
    };
  }
  const row = (id: string) =>
    env.UNICOU_DB.prepare('SELECT activated_at, invite_expires_at FROM users WHERE id = ?')
      .bind(id)
      .first<{ activated_at: number | null; invite_expires_at: number | null }>();
  const enrolments = async (id: string) =>
    (await env.UNICOU_DB.prepare('SELECT COUNT(*) AS n FROM course_members WHERE user_id = ?').bind(id).first<{ n: number }>())?.n;

  it('keeps someone who claimed the account at UniAuth but has not opened UniCou yet', async () => {
    const invite = await lapsed();
    const claimed = await invite();
    const never = await invite();
    const extendInvites = vi.fn((i: { userIds: string[]; expiresAt: number }) =>
      Promise.resolve({ ok: true, data: { invites: [], activated: i.userIds.filter((u) => u === claimed.id) } }),
    );
    const report = await cleanup(uniauth({ extendInvites } as unknown as Partial<UniAuthRpc>));
    expect(report.failedSteps).toEqual([]);
    expect(await row(claimed.id)).toMatchObject({ activated_at: expect.any(Number) as number, invite_expires_at: null });
    expect(await enrolments(claimed.id)).toBe(1);
    expect(await row(never.id)).toBeNull();
    // Asking must not push anyone's expiry into the future.
    expect(extendInvites.mock.calls.every(([i]) => i.expiresAt <= Date.now())).toBe(true);
  });

  it('deletes nothing while UniAuth cannot be asked', async () => {
    const u = await (await lapsed())();
    const down = uniauth({ extendInvites: () => Promise.reject(new Error('down')) });
    expect((await cleanup(down)).failedSteps).toContain('invitations');
    expect(await row(u.id)).not.toBeNull();
    expect(await enrolments(u.id)).toBe(1);
  });
});
