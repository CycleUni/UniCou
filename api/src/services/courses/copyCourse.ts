/**
 * Copy a whole course for a new term (SDD §22.34): POST /courses/{cid}/copy.
 * Copied: course settings (description, visibility, history, period table, department, messaging), folders, every activity
 * with its items, options and peer criteria, assignments (as drafts without a due date) with their brief files, the
 * weighted-grade scheme and the learning-alert rules. Not copied: members of any role, groups, answers, grades,
 * attendance, announcements, discussions, the join code (a new one is made), meetings / schedules / other dates,
 * auto-dated folders, SEB settings (reported as `seb_not_copied`).
 *
 * Never half a course: every row of the new course is written in one statement (`oneWrite`). Before it, files are copied to new R2
 * objects (the new course owns its files, so deleting the old one cannot break it), at most COPY_MEDIA_FILES_MAX /
 * COPY_MEDIA_BYTES_MAX per request to stay inside the Workers subrequest limit; progress is kept in course_copies under
 * the Idempotency-Key and the request answers 202 until the last file is there. Uncommitted files are ordinary pending
 * uploads: an abandoned copy is removed by the hourly cleanup.
 */
import { and, asc, eq, isNull, sql, type SQLWrapper } from 'drizzle-orm';
import {
  activities,
  activityItems,
  alertSettings,
  assignments,
  attachments,
  courseCopies,
  courseMembers,
  courses,
  createDb,
  files,
  folders,
  gradeSchemes,
  itemOptions,
  users,
  type Database,
  runBatch,
} from '../../db';
import { sebSettings } from '../../db/seb';
import type { Env } from '../../env';
import { sha256Hex } from '../../lib/crypto';
import { assertCap } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { inList, jsonCol, jsonIndex, jsonLookup, jsonRows } from '../../lib/sql';
import { now } from '../../lib/time';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { copyPeerCriteria } from '../peer/peer';
import { isUniqueViolation } from '../roster/members';
import { activityCopyStatements } from './copy';
import { generateJoinCode, loadCourseView, newCourseDates, rememberRegion, toCourseJson, userCoursesNs, type DatesInput } from './courses';
import { oneWrite } from './oneWrite';
import { isRegion } from './terms';
import { copyFileObjects, QUESTION_FILE_PURPOSES, usableFiles, type SourceFile } from './mediaCopy';

export interface CopyCourseInput extends DatesInput {
  title: string;
  description?: string | undefined;
}

interface CopyResult {
  course_id: string;
  copied: { folders: number; activities: number; assignments: number; files: number; files_missing: number };
  /** Activities whose SEB / Take a Test / browser-check settings must be set up again. */
  seb_not_copied: number;
}

const COPY_PURPOSES = [...QUESTION_FILE_PURPOSES, 'assignment_brief'];

async function loadJob(db: Database, actorId: string, key: string) {
  const [job] = await db
    .select()
    .from(courseCopies)
    .where(and(eq(courseCopies.actorId, actorId), eq(courseCopies.idemKey, key)))
    .limit(1);
  return job ?? null;
}

async function done(env: Env, resultJson: string, status: 200 | 201) {
  const { course_id, ...rest } = JSON.parse(resultJson) as CopyResult;
  const view = await loadCourseView(env, course_id);
  if (view === null) throw new AppError('common.errNotFound');
  return { status, body: { status: 'done' as const, course: toCourseJson(view.row, 'owner', view), ...rest } };
}

