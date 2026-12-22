/** Course tab counts: announcements unread, assignments to hand in, discussions new since looked. */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, liveCourse, openSocket, uploadFile } from '../helpers/live';

type Badges = { announcements: number; assignments: number | null; discussions: number };
type Opened = { id: string; badges: Badges; live_ticket: { ticket: string; expires_in: number; protocols: string[] } };

describe('GET /courses/{cid}/badges', () => {
  it('assignments: published and not handed in; discussions: others’ posts since the discussion board was opened', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    if (!a || !b) throw new Error('two students');
    const ah = await bearer(a);
    const bh = await bearer(b);
    const badges = async (h: Record<string, string>) => (await call('GET', `/courses/${lc.cid}/badges`, { headers: h })).json<Badges>();

    advance(1000);
    expect(await badges(ah)).toEqual({ announcements: 0, assignments: 0, discussions: 0, invites_expiring: null });

    const hw = await (
      await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'HW', status: 'published' }, headers: lc.staffHeaders })
    ).json<{ id: string }>();
    await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'Draft', status: 'draft' }, headers: lc.staffHeaders });
    const topic = await (
      await call('POST', `/courses/${lc.cid}/discussions`, { body: { title: 'Q&A' }, headers: lc.staffHeaders })
    ).json<{ id: string }>();
    await call('POST', `/discussions/${topic.id}/replies`, { headers: bh, body: { body: 'hi' } });
    await call('POST', `/discussions/${topic.id}/replies`, { headers: ah, body: { body: 'mine' } }); // own: not counted

    expect(await badges(ah)).toEqual({ announcements: 0, assignments: 1, discussions: 2, invites_expiring: null });
    // Staff: no assignment count.
    expect((await badges(lc.staffHeaders)).assignments).toBeNull();

    // Handing in clears it; opening the discussion board clears that.
    const f = await uploadFile(lc, a, 'assignment_submission');
    await call('PUT', `/assignments/${hw.id}/my-submission`, { body: { file_id: f }, headers: ah });
    expect((await call('PUT', `/courses/${lc.cid}/discussions/seen`, { headers: ah })).status).toBe(204);
    expect(await badges(ah)).toEqual({ announcements: 0, assignments: 0, discussions: 0, invites_expiring: null });

    advance(1000);
    await call('POST', `/discussions/${topic.id}/replies`, { headers: bh, body: { body: 'again' } });
    expect((await badges(ah)).discussions).toBe(1);
  });
});

describe('GET /courses/{cid}?open=true', () => {
  it('brings the tab counts and a socket ticket along; without it, the detail alone', async () => {
    const lc = await liveCourse(1);
    const [a] = lc.students;
    if (!a) throw new Error('one student');
    const ah = await bearer(a);
    await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'HW', status: 'published' }, headers: lc.staffHeaders });

    const res = await call('GET', `/courses/${lc.cid}?open=true`, { headers: ah });
    expect(res.status).toBe(200);
    expect(res.headers.get('Cache-Control')).toBe('private, no-store');
    const opened = await res.json<Opened>();
    expect(opened.id).toBe(lc.cid);
    expect(opened.badges).toEqual(await (await call('GET', `/courses/${lc.cid}/badges`, { headers: ah })).json<Badges>());
    expect(opened.badges.assignments).toBe(1);
    expect(opened.live_ticket.protocols).toEqual(['unicou.v1', `ticket.${opened.live_ticket.ticket}`]);

    // The ticket opens this course's socket.
    const { socket } = await openSocket(`/courses/${lc.cid}/live/ws`, opened.live_ticket.ticket);
    expect(socket).not.toBeNull();
    socket?.ws.close(1000);

    const plain = await (await call('GET', `/courses/${lc.cid}`, { headers: ah })).json<Record<string, unknown>>();
    expect(plain.id).toBe(lc.cid);
    expect(plain).not.toHaveProperty('badges');
    expect(plain).not.toHaveProperty('live_ticket');
  });
});
