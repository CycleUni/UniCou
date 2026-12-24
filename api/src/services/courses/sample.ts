/**
 * Sample course (SDD §22.44): one tap gives a teacher a course to look around in — a closed sample roll call, a few
 * questions and an exam that was never opened. No students, no answers, no made-up people. Its join code is off, so it
 * stays empty unless the teacher turns it on. One per teacher; deleting it with one tap is only possible while nobody
 * else is in it (otherwise it is an ordinary course and goes through the ordinary delete, with a recent sign-in).
 */
import { and, count, eq, isNull, ne } from 'drizzle-orm';
import { courseMembers, courses, createDb, type Database } from '../../db';
import { read } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { now } from '../../lib/time';
import { createActivityBody } from '../../schemas/activities';
import { createAttendanceBody } from '../../schemas/attendance';
import type { RequestMeta } from '../admin/audit';
import { createActivity } from '../activities/activities';
import { effectiveAttendanceDefaults } from '../accounts/prefs';
import { createAttendance } from '../attendance/attendance';
import { createCourse, loadCourseView, toCourseJson, userCoursesNs } from './courses';
import { deleteCourse } from './lifecycle';
import { oneWrite } from './oneWrite';

const CONTENT = {
  'zh-TW': {
    title: '範例課程',
    description: '這是系統建立的範例，裡面沒有任何學生。看完後可以在課程頁一鍵刪除。',
    attendance: '範例點名',
    question: {
      title: '範例：單選題',
      prompt: '上課中想確認大家有沒有跟上，最適合用哪個功能？',
      options: ['出一題即時提問', '等期中考再說', '下課後寄信'],
    },
    text: { title: '範例：問答題', prompt: '今天的內容，哪一個部分你最想再聽一次？' },
    exam: {
      title: '範例：小考',
      q1: { prompt: '1 + 1 = ?', options: ['1', '2', '3'] },
      q2: { prompt: '下列哪些是偶數？（可複選）', options: ['2', '3', '4'] },
    },
  },
  en: {
    title: 'Sample course',
    description: 'Made for you to look around in. Nobody is enrolled. Delete it from the course page when you are done.',
    attendance: 'Sample roll call',
    question: {
      title: 'Sample: single choice',
      prompt: 'You want to check that the class is following. Which fits best?',
      options: ['Ask a live question', 'Wait for the midterm', 'Send an e-mail after class'],
    },
    text: { title: 'Sample: open question', prompt: 'Which part of today would you like to hear again?' },
    exam: {
      title: 'Sample: quiz',
      q1: { prompt: '1 + 1 = ?', options: ['1', '2', '3'] },
      q2: { prompt: 'Which of these are even? (choose all)', options: ['2', '3', '4'] },
    },
  },
};

const choices = (labels: readonly string[], correct: readonly number[]) =>
  labels.map((label, i) => ({ label, is_correct: correct.includes(i) }));

/** The id of the teacher's sample course, if they have one. Rides the sign-in check. */
export function sampleRead(db: Database, ownerId: string) {
  const row = db
    .select({ id: courses.id })
    .from(courses)
    .where(and(eq(courses.ownerId, ownerId), eq(courses.isSample, true), isNull(courses.deletedAt)))
    .limit(1);
  return read([row], ([[had]]) => had?.id ?? null);
}

async function ownerJson(env: Env, cid: string) {
  const view = await loadCourseView(env, cid);
  if (view === null) throw new AppError('common.errNotFound');
  return toCourseJson(view.row, 'owner', view);
}

/** The teacher's sample course, made if there is none (`created` false: the one they already have). */
export async function createSampleCourse(env: Env, ownerId: string, had: string | null, locale: string | null, meta: RequestMeta) {
  if (had !== null) return { created: false, course: await ownerJson(env, had) };

  const db = createDb(env.UNICOU_DB);
  const text = CONTENT[locale === 'en' ? 'en' : 'zh-TW'];
  const { id } = await createCourse(env, ownerId, { title: text.title, description: text.description }, meta);
  // The course list of the teacher was made without the sample mark: its version goes up with it.
  await oneWrite(db, [db.update(courses).set({ isSample: true, joinCodeEnabled: false, updatedAt: now() }).where(eq(courses.id, id))], {
    bump: [userCoursesNs(ownerId)],
  });

  // A manual sheet is closed from the start: it never opens, and with no students it holds no record.
  const sheet = createAttendanceBody.parse({ mode: 'manual', title: text.attendance, show_on_home: false });
  await createAttendance(
    env,
    id,
    ownerId,
    { ...sheet, ...effectiveAttendanceDefaults(null), code_required: false, show_on_home: false },
    meta,
  );
  const activities = [
    {
      kind: 'question',
      title: text.question.title,
      items: [{ type: 'single', prompt: text.question.prompt, options: choices(text.question.options, [0]) }],
    },
    { kind: 'question', title: text.text.title, items: [{ type: 'text', prompt: text.text.prompt }] },
    {
      kind: 'exam',
      title: text.exam.title,
      items: [
        { type: 'single', prompt: text.exam.q1.prompt, points: 50, options: choices(text.exam.q1.options, [1]) },
        { type: 'multi', prompt: text.exam.q2.prompt, points: 50, options: choices(text.exam.q2.options, [0, 2]) },
      ],
    },
  ];
  for (const a of activities) await createActivity(env, id, ownerId, createActivityBody.parse(a), meta);

  return { created: true, course: await ownerJson(env, id) };
}

/** One-tap removal of a sample course nobody else has joined. The route has checked that the caller is its primary teacher. */
export async function deleteSampleCourse(env: Env, cid: string, actorId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [row] = await db.select({ sample: courses.isSample }).from(courses).where(eq(courses.id, cid)).limit(1);
  if (row?.sample !== true) throw new AppError('courses.errNotSample');
  const [others] = await db
    .select({ n: count() })
    .from(courseMembers)
    .where(and(eq(courseMembers.courseId, cid), eq(courseMembers.status, 'active'), ne(courseMembers.userId, actorId)));
  if ((others?.n ?? 0) > 0) throw new AppError('courses.errSampleHasMembers');
  await deleteCourse(env, cid, actorId, meta);
}
