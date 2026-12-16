/** SDD §22.62: an assignment brief takes at most ASSIGNMENT_ATTACH_MAX attachments. */
import { describe, expect, it } from 'vitest';
import { POLICY } from '../../src/lib/policy';
import { call } from '../helpers/app';
import { liveCourse, uploadFile } from '../helpers/live';

describe('assignment attachment limit', () => {
  it(`takes ${POLICY.ASSIGNMENT_ATTACH_MAX} attachments, refuses one more before touching any file`, async () => {
    const lc = await liveCourse(0);
    const ids: string[] = [];
    for (let i = 0; i < POLICY.ASSIGNMENT_ATTACH_MAX; i++) {
      ids.push(await uploadFile(lc, lc.teacher, 'assignment_brief', new Uint8Array([i]), 'application/pdf', `b${i}.pdf`));
    }
    const ok = await call('POST', `/courses/${lc.cid}/assignments`, {
      body: { title: 'HW', attachment_ids: ids },
      headers: lc.staffHeaders,
    });
    expect(ok.status).toBe(201);
    expect((await ok.json<{ attachments: unknown[] }>()).attachments).toHaveLength(POLICY.ASSIGNMENT_ATTACH_MAX);
    const over = await call('POST', `/courses/${lc.cid}/assignments`, {
      body: { title: 'HW2', attachment_ids: [...ids, crypto.randomUUID()] },
      headers: lc.staffHeaders,
    });
    expect(over.status).toBe(400);
    expect(await over.json()).toMatchObject({ error: { fields: { attachment_ids: 'hw.validation.tooManyAttachments' } } });
  });
});
