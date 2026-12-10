/** Course tab counts: announcements unread, assignments to hand in, discussions new since looked. */
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, liveCourse, uploadFile } from '../helpers/live';

type Badges = { announcements: number; assignments: number | null; discussions: number };

describe('GET /courses/{cid}/badges', () => {
  it('assignments: published and not handed in; discussions: others’ posts since 討論 was opened', async () => {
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

    // Handing in clears it; opening 討論 clears that.
    const f = await uploadFile(lc, a, 'assignment_submission');
    await call('PUT', `/assignments/${hw.id}/my-submission`, { body: { file_id: f }, headers: ah });
    expect((await call('PUT', `/courses/${lc.cid}/discussions/seen`, { headers: ah })).status).toBe(204);
    expect(await badges(ah)).toEqual({ announcements: 0, assignments: 0, discussions: 0, invites_expiring: null });

    advance(1000);
    await call('POST', `/discussions/${topic.id}/replies`, { headers: bh, body: { body: 'again' } });
    expect((await badges(ah)).discussions).toBe(1);
  });
});
