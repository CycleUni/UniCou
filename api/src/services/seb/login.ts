/**
 * Signing the student in inside Safe Exam Browser or Take a Test (docs/05-seb-api.md §4). Both start with an empty
 * cookie jar, so without this the student types their password again in the exam browser. Instead the student's
 * "open in SEB" makes a row here, and the exam's start URL carries `?exam_login=<code>`, the code derived from that
 * row's id; the exam page trades it once for a session.
 *
 * The start URL is part of SEB's settings, so the Config Key of a file that carries a code is that file's own: the
 * row keeps it, and the gate accepts it for that student while the exam's settings stay as they were.
 *
 * Where the file cannot carry a code (the Browser Exam Key must match: a teacher's BEK is made from one fixed file, and
 * a per-student start URL would change it), or the code has run out, the student types a short code instead (§4.3),
 * shown by the app on their own signed-in device. Either kind lives SEB_LOGIN_TTL, works once, retires the student's
 * older codes for the exam, and starts an exam-only session (examScope.ts), never an ordinary one.
 */
import { and, desc, eq, gt, isNotNull, isNull, sql, type SQL } from 'drizzle-orm';
import type { Env } from '../../env';
import { sebDb, sebLogins } from '../../db/seb';
import { derivedHmacKey, fromBase64Url, hmacSign, randomBytes, requireSecret, timingSafeEqual, toBase64Url } from '../../lib/crypto';
import { uuidv7 } from '../../lib/ids';
import { POLICY } from '../../lib/policy';
import { now } from '../../lib/time';
import { AppError } from '../../lib/errors';
import { outcomeGuard } from '../../middleware/rateLimit';
import { audit, type RequestMeta } from '../admin/audit';
import { assertUsable, type SessionResult } from '../accounts/auth';
import { issueSession, type ClientKind } from '../accounts/sessions';
import { findUserById } from '../accounts/users';
import { activityCourseId, loadCourseAccess } from '../courses/membership';
import { writeTogether } from '../activities/statements';
import { loadSettings, type SebSettings } from './settings';
import { examSessionScope } from './examSession';

const INFO = 'seb-login-v1';
const SHORT_INFO = 'seb-short-login-v1';
/** The query parameter the code travels in. */
export const LOGIN_PARAM = 'exam_login';
/** How long an isolate trusts its copy of a student's latest key before reading it again. */
const KEY_CACHE_MS = 30_000;

const mac = async (env: Env, id: string) => toBase64Url(await hmacSign(await derivedHmacKey(requireSecret(env.SECRET_KEY), INFO), id));

/** The code for a login row: `el1.<id>.<mac>`. Always the same for one row, so a file fetched twice is the same file. */
export async function loginCode(env: Env, id: string): Promise<string> {
  return `el1.${id}.${await mac(env, id)}`;
}

/** The row id a code names, when the code is ours. */
export async function readLoginCode(env: Env, code: string): Promise<string | null> {
  const parts = code.split('.');
  const [v, id, tag] = parts;
  if (parts.length !== 3 || v !== 'el1' || !id || !tag) return null;
  try {
    return timingSafeEqual(fromBase64Url(tag), fromBase64Url(await mac(env, id))) ? id : null;
  } catch {
    return null;
  }
}

/**
 * Can this exam's settings file carry a code? Not when the teacher's template is used as it is (its start URL is
 * theirs), and not when the Browser Exam Key must match: a teacher's BEK list is made from one fixed file.
 */
export const embedsLogin = (s: SebSettings): boolean =>
  !(s.options.use_template_as_is === true && s.templateXml !== null) && (s.verify === 'config_key' || s.verify === 'either');

/** A new code row for the student, retiring their older unused codes for this exam in the same batch. */
export async function createLogin(env: Env, s: SebSettings, userId: string, shortHash: string | null = null): Promise<string> {
  const id = uuidv7();
  const at = now();
  const db = sebDb(env.UNICOU_DB);
  // The UPDATE cannot see the row added next to it: both read the table as it was.
  await writeTogether(db, [
    db
      .update(sebLogins)
      .set({ usedAt: at })
      .where(and(eq(sebLogins.activityId, s.activityId), eq(sebLogins.userId, userId), isNull(sebLogins.usedAt))),
    db.insert(sebLogins).values({ id, activityId: s.activityId, userId, configKey: null, createdAt: at, shortHash }),
  ]);
  return id;
}

