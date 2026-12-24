/** The body of a question import: read once, capped, for the course import and personal question sets. */
import type { Context } from 'hono';
import type { AppEnv } from '../env';
import { readCapped } from '../lib/body';
import { AppError } from '../lib/errors';
import { issuesToFields, validationError } from '../middleware/validate';
import { questionImportBody } from '../schemas/activities';
import { questionTemplate, type ImportFormat } from '../services/activities/questionImport';
import { isSheetBundle } from '../services/activities/sheetBundle';

const JSON_TYPE = /^application\/json\b/i;
const QTI_TYPE = /^(application\/(zip|x-zip-compressed|xml)|text\/xml)\b/i;
const SHEET_TYPE =
  /^(text\/(csv|plain)|application\/(octet-stream|vnd\.openxmlformats-officedocument\.spreadsheetml\.sheet|vnd\.ms-excel))\b/i;

export interface QuestionFile {
  bytes: Uint8Array;
  format: ImportFormat;
}

/** The raw body and, for a JSON request, what it holds; the size cap depends on whether it is a QTI package. */
export async function readUpload(
  c: Context<AppEnv>,
  max: { sheet: number; qti: number },
): Promise<{ bytes: Uint8Array; json: { value: unknown } | null }> {
  const ct = c.req.header('content-type') ?? '';
  const bytes = await readCapped(c.req.raw, QTI_TYPE.test(ct) ? max.qti : max.sheet);
  if (!JSON_TYPE.test(ct)) return { bytes, json: null };
  try {
    return { bytes, json: { value: JSON.parse(new TextDecoder().decode(bytes)) } };
  } catch {
    throw validationError({ _: 'common.validation.invalidJson' });
  }
}

/** A raw file's format by its Content-Type (and zip contents for sheet bundles); 415 for anything else. */
export function rawFile(c: Context<AppEnv>, bytes: Uint8Array): QuestionFile {
  const ct = c.req.header('content-type') ?? '';
  const qti = QTI_TYPE.test(ct);
  if (!qti && !SHEET_TYPE.test(ct)) throw new AppError('common.errUnsupportedMediaType');
  if (bytes.byteLength === 0) throw validationError({ _: 'qimport.validation.fileEmpty' });
  const format: ImportFormat = qti ? (isSheetBundle(bytes) ? 'bundle' : 'qti') : 'sheet';
  return { bytes, format };
}

/** The raw file (text/csv, an xlsx type or application/octet-stream; QTI or a zip of sheets as application/zip or application/xml) or JSON `{csv}`. */
export async function readQuestionFile(c: Context<AppEnv>, max: { sheet: number; qti: number }): Promise<QuestionFile> {
  const { bytes, json } = await readUpload(c, max);
  if (json === null) return rawFile(c, bytes);
  const r = questionImportBody.safeParse(json.value);
  if (!r.success) throw validationError(issuesToFields(r.error.issues));
  return { bytes: new TextEncoder().encode(r.data.csv), format: 'sheet' };
}

export function sendTemplate(c: Context<AppEnv>, format: 'csv' | 'xlsx', lang: 'zh' | 'en'): Response {
  const t = questionTemplate(format, lang);
  c.header('Content-Type', t.type);
  c.header('Content-Disposition', `attachment; filename="${t.name}"`);
  c.header('Cache-Control', 'private, max-age=3600');
  return c.body(typeof t.body === 'string' ? t.body : (t.body.buffer as ArrayBuffer));
}
