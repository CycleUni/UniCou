/**
 * Two-step uploads (C-SYS-04; SDD §13, carried over from UniBooks). 1) POST /uploads checks role, purpose, type and size,
 * creates a `pending` row with a server-chosen R2 key and returns an upload token bound to user, file,
 * content type and max bytes. 2) PUT /uploads/{fid} streams the body to R2 with a fixed length, sniffs the
 * first bytes, writes once (If-None-Match: *) and commits. Downloads use 5-minute download tokens.
 */
import { and, eq, inArray, isNotNull, lt, not, sql } from 'drizzle-orm';
import { assignmentSubmissions, attachments, createDb, files, raw, runBatch, writtenRows, type Database } from '../../db';
import { aiChanges } from '../../db/aiChanges';
import { questionSets } from '../../db/questionSets';
import { read } from '../../db/read';
import { assignmentRevealReplies } from '../../db/reveal';
import type { Env } from '../../env';
import { limitReached } from '../../lib/caps';
import { AppError } from '../../lib/errors';
import { internalCacheKey, serveWithEdgeCopy } from '../../lib/edgeCache';
import { uuidv7 } from '../../lib/ids';
import { JwtError, signJwt, verifyJwt } from '../../lib/jwt';
import { log } from '../../lib/log';
import { sniff, SNIFF_BYTES } from '../../lib/media';
import { clearPhotoLocation, HEADER_MAX } from '../../lib/photoLocation';
import { POLICY } from '../../lib/policy';
import { inList, jsonCol, jsonRows } from '../../lib/sql';
import { now, toIso } from '../../lib/time';
import { writeTogether } from '../../lib/writeTogether';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { accessStmt, visibleAccess, type CourseRole } from '../courses/membership';
import { fileDrawnFor, fileItemsStmt } from '../exams/exams';
import { lockSets, setFileIds } from '../questionSets/media';
import { assertSebFileAccess, sebFileActivitiesStmt } from '../seb/access';
import { examCourseOnly, type ExamScope } from '../seb/examScope';
import type { SebRequest } from '../seb/gate';

export type Purpose =
  | 'item_media'
  | 'option_media'
  | 'answer_image'
  | 'announcement'
  | 'assignment_submission'
  | 'assignment_brief'
  | 'explanation'
  | 'set_media';

interface PurposeRule {
  roles: CourseRole[];
  /** null = any type, not sniffed, always downloaded as attachment. */
  types: readonly string[] | null;
  maxBytes: (contentType: string) => number;
}

const STAFF: CourseRole[] = ['owner', 'ta'];
const image = () => POLICY.IMAGE_MAX_BYTES;
const imageOrDoc = (ct: string) => (ct === 'application/pdf' ? POLICY.DOC_MAX_BYTES : POLICY.IMAGE_MAX_BYTES);

export const PURPOSES: Record<Purpose, PurposeRule> = {
  item_media: { roles: STAFF, types: POLICY.IMAGE_TYPES, maxBytes: image },
  option_media: { roles: STAFF, types: POLICY.IMAGE_TYPES, maxBytes: image },
  answer_image: { roles: ['student'], types: POLICY.IMAGE_TYPES, maxBytes: image },
  explanation: { roles: STAFF, types: [...POLICY.IMAGE_TYPES, ...POLICY.DOC_TYPES], maxBytes: imageOrDoc },
  announcement: { roles: STAFF, types: [...POLICY.IMAGE_TYPES, ...POLICY.DOC_TYPES], maxBytes: imageOrDoc },
  assignment_brief: { roles: STAFF, types: null, maxBytes: () => POLICY.HOMEWORK_MAX_BYTES },
  assignment_submission: { roles: ['student'], types: null, maxBytes: () => POLICY.HOMEWORK_MAX_BYTES },
  set_media: { roles: [], types: POLICY.IMAGE_TYPES, maxBytes: image },
};

export const PURPOSE_NAMES = Object.keys(PURPOSES) as [Purpose, ...Purpose[]];

export const isAttachmentOnly = (p: Purpose) => PURPOSES[p].types === null;

interface UploadExtra {
  fid: string;
  ct: string;
  max: number;
}

