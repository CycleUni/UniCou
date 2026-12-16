/**
 * T-EXAM-08 (SDD §22.31): build an exam from other courses' questions — eligible sources (staff, same school,
 * archived allowed), snapshot picks with pictures copied into the target course, and the same rules for
 * copy-activities (T-CRS-07): same school, pictures copied, larger cap.
 */
import { env } from 'cloudflare:workers';
import { describe, expect, it } from 'vitest';
import { call, errCode } from '../helpers/app';
import { addMember, bearer, createCourse, createSchool, createUser, type TestUser } from '../helpers/fixtures';
import { uploadFile } from '../helpers/live';

const PNG = new Uint8Array([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0, 0, 0, 0x0d, 0x49, 0x48, 0x44, 0x52, 1, 2, 3, 4]);
const PDF = new Uint8Array([0x25, 0x50, 0x44, 0x46, 0x2d, 0x31, 0x2e, 0x37, 1, 2, 3, 4]);
const png = (cid: string, user: { id: string }, purpose: string) => uploadFile({ cid }, user, purpose, PNG, 'image/png', 'a.png');

interface Picked {
  type: string;
  prompt: string;
  points: number | null;
  correct_text: string | null;
  media_file_id: string | null;
  explanation_file_id: string | null;
  options: { label: string; is_correct: boolean; media_file_id: string | null }[];
  source: { activity_id: string; item_id: string };
}

async function world() {
  const school = await createSchool();
  const teacher = await createUser({ role: 'teacher', schoolId: school });
  const src = await createCourse(teacher, { title: 'Source' });
  const dst = await createCourse(teacher, { title: 'Target' });
  const headers = await bearer(teacher);
  return { school, teacher, src, dst, headers };
}

async function sourceExam(cid: string, teacher: TestUser, headers: Record<string, string>) {
  const itemImg = await png(cid, teacher, 'item_media');
  const optImg = await png(cid, teacher, 'option_media');
  const expl = await uploadFile({ cid }, teacher, 'explanation', PDF, 'application/pdf', 'e.pdf');
  const res = await call('POST', `/courses/${cid}/activities`, {
    headers,
    body: {
      kind: 'exam',
      title: 'Old exam',
      tags: ['ch1'],
      exam: { monitor: true, shuffle_items: true },
      items: [
        {
          type: 'single',
          prompt: 'Pick',
          points: 2,
          media_file_id: itemImg,
          explanation_file_id: expl,
          options: [{ label: 'A', is_correct: true, media_file_id: optImg }, { label: 'B' }],
        },
        { type: 'text', prompt: 'Capital?', points: 3, correct_text: 'Taipei' },
      ],
    },
  });
  expect(res.status).toBe(201);
  return { exam: await res.json<{ id: string; items: { id: string }[] }>(), itemImg, optImg, expl };
}

const fileRow = (id: string | null) =>
  env.UNICOU_DB.prepare(`SELECT course_id, purpose, status, owner_id, r2_key FROM files WHERE id = ?`)
    .bind(id)
    .first<{ course_id: string; purpose: string; status: string; owner_id: string; r2_key: string }>();

describe('question sources (T-EXAM-08)', () => {
  it("lists the actor's other staff courses of the same school, archived ones included", async () => {
    const { school, teacher, src, dst, headers } = await world();
    const archived = await createCourse(teacher, { title: 'Archived' });
    await env.UNICOU_DB.prepare(`UPDATE courses SET archived_at = 1 WHERE id = ?`).bind(archived).run();
    // A course of another school (school-managed) and one where the teacher is only a student.
    const otherSchool = await createSchool();
    const foreign = await createCourse(teacher, { title: 'Foreign' });
    await env.UNICOU_DB.prepare(`UPDATE courses SET school_id = ? WHERE id = ?`).bind(otherSchool, foreign).run();
    const colleague = await createUser({ role: 'teacher', schoolId: school });
    const asStudent = await createCourse(colleague, { title: 'As student' });
    await addMember(asStudent, teacher, 'student');
    const res = await call('GET', `/courses/${dst}/question-sources`, { headers });
    expect(res.status).toBe(200);
    const { results } = await res.json<{ results: { id: string; archived: boolean }[] }>();
    expect(results.map((r) => r.id).sort()).toEqual([src, archived].sort());
    expect(results.find((r) => r.id === archived)?.archived).toBe(true);
  });
});

