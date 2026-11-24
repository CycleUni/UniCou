/**
 * Two-step uploads (C-SYS-04; SDD §13, 承襲 UniBooks). 1) POST /uploads checks role, purpose, type and size,
 * creates a `pending` row with a server-chosen R2 key and returns an upload token bound to user, file,
 * content type and max bytes. 2) PUT /uploads/{fid} streams the body to R2 with a fixed length, sniffs the
 * first bytes, writes once (If-None-Match: *) and commits. Downloads use 5-minute download tokens.
 */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { JwtError, signJwt, verifyJwt } from '../../lib/jwt';
import { log } from '../../lib/log';
import { sniff, SNIFF_BYTES } from '../../lib/media';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { auditStmt, type RequestMeta } from '../admin/audit';
import { loadCourseAccess, type CourseRole } from '../courses/membership';

export type Purpose =
  'item_media' | 'option_media' | 'answer_image' | 'announcement' | 'assignment_submission' | 'assignment_brief' | 'explanation';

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
  status: 'pending' | 'committed' | 'orphaned';
  created_at: number;
  committed_at: number | null;
}

export async function getFile(env: Env, id: string): Promise<FileRow | null> {
  return env.DB.prepare(`SELECT * FROM files WHERE id = ?`).bind(id).first<FileRow>();
}

// ── 1) ticket ───────────────────────────────────────────
export async function createUpload(
  env: Env,
  userId: string,
  input: { purpose: Purpose; course_id: string; content_type: string; size: number; name?: string | undefined },
) {
  const rule = PURPOSES[input.purpose];
  const access = await loadCourseAccess(env, input.course_id, userId);
  if (access === null) throw new AppError('common.errNotFound');
  if (!rule.roles.includes(access.role)) throw new AppError('common.errForbidden');
  const ct = input.content_type.toLowerCase();
  if (rule.types !== null && !rule.types.includes(ct)) throw new AppError('upload.errTypeNotAllowed');
  const max = rule.maxBytes(ct);
  if (input.size > max) throw new AppError('common.errPayloadTooLarge', { extra: { max_bytes: max } });

  const id = uuidv7();
  const t = now();
  await env.DB.prepare(
    `INSERT INTO files (id, owner_id, course_id, purpose, r2_key, content_type, size_bytes, original_name, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)`,
  )
    .bind(
      id,
      userId,
      input.course_id,
      input.purpose,
      `c/${input.course_id}/${input.purpose}/${id}`,
      ct,
      input.size,
      input.name?.slice(0, 200) ?? null,
      t,
    )
    .run();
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

/** Read until at least SNIFF_BYTES are available (or the body ends). */
async function readHead(reader: ReadableStreamDefaultReader<Uint8Array>): Promise<{ head: Uint8Array; done: boolean }> {
  const parts: Uint8Array[] = [];
  let n = 0;
  while (n < SNIFF_BYTES) {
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
  const { head, done } = await readHead(reader);
  if (!isAttachmentOnly(file.purpose) && sniff(head) !== claims.ct) {
    await reader.cancel();
    throw new AppError('upload.errContentMismatch');
  }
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
      env.R2_FILES.put(file.r2_key, readable, {
        onlyIf: new Headers({ 'If-None-Match': '*' }),
        httpMetadata: { contentType: file.content_type },
      }),
    ]);
  } catch (e) {
    log('warn', { msg: 'upload.stream_failed', file_id: fid, err: e instanceof Error ? e.message : String(e) });
    throw new AppError('common.errValidation', { extra: { fields: { body: 'upload.validation.lengthMismatch' } } });
  }
  if (stored === null) throw new AppError('upload.errAlreadyUploaded'); // replayed PUT (承襲: If-None-Match: *)
  const [res] = await env.DB.batch([
    env.DB.prepare(`UPDATE files SET status = 'committed', committed_at = ?, size_bytes = ? WHERE id = ? AND status = 'pending'`).bind(
      now(),
      len,
      fid,
    ),
    auditStmt(env, {
      actorId: file.owner_id,
      courseId: file.course_id,
      action: 'file.upload',
      targetType: 'file',
      targetId: fid,
      details: { purpose: file.purpose, size: len },
      ...meta,
    }),
  ]);
  if ((res?.meta.changes ?? 0) === 0) throw new AppError('upload.errAlreadyUploaded');
  return { file_id: fid, size: len };
}