export interface FileRow {
  id: string;
  owner_id: string;
  course_id: string | null;
  purpose: Purpose;
  r2_key: string;
  content_type: string;
  size_bytes: number;
  original_name: string | null;
  status: 'pending' | 'committed' | 'orphaned' | 'expired';
  created_at: number;
  committed_at: number | null;
}

/** `SELECT *` as FileRow (snake_case keys). */
const fileCols = {
  id: files.id,
  owner_id: files.ownerId,
  course_id: files.courseId,
  purpose: files.purpose,
  r2_key: files.r2Key,
  content_type: files.contentType,
  size_bytes: files.sizeBytes,
  original_name: files.originalName,
  status: files.status,
  created_at: files.createdAt,
  committed_at: files.committedAt,
};

const fileStmt = (db: Database, id: string) => db.select(fileCols).from(files).where(eq(files.id, id)).limit(1);

export async function getFile(env: Env, id: string): Promise<FileRow | null> {
  const [f] = await fileStmt(createDb(env.UNICOU_DB), id);
  return f ?? null;
}

/**
 * Caps what one account, and one course, can park in R2 (pending counts at its declared size). `adding` files of `size` bytes in all;
 * several at once are a copy or an import, which does not wait for PUTs, so the pending limit is not theirs.
 */
export async function assertUploadQuota(
  env: Env,
  userId: string,
  courseId: string,
  size: number,
  adding = 1,
  ticket = true,
): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [row] = await usageStmt(db, userId, courseId);
  checkUploadQuota(row, size, adding, ticket);
}

/** What the course, and this account in it, hold now. */
function usageStmt(db: Database, userId: string, courseId: string) {
  return db
    .select({
      mine: sql<number>`COALESCE(SUM(${files.sizeBytes}) FILTER (WHERE ${files.ownerId} = ${userId}), 0)`,
      course: sql<number>`COALESCE(SUM(${files.sizeBytes}), 0)`,
      pending: sql<number>`COUNT(*) FILTER (WHERE ${files.ownerId} = ${userId} AND ${files.status} = 'pending')`,
      count: sql<number>`COUNT(*) FILTER (WHERE ${files.ownerId} = ${userId})`,
    })
    .from(files)
    .where(and(eq(files.courseId, courseId), inArray(files.status, ['pending', 'committed'])));
}

function checkUploadQuota(
  row: Awaited<ReturnType<typeof usageStmt>>[number] | undefined,
  size: number,
  adding: number,
  ticket: boolean,
): void {
  const mine = row?.mine ?? 0;
  const course = row?.course ?? 0;
  if (ticket && (row?.pending ?? 0) >= POLICY.UPLOAD_PENDING_MAX)
    throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: 0 } });
  if ((row?.count ?? 0) + adding > POLICY.UPLOAD_USER_COURSE_FILES_MAX)
    throw limitReached('course_files', POLICY.UPLOAD_USER_COURSE_FILES_MAX);
  // What still fits: in this person's share and in the course.
  const left = Math.min(POLICY.UPLOAD_USER_COURSE_QUOTA_BYTES - mine, POLICY.UPLOAD_COURSE_QUOTA_BYTES - course);
  if (size > left) throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: Math.max(0, left) } });
}

export interface PendingSetMediaSpec {
  id: string;
  key: string;
  ct: string;
  size: number;
  name: string | null;
}

function setMediaUsageStmt(db: Database, userId: string) {
  return db
    .select({
      bytes: sql<number>`COALESCE(SUM(${files.sizeBytes}) FILTER (WHERE ${files.purpose} = 'set_media' AND ${files.status} IN ('pending', 'committed')), 0)`,
      count: sql<number>`COUNT(*) FILTER (WHERE ${files.purpose} = 'set_media' AND ${files.status} IN ('pending', 'committed'))`,
      pending: sql<number>`COUNT(*) FILTER (WHERE ${files.status} = 'pending')`,
    })
    .from(files)
    .where(eq(files.ownerId, userId));
}

/**
 * Adds `pending` pictures for the person's question sets, all or none. The limits are checked in the statement that writes, under
 * `lockSets`, so requests at once cannot pass them together. `ticket`: as in `assertUploadQuota`.
 */
