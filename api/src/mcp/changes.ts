/**
 * What an AI tool changed (docs/11-mcp-server.md §8): written down by the gateway around every call that writes, shown in the app on the
 * page it belongs to, and taken back from there. Taking back is an ordinary request made as whoever presses the button, so permissions,
 * validation and the audit log are the ones of doing it by hand.
 */
import { and, desc, eq, gt, isNull, sql } from 'drizzle-orm';
import { courseMembers, createDb, users } from '../db';
import { aiChangeDismissals as dismissals, aiChanges } from '../db/aiChanges';
import type { Env } from '../env';
import { captureError } from '../lib/sentry';
import { AppError } from '../lib/errors';
import { uuidv7 } from '../lib/ids';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { type CourseResource, loadVisibleCourseAccess } from '../services/courses/membership';
import { callApi, type Caller, readApi } from './internal';
import { type Change, type ChangeCheck, type McpCall, type McpTarget, type McpWrite, only, type Row } from './rules/types';

const isRow = (v: unknown): v is Row => typeof v === 'object' && v !== null && !Array.isArray(v);

/** The thing as it is now; null when it is not there. */
async function readThing(by: Caller, check: ChangeCheck, fields: readonly string[]): Promise<Row | null> {
  const body = await readApi(by, check.path);
  if (body === null) return null;
  if (check.list === undefined) return only(body, fields);
  const list = body[check.list];
  const found: unknown = Array.isArray(list) ? list.find((r) => isRow(r) && r[check.key ?? 'id'] === check.id) : undefined;
  return isRow(found) ? only(found, fields) : null;
}

const fill = (template: string, ids: readonly string[], made: string) =>
  template.replace(/\{(\d|new)\}/g, (_m, k: string) => (k === 'new' ? made : (ids[Number(k) - 1] ?? '')));

const checkFor = (read: ChangeCheck, ids: readonly string[], made: string): ChangeCheck => ({
  ...read,
  path: fill(read.path, ids, made),
  ...(read.id === undefined ? {} : { id: fill(read.id, ids, made) }),
});

/** The course of a path: named by it, or by the resource it starts with. */
async function courseOfPath(by: Caller, path: string, ids: readonly string[]): Promise<string | null> {
  const [, resource = ''] = path.split('/');
  const [id] = ids;
  if (id === undefined) return null;
  if (resource === 'courses') return id;
  const known: readonly string[] = [
    ...['activities', 'attendance', 'announcements', 'assignments', 'discussions', 'folders', 'groups', 'attendance-schedules'],
  ];
  if (!known.includes(resource)) return null;
  return (await loadVisibleCourseAccess(by.env, id, by.userId, resource as CourseResource))?.courseId ?? null;
}

/** The same value whatever order its keys are in: a `jsonb` column does not keep it. */
const same = (a: unknown, b: unknown): boolean => canonical(a) === canonical(b);
const canonical = (v: unknown): string =>
  JSON.stringify(v ?? null, (_k, x: unknown) => (isRow(x) ? Object.fromEntries(Object.entries(x).sort()) : x));

const byteLength = (v: unknown) => new TextEncoder().encode(JSON.stringify(v ?? null)).byteLength;

/**
 * Makes the call and writes down what it changed. The record is made after the fact and never fails the call: what was done is done,
 * and the audit log has it in any case.
 */
export async function recorded(
  by: Caller,
  { call, ids }: { call: McpCall; ids: string[] },
  path: string,
  sent: Row,
  make: () => Promise<Response>,
): Promise<Response> {
  const write = call.write;
  if (!write) return make();
  // Its reads are not among those the person allowed the tool, and it does not see them.
  const reader: Caller = { ...by, session: { auth_time: by.session.auth_time, fam: by.session.fam, tv: by.session.tv } };
  const [before, course] = await Promise.all([
    write.read === undefined || write.action === 'create' ? null : readThing(reader, checkFor(write.read, ids, ''), write.fields),
    write.course === undefined ? courseOfPath(reader, path, ids) : null,
  ]);
  const res = await make();
  if (!res.ok || res.status === 202) return res;
  try {
    const parsed: unknown = res.status === 204 ? {} : await res.clone().json();
    await record(reader, write, path, { ids, before, sent, answer: isRow(parsed) ? parsed : {} }, course);
  } catch (e) {
    captureError(e, { route: 'mcp:record' });
  }
  return res;
}