/** What the copy reads from the source course (undeleted rows only), in list order. */
async function loadSource(db: Database, cid: string, actorId: string) {
  const inCourse = and(eq(activities.courseId, cid), isNull(activities.deletedAt));
  const hwInCourse = and(eq(assignments.courseId, cid), isNull(assignments.deletedAt));
  const [course, folderRows, acts, items, options, hw, hwFiles, [actor], [seb]] = await runBatch(db, [
    db
      .select()
      .from(courses)
      .where(and(eq(courses.id, cid), isNull(courses.deletedAt))),
    // Auto-dated folders belong to the old term's calendar.
    db
      .select({ id: folders.id })
      .from(folders)
      .where(and(eq(folders.courseId, cid), isNull(folders.deletedAt), isNull(folders.autoDate)))
      .orderBy(asc(folders.createdAt), asc(folders.id)),
    db
      .select({ id: activities.id, folder_id: activities.folderId })
      .from(activities)
      .where(inCourse)
      .orderBy(asc(activities.createdAt), asc(activities.id)),
    db
      .select({
        id: activityItems.id,
        activity_id: activityItems.activityId,
        media: activityItems.mediaFileId,
        explanation: activityItems.explanationFileId,
      })
      .from(activityItems)
      .innerJoin(activities, eq(activities.id, activityItems.activityId))
      .where(inCourse)
      .orderBy(asc(activityItems.sort), asc(activityItems.id)),
    db
      .select({ id: itemOptions.id, item_id: itemOptions.itemId, media: itemOptions.mediaFileId })
      .from(itemOptions)
      .innerJoin(activityItems, eq(activityItems.id, itemOptions.itemId))
      .innerJoin(activities, eq(activities.id, activityItems.activityId))
      .where(inCourse)
      .orderBy(asc(itemOptions.sort), asc(itemOptions.id)),
    db.select({ id: assignments.id }).from(assignments).where(hwInCourse).orderBy(asc(assignments.createdAt), asc(assignments.id)),
    db
      .select({ file_id: attachments.fileId })
      .from(attachments)
      .innerJoin(assignments, and(eq(assignments.id, attachments.ownerId), eq(attachments.ownerType, 'assignment')))
      .where(hwInCourse),
    db.select({ school: users.schoolId }).from(users).where(eq(users.id, actorId)).limit(1),
    db
      .select({ n: sql<number>`COUNT(*)` })
      .from(sebSettings)
      .innerJoin(activities, eq(activities.id, sebSettings.activityId))
      .where(and(inCourse, sql`(${sebSettings.mode} <> 'off' OR ${sebSettings.tatMode} <> 'off')`)),
  ]);
  const fileIds = [
    ...items.flatMap((i) => [i.media, i.explanation]),
    ...options.map((o) => o.media),
    ...hwFiles.map((f) => f.file_id),
  ].filter((x): x is string => x !== null);
  return {
    course: course[0],
    folders: folderRows,
    activities: acts,
    items,
    options,
    assignments: hw,
    fileIds: [...new Set(fileIds)],
    actorSchool: actor?.school ?? null,
    sebCount: seb?.n ?? 0,
  };
}

/** The next files to copy: within the per-request budget, always at least one. */
function nextStep(todo: readonly SourceFile[]): SourceFile[] {
  const step: SourceFile[] = [];
  let bytes = 0;
  for (const f of todo) {
    if (step.length >= POLICY.COPY_MEDIA_FILES_MAX || (step.length > 0 && bytes + f.size_bytes > POLICY.COPY_MEDIA_BYTES_MAX)) break;
    step.push(f);
    bytes += f.size_bytes;
  }
  return step;
}

