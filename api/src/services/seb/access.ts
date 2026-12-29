/**
 * Who may read an exam's questions without proving Safe Exam Browser / Take a Test (docs/05-seb-api.md §3, SDD §22.45).
 * Every way to the content asks here: the activity routes (middleware/sebGate.ts), picture downloads
 * (services/files/uploads.ts), public play, and the live channel (CourseLive, which keeps a copy of `liveLock`).
 * Course staff never get here: callers ask for students only.
 */
import { and, eq, exists, inArray, isNull, ne, or, sql } from 'drizzle-orm';
import { activities, activityItems, files, itemOptions, type Database } from '../../db';
import { sebDb, sebExemptions, sebSettings } from '../../db/seb';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { outcomeGuard, throttled, waitFor } from '../../middleware/rateLimit';
import { POLICY } from '../../lib/policy';
import {
  evaluateAccess,
  isExempt,
  looksLikeSeb,
  recordBlock,
  recordPass,
  suppliesSebKeys,
  type KeySource,
  type Pass,
  type Reason,
  type SebRequest,
} from './gate';
import { embedsLogin, launchKeys } from './login';
import { inAllowlist } from './network';
import { checkNonce, currentNonce, H_NONCE } from './nonce';
import { configKeyFor, loadSettings, settingsOf, type SebSettings } from './settings';

/** Either way in (SEB or Take a Test) set to `required` keeps students out; `record` and `off` never do. */
const isEnforced = (s: SebSettings) => s.mode === 'required' || s.tat.mode === 'required';
const isOn = (s: SebSettings) => s.mode !== 'off' || s.tat.mode !== 'off';

/** Why a student's request did not get in: a key reason, outside the classroom network, or no fresh nonce. */
export type GateReason = Reason | 'seb.network' | 'seb.nonce';

/** `quiet`: an expired nonce of the student's own (they were idle), refused but neither recorded nor counted. */
type Verdict = { pass: true; how: Pass | null } | { pass: false; reason: GateReason; enforced: boolean; quiet?: true };

/** Failures that mean wrong keys were tried: they use up the student's budget (POLICY.SEB_CHECK_FAIL_LIMIT). */
const TRIED: ReadonlySet<GateReason> = new Set(['seb.invalid', 'seb.nonce']);

/**
 * The Config Keys a student may prove (docs/05-seb-api.md §2.5). When the student's file is their own (it carries a
 * one-time sign-in in its start URL, login.ts), only the key of their latest launch file. When it cannot be (the
 * teacher's template used as it is, or a Browser Exam Key mode whose BEK list is made from one fixed file), the file
 * is class-wide and so is its key.
 */
function studentKeys(env: Env, s: SebSettings, userId: string, courseId: string, origin: string): KeySource {
  if (!embedsLogin(s)) return async () => [await configKeyFor(s, origin, courseId)];
  return async (fresh) => launchKeys(env, s, userId, fresh, await configKeyFor(s, origin, courseId));
}

/** Staff preview and test with the class-wide file. */
export const staffKeys =
  (s: SebSettings, origin: string, courseId: string): KeySource =>
  async () => [await configKeyFor(s, origin, courseId)];

/**
 * Wrong keys on an enforced exam use up the student's budget for it (POLICY.SEB_CHECK_FAIL_LIMIT), and once it is spent
 * the answer is 429. The limiter is touched on such a failure only: a good key, a request without keys and a record-only
 * exam never reach it, and a good key passes whatever the budget says (it is judged first).
 */
async function spendBudget(env: Env, s: SebSettings, userId: string): Promise<void> {
  const state = await outcomeGuard(env, 'seb-check', POLICY.SEB_CHECK_FAIL_LIMIT, `${s.activityId}:${userId}`).fail();
  if (state !== null && !state.allowed) throw throttled(waitFor(state, Date.now()));
}

/**
 * One student's request against one activity's settings. `nonce: false` checks the keys without asking for a recent
 * nonce: the status endpoint, which only tells the page whether SEB is set up (and hands out the first nonce).
 */
async function judge(
  env: Env,
  s: SebSettings,
  userId: string,
  courseId: string,
  req: SebRequest,
  nonce = true,
  exempt?: boolean,
): Promise<Verdict> {
  if (!isOn(s) || (exempt ?? (await isExempt(env, s.activityId, userId)))) return { pass: true, how: null };
  const enforced = isEnforced(s);
  if (s.ipAllow.length > 0 && !inAllowlist(req.header('CF-Connecting-IP'), s.ipAllow))
    return { pass: false, reason: 'seb.network', enforced };
  const access = await evaluateAccess(s, req, studentKeys(env, s, userId, courseId, new URL(req.url).origin));
  if (!access.satisfied) return failed(env, s, userId, req, { pass: false, reason: access.reason ?? 'seb.required', enforced });
  if (nonce && s.strictNonce && access.pass !== null && access.pass.method !== 'take_a_test') {
    const n = access.pass.nonce === null ? 'bad' : await checkNonce(env, access.pass.nonce, s.activityId, userId);
    if (n === 'stale') return { pass: false, reason: 'seb.nonce', enforced, quiet: true };
    if (n === 'bad') return failed(env, s, userId, req, { pass: false, reason: 'seb.nonce', enforced });
  }
  return { pass: true, how: access.pass };
}

async function failed(env: Env, s: SebSettings, userId: string, req: SebRequest, v: Verdict & { pass: false }): Promise<Verdict> {
  if (v.enforced && TRIED.has(v.reason) && suppliesSebKeys(req)) await spendBudget(env, s, userId);
  return v;
}

