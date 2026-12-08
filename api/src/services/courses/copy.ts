/**
 * Copy activities between courses (T-CRS-07; also the T-ROS-12 path). The caller must be staff of both
 * courses (the route checks the target; this checks the source). Copies are fresh question-bank
 * entries: new ids, run_no 1, no live/settlement state, no responses; `draft` stays `draft`, anything
 * else becomes `ready` (its content already passed readiness when it was made ready or played).
 * Both courses must belong to the same school (403 courses.errCrossSchool); an archived source is fine, the
 * target must be active (route). Tags, "Other", text keys and exam settings (incl. proctoring) travel as is.
 * Pictures and explanation files are copied into the target course as its own files (SDD §22.31, mediaCopy),
 * since files are authorised per course.
 * One D1 batch, a fixed number of statements (json_each id maps), so the copy is all-or-nothing.
 */
import { and, asc, eq, isNull, sql } from 'drizzle-orm';
import type { BatchItem } from 'drizzle-orm/batch';
import { activities, activityItems, createDb, folders, itemOptions } from '../../db';
import { inList, jsonCol, jsonLookup, jsonRows } from '../../lib/sql';
import { copyPeerCriteria } from '../peer/peer';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { loadCourseAccess } from './membership';
import { assertSameSchool, copyMedia } from './mediaCopy';

const MAP_CHUNK = 500;

function chunks<T>(xs: readonly T[], n: number): T[][] {
  const out: T[][] = [];
  for (let i = 0; i < xs.length; i += n) out.push(xs.slice(i, i + n));
  return out;
}

export interface CopyInput {
  source_course_id: string;
  activity_ids: string[];
  folder_id?: string | null | undefined;
}