/** Letters and digits that cannot be read as one another (no 0/O, 1/I/L). */
const SHORT_ALPHABET = 'ABCDEFGHJKMNPQRSTUVWXYZ23456789';
const SHORT_LEN = 8;

/** A short code as typed: case, spaces and dashes do not matter; null when it cannot be one. */
export function normalizeShortCode(code: string): string | null {
  const c = code.toUpperCase().replace(/[\s-]/g, '');
  return new RegExp(`^[${SHORT_ALPHABET}]{${SHORT_LEN}}$`).test(c) ? c : null;
}

const shortHashOf = async (env: Env, activityId: string, code: string) =>
  toBase64Url(await hmacSign(await derivedHmacKey(requireSecret(env.SECRET_KEY), SHORT_INFO), `${activityId}:${code}`));

/** Bytes at or past this are skipped: 256 is not a multiple of the alphabet's 31 letters, 248 is (8 × 31). */
const SHORT_LIMIT = 256 - (256 % SHORT_ALPHABET.length);

/** A short code from random bytes, each letter equally likely (rejection sampling); null when they run out first. */
export function shortCodeFrom(bytes: Uint8Array): string | null {
  let code = '';
  for (const b of bytes) {
    if (b >= SHORT_LIMIT) continue;
    code += SHORT_ALPHABET.charAt(b % SHORT_ALPHABET.length);
    if (code.length === SHORT_LEN) return code;
  }
  return null;
}

/** A short code for the student to type in the exam browser: `ABCD-EFGH`. Only its hash is kept. */
export async function createShortLogin(env: Env, s: SebSettings, userId: string): Promise<string> {
  let code: string | null = null;
  while (code === null) code = shortCodeFrom(randomBytes(2 * SHORT_LEN));
  await createLogin(env, s, userId, await shortHashOf(env, s.activityId, code));
  return `${code.slice(0, 4)}-${code.slice(4)}`;
}

/**
 * The key of the file actually handed out, and the fingerprint of the settings it was made from: the class-wide Config
 * Key (settings.ts configKeyFor), which changes only when the file's content does.
 */
export async function setLoginKey(env: Env, id: string, configKey: string, settingsKey: string): Promise<void> {
  await sebDb(env.UNICOU_DB).update(sebLogins).set({ configKey, settingsKey, fetchedAt: now() }).where(eq(sebLogins.id, id));
}

export async function loginRow(env: Env, id: string) {
  const [row] = await sebDb(env.UNICOU_DB).select().from(sebLogins).where(eq(sebLogins.id, id));
  return row ?? null;
}

// The key of one student's latest launch, per isolate; read again when it did not match or after KEY_CACHE_MS.
const keyCache = new Map<string, { keys: string[]; at: number }>();

/**
 * The Config Key of this student's latest settings file for the exam's current file content (docs/05-seb-api.md §2.5),
 * [settingsKey] being the class-wide Config Key of the current settings: a save that changes the file retires every
 * student's file, one that does not (a network range, a proctor password) keeps them. Fetching a newer launch's file
 * retires the older one. Only the key is kept, never the file.
 */
export async function launchKeys(env: Env, s: SebSettings, userId: string, fresh: boolean, settingsKey: string): Promise<string[]> {
  const id = `${s.activityId}|${userId}|${settingsKey}`;
  const hit = keyCache.get(id);
  if (hit !== undefined && !fresh && now() - hit.at < KEY_CACHE_MS) return hit.keys;
  const rows = await sebDb(env.UNICOU_DB)
    .select({ k: sebLogins.configKey })
    .from(sebLogins)
    .where(
      and(
        eq(sebLogins.activityId, s.activityId),
        eq(sebLogins.userId, userId),
        eq(sebLogins.settingsKey, settingsKey),
        isNotNull(sebLogins.configKey),
      ),
    )
    .orderBy(desc(sebLogins.createdAt), desc(sebLogins.id)) // the id is time-ordered (uuidv7): two launches in the same millisecond
    .limit(1);
  const keys = rows.map((r) => r.k).filter((k): k is string => k !== null);
  if (keyCache.size > 500) keyCache.clear();
  keyCache.set(id, { keys, at: now() });
  return keys;
}

