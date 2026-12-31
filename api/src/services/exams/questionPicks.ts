/**
 * T-EXAM-08 (SDD §22.31): build an exam from questions of other courses. The editor asks for the eligible
 * source courses (staff there, same school, archived allowed), browses them with the ordinary bank endpoints,
 * and picks items; POST /courses/{cid}/question-picks returns those items as editor input — a snapshot: new
 * ids are made when the exam is saved, and the pictures are copied into the target course now (mediaCopy), so
 * later edits or deletion of the source never touch the exam. Nothing is added to an exam here: the editor
 * appends the items (points adjustable) and saves as usual (`PUT /activities/{aid}` / create).
 */
import { specFields } from '../../durable-objects/live/policies/questionTypes';
import { itemType } from '../../db/itemType';
import { and, asc, eq, inArray, isNull, ne, sql } from 'drizzle-orm';
import { activities, activityItems, courseMembers, courses, createDb, itemOptions, users, runBatch, type Database } from '../../db';
import { read } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { inList } from '../../lib/sql';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { loadCourseAccess } from '../courses/membership';
import { oneWrite } from '../courses/oneWrite';
import { assertSameSchool, copyMedia } from '../courses/mediaCopy';

/** GET /courses/{cid}/question-sources: the actor's other staff courses of the same school (archived included). Rides the sign-in check. */
export function questionSourcesRead(db: Database, targetCid: string, actorId: string) {
  const school = sql<string | null>`COALESCE(${courses.schoolId}, ${users.schoolId})`;
  const target = db
    .select({ school })
    .from(courses)
    .leftJoin(users, eq(users.id, courses.ownerId))
    .where(eq(courses.id, targetCid))
    .limit(1);
  const staffOf = db
    .select({ id: courses.id, title: courses.title, semester: courses.semester, archived_at: courses.archivedAt, school })
    .from(courseMembers)
    .innerJoin(courses, eq(courses.id, courseMembers.courseId))
    .leftJoin(users, eq(users.id, courses.ownerId))
    .where(
      and(
        eq(courseMembers.userId, actorId),
        eq(courseMembers.status, 'active'),
        inArray(courseMembers.courseRole, ['owner', 'ta']),
        isNull(courses.deletedAt),
        ne(courses.id, targetCid),
      ),
    )
    .orderBy(sql`${courses.archivedAt} IS NOT NULL`, asc(courses.title), asc(courses.id));
  return read([target, staffOf], ([[own], rows]) => {
    const mine = own?.school ?? null;
    return {
      results: rows
        .filter((r) => r.school === mine)
        .map((r) => ({ id: r.id, title: r.title, semester: r.semester, archived: r.archived_at !== null })),
    };
  });
}

/** POST /courses/{cid}/question-picks. */
export async function pickQuestions(
  env: Env,
  targetCid: string,
  actorId: string,
  input: { source_course_id: string; item_ids: string[] },
  meta: RequestMeta,
) {
  if (input.source_course_id === targetCid)
    throw new AppError('common.errValidation', { extra: { fields: { source_course_id: 'courses.validation.pickSameCourse' } } });
  const src = await loadCourseAccess(env, input.source_course_id, actorId);
  if (src === null || (src.role !== 'owner' && src.role !== 'ta')) throw new AppError('common.errNotFound');
  await assertSameSchool(env, input.source_course_id, targetCid);

  const db = createDb(env.UNICOU_DB);
  const inSource = and(
    eq(activities.courseId, input.source_course_id),
    isNull(activities.deletedAt),
    inList(activityItems.id, input.item_ids),
  );
  const [items, options] = await runBatch(db, [
    db
      .select({
        id: activityItems.id,
        // Distinct names: two `id` / `title` columns would collapse into one in D1's raw rows.
        activity_id: sql<string>`${activities.id}`.as('activity_id'),
        activity_title: sql<string>`${activities.title}`.as('activity_title'),
        kind: activities.kind,
        type: itemType,
        spec_json: activityItems.specJson,
        prompt: activityItems.prompt,
        max_chars: activityItems.maxChars,
        require_image: activityItems.requireImage,
        allow_other: activityItems.allowOther,
        media_file_id: activityItems.mediaFileId,
        points: activityItems.points,
        explanation_file_id: activityItems.explanationFileId,
        correct_text: activityItems.correctText,
        teacher_note: activityItems.teacherNote,
      })
      .from(activityItems)
      .innerJoin(activities, eq(activities.id, activityItems.activityId))
      .where(inSource),
    db
      .select({
        item_id: itemOptions.itemId,
        label: itemOptions.label,
        is_correct: itemOptions.isCorrect,
        media_file_id: itemOptions.mediaFileId,
        misconception: itemOptions.misconception,
      })
      .from(itemOptions)
      .innerJoin(activityItems, eq(activityItems.id, itemOptions.itemId))
      .innerJoin(activities, eq(activities.id, activityItems.activityId))
      .where(inSource)
      .orderBy(asc(itemOptions.sort), asc(itemOptions.id)),
  ]);
  const byId = new Map(items.map((i) => [i.id, i]));
  const missing = input.item_ids.filter((id) => !byId.has(id));
  if (missing.length > 0)
    throw new AppError('common.errValidation', { extra: { fields: { item_ids: 'courses.validation.pickItemNotFound' }, missing } });

  // P1-31: this fills exam papers, which cannot hold an ordering question.
  if (items.some((i) => i.type === 'ordering'))
    throw new AppError('common.errValidation', { extra: { fields: { item_ids: 'exam.validation.orderingNotInExam' } } });

  const media = await copyMedia(env, {
    sourceCid: input.source_course_id,
    targetCid,
    actorId,
    field: 'item_ids',
    fileIds: [...items.flatMap((i) => [i.media_file_id, i.explanation_file_id]), ...options.map((o) => o.media_file_id)].filter(
      (x): x is string => x !== null,
    ),
  });
  const file = (id: string | null) => (id === null ? null : (media.map.get(id) ?? null));
  const commit = media.commit(db);
  const audit = auditInsert(db, {
    actorId,
    courseId: targetCid,
    action: 'exam.questions_pick',
    targetType: 'course',
    targetId: input.source_course_id,
    details: { count: input.item_ids.length, files: media.map.size },
    ...meta,
  });
  await oneWrite(db, commit === null ? [audit] : [commit, audit]);

  return {
    items: input.item_ids.map((id) => {
      const i = byId.get(id);
      if (i === undefined) throw new AppError('common.errNotFound');
      const keyed = i.type === 'text' && !i.require_image;
      return {
        type: i.type,
        prompt: i.prompt,
        max_chars: i.max_chars,
        require_image: i.require_image,
        allow_other: i.allow_other,
        media_file_id: file(i.media_file_id),
        // Points only from a scored exam; the editor asks for them otherwise.
        points: i.kind === 'exam' ? i.points : null,
        explanation_file_id: file(i.explanation_file_id),
        correct_text: keyed ? i.correct_text : null,
        ...(i.teacher_note !== null ? { teacher_note: i.teacher_note } : {}),
        ...specFields(i.type, i.spec_json),
        options: options
          .filter((o) => o.item_id === id)
          .map((o) => ({
            label: o.label,
            is_correct: o.is_correct,
            media_file_id: file(o.media_file_id),
            misconception: o.misconception,
          })),
        source: { course_id: input.source_course_id, activity_id: i.activity_id, activity_title: i.activity_title, item_id: i.id },
      };
    }),
    files_copied: media.map.size,
  };
}
