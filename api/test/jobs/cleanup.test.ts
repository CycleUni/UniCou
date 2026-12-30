import { d1 } from '../pg';
import { env } from 'cloudflare:workers';
import { describe, expect, it, onTestFinished } from 'vitest';
import { setQueryProbe, withDb } from '../../src/db';
import { cleanup, cleanupUntilDone } from '../../src/jobs/cleanup';
import { PUSH_TOKEN_STALE } from '../../src/services/notify/push';
import { POLICY } from '../../src/lib/policy';
import { setClock } from '../../src/lib/time';
import { call } from '../helpers/app';
import { bearer, createCourse, createSchool, createUser } from '../helpers/fixtures';

async function file(owner: string, cid: string, status: string, createdAt: number) {
  const id = crypto.randomUUID();
  const key = `c/${cid}/answer_image/${id}`;
  await d1
    .prepare(
      `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, status, created_at, committed_at) VALUES (?, ?, ?, 'answer_image', ?, 'image/png', 1, ?, ?, ?)`,
    )
    .bind(id, owner, cid, key, status, createdAt, status === 'pending' ? null : createdAt)
    .run();
  await env.UNICOU_R2_FILES.put(key, new Uint8Array([1]));
  return { id, key };
}

describe('cleanup cron: files', () => {
  it('deletes pending uploads older than 24 h and orphaned files (row and object); keeps the rest', async () => {
    const u = await createUser({ role: 'teacher' });
    const cid = await createCourse(u);
    const t = Date.now();
    const stale = await file(u.id, cid, 'pending', t - POLICY.PENDING_UPLOAD_TTL - 1000);
    const fresh = await file(u.id, cid, 'pending', t);
    const orphan = await file(u.id, cid, 'orphaned', t);
    const kept = await file(u.id, cid, 'committed', t - 10 * POLICY.PENDING_UPLOAD_TTL);
    const report = await cleanup(env);
    expect(report.filesDeleted).toBeGreaterThanOrEqual(2);
    const ids = (
      await d1.prepare(`SELECT id FROM files WHERE id IN (?, ?, ?, ?)`).bind(stale.id, fresh.id, orphan.id, kept.id).all<{ id: string }>()
    ).results.map((r) => r.id);
    expect(ids.sort()).toEqual([fresh.id, kept.id].sort());
    expect(await env.UNICOU_R2_FILES.head(stale.key)).toBeNull();
    expect(await env.UNICOU_R2_FILES.head(orphan.key)).toBeNull();
    expect(await env.UNICOU_R2_FILES.head(kept.key)).not.toBeNull();
  });
});

describe('cleanup cron: school roster syncs', () => {
  it('drops the summaries (they name addresses) after ROSTER_SYNC_RETENTION, keeps recent ones (SDD §22.76)', async () => {
    const school = await createSchool();
    const t = Date.now();
    for (const [id, at] of [
      ['sync-old', t - POLICY.ROSTER_SYNC_RETENTION - 1000],
      ['sync-new', t - 1000],
    ] as const)
      await d1
        .prepare(
          `INSERT INTO school_roster_syncs (id, school_id, source, term, status, summary_json, created_at) VALUES (?, ?, 'api', '1151', 'done', '{}', ?)`,
        )
        .bind(id, school, at)
        .run();
    expect((await cleanup(env)).rosterSyncs).toBe(1);
    const { results } = await d1.prepare(`SELECT id FROM school_roster_syncs WHERE school_id = ?`).bind(school).all<{ id: string }>();
    expect(results.map((r) => r.id)).toEqual(['sync-new']);
  });
});

