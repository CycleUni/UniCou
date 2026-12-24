import { d1 } from '../pg';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/lib/ids';
import { createCourse, createUser } from '../helpers/fixtures';

const run = (sql: string, ...args: unknown[]) =>
  d1
    .prepare(sql)
    .bind(...args)
    .run();

async function session(cid: string, owner: string, status: string, extra: Record<string, unknown> = {}) {
  const id = uuidv7();
  const cols = {
    id,
    course_id: cid,
    title: 'A',
    mode: 'quick',
    status,
    on_time_min: 3,
    late_min: 5,
    status_changed_at: 1,
    created_by: owner,
    created_at: 1,
    ...extra,
  };
  await run(
    `INSERT INTO attendance_sessions (${Object.keys(cols).join(', ')}) VALUES (${Object.keys(cols)
      .map(() => '?')
      .join(', ')})`,
    ...Object.values(cols),
  );
  return id;
}

async function indexes(table: string) {
  const { results } = await d1
    .prepare(
      `SELECT c.relname AS name, CASE WHEN i.indisunique THEN 1 ELSE 0 END AS u, CASE WHEN i.indpred IS NOT NULL THEN 1 ELSE 0 END AS p FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid JOIN pg_class t ON t.oid = i.indrelid JOIN pg_namespace n ON n.oid = t.relnamespace WHERE n.nspname = 'public' AND t.relname = ?`,
    )
    .bind(table)
    .all<{ name: string; u: number; p: number }>();
  return new Map(results.map((r) => [r.name, { unique: r.u === 1, partial: r.p === 1 }]));
}

describe('baseline migration (attendance tables)', () => {
  it('has the SDD §8.3 indexes', async () => {
    const att = await indexes('attendance_sessions');
    expect(att.get('ix_att_course')).toEqual({ unique: false, partial: false });
    expect(att.get('ix_att_due')).toEqual({ unique: false, partial: true });
    expect(att.get('ux_att_open')).toEqual({ unique: true, partial: true });
    expect(att.get('ix_att_unsettled')).toEqual({ unique: false, partial: true });
    const rec = await indexes('attendance_records');
    expect(rec.get('ix_ar_user')).toEqual({ unique: false, partial: false });
    expect(rec.get('ix_ar_flag')).toBeUndefined(); // dropped in 0019: nothing read it
    expect((await indexes('class_sessions')).get('ux_cs_course_open')).toEqual({ unique: true, partial: true });
  });

  it('allows only one live attendance per course (A-10), until it is closed', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const a = await session(cid, t.id, 'open');
    for (const status of ['open', 'closing', 'flushing', 'flush_failed']) {
      await expect(session(cid, t.id, status)).rejects.toThrow(/unique/i);
    }
    await session(cid, t.id, 'scheduled');
    await run(`UPDATE attendance_sessions SET status = 'closed', flushed_at = 2 WHERE id = ?`, a);
    await session(cid, t.id, 'open');
  });

  it('closed requires flushed_at; radius and window bounds are checked', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    await expect(session(cid, t.id, 'closed')).rejects.toThrow(/check constraint/i);
    await expect(session(cid, t.id, 'scheduled', { radius_m: 5 })).rejects.toThrow(/check constraint/i);
    await expect(session(cid, t.id, 'scheduled', { on_time_min: 100, late_min: 100 })).rejects.toThrow(/check constraint/i);
    await expect(session(cid, t.id, 'scheduled', { on_time_min: 0, late_min: 0 })).rejects.toThrow(/check constraint/i);
  });

  it('records: enum checks and leave_type only with leave', async () => {
    const t = await createUser({ role: 'teacher' });
    const s = await createUser();
    const cid = await createCourse(t);
    const id = await session(cid, t.id, 'scheduled');
    await run(`INSERT INTO attendance_records (attendance_id, user_id, status, updated_at) VALUES (?, ?, 'absent', 1)`, id, s.id);
    await expect(run(`UPDATE attendance_records SET status = 'present' WHERE attendance_id = ?`, id)).rejects.toThrow(/check constraint/i);
    await expect(run(`UPDATE attendance_records SET leave_type = '公假' WHERE attendance_id = ?`, id)).rejects.toThrow(/check constraint/i);
    await run(`UPDATE attendance_records SET status = 'leave', leave_type = '公假' WHERE attendance_id = ?`, id);
  });
});