/**
 * Marks a code used, once and in time; the row when this call is the one that used it. One conditional UPDATE, so of
 * two requests with the same code at the same moment only one gets the row. In time: SEB_LOGIN_TTL from the download of
 * the file that carries it (a wait at SEB's start does not use it up), else from when it was made.
 */
async function useLoginWhere(env: Env, which: SQL | undefined) {
  const at = now();
  const [row] = await sebDb(env.UNICOU_DB)
    .update(sebLogins)
    .set({ usedAt: at })
    .where(
      and(which, isNull(sebLogins.usedAt), gt(sql`coalesce(${sebLogins.fetchedAt}, ${sebLogins.createdAt})`, at - POLICY.SEB_LOGIN_TTL)),
    )
    .returning();
  return row ?? null;
}

export const useLogin = (env: Env, id: string) => useLoginWhere(env, and(eq(sebLogins.id, id), isNull(sebLogins.shortHash)));

/**
 * POST /seb/login: the exam page inside SEB or Take a Test trades the code from its start URL for an exam-only session.
 * POST /seb/short-login does the same with a short code (§4.3). The code works once and for a short while, and only
 * while the student is still a student of the course and the exam still uses SEB or Take a Test and has time left. The
 * session counts as signed in long ago, and is good for that exam only (examScope.ts).
 */
export async function exchangeLogin(
  env: Env,
  input: { code: string; client: ClientKind; deviceLabel?: string | undefined },
  meta: RequestMeta,
): Promise<SessionResult> {
  const id = await readLoginCode(env, input.code);
  if (id === null) throw refused();
  return startExamSession(env, await useLogin(env, id), input, meta);
}

export async function exchangeShortLogin(
  env: Env,
  input: { activityId: string; code: string; client: ClientKind; deviceLabel?: string | undefined },
  meta: RequestMeta,
): Promise<SessionResult> {
  // Wrong codes for one exam share a budget (a guesser cannot try codes until one fits); only failures are written.
  const guard = outcomeGuard(env, 'seb-short-fail', POLICY.SEB_SHORT_LOGIN_FAIL_LIMIT, input.activityId);
  await guard.check();
  const code = normalizeShortCode(input.code);
  const row =
    code === null
      ? null
      : await useLoginWhere(
          env,
          and(eq(sebLogins.activityId, input.activityId), eq(sebLogins.shortHash, await shortHashOf(env, input.activityId, code))),
        );
  if (row === null) {
    await guard.fail();
    throw refused();
  }
  return startExamSession(env, row, input, meta);
}

const refused = () => new AppError('common.errUnauthorized', { extra: { reason: 'seb.login' } });

async function startExamSession(
  env: Env,
  row: { activityId: string; userId: string } | null,
  input: { client: ClientKind; deviceLabel?: string | undefined },
  meta: RequestMeta,
): Promise<SessionResult> {
  if (row === null) throw refused();
  const s = await loadSettings(env, row.activityId);
  const courseId = await activityCourseId(env, row.activityId);
  if (s === null || (s.mode === 'off' && s.tat.mode === 'off') || courseId === null) throw refused();
  const access = await loadCourseAccess(env, courseId, row.userId);
  if (access?.role !== 'student') throw refused();
  const user = await findUserById(env, row.userId);
  if (user === null) throw refused();
  assertUsable(user);
  const t = now();
  const exam = await examSessionScope(env, row.activityId, user.id, t, t);
  if (exam === null) throw new AppError('auth.errExamSessionEnded');
  const session = await issueSession(env, user.id, user.token_version, input.client, {
    deviceLabel: input.deviceLabel ?? null,
    authTime: 1,
    exam,
  });
  await audit(env, {
    actorId: user.id,
    courseId,
    action: 'auth.exam_login',
    targetType: 'activity',
    targetId: row.activityId,
    ...meta,
  });
  return { session, user };
}
