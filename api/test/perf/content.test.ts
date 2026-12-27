/**
 * Statements the assignment, announcement, discussion, message, import, export and sample-course routes send to Postgres (see
 * perf-budget.test.ts: every statement counts toward the daily allowance, BEGIN and COMMIT included). Pinned: a change that sends
 * more fails here and has to raise the number on purpose.
 */
import { afterEach, describe, expect, it } from 'vitest';
import { setQueryProbe, withDb } from '../../src/db';
import { POLICY } from '../../src/lib/policy';
import { d1 } from '../pg';
import { expireExports, processExport } from '../../src/services/exports/exports';
import { call, errCode, fakeQueue, testEnv } from '../helpers/app';
import { bearer, createCourse, createUser } from '../helpers/fixtures';
import { advance, clock, liveCourse, uploadFile } from '../helpers/live';

type Send = () => Promise<Response>;

/** A course tells Home of what happened in it a few seconds later: waited for, or the next test on a busy machine counts it. */
const homeTold = () => new Promise((r) => setTimeout(r, POLICY.LIVE_HOME_HINT_WINDOW_MS + 1000));
/** The exports a test asks for are not generated behind its back, where their statements would be counted too. */
const noExports = () => testEnv({ UNICOU_EXPORT_QUEUE: fakeQueue().queue });

async function counted(send: Send): Promise<{ status: number; statements: number; body: unknown }> {
  const sent: string[] = [];
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: (q) => sent.push(q) });
  try {
    const res = await send();
    const text = await res.text();
    return { status: res.status, statements: sent.length, body: text === '' ? null : (JSON.parse(text) as unknown) };
  } finally {
    setQueryProbe(undefined);
  }
}

/** Sends the request and checks its budget; returns the answer's body. */
async function within<T>(name: string, budget: number, send: Send, status = 200): Promise<T> {
  const n = await counted(send);
  console.log(`statements ${name}: ${n.statements}`);
  expect.soft({ name, status: n.status }).toEqual({ name, status });
  expect.soft({ name, statements: Math.min(n.statements, budget) }).toEqual({ name, statements: n.statements });
  return n.body as T;
}

const DAY = 86_400_000;
const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0]);