describe('cleanup cron: unreferenced homework files', () => {
  it('orphans old committed homework files nothing refers to, keeps referenced and recent ones', async () => {
    const u = await createUser({ role: 'teacher' });
    const cid = await createCourse(u);
    const t = Date.now();
    const old = t - POLICY.UNREFERENCED_FILE_TTL - 1000;
    const mk = async (createdAt: number) => {
      const f = await file(u.id, cid, 'committed', createdAt);
      await d1.prepare(`UPDATE files SET purpose = 'assignment_submission' WHERE id = ?`).bind(f.id).run();
      return f;
    };
    const loose = await mk(old);
    const recent = await mk(t);
    const attached = await mk(old);
    await d1
      .prepare(`INSERT INTO attachments (owner_type, owner_id, file_id, sort) VALUES ('announcement', ?, ?, 0)`)
      .bind(crypto.randomUUID(), attached.id)
      .run();
    await cleanup(env);
    const left = (
      await d1.prepare(`SELECT id FROM files WHERE id IN (?, ?, ?)`).bind(loose.id, recent.id, attached.id).all<{ id: string }>()
    ).results.map((r) => r.id);
    expect(left.sort()).toEqual([recent.id, attached.id].sort());
  });

  it('an orphaned file still in use is put back instead of failing the run; one nothing uses, and any other purpose, goes', async () => {
    const u = await createUser({ role: 'teacher' });
    const cid = await createCourse(u);
    const mk = async (purpose: string) => {
      const f = await file(u.id, cid, 'orphaned', Date.now());
      await d1.prepare(`UPDATE files SET purpose = ? WHERE id = ?`).bind(purpose, f.id).run();
      return f;
    };
    const [submitted, listed, original, alsoOriginal, revision, attached] = [
      await mk('assignment_submission'),
      await mk('assignment_submission'),
      await mk('assignment_submission'),
      await mk('assignment_submission'),
      await mk('assignment_submission'),
      await mk('announcement'),
    ];
    const gone = [await mk('assignment_submission'), await mk('announcement'), await mk('assignment_brief'), await mk('set_media')];
    const hw = crypto.randomUUID();
    await d1
      .prepare(
        `INSERT INTO assignments (id, course_id, title, status, due_at, created_by, created_at, updated_at) VALUES (?, ?, 'HW', 'published', ?, ?, 1, 1)`,
      )
      .bind(hw, cid, Date.now(), u.id)
      .run();
    await d1
      .prepare(`INSERT INTO assignment_submissions (assignment_id, user_id, file_id, file_ids_json, submitted_at) VALUES (?, ?, ?, ?, 1)`)
      .bind(hw, u.id, submitted.id, JSON.stringify([submitted.id, listed.id]))
      .run();
    await d1
      .prepare(
        `INSERT INTO assignment_reveal_replies (assignment_id, user_id, opened_at, original_file_id, original_file_ids_json, revision_file_id) VALUES (?, ?, 1, ?, ?, ?)`,
      )
      .bind(hw, u.id, original.id, JSON.stringify([original.id, alsoOriginal.id]), revision.id)
      .run();
    await d1
      .prepare(`INSERT INTO attachments (owner_type, owner_id, file_id, sort) VALUES ('announcement', ?, ?, 0)`)
      .bind(crypto.randomUUID(), attached.id)
      .run();
    expect((await cleanup(env)).failedSteps).toEqual([]);
    const statusOf = async (id: string) =>
      (await d1.prepare(`SELECT status FROM files WHERE id = ?`).bind(id).first<{ status: string }>())?.status;
    for (const f of [submitted, listed, original, alsoOriginal, revision, attached]) {
      expect(await statusOf(f.id)).toBe('committed');
      expect(await env.UNICOU_R2_FILES.head(f.key)).not.toBeNull();
    }
    for (const f of gone) {
      expect(await statusOf(f.id)).toBeUndefined();
      expect(await env.UNICOU_R2_FILES.head(f.key)).toBeNull();
    }
  });

  it('a file is kept while any submission names it, also in a damaged list; a damaged list never stops the run', async () => {
    const u = await createUser({ role: 'teacher' });
    const cid = await createCourse(u);
    const old = Date.now() - POLICY.UNREFERENCED_FILE_TTL - 1000;
    const mk = async () => {
      const f = await file(u.id, cid, 'committed', old);
      await d1.prepare(`UPDATE files SET purpose = 'assignment_submission' WHERE id = ?`).bind(f.id).run();
      return f.id;
    };
    const hw = crypto.randomUUID();
    await d1
      .prepare(
        `INSERT INTO assignments (id, course_id, title, status, due_at, created_by, created_at, updated_at) VALUES (?, ?, 'HW', 'published', 1, ?, 1, 1)`,
      )
      .bind(hw, cid, u.id)
      .run();
    /** Hands in with [list] as the stored file list; returns the file in `file_id`. */
    const handIn = async (list: string) => {
      const first = await mk();
      await d1
        .prepare(`INSERT INTO assignment_submissions (assignment_id, user_id, file_id, file_ids_json, submitted_at) VALUES (?, ?, ?, ?, 1)`)
        .bind(hw, (await createUser()).id, first, list)
        .run();
      return first;
    };
    const [second, third, truncated, unquoted, loose] = [await mk(), await mk(), await mk(), await mk(), await mk()];
    const kept = [
      await handIn('[]'),
      await handIn(JSON.stringify([second, third])),
      await handIn(`["${truncated}`),
      await handIn(`${unquoted}, x`),
      await handIn(''),
      await handIn('null'),
      await handIn('{"a":'),
      second,
      third,
      truncated,
      unquoted,
    ];
    const { failedSteps } = await cleanup(env);
    // Homework retention (its own step) parses the lists as JSON: leave no damaged one to the tests below.
    await d1.prepare(`UPDATE assignment_submissions SET file_ids_json = '[]' WHERE assignment_id = ?`).bind(hw).run();
    expect(failedSteps).not.toContain('files');
    const { results } = await d1
      .prepare(`SELECT id, status FROM files WHERE course_id = ?`)
      .bind(cid)
      .all<{ id: string; status: string }>();
    expect(results.map((r) => r.id).sort()).toEqual([...kept].sort());
    expect(results.map((r) => r.id)).not.toContain(loose);
    expect(new Set(results.map((r) => r.status))).toEqual(new Set(['committed']));
  });
});