describe('question picks (T-EXAM-08)', () => {
  it('snapshots the picked items in order, copies pictures into the target course, survives source deletion', async () => {
    const { teacher, src, dst, headers } = await world();
    const { exam, itemImg, optImg, expl } = await sourceExam(src, teacher, headers);
    const res = await call('POST', `/courses/${dst}/question-picks`, {
      headers,
      body: { source_course_id: src, item_ids: [exam.items[1]?.id, exam.items[0]?.id] },
    });
    if (res.status !== 200) throw new Error(await res.text());
    const body = await res.json<{ items: Picked[]; files_copied: number }>();
    expect(body.files_copied).toBe(3);
    const [text, single] = body.items;
    expect(text).toMatchObject({
      type: 'text',
      prompt: 'Capital?',
      points: 3,
      correct_text: 'Taipei',
      source: { item_id: exam.items[1]?.id },
    });
    expect(single).toMatchObject({
      type: 'single',
      points: 2,
      options: [
        { label: 'A', is_correct: true },
        { label: 'B', is_correct: false },
      ],
    });
    // New files of the target course (committed, owned by the actor), not the source's.
    for (const [copy, orig, purpose] of [
      [single?.media_file_id, itemImg, 'item_media'],
      [single?.options[0]?.media_file_id, optImg, 'option_media'],
      [single?.explanation_file_id, expl, 'explanation'],
    ] as const) {
      expect(copy).not.toBe(orig);
      expect(await fileRow(copy ?? null)).toMatchObject({ course_id: dst, purpose, status: 'committed', owner_id: teacher.id });
      expect(await env.UNICOU_R2_FILES.head((await fileRow(copy ?? null))?.r2_key ?? '')).not.toBeNull();
    }

    // Saved into an exam of the target course: the editor's ordinary create passes the media check.
    const created = await call('POST', `/courses/${dst}/activities`, {
      headers,
      body: { kind: 'exam', title: 'Picked', items: body.items.map(({ source: _s, ...i }) => ({ ...i, points: 5 })) },
    });
    expect(created.status).toBe(201);
    const made = await created.json<{ id: string; items: { media_file_id: string | null; correct_text: string | null }[] }>();
    // Deleting the source exam leaves the new one (and its pictures) untouched.
    expect((await call('DELETE', `/activities/${exam.id}`, { headers })).status).toBe(204);
    const again = await (await call('GET', `/activities/${made.id}`, { headers })).json<typeof made>();
    expect(again.items[1]?.media_file_id).toBe(single?.media_file_id);
    expect(again.items[0]?.correct_text).toBe('Taipei');
    // A student of the target course can open the copied picture.
    const student = await createUser();
    await addMember(dst, student, 'student');
    expect((await call('POST', `/uploads/${single?.media_file_id}/download-url`, { headers: await bearer(student) })).status).toBe(200);
    // … but not the source's original.
    expect((await call('POST', `/uploads/${itemImg}/download-url`, { headers: await bearer(student) })).status).not.toBe(200);
    // Picking a deleted question is refused.
    const gone = await call('POST', `/courses/${dst}/question-picks`, {
      headers,
      body: { source_course_id: src, item_ids: [exam.items[0]?.id] },
    });
    expect(await gone.json()).toMatchObject({ error: { fields: { item_ids: 'courses.validation.pickItemNotFound' } } });
  });

  it('permissions: staff of the source, same school, archived source ok, archived target refused', async () => {
    const { school, teacher, src, dst, headers } = await world();
    const { exam } = await sourceExam(src, teacher, headers);
    const pick = (h: Record<string, string>, target = dst, source = src) =>
      call('POST', `/courses/${target}/question-picks`, { headers: h, body: { source_course_id: source, item_ids: [exam.items[1]?.id] } });

    // A TA of the target only: the source looks nonexistent.
    const ta = await createUser({ role: 'ta', schoolId: school });
    await addMember(dst, ta, 'ta');
    expect((await pick(await bearer(ta))).status).toBe(404);
    // A TA of both may pick (existing staff rule).
    await addMember(src, ta, 'ta');
    expect((await pick(await bearer(ta))).status).toBe(200);
    // Students cannot.
    const student = await createUser();
    await addMember(dst, student, 'student');
    expect(await errCode(await pick(await bearer(student)))).toBe('common.errForbidden');
    // Same course.
    expect(await (await pick(headers, src)).json()).toMatchObject({
      error: { fields: { source_course_id: 'courses.validation.pickSameCourse' } },
    });

    // Another school: the teacher's own course, but school-managed by another school.
    const other = await createSchool();
    const foreign = await createCourse(teacher);
    await env.UNICOU_DB.prepare(`UPDATE courses SET school_id = ? WHERE id = ?`).bind(other, foreign).run();
    expect(await errCode(await pick(headers, foreign))).toBe('courses.errCrossSchool');
    expect(
      await errCode(
        await call('POST', `/courses/${foreign}/copy-activities`, { headers, body: { source_course_id: src, activity_ids: [exam.id] } }),
      ),
    ).toBe('courses.errCrossSchool');

    // An archived source is fine; an archived target is read-only.
    await env.UNICOU_DB.prepare(`UPDATE courses SET archived_at = 1 WHERE id = ?`).bind(src).run();
    expect((await pick(headers)).status).toBe(200);
    expect(
      (await call('POST', `/courses/${dst}/copy-activities`, { headers, body: { source_course_id: src, activity_ids: [exam.id] } })).status,
    ).toBe(201);
    await env.UNICOU_DB.prepare(`UPDATE courses SET archived_at = 1 WHERE id = ?`).bind(dst).run();
    expect(await errCode(await pick(headers))).toBe('courses.errArchived');
  });
});

