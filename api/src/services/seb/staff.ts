/** What teachers, students and the download link do with an activity's SEB settings (docs/05-seb-api.md §4). */
import { and, desc, eq, inArray, lt, or, sql } from 'drizzle-orm';
import { activities, activityItems, createDb, users } from '../../db';
import type { Env } from '../../env';
import { sebDb, sebEvents, sebExemptions, sebSettings } from '../../db/seb';
import { AppError } from '../../lib/errors';
import { encodeCursor, type Cursor, type Page } from '../../lib/cursor';
import { derivedHmacKey, fromBase64Url, hmacSign, openSealed, requireSecret, sealSecret } from '../../lib/crypto';
import { log } from '../../lib/log';
import { now } from '../../lib/time';
import { isAutoTitle } from '../activities/titles';
import { examSettingsOf } from '../../durable-objects/live/policies/exam';
import { activityCourseId } from '../courses/membership';
import { audit, type RequestMeta } from '../admin/audit';
import { liveStub, unwrap } from '../live/liveClient';
import { hashQuitPassword, quitUrlOf, startUrlOf, withLogin, type SebOptions } from './config';
import { passwordKeys, readSebFile, writeSebFile, type PasswordKeys } from './file';
import { BROWSER_DEFAULTS, browserReason, wants, type BrowserChecks, type BrowserKind } from './browser';
import { evaluateAccess, isExempt, recordBlock, waysIn, type SebRequest } from './gate';
import { nonceHeader, staffKeys, studentStatus, type GateReason } from './access';
import { TAT_DEFAULTS, tatLaunchUrl, type TatOptions } from './tat';
import {
  configKeyFor,
  generatedConfig,
  loadSettings,
  PROCTOR_PASSWORD_INFO,
  type SebMode,
  type SebSettings,
  type SebVerify,
} from './settings';
import { issueToken, readToken, TOKEN_TTL_MS } from './token';
import { parsePlist } from './plist';
import { configKeyOf } from './keys';
import { createLogin, createShortLogin, embedsLogin, loginCode, loginRow, setLoginKey } from './login';
import { POLICY } from '../../lib/policy';

/** Each change gets a later stamp than the last, so a Config Key remembered for the old settings can never be reused. */
const stampAfter = (prev: number | undefined) => Math.max(now(), (prev ?? 0) + 1);

const conflict = (reason: string) => new AppError('common.errConflict', { extra: { reason } });

async function courseOf(env: Env, activityId: string): Promise<string> {
  const id = await activityCourseId(env, activityId);
  if (id === null) throw new AppError('common.errNotFound');
  return id;
}

async function namesOf(env: Env, ids: string[]): Promise<Map<string, string>> {
  if (ids.length === 0) return new Map();
  const rows = await createDb(env.UNICOU_DB).select({ id: users.id, name: users.displayName }).from(users).where(inArray(users.id, ids));
  return new Map(rows.map((r) => [r.id, r.name]));
}

/**
 * The exam monitor (SDD §22.28) that the browser checks now are (migration 0146): one switch, kept in the exam's own
 * settings and frozen like them once the exam is played (`locked`). Null for an activity that is not an exam.
 */
export interface MonitorJson {
  enabled: boolean;
  fullscreen: boolean;
  locked: boolean;
}

export interface SettingsJson {
  take_a_test: TatOptions;
  /** For staff: `enabled` and `fullscreen` are the exam monitor's (older pages read them here). */
  browser_checks: BrowserChecks;
  monitor: MonitorJson | null;
  /** What the Take a Test link looks like for this activity (shown so staff can test it). */
  take_a_test_url: string;
  exempt: { user_id: string; display_name: string }[];
  mode: SebMode;
  verify: SebVerify;
  bek: string[];
  options: SebOptions;
  has_quit_password: boolean;
  /** A recent nonce under the hash on every protected request (docs/05-seb-api.md §2.7). */
  strict_nonce: boolean;
  /** Classroom network ranges; empty = anywhere (§2.8). */
  ip_allow: string[];
  /** Whether the generated files are encrypted with a proctor password; the password itself never leaves the server. */
  has_proctor_password: boolean;
  template: { present: boolean; start_url: string | null };
  /** Set only when the activity has settings; derived from the generated file for this site. */
  config_key: string;
  start_url: string;
  quit_url: string;
}

