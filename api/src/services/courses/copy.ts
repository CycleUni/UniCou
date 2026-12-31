/**
 * Copy activities between courses (T-CRS-07; also the T-ROS-12 path). The caller must be staff of both
 * courses (the route checks the target; this checks the source). Copies are fresh question-bank
 * entries: new ids, run_no 1, no live/settlement state, no responses; `draft` stays `draft`, anything
 * else becomes `ready` (its content already passed readiness when it was made ready or played).
 * Both courses must belong to the same school (403 courses.errCrossSchool); an archived source is fine, the
 * target must be active (route). Tags, "Other", text keys and exam settings (incl. proctoring) travel as is.
 * Pictures and explanation files are copied into the target course as its own files (SDD §22.31, mediaCopy),
 * since files are authorized per course.
 * One statement (`oneWrite`, JSON id maps), so the copy is all-or-nothing.
 */
import { and, asc, eq, isNull, sql, type SQLWrapper } from 'drizzle-orm';
import { activities, activityItems, courses, createDb, folders, itemOptions, type Database, runBatch } from '../../db';
import { inList, jsonCol, jsonIndex, jsonLookup, jsonRows } from '../../lib/sql';
import { copyPeerCriteria } from '../peer/peer';
import type { Env } from '../../env';
import { assertCap, capCount, capped } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { loadCourseAccess } from './membership';
import { oneWrite } from './oneWrite';
import { assertSameSchool, copyMedia } from './mediaCopy';

const MAP_CHUNK = 500;

function chunks<T>(xs: readonly T[], n: number): T[][] {
  const out: T[][] = [];
  for (let i = 0; i < xs.length; i += n) out.push(xs.slice(i, i + n));
  return out;
}

export interface ActivityCopyMaps {
  targetCid: string;
  actorId: string;
  t: number;
  /** o = source id, n = new id, f = folder of the copy. In list order. */
  activities: readonly { o: string; n: string; f: string | null }[];
  /** a = new activity id. */
  items: readonly { o: string; n: string; a: string }[];
  /** i = new item id. */
  options: readonly { o: string; n: string; i: string }[];
  /** Source file id → copied file id; a reference without an entry becomes NULL. */
  files: ReadonlyMap<string, string>;
}

/**
 * The inserts that copy activities, items and options (also used by the whole-course copy), for the caller's db.batch.
 * json_each INSERTs are db.insert(t).select(sql`…`) (db.execute(sql) is not batchable on D1), which lists every column in table
 * order: columns left out of a copy get their migration defaults spelled out here.
 */