describe('copy-activities copies pictures (T-CRS-07, SDD §22.31)', () => {
  it('item, option and explanation files become files of the target course; settings, tags and keys travel', async () => {
    const { teacher, src, dst, headers } = await world();
    const { exam, itemImg } = await sourceExam(src, teacher, headers);
    const res = await call('POST', `/courses/${dst}/copy-activities`, {
      headers,
      body: { source_course_id: src, activity_ids: [exam.id] },
    });
    expect(res.status).toBe(201);
    const id = (await res.json<{ results: { id: string }[] }>()).results[0]?.id;
    const copy = await (
      await call('GET', `/activities/${id}`, { headers })
    ).json<{
      tags: string[];
      exam: { monitor: boolean };
      items: {
        media_file_id: string | null;
        explanation_file_id: string | null;
        allow_other: boolean;
        correct_text?: string | null;
        options: { media_file_id: string | null }[];
      }[];
    }>();
    expect(copy.tags).toEqual(['ch1']);
    expect(copy.exam.monitor).toBe(true);
    expect(copy.items[0]?.allow_other).toBe(false); // exams never offer "Other" (SDD §22.27)
    expect(copy.items[1]?.correct_text).toBe('Taipei');
    const m = copy.items[0]?.media_file_id ?? null;
    expect(m).not.toBeNull();
    expect(m).not.toBe(itemImg);
    expect(await fileRow(m)).toMatchObject({ course_id: dst, status: 'committed' });
    expect(await fileRow(copy.items[0]?.explanation_file_id ?? null)).toMatchObject({ course_id: dst, purpose: 'explanation' });
    expect(await fileRow(copy.items[0]?.options[0]?.media_file_id ?? null)).toMatchObject({ course_id: dst, purpose: 'option_media' });
  });
});
