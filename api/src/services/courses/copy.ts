/**
 * Copy activities between courses (T-CRS-07; also the T-ROS-12 path). The caller must be staff of both
 * courses (the route checks the target; this checks the source). Copies are fresh question-bank
 * entries: new ids, run_no 1, no live/settlement state, no responses; `draft` stays `draft`, anything
 * else becomes `ready` (its content already passed readiness when it was made ready or played).
 * Media references (item/option/explanation files) are NOT copied: files are authorised per course,
 * so a copied reference would not be downloadable by the target course's students.
 * One D1 batch, a fixed number of statements (json_each id maps), so the copy is all-or-nothing.
 */
import { copyPeerCriteriaStmts } from '../peer/peer';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { loadCourseAccess } from './membership';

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

  if (input.folder_id !== undefined && input.folder_id !== null) {
    const f = await env.DB.prepare(`SELECT 1 AS x FROM folders WHERE id = ? AND course_id = ? AND deleted_at IS NULL`)
      .bind(input.folder_id, targetCid)
      .first();
    if (f === null)
      throw new AppError('common.errValidation', { extra: { fields: { folder_id: 'activities.validation.folderNotFound' } } });
  }

  const ids = JSON.stringify(input.activity_ids);
  const [actsRes, itemsRes, optsRes] = await env.DB.batch([
    env.DB.prepare(`SELECT id FROM activities WHERE course_id = ? AND deleted_at IS NULL AND id IN (SELECT value FROM json_each(?))`).bind(
      input.source_course_id,
      ids,
    ),
    env.DB.prepare(
      `SELECT i.id, i.activity_id FROM activity_items i JOIN activities a ON a.id = i.activity_id
        WHERE a.course_id = ? AND a.deleted_at IS NULL AND a.id IN (SELECT value FROM json_each(?)) ORDER BY i.sort, i.id`,
    ).bind(input.source_course_id, ids),
    env.DB.prepare(
      `SELECT o.id FROM item_options o JOIN activity_items i ON i.id = o.item_id JOIN activities a ON a.id = i.activity_id
        WHERE a.course_id = ? AND a.deleted_at IS NULL AND a.id IN (SELECT value FROM json_each(?)) ORDER BY o.sort, o.id`,
    ).bind(input.source_course_id, ids),
  ]);
  const found = new Set(((actsRes?.results ?? []) as { id: string }[]).map((r) => r.id));
  const missing = input.activity_ids.filter((id) => !found.has(id));
  if (missing.length > 0)
    throw new AppError('common.errValidation', {
      extra: { fields: { activity_ids: 'courses.validation.copyActivityNotFound' }, missing },
    });

  // Old → new ids, in request order so the copies list in the same order as selected.
  const actMap = input.activity_ids.map((o) => ({ o, n: uuidv7() }));
  const newActOf = new Map(actMap.map((m) => [m.o, m.n]));
  const itemMap = ((itemsRes?.results ?? []) as { id: string; activity_id: string }[]).map((r) => ({
    o: r.id,
    n: uuidv7(),
    a: newActOf.get(r.activity_id) ?? '',
  }));
  const newItemOf = new Map(itemMap.map((m) => [m.o, m.n]));
  const optMap = ((optsRes?.results ?? []) as { id: string }[]).map((r) => ({ o: r.id, n: uuidv7() }));

  const t = now();
  const stmts: D1PreparedStatement[] = [];
  for (const part of chunks(actMap, MAP_CHUNK))
    stmts.push(
      env.DB.prepare(
        `INSERT INTO activities (id, course_id, folder_id, kind, title, status, answer_mode, anonymous, allow_revise, show_names,
                                 duration_sec, settings_json, status_changed_at, created_by, created_at, updated_at)
         SELECT json_extract(m.value, '$.n'), ?1, ?2, a.kind, a.title, CASE WHEN a.status = 'draft' THEN 'draft' ELSE 'ready' END,
                a.answer_mode, a.anonymous, a.allow_revise, a.show_names, a.duration_sec, a.settings_json, ?3, ?4, ?3, ?3
           FROM json_each(?5) m JOIN activities a ON a.id = json_extract(m.value, '$.o')
          ORDER BY m.key`,
      ).bind(targetCid, input.folder_id ?? null, t, actorId, JSON.stringify(part)),
    );
  for (const part of chunks(itemMap, MAP_CHUNK))
    stmts.push(
      env.DB.prepare(
        `INSERT INTO activity_items (id, activity_id, sort, type, prompt, points, correct_text, require_image, max_chars)
         SELECT json_extract(m.value, '$.n'), json_extract(m.value, '$.a'), i.sort, i.type, i.prompt, i.points, i.correct_text,
                i.require_image, i.max_chars
           FROM json_each(?1) m JOIN activity_items i ON i.id = json_extract(m.value, '$.o')`,
      ).bind(JSON.stringify(part)),
    );
  for (const part of chunks(optMap, MAP_CHUNK))
    stmts.push(
      env.DB.prepare(
        `INSERT INTO item_options (id, item_id, sort, label, is_correct)
         SELECT json_extract(m.value, '$.n'), json_extract(?2, '$."' || o.item_id || '"'), o.sort, o.label, o.is_correct
           FROM json_each(?1) m JOIN item_options o ON o.id = json_extract(m.value, '$.o')`,
      ).bind(JSON.stringify(part), JSON.stringify(Object.fromEntries(newItemOf))),
    );
  stmts.push(...(await copyPeerCriteriaStmts(env, actMap))); // M5-B07: peer criteria travel with the activity
  stmts.push(
    auditStmt(env, {
      actorId,
      courseId: targetCid,
      action: 'activity.copy',
      targetType: 'course',
      targetId: input.source_course_id,
      details: { count: actMap.length, activity_ids: actMap.map((m) => m.n) },
      ...meta,
    }),
  );
  await env.DB.batch(stmts);

  const { results } = await env.DB.prepare(
    `SELECT id, kind, title, status, folder_id, anonymous, created_at FROM activities WHERE id IN (SELECT value FROM json_each(?)) ORDER BY id`,
  )
    .bind(JSON.stringify(actMap.map((m) => m.n)))
    .all<{ id: string; kind: string; title: string; status: string; folder_id: string | null; anonymous: number; created_at: number }>();
  const sourceOf = new Map(actMap.map((m) => [m.n, m.o]));
  return {
    results: results.map((r) => ({
      id: r.id,
      source_id: sourceOf.get(r.id) ?? null,
      kind: r.kind,
      title: r.title,
      status: r.status,
      folder_id: r.folder_id,
      anonymous: r.anonymous === 1,
      created_at: r.created_at,
    })),
  };
}
