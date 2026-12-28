import { d1 } from '../pg';
/** T-HW-01 / S-HW-01 (SDD §11.3, D-15). */
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { bearer } from '../helpers/fixtures';
import { advance, clock, liveCourse, type LiveCourse, uploadFile } from '../helpers/live';

type Hw = { id: string; status: string; rev: number; attachments: { file_id: string }[]; my_submission?: { version: number } | null };

const published = async (lc: LiveCourse) =>
  (
    await (
      await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'HW', status: 'published' }, headers: lc.staffHeaders })
    ).json<Hw>()
  ).id;

describe('assignments', () => {
  it('staff create with a brief attachment; students see only published ones with their own status', async () => {
    const lc = await liveCourse(1);
    const brief = await uploadFile(lc, lc.teacher, 'assignment_brief', new Uint8Array([1, 2, 3]), 'application/octet-stream', 'brief.docx');
    const pub = await (
      await call('POST', `/courses/${lc.cid}/assignments`, {
        body: { title: 'HW1', body: 'Do it', status: 'published', due_at: clock() + 86_400_000, attachment_ids: [brief] },
        headers: lc.staffHeaders,
      })
    ).json<Hw>();
    expect(pub).toMatchObject({ status: 'published', attachments: [{ file_id: brief }] });
    await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'Draft' }, headers: lc.staffHeaders });
    const sh = await bearer(lc.students[0] ?? lc.teacher);
    const list = await (await call('GET', `/courses/${lc.cid}/assignments`, { headers: sh })).json<{ results: Hw[] }>();
    expect(list.results.map((r) => r.id)).toEqual([pub.id]);
    expect(list.results[0]?.my_submission).toBeNull();
    // attachments must be this course's committed brief files
    const other = await liveCourse(0);
    const foreign = await uploadFile(other, other.teacher, 'assignment_brief', new Uint8Array([1]), 'application/pdf', 'x.pdf');
    expect(
      await errCode(
        await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'x', attachment_ids: [foreign] }, headers: lc.staffHeaders }),
      ),
    ).toBe('hw.errFileInvalid');
  });

  it('submit, resubmit (version + 1, old file orphaned), same file is a no-op; staff see the list', async () => {
    const lc = await liveCourse(2);
    const [a] = lc.students;
    const hw = await (
      await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'HW', status: 'published' }, headers: lc.staffHeaders })
    ).json<Hw>();
    const sh = await bearer(a ?? lc.teacher);
    const f1 = await uploadFile(lc, a ?? lc.teacher, 'assignment_submission');
    expect(await (await call('PUT', `/assignments/${hw.id}/my-submission`, { body: { file_ids: [f1] }, headers: sh })).json()).toEqual({
      file_id: f1,
      file_ids: [f1],
      links: [],
      version: 1,
      replaced: false,
    });
    expect(
      await (await call('PUT', `/assignments/${hw.id}/my-submission`, { body: { file_ids: [f1] }, headers: sh })).json(),
    ).toMatchObject({
      version: 1,
      replaced: false,
    });
    const f2 = await uploadFile(lc, a ?? lc.teacher, 'assignment_submission');
    expect(await (await call('PUT', `/assignments/${hw.id}/my-submission`, { body: { file_ids: [f2] }, headers: sh })).json()).toEqual({
      file_id: f2,
      file_ids: [f2],
      links: [],
      version: 2,
      replaced: true,
    });
    expect((await d1.prepare(`SELECT status FROM files WHERE id = ?`).bind(f1).first())?.status).toBe('orphaned');
    const mine = await (
      await call('GET', `/courses/${lc.cid}/assignments`, { headers: sh })
    ).json<{ results: { my_submission: { file_id: string; file_name: string | null; version: number } | null }[] }>();
    const fileName = (await d1.prepare(`SELECT original_name FROM files WHERE id = ?`).bind(f2).first<{ original_name: string | null }>())
      ?.original_name;
    expect(mine.results[0]?.my_submission).toMatchObject({ file_id: f2, file_name: fileName ?? null, version: 2 });

    const subs = await (
      await call('GET', `/assignments/${hw.id}/submissions`, { headers: lc.staffHeaders })
    ).json<{ results: { user_id: string; submitted: boolean; version?: number }[] }>();
    expect(subs.results).toHaveLength(2);
    expect(subs.results.find((r) => r.user_id === a?.id)).toMatchObject({ submitted: true, version: 2 });
    expect(subs.results.filter((r) => !r.submitted)).toHaveLength(1);
  });

  it('links are handed in alone or beside files (SDD §22.101)', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const sh = await bearer(st);
    const hid = await published(lc);
    const put = (body: object) => call('PUT', `/assignments/${hid}/my-submission`, { body, headers: sh });
    const [doc, site] = ['https://docs.example.edu/d/1?usp=sharing', 'https://site.example.edu/'];

    // Links only: handed in, for the student, the staff list and the grade; the file id is an empty text for older apps.
    expect(await (await put({ links: [` ${doc} `, doc] })).json()).toEqual({
      file_id: '',
      file_ids: [],
      links: [doc],
      version: 1,
      replaced: false,
    });
    const own = async () =>
      (await (await call('GET', `/courses/${lc.cid}/assignments`, { headers: sh })).json<{ results: Hw[] }>()).results[0]?.my_submission;
    expect(await own()).toMatchObject({ file_id: '', file_name: null, files: [], links: [doc], version: 1 });
    const subs = async () =>
      (await (await call('GET', `/assignments/${hid}/submissions`, { headers: lc.staffHeaders })).json<{ results: object[] }>()).results[0];
    expect(await subs()).toMatchObject({ submitted: true, file_id: '', files: [], links: [doc], version: 1 });
    const grade = { score: null, feedback: 'ok' };
    expect((await call('PUT', `/assignments/${hid}/submissions/${st.id}/grade`, { body: grade, headers: lc.staffHeaders })).status).toBe(
      200,
    );

    // The same again changes nothing; another link, or a file beside it, is a new version.
    expect(await (await put({ links: [doc] })).json()).toMatchObject({ version: 1, replaced: false });
    expect(await (await put({ links: [site] })).json()).toMatchObject({ version: 2, links: [site] });
    const f = await uploadFile(lc, st, 'assignment_submission');
    expect(await (await put({ file_ids: [f], links: [site] })).json()).toMatchObject({ version: 3, file_id: f, links: [site] });
    // Back to a link: the file is dropped. Files without links are the whole submission.
    expect(await (await put({ file_ids: [], links: [doc] })).json()).toMatchObject({ version: 4, file_ids: [] });
    expect((await d1.prepare(`SELECT status FROM files WHERE id = ?`).bind(f).first())?.status).toBe('orphaned');
    const f2 = await uploadFile(lc, st, 'assignment_submission');
    expect(await (await put({ file_ids: [f2] })).json()).toMatchObject({ version: 5, file_ids: [f2], links: [] });
  });

  it('only https links without a sign-in in them, and one to ten things together', async () => {
    const lc = await liveCourse(1);
    const sh = await bearer(lc.students[0] ?? lc.teacher);
    const hid = await published(lc);
    const refused = async (body: object) => {
      const res = await call('PUT', `/assignments/${hid}/my-submission`, { body, headers: sh });
      expect(res.status).toBe(400);
      return JSON.stringify(await res.json());
    };
    for (const bad of [
      'http://example.edu/',
      'javascript:alert(1)',
      'example.edu/a',
      'https://bank.example@evil.example/',
      `https://example.edu/${'a'.repeat(2000)}`,
      `https://example.edu/${'作'.repeat(500)}`,
    ])
      expect(await refused({ links: [bad] }), bad).toContain('hw.validation.link');
    expect(await refused({})).toContain('hw.validation.submissionCount');
    expect(await refused({ file_ids: [], links: [] })).toContain('hw.validation.submissionCount');
    const many = Array.from({ length: 10 }, (_, i) => `https://example.edu/${String(i)}`);
    expect(await refused({ file_ids: [crypto.randomUUID()], links: many })).toContain('hw.validation.submissionCount');
  });

  it('a file handed in for one assignment is refused for another; the same assignment still takes it again', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const sh = await bearer(st);
    const [a, b] = [await published(lc), await published(lc)];
    const put = (hid: string, ids: string[]) => call('PUT', `/assignments/${hid}/my-submission`, { body: { file_ids: ids }, headers: sh });
    const [f1, f2, f3] = [
      await uploadFile(lc, st, 'assignment_submission'),
      await uploadFile(lc, st, 'assignment_submission'),
      await uploadFile(lc, st, 'assignment_submission'),
    ];
    expect((await put(a, [f1, f2])).status).toBe(200);
    // The first file and the others alike.
    expect(await errCode(await put(b, [f1]))).toBe('hw.errFileInvalid');
    expect(await errCode(await put(b, [f3, f2]))).toBe('hw.errFileInvalid');
    expect((await put(a, [f1, f2])).status).toBe(200);
    expect((await put(a, [f2, f3])).status).toBe(200);
  });

  it('a file two assignments already share stays with the one that keeps it, and can be sent again there', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const sh = await bearer(st);
    const put = (hid: string, ids: string[]) => call('PUT', `/assignments/${hid}/my-submission`, { body: { file_ids: ids }, headers: sh });
    const status = async (id: string) =>
      (await d1.prepare('SELECT status FROM files WHERE id = ?').bind(id).first<{ status: string }>())?.status;
    const [a, b] = [await published(lc), await published(lc)];
    const upload = () => uploadFile(lc, st, 'assignment_submission');
    const [first, second, own, next] = [await upload(), await upload(), await upload(), await upload()];
    expect((await put(a, [first, second, own])).status).toBe(200);
    await d1
      .prepare(
        `INSERT INTO assignment_submissions (assignment_id, user_id, file_id, file_ids_json, submitted_at, version) VALUES (?, ?, ?, ?, 1, 1)`,
      )
      .bind(b, st.id, first, JSON.stringify([first, second]))
      .run();
    expect(await (await put(b, [first, second])).json()).toMatchObject({ version: 1, replaced: false });
    expect((await put(b, [second, first])).status).toBe(200);
    expect((await put(a, [next])).status).toBe(200);
    expect(await Promise.all([first, second, own, next].map(status))).toEqual(['committed', 'committed', 'orphaned', 'committed']);
    // Nobody else holds them any more.
    expect((await put(b, [await upload()])).status).toBe(200);
    expect(await Promise.all([first, second].map(status))).toEqual(['orphaned', 'orphaned']);
  });

  it('late uploads are refused once due_at passes (D-15); extending the due date reopens it', async () => {
    const lc = await liveCourse(1);
    const st = lc.students[0] ?? lc.teacher;
    const hw = await (
      await call('POST', `/courses/${lc.cid}/assignments`, {
        body: { title: 'HW', status: 'published', due_at: clock() + 60_000 },
        headers: lc.staffHeaders,
      })
    ).json<Hw>();
    const f = await uploadFile(lc, st, 'assignment_submission');
    advance(60_001);
    const sh = await bearer(st);
    expect(await errCode(await call('PUT', `/assignments/${hw.id}/my-submission`, { body: { file_ids: [f] }, headers: sh }))).toBe(
      'hw.errPastDue',
    );
    const list = await (await call('GET', `/courses/${lc.cid}/assignments`, { headers: sh })).json<{ results: Hw[] }>();
    expect(list.results[0]?.status).toBe('closed');
    const staff = await bearer(lc.teacher);
    await call('PATCH', `/assignments/${hw.id}`, { body: { rev: 0, due_at: clock() + 3_600_000 }, headers: staff });
    expect((await call('PUT', `/assignments/${hw.id}/my-submission`, { body: { file_ids: [f] }, headers: sh })).status).toBe(200);
  });

  it('refuses drafts, other people’s files, wrong purposes; staff cannot submit; rev conflicts', async () => {
    const lc = await liveCourse(2);
    const [a, b] = lc.students;
    const draft = await (
      await call('POST', `/courses/${lc.cid}/assignments`, { body: { title: 'D' }, headers: lc.staffHeaders })
    ).json<Hw>();
    const fb = await uploadFile(lc, b ?? lc.teacher, 'assignment_submission');
    const sa = await bearer(a ?? lc.teacher);
    expect(await errCode(await call('PUT', `/assignments/${draft.id}/my-submission`, { body: { file_ids: [fb] }, headers: sa }))).toBe(
      'hw.errNotPublished',
    );
    const pub = await (
      await call('PATCH', `/assignments/${draft.id}`, { body: { rev: 0, status: 'published' }, headers: lc.staffHeaders })
    ).json<Hw>();
    expect(pub.status).toBe('published');
    expect(await errCode(await call('PUT', `/assignments/${draft.id}/my-submission`, { body: { file_ids: [fb] }, headers: sa }))).toBe(
      'hw.errFileInvalid',
    );
    const img = await uploadFile(
      lc,
      a ?? lc.teacher,
      'answer_image',
      new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0]),
      'image/png',
      'a.png',
    );
    expect(await errCode(await call('PUT', `/assignments/${draft.id}/my-submission`, { body: { file_ids: [img] }, headers: sa }))).toBe(
      'hw.errFileInvalid',
    );
    expect(
      (await call('PUT', `/assignments/${draft.id}/my-submission`, { body: { file_ids: [fb] }, headers: lc.staffHeaders })).status,
    ).toBe(403);
    expect(await errCode(await call('PATCH', `/assignments/${draft.id}`, { body: { rev: 0, title: 'x' }, headers: lc.staffHeaders }))).toBe(
      'common.errConflict',
    );
    expect((await call('DELETE', `/assignments/${draft.id}`, { headers: lc.staffHeaders })).status).toBe(204);
    expect((await call('GET', `/assignments/${draft.id}/submissions`, { headers: lc.staffHeaders })).status).toBe(404);
  });
});
