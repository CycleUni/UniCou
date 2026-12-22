/** T-ATT-06 statistics and T-ATT-07 CSV export: only closed sheets count. */
import { d1 } from '../pg';
import { describe, expect, it } from 'vitest';
import { call } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { checkIn, closeAndSettle, liveCourse, openSheet } from '../helpers/live';

describe('attendance summary and export', () => {
  it('counts per student across closed sheets; live sheets are excluded', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    const s1 = await openSheet(lc);
    await checkIn(lc, a ?? lc.teacher, s1.id);
    await closeAndSettle(lc, s1.id);
    const s2 = await openSheet(lc, { mode: 'manual', title: '=HYPERLINK("x")' });
    await call('PATCH', `/attendance/${s2.id}/records/${b?.id ?? ''}`, {
      body: { rev: 0, status: 'leave', leave_type: '公假' },
      headers: lc.staffHeaders,
    });
    const live = await openSheet(lc);
    await checkIn(lc, b ?? lc.teacher, live.id); // not counted until settled

    const sum = await (
      await call('GET', `/courses/${lc.cid}/attendance/summary`, { headers: lc.staffHeaders })
    ).json<{
      closed_sessions: number;
      results: { user_id: string; on_time: number; late: number; absent: number; leave: number }[];
    }>();
    expect(sum.closed_sessions).toBe(2);
    expect(sum.results.find((r) => r.user_id === a?.id)).toMatchObject({ on_time: 1, absent: 1, leave: 0 });
    expect(sum.results.find((r) => r.user_id === b?.id)).toMatchObject({ on_time: 0, absent: 1, leave: 1 });

    const csv = await call('GET', `/courses/${lc.cid}/attendance/export`, { headers: lc.staffHeaders });
    expect(csv.headers.get('Content-Type')).toContain('text/csv');
    expect(csv.headers.get('Content-Disposition')).toMatch(/attachment; filename="attendance-/);
    const bytes = new Uint8Array(await csv.arrayBuffer());
    expect([...bytes.slice(0, 3)]).toEqual([0xef, 0xbb, 0xbf]); // UTF-8 BOM on the wire
    const text = new TextDecoder('utf-8', { ignoreBOM: true, fatal: false }).decode(bytes.slice(3));
    expect(text.startsWith('座號,學號,姓名,Email,')).toBe(true);
    expect(text).toContain(`"'=HYPERLINK(""x"")"`); // sheet title neutralised
    expect(text).toContain('請假（公假）');
    expect(text.split('\r\n').filter(Boolean)).toHaveLength(3); // header + 2 students
  });

  it('exports English labels for an English-locale teacher', async () => {
    const lc = await liveCourse(1);
    await d1.prepare(`UPDATE users SET locale = 'en' WHERE id = ?`).bind(lc.teacher.id).run();
    const csv = await call('GET', `/courses/${lc.cid}/attendance/export`, { headers: lc.staffHeaders });
    expect(csv.status).toBe(200);
    const text = await csv.text();
    expect(text).toContain('Seat no.,Student no.,Name,Email,On time,Late,Absent,Leave');
  });

  it('is staff-only', async () => {
    const lc = await liveCourse(1);
    const sh = await bearer(lc.students[0] ?? lc.teacher);
    expect((await call('GET', `/courses/${lc.cid}/attendance/summary`, { headers: sh })).status).toBe(403);
    expect((await call('GET', `/courses/${lc.cid}/attendance/export`, { headers: sh })).status).toBe(403);
  });
});