/** The id of what was made: of itself, or the one activity questions were copied into. */
function madeId({ id, activity_ids }: Row): string {
  const made: unknown = id ?? (Array.isArray(activity_ids) ? activity_ids[0] : undefined);
  return typeof made === 'string' ? made : '';
}

async function record(
  by: Caller,
  write: McpWrite,
  path: string,
  c: Pick<Change, 'ids' | 'before' | 'sent' | 'answer'>,
  course: string | null,
): Promise<void> {
  const made = madeId(c.answer);
  const check = write.read === undefined ? null : checkFor(write.read, c.ids, made);
  const after =
    write.action === 'delete'
      ? null
      : check !== null
        ? await readThing(by, check, write.fields)
        : only(write.action === 'create' ? { ...c.sent, ...c.answer } : c.sent, write.fields);
  // Nothing is different: nothing to tell.
  if (write.action === 'edit' && c.before !== null && same(c.before, after)) return;
  const change: Change = { ...c, after, read: async (path) => (await readApi(by, path)) ?? {} };
  const undo = (await write.undo?.(change)) ?? null;
  const shown = after ?? c.before ?? {};
  const title = (await write.title?.(shown, change)) ?? (typeof shown.title === 'string' ? shown.title : '');
  const tooBig = byteLength(c.before) + byteLength(after) + byteLength(undo) > POLICY.AI_CHANGE_MAX_BYTES;
  await createDb(by.env.UNICOU_DB)
    .insert(aiChanges)
    .values({
      id: uuidv7(),
      actorId: by.userId,
      courseId: write.course === undefined ? course : await write.course(change),
      target: write.target,
      targetId: write.action === 'create' && made !== '' ? made : (c.ids.at(-1) ?? null),
      parentId: !path.startsWith('/courses/') && c.ids.length > 1 ? c.ids[0] : null,
      action: write.action,
      title: title.slice(0, 200),
      before: tooBig ? null : c.before,
      after: tooBig ? null : after,
      undo: tooBig ? null : undo,
      check: tooBig ? null : check,
      createdAt: new Date(now()),
    });
}

export interface AiChangeJson {
  id: string;
  target: McpTarget;
  target_id: string | null;
  /** What target_id is a row of: the attendance sheet or the assignment, when target_id is a student's. */
  parent_id: string | null;
  action: 'create' | 'edit' | 'delete';
  title: string;
  by: { id: string; display_name: string };
  /** Only what differs. `before` is absent when it is not known. */
  fields: { field: string; before?: unknown; after?: unknown }[];
  can_undo: boolean;
  undone_at: number | null;
  created_at: number;
  /** The person asking has closed the notice this is in. */
  dismissed: boolean;
}

const fresh = () => gt(aiChanges.createdAt, new Date(now() - POLICY.AI_CHANGE_RETENTION));

function differing(before: Row | null, after: Row | null): AiChangeJson['fields'] {
  return [...new Set([...Object.keys(before ?? {}), ...Object.keys(after ?? {})])]
    .filter((f) => !same(before?.[f], after?.[f]))
    .map((field) => ({ field, ...(before === null ? {} : { before: before[field] }), ...(after === null ? {} : { after: after[field] }) }));
}

