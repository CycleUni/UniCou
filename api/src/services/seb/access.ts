/**
 * Who may read an exam's questions without proving Safe Exam Browser / Take a Test (docs/05-seb-api.md §3, SDD §22.45).
 * Every way to the content asks here: the activity routes (middleware/sebGate.ts), picture downloads
 * (services/files/uploads.ts), public play, and the live channel (CourseLive, which keeps a copy of `liveLock`).
 * Course staff never get here: callers ask for students only.
 */
import { and, eq, exists, inArray, isNull, ne, or, sql } from 'drizzle-orm';
import { activities, activityItems, createDb, itemOptions } from '../../db';
import { sebDb, sebExemptions, sebSettings } from '../../db/seb';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { evaluateAccess, isExempt, recordBlock, type Reason, type SebRequest } from './gate';
import { launchKeys } from './login';
import { loadSettings, type SebSettings } from './settings';

/** Either way in (SEB or Take a Test) set to `required` keeps students out; `record` and `off` never do. */
const isEnforced = (s: SebSettings) => s.mode === 'required' || s.tat.mode === 'required';
const isOn = (s: SebSettings) => s.mode !== 'off' || s.tat.mode !== 'off';

type Verdict = { pass: true } | { pass: false; reason: Reason; enforced: boolean };

async function judge(env: Env, s: SebSettings, userId: string, courseId: string, req: SebRequest): Promise<Verdict> {
  if (!isOn(s) || (await isExempt(env, s.activityId, userId))) return { pass: true };
  const access = await evaluateAccess(s, req, courseId, (fresh) => launchKeys(env, s, userId, fresh));
  if (access.satisfied || access.reason === null) return { pass: true };
  return { pass: false, reason: access.reason, enforced: access.mode === 'required' };
}

const note = (env: Env, activityId: string, userId: string, v: Verdict & { pass: false }, req: SebRequest) =>
  recordBlock(env, { activityId, userId, reason: v.reason, enforced: v.enforced, userAgent: req.header('User-Agent') });

const refuse = (reason: Reason) => new AppError('common.errForbidden', { extra: { reason } });

/** A student's request for one activity: throws 403 when it must come from SEB and does not; `record` only notes it. */
export async function assertSebAccess(env: Env, s: SebSettings, userId: string, courseId: string, req: SebRequest): Promise<void> {
  const v = await judge(env, s, userId, courseId, req);
  if (v.pass) return;
  await note(env, s.activityId, userId, v, req);
  if (v.enforced) throw refuse(v.reason);
}

/** Statuses in which a paper is being played. */
const RUNNING = ['open', 'closing', 'flushing', 'flush_failed'] as const;

/**
 * A student asking for a download URL of a question, option or explanation picture. It is asked for the running
 * activities that use the file and have SEB or Take a Test on. A request that is good for any one of them passes
 * (two exams may share a picture, and SEB only holds the keys of the one it was started with).
 */
export async function assertSebFileAccess(env: Env, fileId: string, userId: string, courseId: string, req: SebRequest): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  const i = activityItems;
  const rows = await db
    .selectDistinct({ id: activities.id })
    .from(i)
    .innerJoin(activities, eq(activities.id, i.activityId))
    .innerJoin(sebSettings, eq(sebSettings.activityId, activities.id))
    .where(
      and(
        eq(activities.courseId, courseId),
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
  const failed: { id: string; v: Verdict & { pass: false } }[] = [];
  for (const { id } of rows) {
    const s = await loadSettings(env, id);
    if (s === null) continue;
    const v = await judge(env, s, userId, courseId, req);
    if (v.pass) return;
    failed.push({ id, v });
  }
  for (const f of failed) await note(env, f.id, userId, f.v, req);
  const blocked = failed.find((f) => f.v.enforced);
  if (blocked !== undefined) throw refuse(blocked.v.reason);
}

/** Public play has no course student to verify or exempt: an activity that requires SEB is not shown to guests. */
export async function assertOpenToGuests(env: Env, activityId: string): Promise<void> {
  const s = await loadSettings(env, activityId);
  if (s !== null && isEnforced(s)) throw refuse('seb.required');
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