export async function insertPendingSetMedia(
  env: Env,
  userId: string,
  specs: readonly PendingSetMediaSpec[],
  t: number,
  ticket: boolean,
): Promise<void> {
  if (specs.length === 0) return;
  const addingBytes = specs.reduce((n, s) => n + s.size, 0);
  const addingCount = specs.length;
  const db = createDb(env.UNICOU_DB);
  const json = JSON.stringify(specs);
  const j = (p: string) => jsonCol('j', p);
  const hasRoom = sql`
    ${ticket ? sql`(SELECT COUNT(*) FROM ${files} f WHERE f.owner_id = ${userId} AND f.status = 'pending') < ${POLICY.UPLOAD_PENDING_MAX} AND ` : sql``}
    (SELECT COUNT(*) FROM ${files} f WHERE f.owner_id = ${userId} AND f.purpose = 'set_media' AND f.status IN ('pending', 'committed')) + ${addingCount}::bigint <= ${POLICY.QUESTION_SET_MEDIA_FILES_MAX}
    AND (SELECT COALESCE(SUM(f.size_bytes), 0) FROM ${files} f WHERE f.owner_id = ${userId} AND f.purpose = 'set_media' AND f.status IN ('pending', 'committed')) + ${addingBytes}::bigint <= ${POLICY.QUESTION_SET_MEDIA_TOTAL_MAX_BYTES}`;
  // files columns in table order: id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, original_name, status, created_at, committed_at.
  const [, res] = await runBatch(db, [
    lockSets(userId),
    db.insert(files).select(
      sql`SELECT ${j('id')}, ${userId}, NULL, 'set_media', ${j('key')}, ${j('ct')}, ${j('size')}, ${j('name')}, 'pending', ${t}::bigint, NULL
            FROM ${jsonRows(json, 'j', ['id:text', 'key:text', 'ct:text', 'size:bigint', 'name:text'])}
           WHERE ${hasRoom}`,
    ),
  ]);
  if (writtenRows(res) === 0) {
    const [u] = await setMediaUsageStmt(db, userId);
    if (ticket && (u?.pending ?? 0) >= POLICY.UPLOAD_PENDING_MAX)
      throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: 0 } });
    if ((u?.count ?? 0) + addingCount > POLICY.QUESTION_SET_MEDIA_FILES_MAX)
      throw limitReached('set_media_files', POLICY.QUESTION_SET_MEDIA_FILES_MAX);
    throw new AppError('common.errPayloadTooLarge', {
      extra: { max_bytes: Math.max(0, POLICY.QUESTION_SET_MEDIA_TOTAL_MAX_BYTES - (u?.bytes ?? 0)) },
    });
  }
}

// ── 1) ticket ───────────────────────────────────────────
export async function createUpload(
  env: Env,
  userId: string,
  input: { purpose: Purpose; course_id?: string | undefined; content_type: string; size: number; name?: string | undefined },
  exam: ExamScope | null = null,
) {
  examCourseOnly(exam, input.course_id ?? null);
  const rule = PURPOSES[input.purpose];
  const ct = input.content_type.toLowerCase();
  const checkType = () => {
    if (rule.types !== null && !rule.types.includes(ct)) throw new AppError('upload.errTypeNotAllowed');
    const max = rule.maxBytes(ct);
    if (input.size > max) throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: max } });
  };
  const id = uuidv7();
  const name = input.name?.slice(0, 200) ?? null;
  if (input.purpose === 'set_media') {
    if (input.course_id !== undefined)
      throw new AppError('common.errValidation', { extra: { fields: { course_id: 'common.validation.invalidValue' } } });
    checkType();
    await insertPendingSetMedia(env, userId, [{ id, key: `u/${userId}/set_media/${id}`, ct, size: input.size, name }], now(), true);
  } else {
    if (input.course_id === undefined)
      throw new AppError('common.errValidation', { extra: { fields: { course_id: 'common.validation.invalidId' } } });
    const db = createDb(env.UNICOU_DB);
    const [[member], [usage]] = await runBatch(db, [
      accessStmt(db, 'courses', input.course_id, userId),
      usageStmt(db, userId, input.course_id),
    ]);
    const access = visibleAccess(member, userId);
    if (access === null) throw new AppError('common.errNotFound');
    if (!rule.roles.includes(access.role)) throw new AppError('common.errForbidden');
    checkType();
    checkUploadQuota(usage, input.size, 1, true);
    await db.insert(files).values({
      id,
      ownerId: userId,
      courseId: input.course_id,
      purpose: input.purpose,
      r2Key: `c/${input.course_id}/${input.purpose}/${id}`,
      contentType: ct,
      sizeBytes: input.size,
      originalName: name,
      createdAt: now(),
    });
  }
  const ttl = POLICY.UPLOAD_TOKEN_TTL / 1000;
  const token = await signJwt(env.SECRET_KEY, 'upload', userId, { fid: id, ct, max: input.size } satisfies UploadExtra, {
    ttlSeconds: ttl,
  });
  return { file_id: id, upload_url: `/api/v1/uploads/${id}`, upload_token: token, expires_in: ttl, max_bytes: input.size };
}