/** GET /ai-changes: of a course (its staff see everybody's, a student their own), or the person's own things. */
export async function listAiChanges(
  env: Env,
  userId: string,
  course: { id: string; staff: boolean } | null,
): Promise<{ results: AiChangeJson[] }> {
  const rows = await createDb(env.UNICOU_DB)
    .select({ change: aiChanges, name: users.displayName, until: dismissals.dismissedUntil })
    .from(aiChanges)
    .innerJoin(users, eq(users.id, aiChanges.actorId))
    .leftJoin(
      dismissals,
      and(eq(dismissals.userId, userId), eq(dismissals.courseId, course?.id ?? ''), eq(dismissals.target, aiChanges.target)),
    )
    .where(
      and(
        course === null ? isNull(aiChanges.courseId) : eq(aiChanges.courseId, course.id),
        course?.staff === true ? undefined : eq(aiChanges.actorId, userId),
        fresh(),
      ),
    )
    .orderBy(desc(aiChanges.createdAt), desc(aiChanges.id))
    .limit(POLICY.AI_CHANGE_LIST_MAX);
  return {
    results: rows.map(({ change: r, name, until }) => ({
      id: r.id,
      target: r.target,
      target_id: r.targetId,
      parent_id: r.parentId,
      action: r.action,
      title: r.title,
      by: { id: r.actorId, display_name: name },
      fields: differing(r.before, r.after),
      can_undo: r.undo !== null && r.undoneAt === null,
      undone_at: r.undoneAt?.getTime() ?? null,
      created_at: r.createdAt.getTime(),
      dismissed: until !== null && r.createdAt <= until,
    })),
  };
}

/** PUT /ai-changes/dismissals: closes the notice of one kind of thing, up to the newest change the person was shown. */
export async function dismissAiChanges(env: Env, userId: string, courseId: string | null, target: McpTarget, until: number): Promise<void> {
  const dismissedUntil = new Date(Math.min(until, now()));
  await createDb(env.UNICOU_DB)
    .insert(dismissals)
    .values({ userId, courseId: courseId ?? '', target, dismissedUntil })
    .onConflictDoUpdate({
      target: [dismissals.userId, dismissals.courseId, dismissals.target],
      set: { dismissedUntil: sql`greatest(${dismissals.dismissedUntil}, excluded.dismissed_until)` },
    });
}

/**
 * POST /ai-changes/{id}/undo. Whoever may see the change may try; whether they may do it is the request's to say. Refused when the
 * thing is no longer as the tool left it: taking it back would also take back what somebody did since.
 */
export async function undoAiChange(by: Caller, id: string): Promise<void> {
  const db = createDb(by.env.UNICOU_DB);
  const [change] = await db
    .select()
    .from(aiChanges)
    .where(and(eq(aiChanges.id, id), fresh()))
    .limit(1);
  if (change === undefined) throw new AppError('common.errNotFound');
  if (change.actorId !== by.userId) {
    const [staff] =
      change.courseId === null
        ? []
        : await db
            .select({ role: courseMembers.courseRole })
            .from(courseMembers)
            .where(
              and(eq(courseMembers.courseId, change.courseId), eq(courseMembers.userId, by.userId), eq(courseMembers.status, 'active')),
            );
    if (staff === undefined || staff.role === 'student') throw new AppError('common.errNotFound');
  }
  if (change.undoneAt !== null) throw new AppError('aiChanges.errAlreadyUndone');
  if (change.undo === null) throw new AppError('aiChanges.errCannotUndo');
  if (change.check !== null) {
    const fields = Object.keys(change.after ?? change.before ?? {});
    const current = await readThing(by, change.check, fields);
    if (!same(current, change.after === null ? null : only(change.after, fields))) throw new AppError('aiChanges.errChangedSince');
  }
  // Claimed first, so that two presses do it once; given back if it does not work out.
  const claimed = await db
    .update(aiChanges)
    .set({ undoneAt: new Date(now()), undoneBy: by.userId })
    .where(and(eq(aiChanges.id, id), isNull(aiChanges.undoneAt)))
    .returning({ id: aiChanges.id });
  if (claimed.length === 0) throw new AppError('aiChanges.errAlreadyUndone');
  let res: Response | undefined;
  try {
    res = await callApi(by, change.undo);
  } finally {
    if (res?.ok !== true) await db.update(aiChanges).set({ undoneAt: null, undoneBy: null }).where(eq(aiChanges.id, id));
  }
  if (!res.ok) throw new AppError('aiChanges.errUndoFailed', { extra: { reason: await reasonOf(res) } });
  await res.body?.cancel();
}

async function reasonOf(res: Response): Promise<string> {
  const body: unknown = await res.json().catch(() => null);
  const error = isRow(body) ? body.error : null;
  return isRow(error) && typeof error.code === 'string' ? error.code : 'common.errInternal';
}