describe('statements per request', () => {
  afterEach(homeTold);

  it('announcements', async () => {
    const lc = await liveCourse(2);
    const headers = lc.staffHeaders;
    const sh = await bearer(lc.students[0] ?? lc.teacher);
    const url = `/courses/${lc.cid}/announcements`;
    const file = await uploadFile(lc, lc.teacher, 'announcement', new TextEncoder().encode('%PDF-1.4'), 'application/pdf', 'a.pdf');
    const a = await within<{ id: string }>(
      'POST announcements',
      4,
      () => call('POST', url, { headers, body: { title: 'Hello', body: 'B' } }),
      201,
    );
    const at = `/announcements/${a.id}`;
    await within('PATCH announcement', 2, () => call('PATCH', at, { headers, body: { rev: 0, title: 'Hello 2' } }));
    await within('PATCH announcement (attachment)', 3, () => call('PATCH', at, { headers, body: { rev: 1, attachment_ids: [file] } }));
    await within('GET announcements', 2, () => call('GET', url, { headers: sh }));
    await within('GET announcement', 1, () => call('GET', at, { headers: sh }));
    await within('PUT announcement read', 2, () => call('PUT', `${at}/read`, { headers: sh }), 204);
    await within('PUT announcement read (again)', 1, () => call('PUT', `${at}/read`, { headers: sh }), 204);
    await within('PUT announcements read (nothing unread)', 1, () => call('PUT', `${url}/read`, { headers: sh }), 204);
    await call('POST', url, { headers, body: { title: 'Second' } });
    await within('PUT announcements read', 2, () => call('PUT', `${url}/read`, { headers: sh }), 204);
    await within('POST download-url', 1, () => call('POST', `/uploads/${file}/download-url`, { headers: sh }));
    const pic = await uploadFile(lc, lc.teacher, 'item_media', PNG, 'image/png', 'a.png');
    const question = { kind: 'question', title: 'Q', items: [{ type: 'text', prompt: 'p', media_file_id: pic }] };
    expect((await call('POST', `/courses/${lc.cid}/activities`, { headers, body: question })).status).toBe(201);
    await within('POST download-url (question picture)', 1, () => call('POST', `/uploads/${pic}/download-url`, { headers: sh }));
    await within('DELETE announcement', 5, () => call('DELETE', at, { headers }), 204);
  });

  it('assignments', async () => {
    const lc = await liveCourse(2);
    const headers = lc.staffHeaders;
    const [student = lc.teacher] = lc.students;
    const sh = await bearer(student);
    const url = `/courses/${lc.cid}/assignments`;
    const [one, two] = [await uploadFile(lc, student, 'assignment_submission'), await uploadFile(lc, student, 'assignment_submission')];
    await within('POST assignments (draft)', 2, () => call('POST', url, { headers, body: { title: 'Draft' } }), 201);
    const body = { title: 'HW', status: 'published', max_score: 10, due_at: clock() + 60_000 };
    const a = await within<{ id: string }>('POST assignments (published)', 4, () => call('POST', url, { headers, body }), 201);
    const at = `/assignments/${a.id}`;
    await within('PATCH assignment', 2, () => call('PATCH', at, { headers, body: { rev: 0, title: 'HW 2', max_score: 10 } }));
    await within('GET assignments (student)', 1, () => call('GET', url, { headers: sh }));
    await within('GET assignments (staff)', 1, () => call('GET', url, { headers }));
    const hand = (file_ids: string[]) => () => call('PUT', `${at}/my-submission`, { headers: sh, body: { file_ids } });
    await within('PUT my-submission', 2, hand([one]));
    await within('PUT my-submission (same files)', 2, hand([one]));
    await within('PUT my-submission (replaced)', 2, hand([two]));
    await within('GET submissions', 1, () => call('GET', `${at}/submissions`, { headers }));
    advance(120_000);
    await within('PUT grade', 2, () =>
      call('PUT', `${at}/submissions/${student.id}/grade`, { headers, body: { score: 7, feedback: 'Line one\nLine two' } }),
    );
    const reveal = { until: clock() + 7 * DAY, allow_revision: true };
    await within('PUT feedback-first', 2, () => call('PUT', `${at}/feedback-first`, { headers, body: reveal }));
    await within('GET feedback-first', 1, () => call('GET', `${at}/feedback-first`, { headers }));
    await within('POST feedback-first/remind', 2, () => call('POST', `${at}/feedback-first/remind`, { headers }));
    await within('PUT my-feedback/open', 2, () => call('PUT', `${at}/my-feedback/open`, { headers: sh }));
    await within('PUT my-feedback/open (again)', 1, () => call('PUT', `${at}/my-feedback/open`, { headers: sh }));
    const revision = await uploadFile(lc, student, 'assignment_submission');
    const reply = { point: 'Line two', note: '', file_id: revision };
    await within('PUT my-feedback/response', 3, () => call('PUT', `${at}/my-feedback/response`, { headers: sh, body: reply }));
    await within('PUT feedback-first reply result', 2, () =>
      call('PUT', `${at}/feedback-first/replies/${student.id}`, { headers, body: { result: 'accepted' } }),
    );
    await within('DELETE feedback-first', 2, () => call('DELETE', `${at}/feedback-first`, { headers }), 204);
    await within('POST keep-files', 2, () => call('POST', `${at}/keep-files`, { headers }));
    await within('DELETE assignment', 2, () => call('DELETE', at, { headers }), 204);
  });

  it('discussions and messages', async () => {
    const lc = await liveCourse(2);
    const headers = lc.staffHeaders;
    const [student = lc.teacher] = lc.students;
    const sh = await bearer(student);
    const url = `/courses/${lc.cid}/discussions`;
    const topic = await within<{ id: string }>('POST discussions', 2, () => call('POST', url, { headers, body: { title: 'T' } }), 201);
    const at = `/discussions/${topic.id}`;
    await within('PATCH discussion', 2, () => call('PATCH', at, { headers, body: { title: 'T2' } }));
    const reply = await within<{ id: string }>(
      'POST replies',
      3,
      () => call('POST', `${at}/replies`, { headers: sh, body: { body: 'Hi' } }),
      201,
    );
    await within('GET discussions', 1, () => call('GET', url, { headers: sh }));
    await within('GET discussion', 1, () => call('GET', at, { headers: sh }));
    await within('DELETE reply', 2, () => call('DELETE', `${at}/replies/${reply.id}`, { headers: sh }), 204);
    await within('DELETE discussion', 2, () => call('DELETE', at, { headers }), 204);

    const messages = `/courses/${lc.cid}/messages`;
    await within('PUT messages/open', 2, () => call('PUT', `${messages}/open`, { headers, body: { open: true } }));
    await within('POST message', 2, () => call('POST', `${messages}/${student.id}`, { headers: sh, body: { body: 'Q' } }), 201);
    await within('GET message threads', 1, () => call('GET', messages, { headers }));
    await within('GET message thread', 1, () => call('GET', `${messages}/${student.id}`, { headers: sh }));
  });

  it('imports, exports and the sample course', async () => {
    const lc = await liveCourse(1);
    const headers = lc.staffHeaders;
    const url = `/courses/${lc.cid}`;
    const csv = 'type,prompt,option1,option2,correct,chapter\nsingle,Pick one,A,B,1,Chapter 1\ntext,Say something,,,,\n';
    const send = (path: string, extra: Record<string, string> = {}) =>
      call('POST', `${url}/${path}`, { headers: { ...headers, ...extra }, body: { csv } });
    await within('POST question-imports/preview', 2, () => send('question-imports/preview'));
    await within('POST question-imports', 2, () => send('question-imports'), 201);
    const key = { 'Idempotency-Key': crypto.randomUUID() };
    await within('POST question-imports (key)', 2, () => send('question-imports', key), 201);
    await within('POST question-imports (resend)', 1, () => send('question-imports', key));
    const job = { kind: 'attendance', format: 'csv' };
    await within('POST exports', 2, () => call('POST', `${url}/exports`, { headers, body: job, env: noExports() }), 202);
    await within('GET question-sources', 1, () => call('GET', `${url}/question-sources`, { headers }));
    await within('GET exports', 1, () => call('GET', `${url}/exports`, { headers }));
    const teacher = await bearer(await createUser({ role: 'teacher' }));
    const other = await createCourse(lc.teacher);
    const source = await (
      await call('POST', `${url}/activities`, { headers, body: { kind: 'question', items: [{ type: 'text', prompt: 'Why?' }] } })
    ).json<{ items: { id: string }[] }>();
    const picks = { source_course_id: lc.cid, item_ids: source.items.map((x) => x.id) };
    await within('POST question-picks', 5, () => call('POST', `/courses/${other}/question-picks`, { headers, body: picks }));
    // Once per teacher; most of it is three createActivity calls, whose statements belong to the activities service.
    await within('POST courses/sample', 29, () => call('POST', '/courses/sample', { headers: teacher }), 201);
  });
});