describe('cleanup cron: expired rows', () => {
  it('deletes expired refresh / one-time tokens, stale roster previews, audit past retention and stale devices; keeps live ones', async () => {
    const u = await createUser({ role: 'teacher' });
    const cid = await createCourse(u);
    const t = Date.now();
    const id = () => crypto.randomUUID();
    const [rtOld, rtLive, ottOld, ottLive, riOld, riRecent, auOld, auLive] = [id(), id(), id(), id(), id(), id(), id(), id()];
    const rt = (jti: string, exp: number) =>
      d1
        .prepare(
          `INSERT INTO refresh_tokens (jti, user_id, family_id, client_kind, issued_at, expires_at, revoked_at) VALUES (?, ?, ?, 'native', ?, ?, ?)`,
        )
        .bind(jti, u.id, id(), t - 1000, exp, t - 500);
    const ott = (oid: string, exp: number) =>
      d1
        .prepare(
          `INSERT INTO one_time_tokens (id, user_id, purpose, token_hash, expires_at, created_at) VALUES (?, ?, 'reset_password', ?, ?, ?)`,
        )
        .bind(oid, u.id, id(), exp, t - 1000);
    const ri = (rid: string, exp: number) =>
      d1
        .prepare(
          `INSERT INTO roster_imports (id, course_id, created_by, rows_json, summary_json, status, expires_at, created_at) VALUES (?, ?, ?, '[]', '{}', 'preview', ?, ?)`,
        )
        .bind(rid, cid, u.id, exp, exp - 1000);
    const au = (aid: string, at: number) =>
      d1.prepare(`INSERT INTO audit_events (id, actor_id, action, created_at) VALUES (?, ?, 'test.cleanup', ?)`).bind(aid, u.id, at);
    // A device whose app has not registered again for PUSH_TOKEN_STALE (the app refreshes its row weekly while used).
    const [devOld, devLive] = [`dev-${id()}`, `dev-${id()}`];
    const dev = (token: string, at: number) =>
      d1
        .prepare(`INSERT INTO device_tokens (token, user_id, platform, created_at, updated_at) VALUES (?, ?, 'ios', ?, ?)`)
        .bind(token, u.id, at, at);
    const retention = POLICY.AUDIT_RETENTION_DAYS * 24 * 60 * 60 * 1000;
    await d1.batch([
      rt(rtOld, t - 1),
      rt(rtLive, t + 60_000),
      ott(ottOld, t - 1),
      ott(ottLive, t + 60_000),
      ri(riOld, t - POLICY.ROSTER_IMPORT_RETENTION - 1),
      ri(riRecent, t - 1),
      au(auOld, t - retention - 1),
      au(auLive, t - retention + 60_000),
      dev(devOld, t - PUSH_TOKEN_STALE - 1),
      dev(devLive, t - 1),
    ]);
    const report = await cleanup(env);
    expect(report).toMatchObject({ backlog: false });
    const left = async (table: string, col: string, ids: string[]) =>
      (
        await d1
          .prepare(`SELECT ${col} AS id FROM ${table} WHERE ${col} IN (${ids.map(() => '?').join(',')})`)
          .bind(...ids)
          .all<{ id: string }>()
      ).results.map((r) => r.id);
    expect(await left('refresh_tokens', 'jti', [rtOld, rtLive])).toEqual([rtLive]);
    expect(await left('one_time_tokens', 'id', [ottOld, ottLive])).toEqual([ottLive]);
    expect(await left('roster_imports', 'id', [riOld, riRecent])).toEqual([riRecent]);
    expect(await left('audit_events', 'id', [auOld, auLive])).toEqual([auLive]);
    expect(await left('device_tokens', 'token', [devOld, devLive])).toEqual([devLive]);
    expect(report.staleDeviceTokens).toBe(1);
  });
});