const note = async (env: Env, activityId: string, userId: string, v: Verdict & { pass: false }, req: SebRequest) => {
  if (v.quiet !== true)
    await recordBlock(env, { activityId, userId, reason: v.reason, enforced: v.enforced, userAgent: req.header('User-Agent') });
};

/** A student got in: the first way in is recorded, and a good key from a browser that does not say SEB is noted. */
async function passed(env: Env, activityId: string, userId: string, how: Pass | null, req: SebRequest): Promise<void> {
  if (how === null) return;
  const userAgent = req.header('User-Agent');
  const oddBrowser = how.method !== 'take_a_test' && !looksLikeSeb(userAgent);
  await recordPass(env, { activityId, userId, method: how.method, userAgent, oddBrowser });
}

/**
 * The header with the student's current nonce for a strict_nonce exam (nonce.ts), empty otherwise: sent on every
 * protected answer and on status, so the App always holds a recent one without asking for it.
 */
export async function nonceHeader(env: Env, s: SebSettings, userId: string): Promise<Record<string, string>> {
  return s.strictNonce && s.mode !== 'off' ? { [H_NONCE]: await currentNonce(env, s.activityId, userId) } : {};
}

const refuse = (reason: GateReason, headers: Record<string, string> = {}) =>
  new AppError('common.errForbidden', { extra: { reason }, headers });

/**
 * A student's request for one activity: throws 403 when it must come from SEB and does not; `record` only notes it.
 * Returns the headers to send with the answer (the next nonce of a strict_nonce exam); a refusal carries them too.
 */
export async function assertSebAccess(
  env: Env,
  s: SebSettings,
  userId: string,
  courseId: string,
  req: SebRequest,
  exempt?: boolean,
): Promise<Record<string, string>> {
  const v = await judge(env, s, userId, courseId, req, true, exempt);
  const headers = await nonceHeader(env, s, userId);
  if (v.pass) {
    await passed(env, s.activityId, userId, v.how, req);
    return headers;
  }
  await note(env, s.activityId, userId, v, req);
  if (v.enforced) throw refuse(v.reason, headers);
  return headers;
}

/** What `GET …/seb/status` tells a student's page. Failures are logged and counted like a protected request's. */
export async function studentStatus(
  env: Env,
  s: SebSettings,
  userId: string,
  courseId: string,
  req: SebRequest,
  exempt?: boolean,
): Promise<{ satisfied: boolean; reason: GateReason | null }> {
  const v = await judge(env, s, userId, courseId, req, false, exempt);
  if (v.pass) return { satisfied: true, reason: null };
  await note(env, s.activityId, userId, v, req);
  return { satisfied: false, reason: v.reason };
}

/** Statuses in which a paper is being played. */
const RUNNING = ['open', 'closing', 'flushing', 'flush_failed'] as const;

/** The running activities of the file's course that use the file and have SEB or Take a Test on. */
export const sebFileActivitiesStmt = (db: Database, fileId: string) => {
  const i = activityItems;
  return db
    .selectDistinct({ id: activities.id })
    .from(i)
    .innerJoin(activities, eq(activities.id, i.activityId))
    .innerJoin(sebSettings, eq(sebSettings.activityId, activities.id))
    .where(
      and(
        eq(activities.courseId, db.select({ id: files.courseId }).from(files).where(eq(files.id, fileId))),
        isNull(activities.deletedAt),
        inArray(activities.status, [...RUNNING]),
        or(ne(sebSettings.mode, 'off'), ne(sebSettings.tatMode, 'off')),
        or(
          eq(i.mediaFileId, fileId),
          eq(i.explanationFileId, fileId),
          exists(
            db
              .select({ x: sql`1` })
              .from(itemOptions)
              .where(and(eq(itemOptions.itemId, i.id), eq(itemOptions.mediaFileId, fileId))),
          ),
        ),
      ),
    );
};

/**
 * A student asking for a download URL of a question, option or explanation picture. `rows`: what `sebFileActivitiesStmt`
 * found for the file. A request that is good for any one of them passes
 * (two exams may share a picture, and SEB only holds the keys of the one it was started with).
 */
export async function assertSebFileAccess(
  env: Env,
  rows: readonly { id: string }[],
  userId: string,
  courseId: string,
  req: SebRequest,
): Promise<void> {
  const failed: { s: SebSettings; v: Verdict & { pass: false } }[] = [];
  for (const { id } of rows) {
    const s = await loadSettings(env, id);
    if (s === null) continue;
    const v = await judge(env, s, userId, courseId, req);
    if (v.pass) return passed(env, id, userId, v.how, req);
    failed.push({ s, v });
  }
  for (const f of failed) await note(env, f.s.activityId, userId, f.v, req);
  const blocked = failed.find((f) => f.v.enforced);
  if (blocked !== undefined) throw refuse(blocked.v.reason, await nonceHeader(env, blocked.s, userId));
}

/** Public play has no course student to verify or exempt: an activity that requires SEB is not shown to guests. */
export function assertOpenToGuests(row: typeof sebSettings.$inferSelect | undefined): void {
  if (row !== undefined && isEnforced(settingsOf(row))) throw refuse('seb.required');
}

/** What the live channel keeps for an activity: whether questions are withheld, and from whom they are not. */
export type LiveLock = { enforced: false } | { enforced: true; exempt: string[] };

export async function liveLock(env: Env, activityId: string): Promise<LiveLock> {
  const s = await loadSettings(env, activityId);
  if (s === null || !isEnforced(s)) return { enforced: false };
  const rows = await sebDb(env.UNICOU_DB)
    .select({ u: sebExemptions.userId })
    .from(sebExemptions)
    .where(eq(sebExemptions.activityId, activityId));
  return { enforced: true, exempt: rows.map((r) => r.u) };
}