describe('statements per job', () => {
  it('export: generate, download, expire', async () => {
    const lc = await liveCourse(1);
    const headers = lc.staffHeaders;
    const request = async () => {
      const job = { kind: 'attendance', format: 'csv' };
      return (await (await call('POST', `/courses/${lc.cid}/exports`, { headers, body: job, env: noExports() })).json<{ id: string }>()).id;
    };
    const ids = [await request(), await request(), await request()];
    const sent = async (run: () => Promise<unknown>) => {
      let n = 0;
      setQueryProbe({ query: () => undefined, batch: () => undefined, sent: () => n++ });
      // A scope of its own, as every job has: the probe is attached to the client it opens.
      await withDb(undefined, run).finally(() => {
        setQueryProbe(undefined);
      });
      return n;
    };
    const generated: number[] = [];
    for (const id of ids)
      generated.push(
        await sent(async () => {
          expect(await processExport(testEnv(), id, 1)).toBe('done');
        }),
      );
    const download = await sent(async () => {
      const res = await call('GET', `/exports/${ids[0] ?? ''}/download`, { headers });
      expect([res.status, (await res.arrayBuffer()).byteLength > 0]).toEqual([200, true]);
    });
    await d1.prepare('UPDATE export_jobs SET expires_at = 1 WHERE course_id = ?').bind(lc.cid).run();
    const expired = await sent(async () => {
      expect(await expireExports(testEnv())).toBe(3);
    });
    console.log(`statements export jobs: ${JSON.stringify({ generated, download, expired })}`);
    const left = await d1.prepare(`SELECT COUNT(*) AS n FROM export_jobs WHERE course_id = ? AND status = 'expired'`).bind(lc.cid).first();
    expect(left).toEqual({ n: 3 });
    expect.soft(Math.max(...generated)).toBeLessThanOrEqual(6);
    expect.soft(download).toBeLessThanOrEqual(3);
    expect.soft(expired).toBeLessThanOrEqual(2);
  });
});

