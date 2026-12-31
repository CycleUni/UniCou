/**
 * Export jobs (T-ATT-07, T-GRD-05/06, T-LIVE-12; SDD §15). Request → export_jobs(queued) → UNICOU_EXPORT_QUEUE →
 * consumer streams rows into R2 (multipart) → done (7-day expiry) → download through the API only.
 * Status transitions are conditional UPDATEs, which also make redelivered queue messages harmless.
 */
import { notifyCourseChanged } from '../live/liveClient';
import { traceField } from '../../lib/requestId';
import { and, desc, eq, lt, lte, or, sql } from 'drizzle-orm';
import { createDb, type Database, exportJobs } from '../../db';
import { read } from '../../db/read';
import type { Env } from '../../env';
import { csvCell } from '../../lib/csv';
import { type Cursor, type Page, toPage } from '../../lib/cursor';
import { AppError } from '../../lib/errors';
import { uuidv7 } from '../../lib/ids';
import { log } from '../../lib/log';
import { inList } from '../../lib/sql';
import { POLICY } from '../../lib/policy';
import { R2MultipartWriter } from '../../lib/r2Multipart';
import { DAY, now } from '../../lib/time';
import { XlsxWriter } from '../../lib/xlsx';
import { viewerCacheKey } from '../../middleware/cache';
import { audit, auditInsert, type RequestMeta } from '../admin/audit';
import { oneWrite } from '../courses/oneWrite';
import { computeStatsRoute } from '../stats/stats';
import { assertActivityExportable, exportColumns, kindLabel, rowsFor, type ExportKind } from './generators';
import { uiLocale, type UiLocale } from '../../lib/localeText';
import { applyLayout } from './layouts';
import { encodeBig5 } from '../../lib/big5';
import { type ExportLayout, LAYOUT_KINDS, type LayoutKind } from '../../schemas/exports';
import { notify } from '../notify/inbox';
import { hasVersion } from '../exams/versions';

export interface ExportRow {
  id: string;
  course_id: string;
  requested_by: string;
  kind: ExportKind;
  format: 'csv' | 'xlsx';
  params_json: string;
  status: 'queued' | 'running' | 'done' | 'failed' | 'expired';
  r2_key: string | null;
  file_name: string | null;
  row_count: number | null;
  error_code: string | null;
  attempts: number;
  created_at: number;
  finished_at: number | null;
  expires_at: number | null;
}

/** `SELECT *` of export_jobs in its snake_case row shape. */
const exportCols = {
  id: exportJobs.id,
  course_id: exportJobs.courseId,
  requested_by: exportJobs.requestedBy,
  kind: exportJobs.kind,
  format: exportJobs.format,
  params_json: exportJobs.paramsJson,
  status: exportJobs.status,
  r2_key: exportJobs.r2Key,
  file_name: exportJobs.fileName,
  row_count: exportJobs.rowCount,
  error_code: exportJobs.errorCode,
  attempts: exportJobs.attempts,
  created_at: exportJobs.createdAt,
  finished_at: exportJobs.finishedAt,
  expires_at: exportJobs.expiresAt,
};

const asExportRow = (r: { kind: string; format: string } & Omit<ExportRow, 'kind' | 'format'>): ExportRow => r as ExportRow;

export const toExportJson = (r: Omit<ExportRow, 'course_id' | 'requested_by' | 'r2_key' | 'attempts'>) => ({
  id: r.id,
  kind: r.kind,
  format: r.format,
  params: JSON.parse(r.params_json) as unknown,
  status: r.status,
  file_name: r.file_name,
  row_count: r.row_count,
  error_code: r.error_code,
  created_at: r.created_at,
  finished_at: r.finished_at,
  expires_at: r.expires_at,
});

function stamp(ms: number): string {
  const d = new Date(ms + 8 * 3_600_000).toISOString();
  return `${d.slice(0, 10).replace(/-/g, '')}-${d.slice(11, 16).replace(':', '')}`;
}