// ── 2) body ─────────────────────────────────────────────
async function verifyUploadToken(env: Env, header: string | undefined, fid: string) {
  const m = /^Upload\s+(\S+)$/i.exec(header ?? '');
  if (!m?.[1]) throw new AppError('upload.errTokenInvalid');
  try {
    const claims = await verifyJwt<UploadExtra>(env.SECRET_KEY, 'upload', m[1]);
    if (claims.fid !== fid) throw new AppError('upload.errTokenInvalid');
    return claims;
  } catch (e) {
    if (e instanceof JwtError) throw new AppError('upload.errTokenInvalid');
    throw e;
  }
}

interface Head {
  head: Uint8Array;
  done: boolean;
}

/** Read on from `from` until at least `want` bytes are available (or the body ends). */
async function readHead(reader: ReadableStreamDefaultReader<Uint8Array>, want: number, from?: Uint8Array): Promise<Head> {
  const parts: Uint8Array[] = from ? [from] : [];
  let n = from?.byteLength ?? 0;
  while (n < want) {
    const { done, value } = await reader.read();
    if (done) return { head: concat(parts, n), done: true };
    parts.push(value);
    n += value.byteLength;
  }
  return { head: concat(parts, n), done: false };
}

function concat(parts: Uint8Array[], n: number): Uint8Array {
  const out = new Uint8Array(n);
  let off = 0;
  for (const p of parts) {
    out.set(p, off);
    off += p.byteLength;
  }
  return out;
}

/** A JPEG's header with the place it was taken blanked (lib/photoLocation.ts): reads on until the header is whole. */
async function withoutLocation(reader: ReadableStreamDefaultReader<Uint8Array>, start: Head): Promise<Head> {
  let h = start;
  for (;;) {
    const need = clearPhotoLocation(h.head);
    if (need === 0 || need > HEADER_MAX || h.done) return h;
    h = await readHead(reader, need, h.head);
  }
}

