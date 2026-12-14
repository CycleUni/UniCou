/**
 * Signing the student in inside Safe Exam Browser or Take a Test (docs/05-seb-api.md §4). Both start with an empty
 * cookie jar, so without this the student types their password again in the exam browser. Instead the student's
 * "open in SEB" makes a row here, and the exam's start URL carries `?exam_login=<code>`, the code derived from that
 * row's id; the exam page trades it once for a session.
 *
 * The start URL is part of SEB's settings, so the Config Key of a file that carries a code is that file's own: the
 * row keeps it, and the gate accepts it for that student while the exam's settings stay as they were.
 */
import { and, desc, eq, gt, isNotNull, isNull, sql } from 'drizzle-orm';
import type { Env } from '../../env';
import { sebDb, sebLogins } from '../../db/seb';
import { derivedHmacKey, fromBase64Url, hmacSign, requireSecret, timingSafeEqual, toBase64Url } from '../../lib/crypto';
import { uuidv7 } from '../../lib/ids';
import { now } from '../../lib/time';
import { AppError } from '../../lib/errors';
import { audit, type RequestMeta } from '../admin/audit';
import { assertUsable, type SessionResult } from '../accounts/auth';
import { issueSession, type ClientKind } from '../accounts/sessions';
import { findUserById } from '../accounts/users';
import { activityCourseId, loadCourseAccess } from '../courses/membership';
import { loadSettings, type SebSettings } from './settings';

const INFO = 'seb-login-v1';
/** How long the code may wait to be used: SEB has to be started and the file fetched in between. */
export const LOGIN_TTL_MS = 15 * 60_000;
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

export async function createLogin(env: Env, s: SebSettings, userId: string): Promise<string> {
  const id = uuidv7();
  await sebDb(env.UNICOU_DB)
    .insert(sebLogins)
    .values({ id, activityId: s.activityId, userId, settingsAt: s.updatedAt, configKey: null, createdAt: now() });
  return id;
}

/** The key of the file actually handed out, for the settings it was made from. */
export async function setLoginKey(env: Env, id: string, configKey: string, settingsAt: number): Promise<void> {
  await sebDb(env.UNICOU_DB).update(sebLogins).set({ configKey, settingsAt }).where(eq(sebLogins.id, id));
}

export async function loginRow(env: Env, id: string) {
  const [row] = await sebDb(env.UNICOU_DB).select().from(sebLogins).where(eq(sebLogins.id, id));
  return row ?? null;
}

// The key of one student's latest launch, per isolate; read again when it did not match or after KEY_CACHE_MS.
const keyCache = new Map<string, { keys: string[]; at: number }>();

/**
 * The Config Key of this student's latest settings file for the exam's current settings (docs/05-seb-api.md §2.5):
 * fetching a newer launch's file retires the older one. Only the key is kept, never the file.
 */
export async function launchKeys(env: Env, s: SebSettings, userId: string, fresh: boolean): Promise<string[]> {
  const id = `${s.activityId}|${userId}|${s.updatedAt}`;
  const hit = keyCache.get(id);
  if (hit !== undefined && !fresh && now() - hit.at < KEY_CACHE_MS) return hit.keys;
  const rows = await sebDb(env.UNICOU_DB)
    .select({ k: sebLogins.configKey })
    .from(sebLogins)
    .where(
      and(
        eq(sebLogins.activityId, s.activityId),
        eq(sebLogins.userId, userId),
        eq(sebLogins.settingsAt, s.updatedAt),
        isNotNull(sebLogins.configKey),
      ),
    )
    .orderBy(desc(sebLogins.createdAt), sql`rowid DESC`) // rowid: two launches in the same millisecond
    .limit(1);
  const keys = rows.map((r) => r.k).filter((k): k is string => k !== null);
  if (keyCache.size > 500) keyCache.clear();
  keyCache.set(id, { keys, at: now() });
  return keys;
}

/** Marks the code used, once and in time; the row when this call is the one that used it. */
export async function useLogin(env: Env, id: string) {
  const at = now();
  const [row] = await sebDb(env.UNICOU_DB)
    .update(sebLogins)
    .set({ usedAt: at })
    .where(and(eq(sebLogins.id, id), isNull(sebLogins.usedAt), gt(sebLogins.createdAt, at - LOGIN_TTL_MS)))
    .returning();
  return row ?? null;
}

/**
 * POST /seb/login: the exam page inside SEB or Take a Test trades the code from its start URL for a session. The code
 * works once and for a short while, and only while the student is still a student of the course and the exam still
 * uses SEB or Take a Test. The session counts as signed in long ago: changing the password and the like still ask
 * for a real sign-in.
 */
export async function exchangeLogin(
  env: Env,
  input: { code: string; client: ClientKind; deviceLabel?: string | undefined },
  meta: RequestMeta,
): Promise<SessionResult> {
  const refused = () => new AppError('common.errUnauthorized', { extra: { reason: 'seb.login' } });
  const id = await readLoginCode(env, input.code);
  if (id === null) throw refused();
  const row = await useLogin(env, id);
  if (row === null) throw refused();
  const s = await loadSettings(env, row.activityId);
  const courseId = await activityCourseId(env, row.activityId);
  if (s === null || (s.mode === 'off' && s.tat.mode === 'off') || courseId === null) throw refused();
  const access = await loadCourseAccess(env, courseId, row.userId);
  if (access?.role !== 'student') throw refused();
  const user = await findUserById(env, row.userId);
  if (user === null) throw refused();
  assertUsable(user);
  const session = await issueSession(env, user.id, user.token_version, input.client, {
    deviceLabel: input.deviceLabel ?? null,
    authTime: 1,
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