// ── downloads ───────────────────────────────────────────
interface DownloadExtra {
  fid: string;
}

export async function createDownloadUrl(env: Env, userId: string, fid: string) {
  const file = await getFile(env, fid);
  if (file === null || file.status !== 'committed' || file.course_id === null) throw new AppError('upload.errNotAvailable');
  const access = await loadCourseAccess(env, file.course_id, userId);
  if (access === null) throw new AppError('upload.errNotAvailable');
  const staff = access.role !== 'student';
  // Personal uploads (answers, homework) are visible to their owner and staff only.
  if ((file.purpose === 'answer_image' || file.purpose === 'assignment_submission') && !staff && file.owner_id !== userId)
    throw new AppError('upload.errNotAvailable');
  return downloadUrlFor(env, userId, fid);
}

/**
 * A 5-minute download URL, for a viewer the caller has already authorised (e.g. answer images embedded in
 * a group's my-response or a staff answer list, SDD §13.3).
 */
export async function downloadUrlFor(env: Env, userId: string, fid: string): Promise<{ url: string; expires_in: number }> {
  const ttl = POLICY.DOWNLOAD_TOKEN_TTL / 1000;
  const token = await signJwt(env.SECRET_KEY, 'download', userId, { fid } satisfies DownloadExtra, { ttlSeconds: ttl });
  return { url: `/api/v1/files/${fid}?t=${token}`, expires_in: ttl };
}

export function rfc5987(name: string): string {
  const ascii = name.replace(/[^\x20-\x7e]/g, '_').replace(/["\\]/g, '_');
  return `filename="${ascii}"; filename*=UTF-8''${encodeURIComponent(name)}`;
}

export async function serveFile(env: Env, fid: string, token: string | undefined): Promise<Response> {
  try {
    const claims = await verifyJwt<DownloadExtra>(env.SECRET_KEY, 'download', token ?? '');
    if (claims.fid !== fid) throw new AppError('upload.errNotAvailable');
  } catch (e) {
    if (e instanceof JwtError || e instanceof AppError) throw new AppError('upload.errNotAvailable');
    throw e;
  }
  const file = await getFile(env, fid);
  if (file === null || file.status !== 'committed') throw new AppError('upload.errNotAvailable');
  const obj = await env.R2_FILES.get(file.r2_key);
  if (obj === null) throw new AppError('upload.errNotAvailable');
  const attachment = isAttachmentOnly(file.purpose);
  return new Response(obj.body, {
    headers: {
      'Content-Type': attachment ? 'application/octet-stream' : file.content_type,
      'Content-Length': String(obj.size),
      'Content-Disposition': `${attachment ? 'attachment' : 'inline'}; ${rfc5987(file.original_name ?? file.id)}`,
      'Cache-Control': 'private, max-age=300',
      'X-Content-Type-Options': 'nosniff',
      'Content-Security-Policy': 'sandbox',
    },
  });
}

// ── cleanup (cron 17 * * * *) ───────────────────────────
export async function cleanupFiles(env: Env): Promise<{ pending: number; orphaned: number }> {
  const cutoff = now() - POLICY.PENDING_UPLOAD_TTL;
  const [pending, orphaned] = await env.DB.batch([
    env.DB.prepare(`SELECT id, r2_key FROM files WHERE status = 'pending' AND created_at < ? LIMIT ?`).bind(
      cutoff,
      POLICY.CRON_BATCH_LIMIT,
    ),
    env.DB.prepare(`SELECT id, r2_key FROM files WHERE status = 'orphaned' LIMIT ?`).bind(POLICY.CRON_BATCH_LIMIT),
  ]);
  const rows = [
    ...((pending?.results ?? []) as { id: string; r2_key: string }[]),
    ...((orphaned?.results ?? []) as { id: string; r2_key: string }[]),
  ];
  if (rows.length > 0) {
    await env.R2_FILES.delete(rows.map((r) => r.r2_key));
    await env.DB.prepare(`DELETE FROM files WHERE id IN (SELECT value FROM json_each(?)) AND status IN ('pending', 'orphaned')`)
      .bind(JSON.stringify(rows.map((r) => r.id)))
      .run();
  }
  return { pending: pending?.results.length ?? 0, orphaned: orphaned?.results.length ?? 0 };
}