/** `<course title>_<kind>_<YYYYMMDD-HHmm>.<ext>` (Taipei time). Path separators and control chars removed. */
export function exportFileName(courseTitle: string, kind: ExportKind, format: string, at: number, locale: UiLocale = 'zh-TW'): string {
  // eslint-disable-next-line no-control-regex
  const safe = courseTitle.replace(/[\\/:*?"<>|\u0000-\u001f]/g, '_').slice(0, 60);
  return `${safe}_${kindLabel(kind, locale)}_${stamp(at)}.${format}`;
}

/** RFC 6266 / 5987: ASCII fallback plus UTF-8 `filename*`. */
export function contentDisposition(name: string): string {
  const ascii = name.replace(/[^\x20-\x7e]/g, '_').replace(/["\\]/g, '_');
  return `attachment; filename="${ascii}"; filename*=UTF-8''${encodeURIComponent(name)}`;
}

export interface ExportParams {
  activity_id?: string | undefined;
  /** `exam_scores` only: the scores as one published version had them (SDD §22.58.5). */
  version_no?: number | undefined;
  /** A school format (grade exports only), as it was when the export was asked for. */
  layout?: ExportLayout | undefined;
  /** Set by the consumer: characters a Big5 file could not hold (written as `?`). */
  unencodable?: string[] | undefined;
}

function contentType(job: Pick<ExportRow, 'format' | 'params_json'>): string {
  if (job.format === 'xlsx') return 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet';
  const big5 = (JSON.parse(job.params_json) as ExportParams).layout?.encoding === 'big5';
  return `text/csv; charset=${big5 ? 'big5' : 'utf-8'}`;
}

// ── request / list / download ───────────────────────────
export async function requestExport(
  env: Env,
  courseId: string,
  actorId: string,
  input: { kind: ExportKind; format: 'csv' | 'xlsx'; params: ExportParams },
  meta: RequestMeta,
) {
  if (input.params.layout !== undefined && !(LAYOUT_KINDS as readonly string[]).includes(input.kind))
    throw new AppError('common.errValidation', { extra: { fields: { 'params.layout': 'exports.validation.layoutUnsupported' } } });
  if (input.kind === 'activity_result') await assertActivityExportable(env, courseId, input.params.activity_id);
  if (input.kind === 'exam_scores') await assertActivityExportable(env, courseId, input.params.activity_id, { examOnly: true });
  if (input.params.version_no !== undefined) {
    const no = input.params.version_no;
    const aid = input.params.activity_id ?? '';
    if (input.kind !== 'exam_scores' || !(await hasVersion(env, aid, no)))
      throw new AppError('common.errValidation', { extra: { fields: { 'params.version_no': 'exports.validation.versionMissing' } } });
  }
  const id = uuidv7();
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const paramsJson = JSON.stringify(input.params);
  await oneWrite(db, [
    db.insert(exportJobs).values({
      id,
      courseId,
      requestedBy: actorId,
      kind: input.kind,
      format: input.format,
      paramsJson,
      createdAt: t,
    }),
    auditInsert(db, {
      actorId,
      courseId,
      action: 'export.request',
      targetType: 'export',
      targetId: id,
      details: { kind: input.kind, format: input.format },
      ...meta,
    }),
  ]);
  await env.UNICOU_EXPORT_QUEUE.send({ type: 'export', job_id: id, ...traceField() }, { contentType: 'json' });
  return toExportJson({
    id,
    kind: input.kind,
    format: input.format,
    params_json: paramsJson,
    status: 'queued',
    file_name: null,
    row_count: null,
    error_code: null,
    created_at: t,
    finished_at: null,
    expires_at: null,
  });
}

/** Rides the sign-in check: use the answer only after the course role was checked. */
export function exportsRead(db: Database, courseId: string, q: { cursor?: Cursor | undefined; limit: number }) {
  const page = db
    .select(exportCols)
    .from(exportJobs)
    .where(
      and(
        eq(exportJobs.courseId, courseId),
        q.cursor
          ? or(
              sql`${exportJobs.createdAt} < ${q.cursor.k}`,
              and(sql`${exportJobs.createdAt} = ${q.cursor.k}`, lt(exportJobs.id, q.cursor.id)),
            )
          : undefined,
      ),
    )
    .orderBy(desc(exportJobs.createdAt), desc(exportJobs.id))
    .limit(q.limit + 1);
  return read([page], ([rows]): Page<ReturnType<typeof toExportJson>> =>
    toPage(rows.map(asExportRow), q.limit, (r) => r.created_at, toExportJson),
  );
}

/** The job of a download, which also names the course whose role is checked. Rides the sign-in check. */
export function exportJobRead(db: Database, id: string) {
  return read([db.select(exportCols).from(exportJobs).where(eq(exportJobs.id, id)).limit(1)], ([[row]]) => row);
}

export async function downloadExport(
  env: Env,
  found: ReturnType<ReturnType<typeof exportJobRead>['of']>,
  actorId: string,
  meta: RequestMeta,
): Promise<Response> {
  if (!found) throw new AppError('common.errNotFound');
  const job = asExportRow(found);
  if (job.status === 'expired' || (job.expires_at !== null && job.expires_at <= now())) throw new AppError('export.errExpired');
  if (job.status !== 'done' || job.r2_key === null) throw new AppError('export.errNotReady');
  const obj = await env.UNICOU_R2_EXPORTS.get(job.r2_key);
  if (obj === null) throw new AppError('export.errExpired');
  await audit(env, { actorId, courseId: job.course_id, action: 'export.download', targetType: 'export', targetId: job.id, ...meta });
  return new Response(obj.body, {
    headers: {
      'Content-Type': contentType(job),
      'Content-Disposition': contentDisposition(job.file_name ?? `export.${job.format}`),
      'Cache-Control': 'private, no-store',
    },
  });
}

// ── consumer ────────────────────────────────────────────
async function generate(
  env: Env,
  job: ExportRow,
  writer: R2MultipartWriter,
  locale: UiLocale,
): Promise<{ rows: number; unencodable: string[] }> {
  const params = JSON.parse(job.params_json) as ExportParams & { activity_id?: string };
  const layout = params.layout;
  const source = rowsFor(env, job.course_id, job.kind, params, { note: layout === undefined, locale });
  const batches =
    layout === undefined ? source : applyLayout(source, await exportColumns(env, job.course_id, job.kind as LayoutKind, locale), layout);
  let rows = 0;
  if (job.format === 'csv') {
    const encoding = layout?.encoding ?? 'utf-8-bom';
    const missing = new Set<string>();
    const utf8 = new TextEncoder();
    const encode = (s: string) => (encoding === 'big5' ? encodeBig5(s, missing) : utf8.encode(s));
    if (encoding === 'utf-8-bom') await writer.write(utf8.encode('\uFEFF'));
    for await (const batch of batches) {
      rows += batch.length;
      if (batch.length > 0) await writer.write(encode(batch.map((r) => r.map(csvCell).join(',')).join('\r\n') + '\r\n'));
    }
    return { rows, unencodable: [...missing].slice(0, 50) };
  }
  const x = new XlsxWriter();
  for await (const batch of batches) {
    rows += batch.length;
    x.addRows(batch);
    for (const chunk of x.drain()) await writer.write(chunk);
  }
  x.finish();
  for (const chunk of x.drain()) await writer.write(chunk);
  return { rows, unencodable: [] };
}

export async function processExport(env: Env, jobId: string, attempt: number): Promise<'done' | 'skip' | 'retry'> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const [claimedRow] = await db
    .update(exportJobs)
    .set({ status: 'running', attempts: sql`${exportJobs.attempts} + 1` })
    .where(and(eq(exportJobs.id, jobId), eq(exportJobs.status, 'queued')))
    .returning({
      ...exportCols,
      course_title: sql<string | null>`(SELECT c.title FROM courses c WHERE c.id = ${exportJobs.courseId})`,
      // The file is generated in the requesting operator's locale, read from their account at generation time.
      locale: sql<string | null>`(SELECT u.locale FROM users u WHERE u.id = ${exportJobs.requestedBy})`,
    });
  // Only `queued` is claimable: another consumer is running it, or it is done / failed / expired, so a redelivery is a
  // no-op. A consumer that crashed mid-run leaves `running`, which cleanup marks failed (EXPORT_STUCK_AFTER).
  if (!claimedRow) return 'skip';
  const claimed = asExportRow(claimedRow);
  const locale = uiLocale(claimedRow.locale);
  const key = `exports/${claimed.course_id}/${jobId}.${claimed.format}`;
  const writer = new R2MultipartWriter(env.UNICOU_R2_EXPORTS, key, contentType(claimed));
  try {
    const { rows, unencodable } = await generate(env, claimed, writer, locale);
    await writer.finish();
    const params = JSON.parse(claimed.params_json) as ExportParams;
    await db
      .update(exportJobs)
      .set({
        status: 'done',
        r2Key: key,
        fileName: exportFileName(claimedRow.course_title ?? 'course', claimed.kind, claimed.format, t, locale),
        rowCount: rows,
        ...(unencodable.length > 0 ? { paramsJson: JSON.stringify({ ...params, unencodable }) } : {}),
        finishedAt: now(),
        expiresAt: now() + POLICY.EXPORT_RETENTION_DAYS * DAY,
      })
      .where(and(eq(exportJobs.id, jobId), eq(exportJobs.status, 'running')));
    await notifyCourseChanged(env, claimed.course_id, { scope: 'exports', audience: `user:${claimed.requested_by}`, id: jobId });
    // Notification center: tell the requester the file is ready (the claim above runs this once; dedupe backs it up).
    await notify(env, claimed.requested_by, {
      kind: 'export_done',
      courseId: claimed.course_id,
      courseTitle: claimedRow.course_title,
      refId: jobId,
      text: { template: 'export_done', exportKind: claimed.kind },
      dedupeKey: `export_done:${jobId}`,
    });
    return 'done';
  } catch (e) {
    await writer.abort();
    const code = e instanceof AppError ? e.code : 'common.errInternal';
    log('error', { msg: 'export.failed', job_id: jobId, attempt, code, err: e instanceof Error ? e.message : String(e) });
    // Domain errors will not fix themselves; transient ones retry until QUEUE_MAX_RETRIES.
    if (e instanceof AppError || attempt >= POLICY.QUEUE_MAX_RETRIES) {
      await db.update(exportJobs).set({ status: 'failed', errorCode: code, finishedAt: now() }).where(eq(exportJobs.id, jobId));
      await notifyCourseChanged(env, claimed.course_id, { scope: 'exports', audience: `user:${claimed.requested_by}`, id: jobId });
      return 'done';
    }
    await db
      .update(exportJobs)
      .set({ status: 'queued' })
      .where(and(eq(exportJobs.id, jobId), eq(exportJobs.status, 'running')));
    return 'retry';
  }
}

/** Background stats (SDD §12.2 #6): compute and put under the same viewer cache key the route reads. */
export async function enqueueStatsWarm(env: Env, m: { routeId: string; courseId: string; statsRev: number; url: string }): Promise<void> {
  await env.UNICOU_EXPORT_QUEUE.send({ type: 'stats_warm', ...traceField(), ...m }, { contentType: 'json' });
}

export async function processStatsWarm(env: Env, m: { routeId: string; courseId: string; statsRev: number; url: string }): Promise<void> {
  const search = new URL(m.url).searchParams;
  const body = await computeStatsRoute(env, m.routeId, m.courseId, search);
  if (body === null) return;
  const key = viewerCacheKey(m.routeId, m.courseId, m.statsRev, { staff: true, userId: '' }, search);
  await caches.default.put(
    key,
    new Response(JSON.stringify(body), {
      headers: { 'Content-Type': 'application/json', 'Cache-Control': `public, max-age=${POLICY.STATS_CACHE_TTL_SECONDS}` },
    }),
  );
}

/** Cleanup cron: done jobs past expiry → expired + delete the object (R2 lifecycle is the backstop). */
export async function expireExports(env: Env): Promise<number> {
  const db = createDb(env.UNICOU_DB);
  const results = await db
    .select({ id: exportJobs.id, r2_key: exportJobs.r2Key })
    .from(exportJobs)
    .where(and(eq(exportJobs.status, 'done'), lte(exportJobs.expiresAt, now())))
    .limit(POLICY.CRON_BATCH_LIMIT);
  if (results.length === 0) return 0;
  // The objects first: should this stop here, the jobs are still `done` and the next run takes them again.
  await env.UNICOU_R2_EXPORTS.delete(results.map((r) => r.r2_key as string));
  await db
    .update(exportJobs)
    .set({ status: 'expired' })
    .where(
      and(
        inList(
          exportJobs.id,
          results.map((r) => r.id),
        ),
        eq(exportJobs.status, 'done'),
      ),
    );
  return results.length;
}