export function activityCopyStatements(db: Database, c: ActivityCopyMaps): SQLWrapper[] {
  const fileJson = JSON.stringify(Object.fromEntries(c.files));
  const stmts: SQLWrapper[] = [];
  for (const part of chunks(c.activities, MAP_CHUNK))
    stmts.push(
      db.insert(activities).select(
        // A quick question keeps its Idempotency-Key in settings_json under a unique index per creator: never copied.
        sql`SELECT ${jsonCol('m', 'n')}, ${c.targetCid}, ${jsonCol('m', 'f')}, a.kind, a.title,
                   CASE WHEN a.status = 'draft' THEN 'draft' ELSE 'ready' END, a.answer_mode, a.anonymous,
                   CASE WHEN a.kind = 'exam' THEN 0 ELSE a.allow_revise END,
                   0, a.show_names, a.duration_sec, NULL, NULL, NULL, NULL, NULL, NULL, NULL, ${c.t}, NULL, NULL, NULL, NULL,
                   1, CASE WHEN a.kind = 'quick' THEN NULL WHEN a.kind = 'exam' THEN (a.settings_json::jsonb - 'latest_end_at' - 'added_sec')::text
                        ELSE a.settings_json END, 0, ${c.actorId}, ${capped('activities', c.t, c.targetCid, { extra: part.length })}, ${c.t}, NULL, 0, NULL,
                   a.tags_json, NULL, NULL, NULL, a.title_kind, a.title_arg
              FROM ${jsonRows(JSON.stringify(part), 'm', ['a', 'f', 'i', 'n', 'o'])} JOIN ${activities} a ON a.id = ${jsonCol('m', 'o')}
             ORDER BY ${jsonIndex('m')}`,
      ),
    );
  for (const part of chunks(c.items, MAP_CHUNK))
    stmts.push(
      db.insert(activityItems).select(
        sql`SELECT ${jsonCol('m', 'n')}, ${jsonCol('m', 'a')}, i.sort, i.type, i.prompt, ${jsonLookup(fileJson, sql`i.media_file_id`)},
                   i.points, i.correct_text, i.require_image, i.max_chars, ${jsonLookup(fileJson, sql`i.explanation_file_id`)}, i.allow_other, i.draw_group, i.ext_type, i.spec_json, NULL, i.ext_kind, i.section, i.teacher_note
              FROM ${jsonRows(JSON.stringify(part), 'm', ['a', 'f', 'i', 'n', 'o'])} JOIN ${activityItems} i ON i.id = ${jsonCol('m', 'o')}`,
      ),
    );
  for (const part of chunks(c.options, MAP_CHUNK))
    stmts.push(
      db.insert(itemOptions).select(
        sql`SELECT ${jsonCol('m', 'n')}, ${jsonCol('m', 'i')}, o.sort, o.label, ${jsonLookup(fileJson, sql`o.media_file_id`)}, o.is_correct, o.misconception
              FROM ${jsonRows(JSON.stringify(part), 'm', ['a', 'f', 'i', 'n', 'o'])} JOIN ${itemOptions} o ON o.id = ${jsonCol('m', 'o')}`,
      ),
    );
  return stmts;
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
  const [actsRes, itemsRes, optsRes, [target]] = await runBatch(db, [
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
      .select({ id: itemOptions.id, item_id: itemOptions.itemId, media: itemOptions.mediaFileId })
      .from(itemOptions)
      .innerJoin(activityItems, eq(activityItems.id, itemOptions.itemId))
      .innerJoin(activities, eq(activities.id, activityItems.activityId))
      .where(inSource)
      .orderBy(asc(itemOptions.sort), asc(itemOptions.id)),
    db
      .select({ have: capCount('activities', targetCid) })
      .from(courses)
      .where(eq(courses.id, targetCid)),
  ]);
  const found = new Set(actsRes.map((r) => r.id));
  const missing = input.activity_ids.filter((id) => !found.has(id));
  if (missing.length > 0)
    throw new AppError('common.errValidation', {
      extra: { fields: { activity_ids: 'courses.validation.copyActivityNotFound' }, missing },
    });

  // Before any file is copied.
  assertCap('activities', target?.have ?? 0, input.activity_ids.length);

  // Old → new ids, in request order so the copies list in the same order as selected.
  const actMap = input.activity_ids.map((o) => ({ o, n: uuidv7() }));
  const newActOf = new Map(actMap.map((m) => [m.o, m.n]));
  const itemMap = itemsRes.map((r) => ({
    o: r.id,
    n: uuidv7(),
    a: newActOf.get(r.activity_id) ?? '',
  }));
  const newItemOf = new Map(itemMap.map((m) => [m.o, m.n]));
  const optMap = optsRes.map((r) => ({ o: r.id, n: uuidv7(), i: newItemOf.get(r.item_id) ?? '' }));
  const media = await copyMedia(env, {
    sourceCid: input.source_course_id,
    targetCid,
    actorId,
    field: 'activity_ids',
    fileIds: [...itemsRes.flatMap((r) => [r.media, r.explanation]), ...optsRes.map((r) => r.media)].filter((x): x is string => x !== null),
  });
  const t = now();
  const stmts: SQLWrapper[] = activityCopyStatements(db, {
    targetCid,
    actorId,
    t,
    activities: actMap.map((m) => ({ ...m, f: input.folder_id ?? null })),
    items: itemMap,
    options: optMap,
    files: media.map,
  });
  stmts.push(...((await copyPeerCriteria(db, actMap)) as unknown as SQLWrapper[])); // M5-B07: peer criteria travel with the activity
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
  await oneWrite(db, stmts); // the copies read the source rows only, never each other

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