const DEFAULTS: SebSettings = {
  activityId: '',
  mode: 'off',
  verify: 'config_key',
  bek: [],
  templateXml: null,
  options: {},
  quitHash: null,
  tat: TAT_DEFAULTS,
  browser: BROWSER_DEFAULTS,
  strictNonce: false,
  ipAllow: [],
  proctorSealed: null,
  updatedAt: 0,
};

/**
 * The password the files are encrypted with, or null when there is none. A sealed value that no longer opens (a
 * SECRET_KEY rotation without the old key) stops the download: handing out an unencrypted file instead would undo
 * what the teacher asked for.
 */
async function proctorPassword(env: Env, s: SebSettings): Promise<string | null> {
  if (s.proctorSealed === null) return null;
  const opened = await openSealed(env, PROCTOR_PASSWORD_INFO, s.proctorSealed);
  if (opened !== null) return opened.plaintext;
  log('error', { msg: 'seb.proctor_password_unreadable', activity_id: s.activityId });
  throw conflict('seb.proctorPassword');
}

const PROCTOR_SALT_INFO = 'seb-proctor-salt-v1';
// Derived keys per exam, file content and password, per isolate: PBKDF2 twice is most of a download's CPU.
const proctorKeyCache = new Map<string, Promise<PasswordKeys>>();

/**
 * The proctor password's keys for this exam's files. The salts are fixed per exam and file content (an HMAC of the
 * activity and the class-wide Config Key under SECRET_KEY), so the two PBKDF2 derivations run once per isolate, not per
 * download; each file still gets its own random IV. A change of the content or the password gives new keys.
 */
async function proctorKeys(env: Env, s: SebSettings, origin: string, courseId: string): Promise<PasswordKeys | null> {
  if (s.proctorSealed === null) return null;
  const fingerprint = await configKeyFor(s, origin, courseId);
  const id = `${s.activityId}|${fingerprint}|${s.proctorSealed}`;
  let keys = proctorKeyCache.get(id);
  if (keys === undefined) {
    const password = await proctorPassword(env, s);
    if (password === null) return null;
    const mac = await hmacSign(await derivedHmacKey(requireSecret(env.SECRET_KEY), PROCTOR_SALT_INFO), `${s.activityId}|${fingerprint}`);
    keys = passwordKeys(password, mac.slice(0, 8), mac.slice(8, 16));
    if (proctorKeyCache.size > 100) proctorKeyCache.clear();
    proctorKeyCache.set(id, keys);
    keys.catch(() => proctorKeyCache.delete(id));
  }
  return keys;
}

interface ExamRef {
  rev: number;
  monitor: MonitorJson;
}

async function examOf(env: Env, activityId: string): Promise<ExamRef | null> {
  const [a] = await createDb(env.UNICOU_DB)
    .select({ kind: activities.kind, status: activities.status, settings: activities.settingsJson, rev: activities.rev })
    .from(activities)
    .where(eq(activities.id, activityId));
  if (a === undefined || a.kind !== 'exam') return null;
  const e = examSettingsOf(a.settings);
  return {
    rev: a.rev,
    monitor: { enabled: e.monitor, fullscreen: e.monitor && e.monitor_fullscreen, locked: a.status !== 'draft' && a.status !== 'ready' },
  };
}

/**
 * Browser checks on or off are the exam monitor on or off, and their "leaving full screen" its full-screen option
 * (migration 0146). Written only while the exam's settings may change (draft / ready, the same guard as the exam
 * editor, whose next save then sees a new rev); once played the monitor stays as it is and the rest of the SEB settings
 * still save. Nothing is written when nothing changes.
 */