export async function putUpload(env: Env, fid: string, req: Request, meta: RequestMeta): Promise<{ file_id: string; size: number }> {
  const claims = await verifyUploadToken(env, req.headers.get('Authorization') ?? undefined, fid);
  const file = await getFile(env, fid);
  if (file === null || file.owner_id !== claims.sub) throw new AppError('upload.errTokenInvalid');
  if (file.status !== 'pending') throw new AppError('upload.errAlreadyUploaded');
  const declared = req.headers.get('Content-Length');
  const len = declared === null ? Number.NaN : Number(declared);
  if (!Number.isInteger(len) || len < 0) throw new AppError('upload.errLengthRequired');
  if (len > claims.max) throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: claims.max } });
  const ct = (req.headers.get('Content-Type') ?? '').split(';')[0]?.trim().toLowerCase() ?? '';
  if (ct !== claims.ct) throw new AppError('upload.errContentMismatch');
  if (req.body === null) throw new AppError('upload.errLengthRequired');

  const reader = (req.body as ReadableStream<Uint8Array>).getReader();
  const first = await readHead(reader, SNIFF_BYTES);
  if (!isAttachmentOnly(file.purpose) && sniff(first.head) !== claims.ct) {
    await reader.cancel();
    throw new AppError('upload.errContentMismatch');
  }
  const { head, done } = claims.ct === 'image/jpeg' ? await withoutLocation(reader, first) : first;
  // Fixed length: R2 needs it for streams, and it enforces that exactly `len` bytes arrive (no buffering).
  const { readable, writable } = new FixedLengthStream(len);
  const writer = writable.getWriter();
  const pump = (async () => {
    await writer.write(head);
    if (!done) {
      for (;;) {
        const r = await reader.read();
        if (r.done) break;
        await writer.write(r.value);
      }
    }
    await writer.close();
  })();
  let stored: R2Object | null;
  try {
    [, stored] = await Promise.all([
      pump,
      env.UNICOU_R2_FILES.put(file.r2_key, readable, {
        onlyIf: new Headers({ 'If-None-Match': '*' }),
        httpMetadata: { contentType: file.content_type },
      }),
    ]);
  } catch (e) {
    log('warn', { msg: 'upload.stream_failed', file_id: fid, err: e instanceof Error ? e.message : String(e) });
    throw new AppError('common.errValidation', { extra: { fields: { body: 'upload.validation.lengthMismatch' } } });
  }
  if (stored === null) throw new AppError('upload.errAlreadyUploaded'); // replayed PUT (carried over: If-None-Match: *)
  const db = createDb(env.UNICOU_DB);
  // The commit last: its count is the result.
  const res = await writeTogether(db, [
    auditInsert(db, {
      actorId: file.owner_id,
      courseId: file.course_id,
      action: 'file.upload',
      targetType: 'file',
      targetId: fid,
      details: { purpose: file.purpose, size: len },
      ...meta,
    }),
    db
      .update(files)
      .set({ status: 'committed', committedAt: now(), sizeBytes: len })
      .where(and(eq(files.id, fid), eq(files.status, 'pending'))),
  ]);
  if (writtenRows(res) === 0) {
    // This request stored the object, but its row is no longer waiting for one (the account was deleted meanwhile).
    await env.UNICOU_R2_FILES.delete(file.r2_key).catch(() => undefined);
    throw new AppError('upload.errAlreadyUploaded');
  }
  return { file_id: fid, size: len };
}

// ── downloads ───────────────────────────────────────────
const DRAWN_PURPOSES: readonly string[] = ['item_media', 'option_media', 'explanation'];

interface DownloadExtra {
  fid: string;
}

/** What the checks of `createDownloadUrl` need of the file, the viewer's place in its course, and the exams that use it. */
export const downloadRead = (db: Database, fid: string, userId: string) =>
  read(
    [
      fileStmt(db, fid),
      accessStmt(db, 'courses', sql`(SELECT ${files.courseId} FROM ${files} WHERE ${files.id} = ${fid})`, userId),
      fileItemsStmt(db, fid),
      sebFileActivitiesStmt(db, fid),
    ],
    ([[file], [member], items, sebActivities]) => ({ file: file ?? null, access: visibleAccess(member, userId), items, sebActivities }),
  );

/** `found`: read with the sign-in check; every check on it is made here, in this order. */
export async function createDownloadUrl(
  env: Env,
  userId: string,
  fid: string,
  found: ReturnType<ReturnType<typeof downloadRead>['of']>,
  req: SebRequest,
  exam: ExamScope | null = null,
) {
  const { file, access } = found;
  if (file === null || file.status !== 'committed') throw new AppError('upload.errNotAvailable');
  // Whose it is comes first: the exam-only refusal below would tell that somebody's file exists.
  if (file.purpose === 'set_media' && file.owner_id !== userId) throw new AppError('upload.errNotAvailable');
  // An exam-only session (docs/05-seb-api.md §4.2) reaches its exam's course's files only, so no question set's pictures.
  examCourseOnly(exam, file.course_id);
  if (file.purpose === 'set_media') return downloadUrlFor(env, userId, fid);
  if (file.course_id === null) throw new AppError('upload.errNotAvailable');
  if (access === null) throw new AppError('upload.errNotAvailable');
  const staff = access.role !== 'student';
  // Personal uploads (answers, homework) are visible to their owner and staff only.
  if ((file.purpose === 'answer_image' || file.purpose === 'assignment_submission') && !staff && file.owner_id !== userId)
    throw new AppError('upload.errNotAvailable');
  // T-EXAM-13: pictures and explanations of items drawn for other students only.
  if (!staff && DRAWN_PURPOSES.includes(file.purpose) && !(await fileDrawnFor(env, found.items, userId)))
    throw new AppError('upload.errNotAvailable');
  // SDD §22.45: pictures of a running exam that requires SEB are only handed out inside it. The signed URL that
  // follows is not checked again (image loaders send no SEB keys).
  if (!staff && DRAWN_PURPOSES.includes(file.purpose)) await assertSebFileAccess(env, found.sebActivities, userId, file.course_id, req);
  // A drawn item's picture is only needed while its question is on screen: the link is short-lived.
  return downloadUrlFor(
    env,
    userId,
    fid,
    DRAWN_PURPOSES.includes(file.purpose) ? POLICY.EXAM_PICTURE_TOKEN_TTL : POLICY.DOWNLOAD_TOKEN_TTL,
  );
}

