/// <reference types="vite/client" />
/** 0041_attendance_record_count.sql over sheets corrected before the count followed corrections (SDD §10.3.8). */
import { expect, it } from 'vitest';
import migration from '../../src/db/migrations/0041_attendance_record_count.sql?raw';
import { call } from '../helpers/app';
import { checkIn, closeAndSettle, d1Sheet, liveCourse, openSheet } from '../helpers/live';
import { d1, withClient } from '../pg';

it('counts closed sheets from their records, and leaves right ones and one still open alone', async () => {
  const lc = await liveCourse(3);
  const [self = lc.teacher] = lc.students;
  const manual = await openSheet(lc, { mode: 'manual' });
  await call('POST', `/attendance/${manual.id}/records:bulk`, { body: { status: 'on_time' }, headers: lc.staffHeaders });
  const untouched = await openSheet(lc, { mode: 'manual' });
  const quick = await openSheet(lc);
  await checkIn(lc, self, quick.id);
  await closeAndSettle(lc, quick.id);
  const open = await openSheet(lc);
  await checkIn(lc, self, open.id);
  const counts = () => Promise.all([manual, untouched, quick, open].map(async (s) => (await d1Sheet(s.id))?.record_count));
  const right = await counts();
  expect(right).toEqual([3, 0, 1, 0]);

  await d1.prepare(`UPDATE attendance_sessions SET record_count = 0 WHERE id = ?`).bind(manual.id).run();
  await d1.prepare(`UPDATE attendance_sessions SET record_count = -1 WHERE id = ?`).bind(untouched.id).run();
  await withClient((sql) => sql.begin((tx) => tx.unsafe(migration)));
  expect(await counts()).toEqual(right);
});