async function applyMonitor(env: Env, activityId: string, b: BrowserChecks): Promise<void> {
  const exam = await examOf(env, activityId);
  if (exam === null || exam.monitor.locked) return;
  const fullscreen = b.enabled && b.fullscreen;
  if (exam.monitor.enabled === b.enabled && exam.monitor.fullscreen === fullscreen) return;
  await createDb(env.UNICOU_DB)
    .update(activities)
    .set({
      settingsJson: sql`json_set(COALESCE(${activities.settingsJson}, '{}'), '$.monitor', json(${b.enabled ? 'true' : 'false'}), '$.monitor_fullscreen', json(${fullscreen ? 'true' : 'false'}))`,
      rev: sql`${activities.rev} + 1`,
      updatedAt: now(),
    })
    .where(and(eq(activities.id, activityId), eq(activities.rev, exam.rev), inArray(activities.status, ['draft', 'ready'])));
}

async function render(env: Env, s: SebSettings, origin: string, courseId: string): Promise<SettingsJson> {
  const exam = await examOf(env, s.activityId);
  let templateStart: string | null = null;
  if (s.templateXml !== null) {
    const v = parsePlist(s.templateXml).startURL;
    templateStart = typeof v === 'string' ? v : null;
  }
  const rows = await sebDb(env.UNICOU_DB)
    .select({ u: sebExemptions.userId })
    .from(sebExemptions)
    .where(eq(sebExemptions.activityId, s.activityId));
  const names = await namesOf(
    env,
    rows.map((r) => r.u),
  );
  return {
    exempt: rows.map((r) => ({ user_id: r.u, display_name: names.get(r.u) ?? '' })),
    take_a_test: s.tat,
    browser_checks: exam === null ? s.browser : { ...s.browser, enabled: exam.monitor.enabled, fullscreen: exam.monitor.fullscreen },
    monitor: exam?.monitor ?? null,
    take_a_test_url: tatLaunchUrl(startUrlOf(origin, courseId, s.activityId), s.tat),
    mode: s.mode,
    verify: s.verify,
    bek: s.bek,
    options: s.options,
    has_quit_password: s.quitHash !== null,
    strict_nonce: s.strictNonce,
    ip_allow: s.ipAllow,
    has_proctor_password: s.proctorSealed !== null,
    template: { present: s.templateXml !== null, start_url: templateStart },
    config_key: await configKeyFor(s, origin, courseId),
    start_url: startUrlOf(origin, courseId, s.activityId),
    quit_url: quitUrlOf(origin),
  };
}

/**
 * A change to who needs SEB reaches the live channel of an exam that is already running (SDD §22.45). It is tried
 * twice; if the channel still has not read the new lock, the save answers 503 `seb.liveSync` so staff see it and
 * save again. The settings themselves are already stored, and a channel that failed to read them drops its copy and
 * withholds questions until it reads them again (CourseLive.loadSeb).
 */
async function syncLive(env: Env, courseId: string, activityId: string): Promise<void> {
  for (let attempt = 0; ; attempt++) {
    try {
      unwrap(await liveStub(env, courseId).syncSeb({ courseId, activityId }));
      return;
    } catch (e) {
      if (attempt >= 1) {
        log('warn', { msg: 'seb.live_sync_failed', activity_id: activityId, err: String(e) });
        throw new AppError('common.errUnavailable', { extra: { reason: 'seb.liveSync' } });
      }
    }
  }
}

export async function getSettings(env: Env, activityId: string, origin: string): Promise<SettingsJson> {
  const courseId = await courseOf(env, activityId);
  return render(env, (await loadSettings(env, activityId)) ?? { ...DEFAULTS, activityId }, origin, courseId);
}

export interface SettingsInput {
  mode: SebMode;
  verify: SebVerify;
  bek: string[];
  options: SebOptions;
  take_a_test: TatOptions;
  browser_checks: BrowserChecks;
  strict_nonce: boolean;
  ip_allow: string[];
  quit_password?: string | null | undefined;
  proctor_password?: string | null | undefined;
}

