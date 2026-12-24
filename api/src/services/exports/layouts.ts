/**
 * School-administration export format (SDD §22.43, P1-10): saved layouts, the columns a layout may pick from, and applying one to the rows an
 * export generates. A column that no longer exists (a deleted assignment, a component whose weight is now 0) stays in
 * the file, empty: the school's system expects the same columns in the same places.
 */
import { and, eq, inArray } from 'drizzle-orm';
import { createDb, type Database, exportLayouts } from '../../db';
import { read, type Read } from '../../db/read';
import type { Env } from '../../env';
import { now } from '../../lib/time';
import { writeTogether } from '../../lib/writeTogether';
import { type ExportLayout, exportLayout, type LayoutKind } from '../../schemas/exports';
import { auditInsert, type RequestMeta } from '../admin/audit';
import { exportColumns, type ExportColumn } from './generators';
import { localeOf } from '../accounts/users';

function parse(json: string | undefined): ExportLayout | null {
  if (json === undefined) return null;
  const r = exportLayout.safeParse(JSON.parse(json));
  return r.success ? r.data : null;
}

export interface SavedLayouts {
  mine: ExportLayout | null;
  course: ExportLayout | null;
}

/** The saved layouts of one kind: the operator's own and the course's; rides the sign-in check. */
export function savedLayoutsRead(db: Database, courseId: string, userId: string, kind: LayoutKind): Read<SavedLayouts> {
  const t = exportLayouts;
  const saved = db
    .select({ user_id: t.userId, config: t.configJson })
    .from(t)
    .where(and(eq(t.courseId, courseId), eq(t.kind, kind), inArray(t.userId, [userId, ''])));
  return read([saved], ([rows]) => ({
    mine: parse(rows.find((r) => r.user_id === userId)?.config),
    course: parse(rows.find((r) => r.user_id === '')?.config),
  }));
}

export async function getExportLayouts(
  env: Env,
  courseId: string,
  userId: string,
  kind: LayoutKind,
  saved: SavedLayouts,
): Promise<{ kind: LayoutKind; available: ExportColumn[] } & SavedLayouts> {
  // Column titles are shown in the operator's locale.
  return { kind, available: await exportColumns(env, courseId, kind, await localeOf(env, userId)), ...saved };
}

export async function putExportLayout(
  env: Env,
  courseId: string,
  actorId: string,
  kind: LayoutKind,
  input: { scope: 'mine' | 'course'; layout: ExportLayout | null },
  saved: SavedLayouts,
  meta: RequestMeta,
) {
  const db = createDb(env.UNICOU_DB);
  const t = exportLayouts;
  const userId = input.scope === 'mine' ? actorId : '';
  const where = and(eq(t.courseId, courseId), eq(t.kind, kind), eq(t.userId, userId));
  const values = input.layout === null ? null : { configJson: JSON.stringify(input.layout), updatedBy: actorId, updatedAt: now() };
  await writeTogether(db, [
    values === null
      ? db.delete(t).where(where)
      : db
          .insert(t)
          .values({ courseId, kind, userId, ...values })
          .onConflictDoUpdate({ target: [t.courseId, t.kind, t.userId], set: values }),
    auditInsert(db, {
      actorId,
      courseId,
      action: 'export.layout',
      targetType: 'course',
      targetId: courseId,
      details: { kind, scope: input.scope, columns: input.layout?.columns.length ?? 0 },
      ...meta,
    }),
  ]);
  return getExportLayouts(env, courseId, actorId, kind, { ...saved, [input.scope]: input.layout });
}

/**
 * The generator's rows (its first row is the heading, `available` names its columns in order) rearranged into the
 * layout's columns.
 */
export async function* applyLayout(
  rows: AsyncIterable<unknown[][]>,
  available: readonly ExportColumn[],
  layout: ExportLayout,
): AsyncGenerator<unknown[][]> {
  const at = new Map(available.map((c, i) => [c.key, i]));
  let headed = false;
  for await (const batch of rows) {
    let data = batch;
    if (!headed && batch.length > 0) {
      headed = true;
      const heading = batch[0] ?? [];
      data = batch.slice(1);
      if (layout.header)
        yield [
          layout.columns.map((c) => {
            const i = at.get(c.key);
            return c.title ?? (i === undefined ? '' : heading[i]);
          }),
        ];
    }
    yield data.map((row) =>
      layout.columns.map((c) => {
        if (c.key === 'text') return c.value ?? '';
        const i = at.get(c.key);
        return i === undefined ? '' : row[i];
      }),
    );
  }
}