export async function copyActivities(env: Env, targetCid: string, actorId: string, input: CopyInput, meta: RequestMeta) {
  const src = await loadCourseAccess(env, input.source_course_id, actorId);
  if (src === null || (src.role !== 'owner' && src.role !== 'ta')) throw new AppError('common.errNotFound');
  await assertSameSchool(env, input.source_course_id, targetCid);

  const db = createDb(env.UNICOU_DB);
  if (input.folder_id !== undefined && input.folder_id !== null) {
    const [f] = await db
      .select({ x: sql`1` })
      .from(folders)
      .where(and(eq(folders.id, input.folder_id), eq(folders.courseId, targetCid), isNull(folders.deletedAt)))
      .limit(1);
    if (!f) throw new AppError('common.errValidation', { extra: { fields: { folder_id: 'activities.validation.folderNotFound' } } });
  }

  const inSource = and(
    eq(activities.courseId, input.source_course_id),
    isNull(activities.deletedAt),
    inList(activities.id, input.activity_ids),
  );
  const [actsRes, itemsRes, optsRes] = await db.batch([
    db.select({ id: activities.id }).from(activities).where(inSource),
    db
      .select({
        id: activityItems.id,
        activity_id: activityItems.activityId,
        media: activityItems.mediaFileId,
        explanation: activityItems.explanationFileId,
      })
      .from(activityItems)
      .innerJoin(activities, eq(activities.id, activityItems.activityId))
      .where(inSource)
      .orderBy(asc(activityItems.sort), asc(activityItems.id)),
    db
      .select({ id: itemOptions.id, media: itemOptions.mediaFileId })
      .from(itemOptions)
      .innerJoin(activityItems, eq(activityItems.id, itemOptions.itemId))
      .innerJoin(activities, eq(activities.id, activityItems.activityId))
      .where(inSource)
      .orderBy(asc(itemOptions.sort), asc(itemOptions.id)),
  ]);
  const found = new Set(actsRes.map((r) => r.id));
  const missing = input.activity_ids.filter((id) => !found.has(id));
  if (missing.length > 0)
    throw new AppError('common.errValidation', {
      extra: { fields: { activity_ids: 'courses.validation.copyActivityNotFound' }, missing },
    });

  // Old → new ids, in request order so the copies list in the same order as selected.
  const actMap = input.activity_ids.map((o) => ({ o, n: uuidv7() }));
  const newActOf = new Map(actMap.map((m) => [m.o, m.n]));
  const itemMap = itemsRes.map((r) => ({
    o: r.id,
    n: uuidv7(),
    a: newActOf.get(r.activity_id) ?? '',
  }));
  const newItemOf = new Map(itemMap.map((m) => [m.o, m.n]));
  const optMap = optsRes.map((r) => ({ o: r.id, n: uuidv7() }));
  const media = await copyMedia(env, {
    sourceCid: input.source_course_id,
    targetCid,
    actorId,
    field: 'activity_ids',
    fileIds: [...itemsRes.flatMap((r) => [r.media, r.explanation]), ...optsRes.map((r) => r.media)].filter((x): x is string => x !== null),
  });
  const fileJson = JSON.stringify(Object.fromEntries(media.map));

  const t = now();
  // One db.batch, a fixed number of statements, so the copy stays all-or-nothing. The json_each INSERTs are
  // db.insert(t).select(sql`…`) (db.run(sql) is not batchable on D1), which lists every column in table order:
  // columns the native statement left out get their migration defaults spelled out here.
  const stmts: BatchItem<'sqlite'>[] = [];
  for (const part of chunks(actMap, MAP_CHUNK))
    stmts.push(
      db.insert(activities).select(
        sql`SELECT ${jsonCol('m', 'n')}, ${targetCid}, ${input.folder_id ?? null}, a.kind, a.title,
                   CASE WHEN a.status = 'draft' THEN 'draft' ELSE 'ready' END, a.answer_mode, a.anonymous, a.allow_revise,
                   0, a.show_names, a.duration_sec, NULL, NULL, NULL, NULL, NULL, NULL, NULL, ${t}, NULL, NULL, NULL, NULL,
                   1, a.settings_json, 0, ${actorId}, ${t}, ${t}, NULL, 0, NULL, a.tags_json, NULL, NULL, NULL
              FROM ${jsonRows(JSON.stringify(part), 'm')} JOIN ${activities} a ON a.id = ${jsonCol('m', 'o')}
             ORDER BY m.key`,
      ),
    );
  for (const part of chunks(itemMap, MAP_CHUNK))
    stmts.push(
      db.insert(activityItems).select(
        sql`SELECT ${jsonCol('m', 'n')}, ${jsonCol('m', 'a')}, i.sort, i.type, i.prompt, ${jsonLookup(fileJson, sql`i.media_file_id`)},
                   i.points, i.correct_text, i.require_image, i.max_chars, ${jsonLookup(fileJson, sql`i.explanation_file_id`)}, i.allow_other, i.draw_group
              FROM ${jsonRows(JSON.stringify(part), 'm')} JOIN ${activityItems} i ON i.id = ${jsonCol('m', 'o')}`,
      ),
    );
  const itemJson = JSON.stringify(Object.fromEntries(newItemOf));
  for (const part of chunks(optMap, MAP_CHUNK))
    stmts.push(
      db.insert(itemOptions).select(
        sql`SELECT ${jsonCol('m', 'n')}, ${jsonLookup(itemJson, sql`o.item_id`)}, o.sort, o.label, ${jsonLookup(fileJson, sql`o.media_file_id`)}, o.is_correct
              FROM ${jsonRows(JSON.stringify(part), 'm')} JOIN ${itemOptions} o ON o.id = ${jsonCol('m', 'o')}`,
      ),
    );
  stmts.push(...(await copyPeerCriteria(db, actMap))); // M5-B07: peer criteria travel with the activity
  const commit = media.commit(db);
  if (commit !== null) stmts.push(commit);
  stmts.push(
    auditInsert(db, {
      actorId,
      courseId: targetCid,
      action: 'activity.copy',
      targetType: 'course',
      targetId: input.source_course_id,
      details: { count: actMap.length, activity_ids: actMap.map((m) => m.n), files: media.map.size },
      ...meta,
    }),
  );
  await db.batch(stmts as [BatchItem<'sqlite'>, ...BatchItem<'sqlite'>[]]); // never empty: the audit insert is always there

  const results = await db
    .select({
      id: activities.id,
      kind: activities.kind,
      title: activities.title,
      status: activities.status,
      folder_id: activities.folderId,
      anonymous: activities.anonymous,
      created_at: activities.createdAt,
    })
    .from(activities)
    .where(
      inList(
        activities.id,
        actMap.map((m) => m.n),
      ),
    )
    .orderBy(asc(activities.id));
  const sourceOf = new Map(actMap.map((m) => [m.n, m.o]));
  return {
    results: results.map((r) => ({
      id: r.id,
      source_id: sourceOf.get(r.id) ?? null,
      kind: r.kind,
      title: r.title,
      status: r.status,
      folder_id: r.folder_id,
      anonymous: r.anonymous,
      created_at: r.created_at,
    })),
  };
}