async function assertOwnTitle(env: Env, activityId: string): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const [rows, items] = await db.batch([
    db.select({ title: activities.title }).from(activities).where(eq(activities.id, activityId)),
    db.select({ prompt: activityItems.prompt }).from(activityItems).where(eq(activityItems.activityId, activityId)),
  ]);
  const title = rows[0]?.title ?? '';
  if (
    isAutoTitle(
      title,
      items.map((i) => i.prompt),
    )
  )
    throw new AppError('common.errValidation', { extra: { reason: 'seb.needTitle' } });
}

/** Whether [input] would store exactly what is stored now. */
function sameSettings(cur: SebSettings, input: SettingsInput, quitHash: string | null, proctorSealed: string | null): boolean {
  const j = JSON.stringify;
  return (
    cur.mode === input.mode &&
    cur.verify === input.verify &&
    j(cur.bek) === j(input.bek) &&
    j(cur.options) === j(input.options) &&
    j(cur.tat) === j(input.take_a_test) &&
    j(cur.browser) === j(input.browser_checks) &&
    cur.strictNonce === input.strict_nonce &&
    j(cur.ipAllow) === j(input.ip_allow) &&
    cur.quitHash === quitHash &&
    cur.proctorSealed === proctorSealed
  );
}

export async function putSettings(
  env: Env,
  activityId: string,
  input: SettingsInput,
  origin: string,
  actorId: string,
  meta: RequestMeta,
): Promise<SettingsJson> {
  const courseId = await courseOf(env, activityId);
  if (input.verify !== 'config_key' && input.bek.length === 0)
    throw new AppError('common.errValidation', { extra: { reason: 'seb.needKey' } });
  // Questions that need a locked-down browser must not be readable from the title in lists (titles.ts).
  if (input.mode === 'required' || input.take_a_test.mode === 'required') await assertOwnTitle(env, activityId);
  const current = await loadSettings(env, activityId);
  const quitHash =
    input.quit_password === undefined
      ? (current?.quitHash ?? null)
      : input.quit_password === null
        ? null
        : await hashQuitPassword(input.quit_password);
  const proctorPasswordSealed =
    input.proctor_password === undefined
      ? (current?.proctorSealed ?? null)
      : input.proctor_password === null
        ? null
        : await sealSecret(requireSecret(env.SECRET_KEY), PROCTOR_PASSWORD_INFO, input.proctor_password);
  await applyMonitor(env, activityId, input.browser_checks);
  if (current !== null && sameSettings(current, input, quitHash, proctorPasswordSealed)) {
    // Saving the same settings again (the retry after a seb.liveSync 503): nothing to write, only the sync to redo.
    await syncLive(env, courseId, activityId);
    return render(env, current, origin, courseId);
  }
  const at = stampAfter(current?.updatedAt);
  const values = {
    mode: input.mode,
    verify: input.verify,
    bekJson: JSON.stringify(input.bek),
    optionsJson: JSON.stringify(input.options),
    tatMode: input.take_a_test.mode,
    tatOptionsJson: JSON.stringify(input.take_a_test),
    browserJson: JSON.stringify(input.browser_checks),
    strictNonce: input.strict_nonce,
    ipAllowJson: JSON.stringify(input.ip_allow),
    quitHash,
    proctorPasswordSealed,
    updatedBy: actorId,
    updatedAt: at,
  };
  await sebDb(env.UNICOU_DB)
    .insert(sebSettings)
    .values({ activityId, ...values })
    .onConflictDoUpdate({ target: sebSettings.activityId, set: values });
  await audit(env, {
    actorId,
    courseId,
    action: 'seb.settings',
    targetType: 'activity',
    targetId: activityId,
    details: {
      mode: input.mode,
      verify: input.verify,
      bek: input.bek.length,
      take_a_test: input.take_a_test.mode,
      browser: input.browser_checks.enabled,
      monitor_fullscreen: input.browser_checks.enabled && input.browser_checks.fullscreen,
      strict_nonce: input.strict_nonce,
      ip_allow: input.ip_allow.length,
      proctor_password: proctorPasswordSealed !== null,
    },
    ...meta,
  });
  await syncLive(env, courseId, activityId);
  return render(env, (await loadSettings(env, activityId)) as SebSettings, origin, courseId);
}