describe('writes merged into one statement', () => {
  type Edited = { rev: number; title: string; scores_released?: boolean; attachments: { file_id: string }[] };

  it.each([
    ['announcements', 'announcement'],
    ['assignments', 'assignment_brief'],
  ] as const)('%s: an edit keeps the order of its attachments, and a stale one touches none', async (kind, purpose) => {
    const lc = await liveCourse(0);
    const headers = lc.staffHeaders;
    const pdf = (n: string) => uploadFile(lc, lc.teacher, purpose, new TextEncoder().encode('%PDF-1.4'), 'application/pdf', n);
    const [a, b, c] = [await pdf('a.pdf'), await pdf('b.pdf'), await pdf('c.pdf')];
    const made = await (
      await call('POST', `/courses/${lc.cid}/${kind}`, { headers, body: { title: 'T', attachment_ids: [a, b] } })
    ).json<Edited & { id: string }>();
    const at = `/${kind}/${made.id}`;
    const stored = async () =>
      (
        await d1.prepare('SELECT file_id FROM attachments WHERE owner_id = ? ORDER BY sort').bind(made.id).all<{ file_id: string }>()
      ).results.map((x) => x.file_id);
    expect(await stored()).toEqual([a, b]);

    const stale = await call('PATCH', at, { headers, body: { rev: 7, attachment_ids: [c] } });
    expect(stale.status).toBe(409);
    expect(await stored()).toEqual([a, b]);

    const edited = await (await call('PATCH', at, { headers, body: { rev: 0, attachment_ids: [c, b, a] } })).json<Edited>();
    expect(edited.attachments.map((x) => x.file_id)).toEqual([c, b, a]);
    expect(await stored()).toEqual([c, b, a]);
    const fewer = await (await call('PATCH', at, { headers, body: { rev: 1, attachment_ids: [b] } })).json<Edited>();
    expect([fewer.rev, fewer.attachments.map((x) => x.file_id), await stored()]).toEqual([2, [b], [b]]);
    // Not named: left as they are, and still in the answer.
    const titled = await (await call('PATCH', at, { headers, body: { rev: 2, title: 'T2' } })).json<Edited>();
    expect([titled.title, titled.attachments.map((x) => x.file_id)]).toEqual(['T2', [b]]);
  });

  it('flags of a written row stay true / false', async () => {
    const lc = await liveCourse(0);
    const headers = lc.staffHeaders;
    const hw = await (
      await call('POST', `/courses/${lc.cid}/assignments`, { headers, body: { title: 'A' } })
    ).json<Edited & { id: string }>();
    expect(hw.scores_released).toBe(false);
    const on = await call('PATCH', `/assignments/${hw.id}`, { headers, body: { rev: 0, scores_released: true } });
    expect((await on.json<Edited>()).scores_released).toBe(true);
    const topic = await (
      await call('POST', `/courses/${lc.cid}/discussions`, { headers, body: { title: 'T' } })
    ).json<{
      id: string;
      updated_at: number;
    }>();
    advance(1000);
    const closed = await call('PATCH', `/discussions/${topic.id}`, { headers, body: { title: 'T', replies_open: false } });
    // The same title again is no edit of the text.
    expect(await closed.json()).toMatchObject({ replies_open: false, edited: false, updated_at: topic.updated_at });
    const open = await call('PATCH', `/discussions/${topic.id}`, { headers, body: { title: 'T3', replies_open: true } });
    expect(await open.json()).toMatchObject({ title: 'T3', replies_open: true, edited: true });
  });

  it('handing in a file that is not yours writes nothing', async () => {
    const lc = await liveCourse(2);
    const [one = lc.teacher, two = lc.teacher] = lc.students;
    const mine = await uploadFile(lc, one, 'assignment_submission');
    const theirs = await uploadFile(lc, two, 'assignment_submission');
    const body = { title: 'HW', status: 'published', due_at: clock() + DAY };
    const hw = await (await call('POST', `/courses/${lc.cid}/assignments`, { headers: lc.staffHeaders, body })).json<{ id: string }>();
    const headers = await bearer(one);
    const hand = (file_ids: string[]) => call('PUT', `/assignments/${hw.id}/my-submission`, { headers, body: { file_ids } });
    expect((await hand([mine])).status).toBe(200);
    expect(await errCode(await hand([theirs]))).toBe('hw.errFileInvalid');
    const row = await d1
      .prepare(
        `SELECT s.file_id, s.version, f.status FROM assignment_submissions s JOIN files f ON f.id = s.file_id WHERE s.assignment_id = ?`,
      )
      .bind(hw.id)
      .first();
    expect(row).toEqual({ file_id: mine, version: 1, status: 'committed' });
    const audits = `SELECT COUNT(*) AS n FROM audit_events WHERE action = 'assignment.submit' AND target_id = ?`;
    expect(await d1.prepare(audits).bind(hw.id).first()).toEqual({ n: 1 });
  });

  it('an import sent twice at once with one key imports once; an expired key imports again', async () => {
    const lc = await liveCourse(0);
    const headers = { ...lc.staffHeaders, 'Idempotency-Key': crypto.randomUUID() };
    const send = () =>
      call('POST', `/courses/${lc.cid}/question-imports`, {
        headers,
        body: { csv: 'type,prompt,chapter\ntext,Say something,Chapter 1\n' },
      });
    const count = async (table: 'activities' | 'folders' | 'question_import_keys') =>
      (await d1.prepare(`SELECT COUNT(*) AS n FROM ${table} WHERE course_id = ?`).bind(lc.cid).first<{ n: number }>())?.n;
    const both = await Promise.all([send(), send()]);
    expect(both.map((r) => r.status).sort()).toEqual([200, 201]);
    expect([await count('activities'), await count('folders'), await count('question_import_keys')]).toEqual([1, 1, 1]);
    await d1.prepare('UPDATE question_import_keys SET created_at = 1 WHERE course_id = ?').bind(lc.cid).run();
    expect((await send()).status).toBe(201);
    expect([await count('activities'), await count('folders'), await count('question_import_keys')]).toEqual([2, 1, 1]);
  });
});