describe('cleanup cron: teacher applications (SDD §22.33)', () => {
  const insert = (userId: string, status: string, closedAt: number | null) => {
    const id = crypto.randomUUID();
    const via = status === 'pending' ? null : status === 'withdrawn' ? 'self' : 'admin';
    const at = closedAt ?? Date.now();
    return {
      id,
      stmt: d1
        .prepare(
          `INSERT INTO teacher_applications (id, user_id, school_id, status, reject_reason, reviewed_at, closed_via, created_at, updated_at)
         VALUES (?, ?, NULL, ?, ?, ?, ?, ?, ?)`,
        )
        .bind(id, userId, status, status === 'rejected' ? '資料不足' : null, closedAt, via, at - 1000, at),
    };
  };
  const remaining = async (ids: string[]) =>
    (
      await d1
        .prepare(`SELECT id FROM teacher_applications WHERE id IN (${ids.map(() => '?').join(',')})`)
        .bind(...ids)
        .all<{ id: string }>()
    ).results.map((r) => r.id);

  it('deletes applications closed longer than the retention; keeps recent ones and every pending one', async () => {
    const t = Date.now();
    const keep = POLICY.TEACHER_APPLICATION_RETENTION;
    const a = await createUser();
    const b = await createUser();
    const c = await createUser();
    const rejectedOld = insert(a.id, 'rejected', t - keep - 1000);
    const approvedOld = insert(b.id, 'approved', t - keep - 1000);
    const withdrawnOld = insert(c.id, 'withdrawn', t - keep - 1000);
    const rejectedRecent = insert(b.id, 'rejected', t - keep + 60_000);
    const pendingOld = insert(c.id, 'pending', null);
    await d1.batch([rejectedOld.stmt, approvedOld.stmt, withdrawnOld.stmt, rejectedRecent.stmt, pendingOld.stmt]);
    // A pending application older than the retention is still waiting: never deleted.
    await d1
      .prepare(`UPDATE teacher_applications SET created_at = ?, updated_at = ? WHERE id = ?`)
      .bind(t - 2 * keep, t - 2 * keep, pendingOld.id)
      .run();
    const report = await cleanup(env);
    expect(report.teacherApplications).toBeGreaterThanOrEqual(3);
    const ids = [rejectedOld.id, approvedOld.id, withdrawnOld.id, rejectedRecent.id, pendingOld.id];
    expect((await remaining(ids)).sort()).toEqual([rejectedRecent.id, pendingOld.id].sort());

    // Turned down more than the retention ago: the reason is gone and `/me` says none.
    const me = await (await call('GET', '/me', { headers: await bearer(a) })).json<{ teacher_application: unknown }>();
    expect(me.teacher_application).toEqual({ status: 'none', application: null });
  });

  it('deletes in batches of CRON_BATCH_LIMIT and reports the backlog', async () => {
    const t = Date.now();
    const u = await createUser();
    const rows = Array.from({ length: POLICY.CRON_BATCH_LIMIT + 5 }, () =>
      insert(u.id, 'withdrawn', t - POLICY.TEACHER_APPLICATION_RETENTION - 1000),
    );
    await d1.batch(rows.map((r) => r.stmt));
    const left = async () =>
      (await d1.prepare(`SELECT COUNT(*) AS n FROM teacher_applications WHERE user_id = ?`).bind(u.id).first<{ n: number }>())?.n;
    const first = await cleanup(env);
    expect(first.teacherApplications).toBe(POLICY.CRON_BATCH_LIMIT);
    expect(first.backlog).toBe(true);
    expect(await left()).toBe(5);
    const second = await cleanup(env);
    expect(second.teacherApplications).toBe(5);
    expect(await left()).toBe(0);
  });
});

