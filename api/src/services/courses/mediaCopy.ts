/**
 * Copying questions between courses (T-CRS-07 copy-activities, T-EXAM-08 question picks; SDD §22.31).
 *  - Same school: a course belongs to `courses.school_id` (school-managed) or else its primary teacher's
 *    school (as for class periods, SDD §22.10). Two courses without any school count as the same "no school".
 *  - Pictures: files are authorised per course (download needs membership of `files.course_id`, SDD §13), so a
 *    reference to the source course's file would not open for the target course's students — and must not:
 *    pointing at it would let them read another course's file. Each referenced file (item / option /
 *    explanation) that is a committed upload of the source course is copied to a new R2 object and a new
 *    `files` row of the target course, owned by the actor, same purpose. Rows start `pending`; the caller's
 *    batch commits them with the questions, so a failure anywhere leaves only pending rows that the hourly
 *    upload cleanup deletes with their objects. Files that are missing or not usable are dropped (NULL).
 */
import { and, eq, isNull, sql } from 'drizzle-orm';
import { courses, createDb, files, users, type Database } from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { inList, jsonCol, jsonRows } from '../../lib/sql';
import { now } from '../../lib/time';

/** The course's school: its own (school-managed) or its primary teacher's; null = none. */
async function schoolOf(db: Database, cid: string): Promise<{ school: string | null } | null> {
  const [row] = await db
    .select({ school: sql<string | null>`COALESCE(${courses.schoolId}, ${users.schoolId})` })
    .from(courses)
    .leftJoin(users, eq(users.id, courses.ownerId))
    .where(and(eq(courses.id, cid), isNull(courses.deletedAt)))
    .limit(1);
  return row ?? null;
}

/** 403 courses.errCrossSchool unless both courses belong to the same school (or both to none). */
export async function assertSameSchool(env: Env, sourceCid: string, targetCid: string): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [a, b] = await Promise.all([schoolOf(db, sourceCid), schoolOf(db, targetCid)]);
  if (a === null || b === null) throw new AppError('common.errNotFound');
  if (a.school !== b.school) throw new AppError('courses.errCrossSchool');
}

function commitStmt(db: Database, ids: readonly string[], t: number) {
  return db
    .update(files)
    .set({ status: 'committed', committedAt: t })
    .where(and(inList(files.id, ids), eq(files.status, 'pending')));
}

/** Source file id → new file id, and the statement that commits the new rows (null when nothing was copied). */
export interface MediaCopy {
  map: Map<string, string>;
  commit: (db: Database) => ReturnType<typeof commitStmt> | null;
}

/**
 * Copies the given source-course files into the target course (pending until committed). Limits: at most
 * COPY_MEDIA_FILES_MAX files and COPY_MEDIA_BYTES_MAX bytes per request → 422 with `field`.
 */
export async function copyMedia(
  env: Env,
  f: { sourceCid: string; targetCid: string; actorId: string; fileIds: readonly string[]; field: string },
): Promise<MediaCopy> {
  const ids = [...new Set(f.fileIds)];
  const map = new Map<string, string>();
  if (ids.length === 0) return { map, commit: () => null };
  const db = createDb(env.UNICOU_DB);
  const rows = await db
    .select({
      id: files.id,
      purpose: files.purpose,
      r2_key: files.r2Key,
      content_type: files.contentType,
      size_bytes: files.sizeBytes,
      original_name: files.originalName,
    })
    .from(files)
    .where(and(inList(files.id, ids), eq(files.courseId, f.sourceCid), eq(files.status, 'committed')));
  const usable = rows.filter((r) => r.purpose === 'item_media' || r.purpose === 'option_media' || r.purpose === 'explanation');
  const bytes = usable.reduce((s, r) => s + r.size_bytes, 0);
  if (usable.length > POLICY.COPY_MEDIA_FILES_MAX)
    throw new AppError('common.errValidation', {
      extra: { fields: { [f.field]: 'courses.validation.copyTooManyFiles' }, max: POLICY.COPY_MEDIA_FILES_MAX },
    });
  if (bytes > POLICY.COPY_MEDIA_BYTES_MAX)
    throw new AppError('common.errValidation', {
      extra: { fields: { [f.field]: 'courses.validation.copyFilesTooLarge' }, max: POLICY.COPY_MEDIA_BYTES_MAX },
    });
  if (usable.length === 0) return { map, commit: () => null };

  const t = now();
  const planned = usable.map((r) => {
    const id = uuidv7();
    return { src: r, id, key: `c/${f.targetCid}/${r.purpose}/${id}` };
  });
  // One statement whatever the number (json_each; D1 caps bound parameters). Columns in table order: id,
  // owner_id, course_id, purpose, r2_key, content_type, size_bytes, original_name, status, created_at, committed_at.
  const json = JSON.stringify(planned.map((p) => ({ id: p.id, src: p.src.id, key: p.key })));
  await db.insert(files).select(
    sql`SELECT ${jsonCol('m', 'id')}, ${f.actorId}, ${f.targetCid}, s.purpose, ${jsonCol('m', 'key')}, s.content_type, s.size_bytes,
                 s.original_name, 'pending', ${t}, NULL
            FROM ${jsonRows(json, 'm')} JOIN ${files} s ON s.id = ${jsonCol('m', 'src')}`,
  );
  for (const p of planned) {
    const obj = await env.UNICOU_R2_FILES.get(p.src.r2_key);
    // The object is gone (should not happen for a committed file): drop the reference; the row stays pending.
    if (obj === null) continue;
    await env.UNICOU_R2_FILES.put(p.key, await obj.arrayBuffer(), { httpMetadata: { contentType: p.src.content_type } });
    map.set(p.src.id, p.id);
  }
  const copied = [...map.values()];
  return { map, commit: (d) => (copied.length === 0 ? null : commitStmt(d, copied, t)) };
}
