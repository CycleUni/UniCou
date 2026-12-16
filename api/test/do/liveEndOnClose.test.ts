/** Lock-screen "question open" pilot: every close of a question run asks the push queue to end it on the devices. */
import { runInDurableObject } from 'cloudflare:test';
import { describe, expect, it, vi } from 'vitest';
import type { Env } from '../../src/env';
import { call, fakeQueue } from '../helpers/app';
import { createQuestion, liveCourse, playQuestion } from '../helpers/live';

describe('CourseLive close → live_end', () => {
  it('closing a question enqueues one end for its run', async () => {
    const lc = await liveCourse(1);
    const q = fakeQueue();
    // The DO's own env has no FCM service account in tests: give it one and a queue to look at.
    await runInDurableObject(lc.stub, (instance) => {
      const self = instance as unknown as { env: Env };
      self.env = { ...self.env, FCM_SERVICE_ACCOUNT: '{"client_email":"x","private_key":"y"}', UNICOU_PUSH_QUEUE: q.queue };
    });
    const question = await createQuestion(lc);
    const first = await playQuestion(lc, question);
    expect((await call('POST', `/activities/${question.id}/close`, { body: {}, headers: lc.staffHeaders })).status).toBe(200);
    // Enqueued from waitUntil: wait for it rather than for a fixed time.
    await vi.waitFor(() => {
      expect(q.sent).toHaveLength(1);
    });
    expect(q.sent).toEqual([{ v: 1, kind: 'live_end', course_id: lc.cid, activity_id: question.id, run: first.run_no }]);
  });
});