/**
 * A 5-minute download URL, for a viewer the caller has already authorized (e.g. answer images embedded in
 * a group's my-response or a staff answer list, SDD §13.3).
 */
export async function downloadUrlFor(
  env: Env,
  userId: string,
  fid: string,
  ttlMs: number = POLICY.DOWNLOAD_TOKEN_TTL,
): Promise<{ url: string; expires_in: number }> {
  const ttl = ttlMs / 1000;
  const token = await signJwt(env.SECRET_KEY, 'download', userId, { fid } satisfies DownloadExtra, { ttlSeconds: ttl });
  return { url: `/api/v1/files/${fid}?t=${token}`, expires_in: ttl };
}

export function rfc5987(name: string): string {
  const ascii = name.replace(/[^\x20-\x7e]/g, '_').replace(/["\\]/g, '_');
  return `filename="${ascii}"; filename*=UTF-8''${encodeURIComponent(name)}`;
}

/**
 * `viewer`: the signed-in user making this request, when it presented credentials. A URL issued to someone else is then
 * refused (a leaked link is useless to other signed-in users); anonymous fetches still work with the URL alone, because
 * image widgets and the native byte loader do not send credentials (see routes/uploads.ts).
 */
export async function serveFile(
  env: Env,
  fid: string,
  token: string | undefined,
  viewer: string | undefined,
  waitUntil: (p: Promise<unknown>) => void,
): Promise<Response> {
  try {
    const claims = await verifyJwt<DownloadExtra>(env.SECRET_KEY, 'download', token ?? '');
    if (claims.fid !== fid) throw new AppError('upload.errNotAvailable');
    if (viewer !== undefined && claims.sub !== viewer) throw new AppError('upload.errNotAvailable');
  } catch (e) {
    if (e instanceof JwtError || e instanceof AppError) throw new AppError('upload.errNotAvailable');
    throw e;
  }
  return serveWithEdgeCopy(env, `r2-file/${fid}`, waitUntil, async () => {
    const file = await getFile(env, fid);
    if (file === null || file.status !== 'committed') throw new AppError('upload.errNotAvailable');
    const obj = await env.UNICOU_R2_FILES.get(file.r2_key);
    if (obj === null) throw new AppError('upload.errNotAvailable');
    const attachment = isAttachmentOnly(file.purpose);
    return {
      body: obj.body,
      headers: {
        'Content-Type': attachment ? 'application/octet-stream' : file.content_type,
        'Content-Length': String(obj.size),
        'Content-Disposition': `${attachment ? 'attachment' : 'inline'}; ${rfc5987(file.original_name ?? file.id)}`,
        'X-Content-Type-Options': 'nosniff',
        'Content-Security-Policy': 'sandbox',
      },
    };
  });
}

// ── cleanup (cron 17 * * * *) ───────────────────────────
/** Purposes whose files are only ever reached through `attachments`, a submission row or a feedback-first response. */
const REFERENCED_PURPOSES = ['assignment_submission', 'assignment_brief', 'announcement'] as const;

/**
 * SQL condition: an attachment, a submission or a feedback-first response (its originals and its revision, SDD §22.61) points at the file.
 * One set of every id in use, joined once: searching each submission's list for each file took minutes on a large school.
 * The lists are cut into words, not parsed as JSON, so ids in a damaged list still count and it cannot fail the run.
 */
const inUse = sql`EXISTS (SELECT 1 FROM (
  SELECT a.file_id FROM ${attachments} a
  UNION ALL SELECT s.file_id FROM ${assignmentSubmissions} s
  UNION ALL SELECT w.id FROM ${assignmentSubmissions} s, regexp_split_to_table(s.file_ids_json, '[^0-9A-Za-z_-]+') AS w(id)
  UNION ALL SELECT r.original_file_id FROM ${assignmentRevealReplies} r WHERE r.original_file_id IS NOT NULL
  UNION ALL SELECT w.id FROM ${assignmentRevealReplies} r, regexp_split_to_table(r.original_file_ids_json, '[^0-9A-Za-z_-]+') AS w(id)
  UNION ALL SELECT r.revision_file_id FROM ${assignmentRevealReplies} r WHERE r.revision_file_id IS NOT NULL
) used WHERE used.file_id = ${files.id})`;

/** Committed files of those purposes that nothing points at any more become `orphaned`. */
async function orphanUnreferenced(env: Env): Promise<void> {
  await createDb(env.UNICOU_DB)
    .update(files)
    .set({ status: 'orphaned' })
    .where(
      and(
        eq(files.status, 'committed'),
        inArray(files.purpose, [...REFERENCED_PURPOSES]),
        lt(files.committedAt, now() - POLICY.UNREFERENCED_FILE_TTL),
        not(inUse),
      ),
    );
}

/**
 * `orphaned` files of those purposes that something still points at are `committed` again: the row could not be deleted (a foreign key),
 * and the run would fail after the object was gone. Whoever drops a file on purpose removes the last row pointing at it in the same write.
 */
async function restoreInUse(env: Env): Promise<void> {
  await createDb(env.UNICOU_DB)
    .update(files)
    .set({ status: 'committed' })
    .where(and(eq(files.status, 'orphaned'), inArray(files.purpose, [...REFERENCED_PURPOSES]), isNotNull(files.committedAt), inUse));
}

const UUID_IN_TEXT = '[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}';

/**
 * Pictures of question sets (SDD §22.95), the CRON_BATCH_LIMIT oldest. One that a set of its owner shows, or that an AI tool's
 * change may still bring back, is looked at again after another UNREFERENCED_FILE_TTL (`committed_at` moves), so a round never
 * reads more than its batch; the others become `orphaned`. True when the batch was full.
 * Two statements: the rows are locked first (never waiting for a write that has them), then the sets are read anew. In one
 * statement the sets would be read as they were before the lock, and a merge of two accounts in between would lose pictures.
 */
async function orphanSetMedia(env: Env): Promise<boolean> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  // Most days none is that old: then this is all that is sent.
  const [due] = await db
    .select({ id: files.id })
    .from(files)
    .where(and(eq(files.purpose, 'set_media'), eq(files.status, 'committed'), lt(files.committedAt, t - POLICY.UNREFERENCED_FILE_TTL)))
    .limit(1);
  if (due === undefined) return false;
  const batch = 'unicou.set_media_batch';
  const [, res] = await runBatch(db, [
    raw(sql`SELECT set_config(${batch}, COALESCE((SELECT string_agg(o.id, ',') FROM (
        SELECT id FROM files WHERE purpose = 'set_media' AND status = 'committed' AND committed_at < ${t - POLICY.UNREFERENCED_FILE_TTL}::bigint
         ORDER BY committed_at LIMIT ${POLICY.CRON_BATCH_LIMIT} FOR UPDATE SKIP LOCKED) o), ''), TRUE)`),
    raw(sql`WITH old AS MATERIALIZED (
        SELECT id, owner_id FROM files WHERE id = ANY(string_to_array(current_setting(${batch}), ','))),
      owners AS MATERIALIZED (SELECT DISTINCT owner_id FROM old),
      used AS MATERIALIZED (
        SELECT p.id FROM owners JOIN ${questionSets} q ON q.owner_id = owners.owner_id CROSS JOIN LATERAL ${setFileIds(sql`q.items_json`)} AS p
        UNION
        SELECT m.id[1] FROM owners
          JOIN ${aiChanges} c ON c.actor_id = owners.owner_id AND c.target = 'question_set'
               AND c.created_at > ${toIso(t - POLICY.AI_CHANGE_RETENTION)}::timestamptz
          CROSS JOIN LATERAL regexp_matches(concat(c.before_json, c.after_json, c.undo_json), ${UUID_IN_TEXT}, 'g') AS m(id)),
      checked AS (SELECT old.id, EXISTS (SELECT 1 FROM used WHERE used.id = old.id) AS kept FROM old)
      UPDATE files SET status = CASE WHEN checked.kept THEN files.status ELSE 'orphaned' END,
                       committed_at = CASE WHEN checked.kept THEN ${t}::bigint ELSE files.committed_at END
        FROM checked WHERE files.id = checked.id`),
  ]);
  return writtenRows(res) >= POLICY.CRON_BATCH_LIMIT;
}

/** Drops the edge copies of files that are gone (lib/edgeCache.ts). */
export async function evictFiles(env: Env, ids: readonly string[]): Promise<void> {
  if (env.ENVIRONMENT !== 'test') await Promise.allSettled(ids.map((id) => caches.default.delete(internalCacheKey(`r2-file/${id}`))));
}

/**
 * Takes back uploads a failed request made for itself, rows and objects. Only rows still `pending`: the request may have seen an
 * error although its commit went through. Never throws; what it cannot finish the daily cleanup does.
 */
export async function dropPendingFiles(env: Env, ids: readonly string[]): Promise<void> {
  if (ids.length === 0) return;
  const db = createDb(env.UNICOU_DB);
  try {
    const rows = await db
      .update(files)
      .set({ status: 'orphaned' })
      .where(and(inList(files.id, ids), eq(files.status, 'pending')))
      .returning({ id: files.id, r2_key: files.r2Key });
    if (rows.length === 0) return;
    await env.UNICOU_R2_FILES.delete(rows.map((r) => r.r2_key));
    const gone = rows.map((r) => r.id);
    await db.delete(files).where(and(inList(files.id, gone), eq(files.status, 'orphaned')));
  } catch (e) {
    log('warn', { msg: 'upload.drop_pending_failed', count: ids.length, err: e instanceof Error ? e.message : String(e) });
  }
}

export async function cleanupFiles(env: Env): Promise<{ pending: number; orphaned: number; more: boolean }> {
  await orphanUnreferenced(env);
  await restoreInUse(env);
  const setMediaMore = await orphanSetMedia(env);
  const cutoff = now() - POLICY.PENDING_UPLOAD_TTL;
  const db = createDb(env.UNICOU_DB);
  const cols = { id: files.id, r2_key: files.r2Key };
  const [pending, orphaned] = await runBatch(db, [
    db
      .select(cols)
      .from(files)
      .where(and(eq(files.status, 'pending'), lt(files.createdAt, cutoff)))
      .limit(POLICY.CRON_BATCH_LIMIT + 1),
    db
      .select(cols)
      .from(files)
      .where(eq(files.status, 'orphaned'))
      .limit(POLICY.CRON_BATCH_LIMIT + 1),
  ]);
  const more = setMediaMore || pending.length > POLICY.CRON_BATCH_LIMIT || orphaned.length > POLICY.CRON_BATCH_LIMIT;
  const rows = [...pending.slice(0, POLICY.CRON_BATCH_LIMIT), ...orphaned.slice(0, POLICY.CRON_BATCH_LIMIT)];
  if (rows.length > 0) {
    await env.UNICOU_R2_FILES.delete(rows.map((r) => r.r2_key));
    await evictFiles(
      env,
      rows.map((r) => r.id),
    );
    await db.delete(files).where(
      and(
        inList(
          files.id,
          rows.map((r) => r.id),
        ),
        inArray(files.status, ['pending', 'orphaned']),
      ),
    );
  }
  return { pending: Math.min(pending.length, POLICY.CRON_BATCH_LIMIT), orphaned: Math.min(orphaned.length, POLICY.CRON_BATCH_LIMIT), more };
}
