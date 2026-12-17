import { d1 } from '../pg';
import { describe, expect, it } from 'vitest';
import { uuidv7 } from '../../src/lib/ids';
import { createCourse, createUser } from '../helpers/fixtures';

const run = (sql: string, ...args: unknown[]) =>
  d1
    .prepare(sql)
    .bind(...args)
    .run();

async function activity(cid: string, owner: string, extra: Record<string, unknown> = {}) {
  const cols = {
    id: uuidv7(),
    course_id: cid,
    kind: 'question',
    title: 'Q',
    status: 'ready',
    status_changed_at: 1,
    created_by: owner,
    created_at: 1,
    updated_at: 1,
    ...extra,
  };
  await run(
    `INSERT INTO activities (${Object.keys(cols).join(', ')}) VALUES (${Object.keys(cols)
      .map(() => '?')
      .join(', ')})`,
    ...Object.values(cols),
  );
  return cols.id;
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

describe('baseline migration (activity tables)', () => {
  it('has the SDD §8.3 indexes', async () => {
    const act = await indexes('activities');
    for (const name of ['ix_act_live', 'ix_act_unsettled', 'ix_act_hard_cap', 'ix_act_scheduled', 'ix_act_course_folder'])
      expect(act.get(name)?.partial, name).toBe(true);
    expect((await indexes('submissions')).get('ux_sub')).toEqual({ unique: true, partial: false });
    expect((await indexes('responses')).get('ux_resp')).toEqual({ unique: true, partial: false });
    expect((await indexes('responses')).get('ix_resp_activity')).toEqual({ unique: false, partial: false });
  });

  it('enforces closed ⇒ flushed_at, exam ⇒ not anonymous, live ⇒ hard_close_at', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    await expect(activity(cid, t.id, { status: 'closed' })).rejects.toThrow(/check constraint/i);
    await expect(activity(cid, t.id, { kind: 'exam', anonymous: 1 })).rejects.toThrow(/check constraint/i);
    await expect(activity(cid, t.id, { status: 'open' })).rejects.toThrow(/check constraint/i);
    await activity(cid, t.id, { status: 'open', hard_close_at: 99 });
  });

  it('one response per (item, run, respondent); respondent keys are u:/g:', async () => {
    const t = await createUser({ role: 'teacher' });
    const s = await createUser();
    const cid = await createCourse(t);
    const aid = await activity(cid, t.id);
    const item = uuidv7();
    await run(`INSERT INTO activity_items (id, activity_id, type) VALUES (?, ?, 'single')`, item, aid);
    const sub = uuidv7();
    await run(
      `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status) VALUES (?, ?, 1, ?, ?, 'submitted')`,
      sub,
      aid,
      `u:${s.id}`,
      s.id,
    );
    await expect(
      run(
        `INSERT INTO submissions (id, activity_id, run_no, respondent_key, user_id, status) VALUES (?, ?, 1, 'x', ?, 'submitted')`,
        uuidv7(),
        aid,
        s.id,
      ),
    ).rejects.toThrow(/check constraint/i);
    const resp = (id: string) =>
      run(
        `INSERT INTO responses (id, submission_id, activity_id, item_id, run_no, respondent_key, user_id, answer_json, submitted_at) VALUES (?, ?, ?, ?, 1, ?, ?, '{}', 1)`,
        id,
        sub,
        aid,
        item,
        `u:${s.id}`,
        s.id,
      );
    await resp(uuidv7());
    await expect(resp(uuidv7())).rejects.toThrow(/unique/i);
  });
});
