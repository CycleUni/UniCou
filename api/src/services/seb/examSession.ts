/** When an exam-only session (examScope.ts) ends: the student's time on the exam, judged from the activity's state. */
import type { Env } from '../../env';
import { POLICY } from '../../lib/policy';
import { createDb } from '../../db';
import { readTogether, runRead } from '../../db/read';
import { activityRowRead } from '../activities/activities';
import { liveExamTimes, myWindowRead, windowStateOf } from '../exams/windows';
import type { ExamScope } from './examScope';

/**
 * Where the session for [activityId] ends, for a family started at [startedAt] (ms), judged at [t]; null when it already
 * has. Before the exam opens (a student waiting in SEB) and while it runs without a deadline only the cap applies.
 */
export async function examSessionScope(
  env: Env,
  activityId: string,
  userId: string,
  startedAt: number,
  t: number,
): Promise<ExamScope | null> {
  const db = createDb(env.UNICOU_DB);
  const { row, window } = await runRead(
    db,
    readTogether({ row: activityRowRead(db, activityId), window: myWindowRead(db, activityId, userId) }),
  );
  if (row === null) return null;
  const cap = startedAt + POLICY.EXAM_SESSION_MAX;
  let end: number | null = null;
  if (row.status !== 'draft' && row.status !== 'ready' && row.status !== 'scheduled') {
    // Where the time counts from the student's own start only the DO knows their deadline (SDD §22.94).
    const own = (await liveExamTimes(env, [row], userId)).get(row.id);
    const st = windowStateOf(row, row.kind === 'exam' ? window : null, t, own);
    const closedAt = row.status === 'open' ? null : (row.closed_at ?? row.status_changed_at);
    if (st.ends_at !== null) end = st.ends_at;
    else if (st.state === 'pending') end = null;
    else if (st.state === 'class' || st.state === 'extended' || st.state === 'makeup') end = closedAt;
    else end = closedAt ?? row.general_ended_at ?? row.ends_at ?? t;
  }
  const until = Math.min(cap, end === null ? cap : end + POLICY.EXAM_SESSION_GRACE);
  return until > t ? { activityId, courseId: row.course_id, until } : null;
}