export async function copyCourse(env: Env, cid: string, actorId: string, key: string, input: CopyCourseInput, meta: RequestMeta) {
  const db = createDb(env.UNICOU_DB);
  // The dates (SDD §22.71) join the hash only when sent, so a copy that was under way before they existed goes on.
  const dates = input.date_mode === undefined ? [] : [input.date_mode, input.start_date ?? null, input.end_date ?? null];
  const hash = await sha256Hex(
    JSON.stringify([cid, input.title, input.semester ?? null, input.description ?? null, input.region ?? null, ...dates]),
  );
  let job = await loadJob(db, actorId, key);
  if (job === null) {
    const [made] = await db
      .insert(courseCopies)
      .values({ actorId, idemKey: key, sourceCourseId: cid, bodyHash: hash, newCourseId: uuidv7(), createdAt: now() })
      .onConflictDoNothing()
      .returning();
    job = made ?? (await loadJob(db, actorId, key));
    if (job === null) throw new AppError('common.errInternal');
  }
  if (job.bodyHash !== hash) throw new AppError('common.errIdempotencyMismatch');
  if (job.resultJson !== null) return done(env, job.resultJson, 200);
  const newCid = job.newCourseId;

  const src = await loadSource(db, cid, actorId);
  if (src.course === undefined) throw new AppError('common.errNotFound');
  // SDD §22.73: only a source from before the caps can exceed them. Its folders are as many as it has (dated ones are not capped).
  assertCap('activities', 0, src.activities.length);
  assertCap('assignments', 0, src.assignments.length);
  // The new course belongs to the actor's school; content stays inside one school (as for copy-activities).
  if (src.course.schoolId !== null && src.course.schoolId !== src.actorSchool) throw new AppError('courses.errCrossSchool');
  // SDD §22.62, §22.71: the new course's region (the source's unless another is picked), dates (the current term unless
  // others are picked, also when the source had its own) and quota, before any file is copied.
  const srcRegion = src.course.termRegion;
  const picked = await newCourseDates(
    env,
    actorId,
    { ...input, region: input.region ?? (isRegion(srcRegion) ? srcRegion : undefined) },
    now(),
  );

  // ── files first ──
  const sources = src.fileIds.length === 0 ? [] : await usableFiles(db, cid, src.fileIds, COPY_PURPOSES);
  const saved = JSON.parse(job.filesJson) as Record<string, string | null>;
  // A copy made long ago may be about to be removed as an abandoned upload: copy that file again.
  const savedIds = Object.values(saved).filter((x): x is string => x !== null);
  const alive = new Set(
    savedIds.length === 0
      ? []
      : (
          await db
            .select({ id: files.id })
            .from(files)
            .where(
              and(
                inList(files.id, savedIds),
                eq(files.status, 'pending'),
                sql`${files.createdAt} > ${now() - POLICY.PENDING_UPLOAD_TTL / 2}`,
              ),
            )
        ).map((r) => r.id),
  );
  const progress = new Map(Object.entries(saved).filter(([, id]) => id === null || alive.has(id)));
  const todo = sources.filter((s) => !progress.has(s.id));
  const step = nextStep(todo);
  const thisJob = and(eq(courseCopies.actorId, actorId), eq(courseCopies.idemKey, key));
  try {
    await copyFileObjects(env, { sources: step, keyCid: newCid, rowCid: null, actorId, t: now() }, (from, to) => progress.set(from, to));
  } finally {
    // Also after a failure part-way, so the retry does not copy these again.
    if (step.length > 0)
      await db
        .update(courseCopies)
        .set({ filesJson: JSON.stringify(Object.fromEntries(progress)) })
        .where(thisJob);
  }
  if (todo.length > step.length)
    return {
      status: 202 as const,
      body: { status: 'copying' as const, files_done: sources.length - (todo.length - step.length), files_total: sources.length },
    };

  // ── then the course, all at once ──
  const fileMap = new Map<string, string>();
  let missing = 0;
  for (const s of sources) {
    const to = progress.get(s.id);
    if (typeof to === 'string') fileMap.set(s.id, to);
    else missing++;
  }
  const t = now();
  const folderMap = src.folders.map((f) => ({ o: f.id, n: uuidv7() }));
  const folderOf = new Map(folderMap.map((m) => [m.o, m.n]));
  // uuidv7 is monotonic, so ids made in source order keep the lists in that order.
  const actMap = src.activities.map((a) => ({ o: a.id, n: uuidv7(), f: folderOf.get(a.folder_id ?? '') ?? null }));
  const actOf = new Map(actMap.map((m) => [m.o, m.n]));
  const itemMap = src.items.map((i) => ({ o: i.id, n: uuidv7(), a: actOf.get(i.activity_id) ?? '' }));
  const itemOf = new Map(itemMap.map((m) => [m.o, m.n]));
  const optMap = src.options.map((o) => ({ o: o.id, n: uuidv7(), i: itemOf.get(o.item_id) ?? '' }));
  const hwMap = src.assignments.map((a) => ({ o: a.id, n: uuidv7() }));
  const result: CopyResult = {
    course_id: newCid,
    copied: {
      folders: folderMap.length,
      activities: actMap.length,
      assignments: hwMap.length,
      files: fileMap.size,
      files_missing: missing,
    },
    seb_not_copied: src.sebCount,
  };
  const c = src.course;
  const fileJson = JSON.stringify(Object.fromEntries(fileMap));
  const hwJson = JSON.stringify(hwMap);
  const peer = await copyPeerCriteria(db, actMap);
  const statements = (joinCode: string): SQLWrapper[] => [
    db.insert(courses).values({
      id: newCid,
      ownerId: actorId,
      title: input.title,
      ...picked.columns,
      description: input.description ?? c.description,
      joinCode,
      visibleToStudents: c.visibleToStudents,
      studentHistoryEnabled: c.studentHistoryEnabled,
      settingsJson: c.settingsJson,
      periodsJson: c.periodsJson,
      department: c.department,
      messagesOpen: c.messagesOpen,
      createdAt: t,
      updatedAt: t,
    }),
    db.insert(courseMembers).values({ courseId: newCid, userId: actorId, courseRole: 'owner', joinedVia: 'owner', createdAt: t }),
    ...(input.region !== undefined && picked.remember ? [rememberRegion(db, actorId, picked.region)] : []),
    // Columns in table order: id, course_id, name, sort, auto_date, created_at, deleted_at.
    db.insert(folders).select(
      sql`SELECT ${jsonCol('m', 'n')}, ${newCid}, f.name, f.sort, NULL, ${t}, NULL
            FROM ${jsonRows(JSON.stringify(folderMap), 'm', ['n', 'o'])} JOIN ${folders} f ON f.id = ${jsonCol('m', 'o')}
           ORDER BY ${jsonIndex('m')}`,
    ),
    ...activityCopyStatements(db, {
      targetCid: newCid,
      actorId,
      t,
      activities: actMap,
      items: itemMap,
      options: optMap,
      files: fileMap,
    }),
    ...(peer as unknown as SQLWrapper[]),
    // id, course_id, title, body, due_at, status, rev, created_by, max_score, scores_released, created_at, updated_at, deleted_at.
    db.insert(assignments).select(
      sql`SELECT ${jsonCol('m', 'n')}, ${newCid}, a.title, a.body, NULL, 'draft', 0, ${actorId}, a.max_score, 0, ${t}, ${t}, NULL
            FROM ${jsonRows(hwJson, 'm', ['n', 'o'])} JOIN ${assignments} a ON a.id = ${jsonCol('m', 'o')}
           ORDER BY ${jsonIndex('m')}`,
    ),
    // owner_type, owner_id, file_id, sort; a file that could not be copied is left out.
    db.insert(attachments).select(
      sql`SELECT 'assignment', ${jsonCol('m', 'n')}, ${jsonLookup(fileJson, sql`t.file_id`)}, t.sort
            FROM ${jsonRows(hwJson, 'm', ['n', 'o'])} JOIN ${attachments} t ON t.owner_type = 'assignment' AND t.owner_id = ${jsonCol('m', 'o')}
           WHERE ${jsonLookup(fileJson, sql`t.file_id`)} IS NOT NULL`,
    ),
    // course_id, config_json, visible_to_students, rev, updated_by, updated_at.
    db
      .insert(gradeSchemes)
      .select(
        sql`SELECT ${newCid}, g.config_json, g.visible_to_students, 0, ${actorId}, ${t} FROM ${gradeSchemes} g WHERE g.course_id = ${cid}`,
      ),
    // course_id, config_json, rev, updated_by, updated_at.
    db
      .insert(alertSettings)
      .select(sql`SELECT ${newCid}, s.config_json, 0, ${actorId}, ${t} FROM ${alertSettings} s WHERE s.course_id = ${cid}`),
    db
      .update(files)
      .set({ courseId: newCid, status: 'committed', committedAt: t })
      .where(and(inList(files.id, [...fileMap.values()]), eq(files.status, 'pending'))),
    auditInsert(db, {
      actorId,
      courseId: newCid,
      action: 'course.copy',
      targetType: 'course',
      targetId: cid,
      details: { ...result.copied },
      ...meta,
    }),
    db
      .update(courseCopies)
      .set({ resultJson: JSON.stringify(result) })
      .where(thisJob),
  ];
  for (let attempt = 0; ; attempt++) {
    try {
      // Every row is copied from the source course's or from a value here, none from another new row.
      await oneWrite(db, statements(generateJoinCode()), { bump: [userCoursesNs(actorId)] });
      break;
    } catch (e) {
      // The same request running twice: the other one created the course (its id is the job's), this batch rolled back.
      const winner = await loadJob(db, actorId, key);
      if (winner?.resultJson != null) return done(env, winner.resultJson, 200);
      if (attempt < 5 && isUniqueViolation(e, 'join_code')) continue;
      throw e;
    }
  }
  return done(env, JSON.stringify(result), 201);
}
