/**
 * What a course change tells each member's Home (SDD §22.10). GET /me/home is the reference: a nudge carries a row only
 * when it is exactly what /me/home would list for that member, else it is a bare nudge and Home re-reads.
 *  - opened: the row (staff always; a student only when the course is visible to students and, for attendance, the
 *    teacher left `show_on_home` on). A student's exam is a bare nudge: whether it is open for them depends on their
 *    own window (T-EXAM-14), which only /me/home works out.
 *  - closed: remove the row by id (nothing to read).
 *  - refetch (a reset run, an exam's class period ending): a bare nudge.
 * A student who must not see the unit gets nothing at all.
 */
import { studentTitle } from '../../services/activities/titles';
import type { UiLocale } from '../../lib/localeText';
import type { CourseRole } from '../../services/courses/membership';
import type { HomeLive } from '../../services/home/home';
import type { HomeNudge } from './UserLive';

export interface HomeChange {
  kind: 'attendance' | 'activity';
  op: 'open' | 'close' | 'refetch';
}

export interface HomeNudgeInput {
  courseId: string;
  courseTitle: string;
  visibleToStudents: boolean;
  /** By unit id. */
  changes: ReadonlyMap<string, HomeChange>;
  /** D1 rows of the opened sheets / activities (missing = deleted). */
  sheets: ReadonlyMap<
    string,
    { id: string; title: string; status: string; opened_at: number | null; closes_at: number | null; show_on_home: boolean }
  >;
  activities: ReadonlyMap<
    string,
    { id: string; kind: string; title: string; status: string; opened_at: number | null; ends_at: number | null }
  >;
}

/** The unit id of a Home event's data (`attendance_id` / `activity_id`), null when absent. */
export function homeUnitId(kind: string | undefined, data: unknown): string | null {
  if (kind === undefined || typeof data !== 'object' || data === null) return null;
  const v = (data as Record<string, unknown>)[`${kind}_id`];
  return typeof v === 'string' && v !== '' ? v : null;
}

/**
 * `done`: the opened units this member already did (a student re-opening a unit they finished), as /me/home marks them.
 * `locale`: this member's, so a row title renders as /me/home renders it for them (a student's exam stays bare).
 */
export function homeNudgesFor(
  input: HomeNudgeInput,
  role: CourseRole,
  done: ReadonlySet<string> = new Set(),
  locale: UiLocale = 'zh-TW',
): HomeNudge[] {
  const staff = role !== 'student';
  if (!staff && !input.visibleToStudents) return [];
  const out: HomeNudge[] = [];
  const bare = (kind: HomeChange['kind']) => ({ course_id: input.courseId, kind });
  const row = (r: Omit<HomeLive, 'course_id' | 'course_title' | 'role' | 'done'>): HomeLive => ({
    course_id: input.courseId,
    course_title: input.courseTitle,
    role,
    done: done.has(r.id),
    ...r,
  });
  for (const [id, c] of input.changes) {
    if (c.op === 'refetch') {
      out.push(bare(c.kind));
      continue;
    }
    const remove = { ...bare(c.kind), op: 'remove' as const, id };
    if (c.op === 'close') {
      out.push(remove);
      continue;
    }
    if (c.kind === 'attendance') {
      const s = input.sheets.get(id);
      if (s === undefined || s.status !== 'open') out.push(remove);
      else if (staff || s.show_on_home)
        out.push({
          ...bare('attendance'),
          op: 'upsert',
          item: row({
            kind: 'attendance',
            id,
            title: s.title,
            activity_kind: null,
            phase: s.status,
            opened_at: s.opened_at,
            ends_at: s.closes_at,
          }),
        });
      continue;
    }
    const a = input.activities.get(id);
    if (a === undefined || a.status !== 'open') out.push(remove);
    else if (!staff && a.kind === 'exam') out.push(bare('activity'));
    else
      out.push({
        ...bare('activity'),
        op: 'upsert',
        item: row({
          kind: 'activity',
          id,
          title: staff ? a.title : studentTitle(a.kind, a.title, [], locale),
          activity_kind: a.kind,
          phase: a.status,
          opened_at: a.opened_at,
          ends_at: a.ends_at,
        }),
      });
  }
  return out;
}
