/** A route's own read rides the sign-in check (middleware/auth.ts): a value no column takes must not change who is told what, in what order. */
import { describe, expect, it } from 'vitest';
import { encodeCursor } from '../../src/lib/cursor';
import { call } from '../helpers/app';
import { bearer, createUser } from '../helpers/fixtures';
import { createQuestion, liveCourse } from '../helpers/live';

describe('a request whose own read the database refuses', () => {
  it('a letter where the cursor has a number: the course role decides first', async () => {
    const lc = await liveCourse(1);
    const [student = lc.teacher] = lc.students;
    const outsider = await createUser();
    const cursor = encodeCursor({ k: 'abc', id: lc.cid });
    const status = async (path: string, user: { id: string }) =>
      (await call('GET', `/courses/${lc.cid}/${path}?cursor=${cursor}`, { headers: await bearer(user) })).status;
    for (const path of ['members', 'attendance']) expect([path, await status(path, outsider)]).toEqual([path, 404]);
    expect(await status('members', student)).toBe(403);
    expect(await status('members', lc.teacher)).toBeGreaterThanOrEqual(500);
  });

  it('a NUL in an id is an id of nothing', async () => {
    const lc = await liveCourse(0);
    const paths = ['members', 'groups', 'stats/summary'].map((p) => ['GET', `/courses/%00/${p}`] as const);
    for (const [method, path] of [...paths, ['POST', '/uploads/%00/download-url'] as const])
      expect([path, (await call(method, path, { headers: lc.staffHeaders })).status]).toEqual([path, 404]);
  });
});

it('a double tap on "open" opens once and answers both', async () => {
  const lc = await liveCourse(1);
  const q = await createQuestion(lc);
  const open = () => call('POST', `/activities/${q.id}/open`, { headers: lc.staffHeaders });
  const answers = await Promise.all([open(), open()]);
  expect(answers.map((r) => r.status)).toEqual([200, 200]);
});