describe('cleanup cron: student-number retention (SDD §22.69)', () => {
  const DAY = 24 * 60 * 60 * 1000;

  async function member(cid: string, removedAt: number | null, no: string) {
    const u = await createUser();
    await d1
      .prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, seat_no, student_no, student_no_state, student_no_from_roster, joined_via, status, created_at, removed_at)
       VALUES (?, ?, 'student', NULL, ?, 'confirmed', 1, 'manual', ?, ?, ?)`,
      )
      .bind(cid, u.id, no, removedAt === null ? 'active' : 'removed', Date.now() - 400 * DAY, removedAt)
      .run();
    return u.id;
  }
  const no = async (cid: string, uid: string) =>
    await d1
      .prepare(
        'SELECT student_no AS n, student_no_state AS s, student_no_from_roster AS r FROM course_members WHERE course_id = ? AND user_id = ?',
      )
      .bind(cid, uid)
      .first<{ n: string | null; s: string | null; r: number | null }>();
  const rev = async (cid: string) =>
    (await d1.prepare('SELECT stats_rev AS r FROM courses WHERE id = ?').bind(cid).first<{ r: number }>())?.r ?? 0;

  it('clears the number of members removed more than 30 days ago; recent removals and active members keep it', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const old = await member(cid, Date.now() - (POLICY.STUDENT_NO_REMOVED_RETENTION + 60_000), 'R1');
    const recent = await member(cid, Date.now() - (POLICY.STUDENT_NO_REMOVED_RETENTION - 60_000), 'R2');
    const active = await member(cid, null, 'R3');
    const before = await rev(cid);
    const report = await cleanup(env);
    expect(report.studentNosCleared).toBeGreaterThanOrEqual(1);
    expect(await no(cid, old)).toEqual({ n: null, s: null, r: null });
    expect(await no(cid, recent)).toEqual({ n: 'R2', s: 'confirmed', r: 1 });
    expect(await no(cid, active)).toEqual({ n: 'R3', s: 'confirmed', r: 1 });
    expect(await rev(cid)).toBe(before + 1);
    // Idempotent: a second run has nothing to do for this course.
    await cleanup(env);
    expect(await rev(cid)).toBe(before + 1);
  });

  it('asks once whether any rule has a row: a day with nothing to clear sends one statement for it', async () => {
    await cleanup(env);
    const sent: string[] = [];
    await withDb(undefined, async () => {
      setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
      try {
        await cleanup(env);
      } finally {
        setQueryProbe(undefined);
      }
    });
    console.log(`statements idle cleanup: ${sent.length}`);
    expect(sent.filter((q) => q.includes('"student_no"'))).toHaveLength(1);
    expect(sent.filter((q) => /^(begin|commit)/i.test(q))).toEqual([]);
  });

  it('clears every member of a deleted course and of one archived > 365 days ago; a younger archive keeps its numbers', async () => {
    const t = await createUser({ role: 'teacher' });
    const mk = async (col: 'deleted_at' | 'archived_at', days: number) => {
      const cid = await createCourse(t);
      await d1
        .prepare(`UPDATE courses SET ${col} = ? WHERE id = ?`)
        .bind(Date.now() - days * DAY, cid)
        .run();
      return { cid, uid: await member(cid, null, `C-${cid.slice(-6)}`) };
    };
    const deleted = await mk('deleted_at', 0);
    const archivedOld = await mk('archived_at', POLICY.STUDENT_NO_ARCHIVED_RETENTION / DAY + 1);
    const archivedNew = await mk('archived_at', POLICY.STUDENT_NO_ARCHIVED_RETENTION / DAY - 1);
    const course = await createCourse(t);
    const plain = await member(course, null, 'P1'); // never archived or deleted: keeps its numbers
    await cleanup(env);
    // A deleted course is purged whole (jobs/purgeCourses.ts): its members are gone, not just their numbers.
    expect(await no(deleted.cid, deleted.uid)).toBeFalsy();
    expect((await no(archivedOld.cid, archivedOld.uid))?.n).toBeNull();
    expect((await no(archivedNew.cid, archivedNew.uid))?.n).not.toBeNull();
    expect((await no(course, plain))?.n).toBe('P1');
  });

  it('a number that was taken at joining goes by the same rules', async () => {
    const t = await createUser({ role: 'teacher' });
    const [cid, archived] = [await createCourse(t), await createCourse(t)];
    await d1
      .prepare('UPDATE courses SET archived_at = ? WHERE id = ?')
      .bind(Date.now() - POLICY.STUDENT_NO_ARCHIVED_RETENTION - DAY, archived)
      .run();
    const waiting = async (course: string, removedAt: number | null) => {
      const uid = await member(course, removedAt, 'x');
      await d1
        .prepare(
          `UPDATE course_members SET student_no = NULL, student_no_state = NULL, student_no_from_roster = NULL, student_no_taken = 'K1' WHERE course_id = ? AND user_id = ?`,
        )
        .bind(course, uid)
        .run();
      return uid;
    };
    const taken = async (course: string, uid: string) =>
      (
        await d1
          .prepare('SELECT student_no_taken AS k FROM course_members WHERE course_id = ? AND user_id = ?')
          .bind(course, uid)
          .first<{ k: string | null }>()
      )?.k;
    const old = await waiting(cid, Date.now() - (POLICY.STUDENT_NO_REMOVED_RETENTION + 60_000));
    const recent = await waiting(cid, Date.now() - (POLICY.STUDENT_NO_REMOVED_RETENTION - 60_000));
    const active = await waiting(cid, null);
    const shelved = await waiting(archived, null);
    const before = await rev(cid);
    expect((await cleanup(env)).studentNosCleared).toBeGreaterThanOrEqual(2);
    expect(await taken(cid, old)).toBeNull();
    expect(await taken(archived, shelved)).toBeNull();
    expect([await taken(cid, recent), await taken(cid, active)]).toEqual(['K1', 'K1']);
    expect(await rev(cid)).toBe(before + 1);
    await cleanup(env);
    expect(await rev(cid)).toBe(before + 1);
  });

  it('finds the numbers of members who left through the two partial indexes, not by reading the whole table', async () => {
    // On a copy of a real size with fresh statistics: on the few rows a test has, the planner's choice depends on when autovacuum last
    // looked at the table. The copy has the real table's indexes, under names Postgres makes up.
    const [, , , plan, indexes] = await d1.batch([
      d1.prepare('CREATE TEMP TABLE course_members (LIKE public.course_members INCLUDING INDEXES) ON COMMIT DROP'),
      d1.prepare(
        `INSERT INTO course_members (course_id, user_id, course_role, student_no, joined_via, status, created_at, removed_at, auditing)
         SELECT 'c' || i / 50, 'u' || i, 'student', 'K' || i, 'import', CASE WHEN i % 50 = 0 THEN 'removed' ELSE 'active' END, 0,
                CASE WHEN i % 50 = 0 THEN i END, 0
         FROM generate_series(1, 5000) i`,
      ),
      d1.prepare('ANALYZE course_members'),
      d1.prepare(
        `EXPLAIN SELECT ctid FROM course_members WHERE (student_no IS NOT NULL OR student_no_taken IS NOT NULL) AND status = 'removed' AND removed_at < 5`,
      ),
      d1.prepare(`SELECT indexname, indexdef FROM pg_indexes WHERE schemaname LIKE 'pg_temp%' AND tablename = 'course_members'`),
    ]);
    const text = (plan?.results ?? []).map((r) => String(r['QUERY PLAN'])).join('\n');
    const defs = new Map((indexes?.results ?? []).map((i) => [String(i.indexname), String(i.indexdef)]));
    const used = [...text.matchAll(/Scan (?:using|on) (\w+)/g)].map((m) => defs.get(m[1] ?? '') ?? '');
    const partial = used.flatMap((def) => /\(removed_at\) WHERE .*\((\w+) IS NOT NULL\)/.exec(def)?.[1] ?? []);
    expect(partial.sort(), text).toEqual(['student_no', 'student_no_taken']);
  });

  it('works through a backlog in CRON_BATCH_LIMIT steps and reports it', async () => {
    const t = await createUser({ role: 'teacher' });
    const cid = await createCourse(t);
    const at = Date.now() - 60 * DAY;
    const n = POLICY.CRON_BATCH_LIMIT + 5;
    const users = await Promise.all(Array.from({ length: n }, () => createUser()));
    await d1.batch(
      users.map((u, i) =>
        d1
          .prepare(
            `INSERT INTO course_members (course_id, user_id, course_role, student_no, student_no_state, joined_via, status, created_at, removed_at)
           VALUES (?, ?, 'student', ?, 'confirmed', 'manual', 'removed', ?, ?)`,
          )
          .bind(cid, u.id, `B${i}`, at - DAY, at),
      ),
    );
    const first = await cleanup(env);
    expect(first.backlog).toBe(true);
    const second = await cleanup(env);
    expect(second.backlog).toBe(false);
    const left = await d1
      .prepare('SELECT COUNT(*) AS n FROM course_members WHERE course_id = ? AND student_no IS NOT NULL')
      .bind(cid)
      .first<{ n: number }>();
    expect(left?.n).toBe(0);
  });
});

describe('cleanup cron: what is kept for a time goes after it, and not before', () => {
  /** Puts a row that is `id` in its table and as old (or as long expired) as `at` says. */
  type Put = (id: string, at: number, user: string) => Promise<unknown>;
  const put =
    (sql: string, args: (id: string, at: number, user: string) => (string | number)[]): Put =>
    (id, at, user) =>
      d1
        .prepare(sql)
        .bind(...args(id, at, user))
        .run();
  const iso = (at: number) => new Date(at).toISOString();

  it.each<[table: string, key: string, kept: number, put: Put]>([
    [
      'merge_refusals',
      'request_id',
      POLICY.MERGE_REFUSAL_RETENTION,
      put(`INSERT INTO merge_refusals (request_id, from_user_id, to_user_id, reason, created_at) VALUES (?, ?, ?, 'r', ?)`, (id, at, u) => [
        id,
        u,
        u,
        at,
      ]),
    ],
    [
      'question_import_keys',
      'idem_key',
      POLICY.IDEMPOTENCY_TTL,
      put(
        `INSERT INTO question_import_keys (actor_id, idem_key, course_id, body_hash, result_json, created_at) VALUES (?, ?, 'c', 'h', '{}', ?)`,
        (id, at, u) => [u, id, at],
      ),
    ],
    [
      'course_copies',
      'idem_key',
      POLICY.IDEMPOTENCY_TTL,
      put(
        `INSERT INTO course_copies (actor_id, idem_key, source_course_id, body_hash, new_course_id, created_at) VALUES (?, ?, 'c', 'h', 'n', ?)`,
        (id, at, u) => [u, id, at],
      ),
    ],
    [
      'personal_timetable_history',
      'id',
      POLICY.TIMETABLE_HISTORY_RETENTION,
      put(
        `INSERT INTO personal_timetable_history (id, user_id, entry_id, action, title, weekday, period_from, period_to, created_at, removed_at) VALUES (?, ?, 'e', 'delete', 'Piano', 1, 1, 1, 1, ?)`,
        (id, at, u) => [id, u, iso(at)],
      ),
    ],
    [
      'ai_changes',
      'id',
      POLICY.AI_CHANGE_RETENTION,
      put(`INSERT INTO ai_changes (id, actor_id, target, action, created_at) VALUES (?, ?, 'timetable', 'edit', ?)`, (id, at, u) => [
        id,
        u,
        iso(at),
      ]),
    ],
    // These say themselves when they end.
    [
      'idempotency_keys',
      'key',
      0,
      put(`INSERT INTO idempotency_keys (user_id, key, request_hash, expires_at) VALUES (?, ?, 'h', ?)`, (id, at, u) => [u, id, iso(at)]),
    ],
    [
      'sso_flows',
      'state_hash',
      0,
      put(
        `INSERT INTO sso_flows (state_hash, school_id, nonce, code_verifier, client, binding_hash, expires_at, created_at) VALUES (?, 's', 'n', 'v', 'web', 'b', ?, 1)`,
        (id, at) => [id, at],
      ),
    ],
    [
      'sso_handoffs',
      'code_hash',
      0,
      put(`INSERT INTO sso_handoffs (code_hash, user_id, binding_hash, expires_at, created_at) VALUES (?, ?, 'b', ?, 1)`, (id, at, u) => [
        id,
        u,
        at,
      ]),
    ],
  ])('%s', async (table, key, kept, insert) => {
    const user = await createUser();
    const t = Date.now();
    onTestFinished(setClock(() => t));
    await insert('past', t - kept - 1000, user.id);
    await insert('within', t - kept + 1000, user.id);
    expect((await cleanup(env)).failedSteps).toEqual([]);
    const { results } = await d1.prepare(`SELECT ${key} AS id FROM ${table} WHERE ${key} IN ('past', 'within')`).all<{ id: string }>();
    expect(results.map((r) => r.id)).toEqual(['within']);
  });

  it('a finished export: its file can be fetched until it expires, then the file goes and the job says so', async () => {
    const u = await createUser({ role: 'teacher' });
    const cid = await createCourse(u);
    const t = Date.now();
    onTestFinished(setClock(() => t));
    for (const [id, at] of [
      ['export-past', t - 1000],
      ['export-within', t + 1000],
    ] as const) {
      await d1
        .prepare(
          `INSERT INTO export_jobs (id, course_id, requested_by, kind, format, status, r2_key, created_at, expires_at) VALUES (?, ?, ?, 'attendance', 'xlsx', 'done', ?, 1, ?)`,
        )
        .bind(id, cid, u.id, `exports/${cid}/${id}`, at)
        .run();
      await env.UNICOU_R2_EXPORTS.put(`exports/${cid}/${id}`, new Uint8Array([1]));
    }
    expect((await cleanup(env)).exportsExpired).toBe(1);
    const { results } = await d1.prepare(`SELECT id, status FROM export_jobs WHERE course_id = ? ORDER BY id`).bind(cid).all();
    expect(results).toEqual([
      { id: 'export-past', status: 'expired' },
      { id: 'export-within', status: 'done' },
    ]);
    expect(await env.UNICOU_R2_EXPORTS.head(`exports/${cid}/export-past`)).toBeNull();
    expect(await env.UNICOU_R2_EXPORTS.head(`exports/${cid}/export-within`)).not.toBeNull();
  });
});

describe('daily cleanup (cleanupUntilDone)', () => {
  it('keeps going while a step has a backlog, so a day of rows goes in one run', async () => {
    const old = Date.now() - 8 * 86_400_000;
    const n = 450; // more than two rounds of CRON_BATCH_LIMIT (200)
    const rows = Array.from({ length: n }, (_, i) =>
      d1.prepare('INSERT INTO queue_dedupe (key, created_at) VALUES (?, ?)').bind(`daily-${i}`, old),
    );
    await d1.batch(rows);
    const report = await cleanupUntilDone(env);
    expect(report.rounds).toBeGreaterThanOrEqual(3);
    expect(report.backlog).toBe(false);
    const left = await d1.prepare("SELECT COUNT(*) AS n FROM queue_dedupe WHERE key LIKE 'daily-%'").first<{ n: number }>();
    expect(left?.n).toBe(0);
  });

  it('repeats only the step that has a backlog', async () => {
    const old = Date.now() - 8 * 86_400_000;
    await d1.batch(
      Array.from({ length: 450 }, (_, i) => d1.prepare('INSERT INTO queue_dedupe (key, created_at) VALUES (?, ?)').bind(`only-${i}`, old)),
    );
    const sent: string[] = [];
    await withDb(undefined, async () => {
      setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
      try {
        expect((await cleanupUntilDone(env)).rounds).toBe(3);
      } finally {
        setQueryProbe(undefined);
      }
    });
    const about = (table: string) => sent.filter((q) => q.includes(`"${table}"`)).length;
    expect(about('queue_dedupe')).toBe(6); // a read and a delete per round
    expect(about('refresh_tokens')).toBe(1);
    expect(about('learning_alerts')).toBe(1);
  });

  it('runs one round when there is nothing left over', async () => {
    expect((await cleanupUntilDone(env)).rounds).toBe(1);
  });
});