/**
 * Replaces the template with the contents of an uploaded `.seb`, decrypted: the file's own password is not kept. The
 * students' files are encrypted only with the exam's proctor password, when it has one.
 */
export async function putTemplate(
  env: Env,
  activityId: string,
  file: string,
  password: string | undefined,
  origin: string,
  actorId: string,
  meta: RequestMeta,
): Promise<SettingsJson> {
  const courseId = await courseOf(env, activityId);
  let bytes: Uint8Array;
  try {
    bytes = fromBase64Url(file.replace(/\+/g, '-').replace(/\//g, '_').replace(/=+$/, ''));
  } catch {
    throw new AppError('common.errValidation', { extra: { reason: 'seb.template' } });
  }
  const { xml } = await readSebFile(bytes, password);
  const at = stampAfter((await loadSettings(env, activityId))?.updatedAt);
  const row = { templateXml: xml, updatedBy: actorId, updatedAt: at };
  await sebDb(env.UNICOU_DB)
    .insert(sebSettings)
    .values({ activityId, mode: 'off', verify: 'config_key', ...row })
    .onConflictDoUpdate({ target: sebSettings.activityId, set: row });
  await audit(env, { actorId, courseId, action: 'seb.template', targetType: 'activity', targetId: activityId, ...meta });
  return render(env, (await loadSettings(env, activityId)) as SebSettings, origin, courseId);
}

export async function deleteTemplate(
  env: Env,
  activityId: string,
  origin: string,
  actorId: string,
  meta: RequestMeta,
): Promise<SettingsJson> {
  const courseId = await courseOf(env, activityId);
  const s = await loadSettings(env, activityId);
  if (s === null) return render(env, { ...DEFAULTS, activityId }, origin, courseId);
  await sebDb(env.UNICOU_DB)
    .update(sebSettings)
    .set({ templateXml: null, updatedBy: actorId, updatedAt: stampAfter(s.updatedAt) })
    .where(eq(sebSettings.activityId, activityId));
  await audit(env, {
    actorId,
    courseId,
    action: 'seb.template',
    targetType: 'activity',
    targetId: activityId,
    details: { removed: true },
    ...meta,
  });
  return render(env, (await loadSettings(env, activityId)) as SebSettings, origin, courseId);
}

/** The `.seb` for an activity, ready to serve. */
export async function configFile(env: Env, activityId: string, origin: string): Promise<Uint8Array> {
  const courseId = await courseOf(env, activityId);
  const s = await loadSettings(env, activityId);
  if (s === null || s.mode === 'off') throw conflict('seb.off');
  return writeSebFile(generatedConfig(s, origin, courseId), await proctorKeys(env, s, origin, courseId));
}

/** A student asks for the link that opens SEB with this exam's settings, signed in as them when the file allows it. */
export async function startLaunch(
  env: Env,
  activityId: string,
  userId: string,
  url: URL,
): Promise<{ launch_url: string; download_url: string; expires_in: number }> {
  const s = await loadSettings(env, activityId);
  if (s === null || s.mode === 'off') throw conflict('seb.off');
  if (await isExempt(env, activityId, userId)) throw conflict('seb.exempt');
  const loginId = embedsLogin(s) ? await createLogin(env, s, userId) : null;
  const token = await issueToken(env, activityId, userId, loginId, now());
  const path = `${url.host}/api/v1/seb/config/${token}`;
  return {
    launch_url: `${url.protocol === 'http:' ? 'seb' : 'sebs'}://${path}`,
    download_url: `${url.origin}/api/v1/seb/config/${token}`,
    expires_in: TOKEN_TTL_MS / 1000,
  };
}

/** The file behind a launch link: the student's own when it carries their sign-in, and its key kept for the gate. */
export async function configFileByToken(env: Env, token: string, origin: string): Promise<Uint8Array> {
  const t = await readToken(env, token, now());
  if (t === null) throw new AppError('common.errUnauthorized', { extra: { reason: 'seb.token' } });
  if (t.loginId === null) return configFile(env, t.activityId, origin);
  const row = await loginRow(env, t.loginId);
  if (row === null || row.activityId !== t.activityId || row.userId !== t.userId)
    throw new AppError('common.errUnauthorized', { extra: { reason: 'seb.token' } });
  const courseId = await courseOf(env, t.activityId);
  const s = await loadSettings(env, t.activityId);
  if (s === null || s.mode === 'off') throw conflict('seb.off');
  const code = embedsLogin(s) ? await loginCode(env, row.id) : null;
  const settings = generatedConfig(s, origin, courseId, code);
  if (code !== null) await setLoginKey(env, row.id, await configKeyOf(settings), await configKeyFor(s, origin, courseId));
  return writeSebFile(settings, await proctorKeys(env, s, origin, courseId));
}

/**
 * A short code the student types in the exam browser to sign in there (docs/05-seb-api.md §4.3): for a settings file that
 * carries no code, or one whose code ran out. Shown by the app on the student's own signed-in device.
 */
export async function startShortLogin(env: Env, activityId: string, userId: string): Promise<{ code: string; expires_in: number }> {
  const s = await loadSettings(env, activityId);
  if (s === null || (s.mode === 'off' && s.tat.mode === 'off')) throw conflict('seb.off');
  if (await isExempt(env, activityId, userId)) throw conflict('seb.exempt');
  return { code: await createShortLogin(env, s, userId), expires_in: POLICY.SEB_LOGIN_TTL / 1000 };
}

export interface StatusJson {
  mode: SebMode;
  required: boolean;
  exempt: boolean;
  satisfied: boolean;
  /** Why not, when `satisfied` is false (`seb.required`, `seb.invalid`, `seb.network`, `tat.*`). */
  reason: GateReason | null;
  /** Which ways in the student has: Safe Exam Browser and/or Windows Take a Test. */
  methods: { seb: boolean; take_a_test: boolean };
  /** Protected requests need a recent nonce (the `X-UniCou-Seb-Nonce` answer header); status checks the keys without one. */
  strict_nonce: boolean;
  /** What the exam page should watch for in an ordinary browser. */
  browser_checks: BrowserChecks;
  /** Open-book exam: inside SEB the App also lets the student open the course's materials. */
  open_book: boolean;
}

/**
 * Does this request satisfy the activity's settings? For a student it is checked, logged and counted exactly like a
 * protected request (access.ts), except that no nonce is asked for; staff are checked against the class-wide key.
 */
export async function status(
  env: Env,
  activityId: string,
  userId: string,
  req: SebRequest,
  courseId: string,
  staff: boolean,
): Promise<{ body: StatusJson; headers: Record<string, string> }> {
  const s = await loadSettings(env, activityId);
  const none = { seb: false, take_a_test: false };
  const browser = s?.browser ?? BROWSER_DEFAULTS;
  if (s === null || (s.mode === 'off' && s.tat.mode === 'off'))
    return {
      headers: {},
      body: {
        mode: 'off',
        required: false,
        exempt: false,
        satisfied: true,
        reason: null,
        methods: none,
        strict_nonce: false,
        browser_checks: browser,
        open_book: false,
      },
    };
  const { mode, methods } = waysIn(s);
  const exempt = !staff && (await isExempt(env, activityId, userId));
  const check = staff
    ? await evaluateAccess(s, req, staffKeys(s, new URL(req.url).origin, courseId))
    : await studentStatus(env, s, userId, courseId, req);
  return {
    headers: staff ? {} : await nonceHeader(env, s, userId),
    body: {
      mode,
      required: mode === 'required' && !exempt && !staff,
      exempt,
      satisfied: check.satisfied,
      reason: check.reason,
      methods,
      strict_nonce: s.strictNonce,
      browser_checks: browser,
      open_book: s.options.open_book === true,
    },
  };
}

/** The link that opens this exam in Windows Take a Test, signed in as the student (it starts with no cookies either). */
export async function startTatLaunch(env: Env, activityId: string, userId: string, origin: string): Promise<{ launch_url: string }> {
  const courseId = await courseOf(env, activityId);
  const s = await loadSettings(env, activityId);
  if (s === null || s.tat.mode === 'off') throw conflict('tat.off');
  if (await isExempt(env, activityId, userId)) throw conflict('seb.exempt');
  const code = await loginCode(env, await createLogin(env, s, userId));
  return { launch_url: tatLaunchUrl(withLogin(startUrlOf(origin, courseId, activityId), code), s.tat) };
}

export async function setExempt(
  env: Env,
  activityId: string,
  userId: string,
  exempt: boolean,
  actorId: string,
  meta: RequestMeta,
): Promise<{ exempt: boolean }> {
  const courseId = await courseOf(env, activityId);
  const db = sebDb(env.UNICOU_DB);
  if (exempt) {
    await db.insert(sebExemptions).values({ activityId, userId, setBy: actorId, setAt: now() }).onConflictDoNothing();
  } else {
    await db.delete(sebExemptions).where(and(eq(sebExemptions.activityId, activityId), eq(sebExemptions.userId, userId)));
  }
  await audit(env, {
    actorId,
    courseId,
    action: 'seb.exempt',
    targetType: 'user',
    targetId: userId,
    details: { activityId, exempt },
    ...meta,
  });
  await syncLive(env, courseId, activityId);
  return { exempt };
}

export interface EventJson {
  id: string;
  user_id: string;
  display_name: string;
  reason: string;
  enforced: boolean;
  user_agent: string | null;
  at: number;
}

export async function listEvents(
  env: Env,
  activityId: string,
  opts: { userId?: string | undefined; cursor?: Cursor | undefined; limit: number },
): Promise<Page<EventJson>> {
  await courseOf(env, activityId);
  const c = opts.cursor;
  const rows = await sebDb(env.UNICOU_DB)
    .select()
    .from(sebEvents)
    .where(
      and(
        eq(sebEvents.activityId, activityId),
        opts.userId === undefined ? undefined : eq(sebEvents.userId, opts.userId),
        c === undefined
          ? undefined
          : or(lt(sebEvents.createdAt, Number(c.k)), and(eq(sebEvents.createdAt, Number(c.k)), lt(sebEvents.id, c.id))),
      ),
    )
    .orderBy(desc(sebEvents.createdAt), desc(sebEvents.id))
    .limit(opts.limit + 1);
  const page = rows.slice(0, opts.limit);
  const last = page.at(-1);
  const names = await namesOf(env, [...new Set(page.map((r) => r.userId))]);
  return {
    results: page.map((r) => ({
      id: r.id,
      user_id: r.userId,
      display_name: names.get(r.userId) ?? '',
      reason: r.reason,
      enforced: r.enforced,
      user_agent: r.userAgent,
      at: r.createdAt,
    })),
    next_cursor: rows.length > opts.limit && last !== undefined ? encodeCursor({ k: last.createdAt, id: last.id }) : null,
  };
}

/**
 * Retired (migration 0146): the exam monitor records these now, batched, behind its notice. Older pages still post one
 * report per event here during the change-over: a tab switch is left to their monitor (it was counted twice), the
 * rest is kept as before but without the User-Agent, which the monitor promises never leaves the device.
 */
export async function recordBrowserEvent(env: Env, activityId: string, userId: string, kind: BrowserKind): Promise<{ recorded: boolean }> {
  if (kind === 'tab_switch') return { recorded: false };
  const s = await loadSettings(env, activityId);
  if (s === null || !wants(s.browser, kind)) return { recorded: false };
  if (await isExempt(env, activityId, userId)) return { recorded: false };
  await recordBlock(env, { activityId, userId, reason: browserReason(kind), enforced: false, userAgent: undefined, windowMs: 10_000 });
  return { recorded: true };
}
