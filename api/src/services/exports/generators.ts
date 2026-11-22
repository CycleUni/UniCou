/**
 * Export row generators (SDD §15). Each yields batches of rows (header first) read from D1 only, ordered
 * by seat number, including only `closed` units. Anonymous activities never carry identities.
 */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { attendanceRows } from '../attendance/summary';
import { summaryStats } from '../stats/stats';

export type ExportKind = 'attendance' | 'grade_summary' | 'activity_result' | 'exam_scores';
/** Kinds accepted by POST /courses/{cid}/exports (exam_scores since M5-B06, T-EXAM-06). */
export const MVP_KINDS: readonly ExportKind[] = ['attendance', 'grade_summary', 'activity_result', 'exam_scores'];

export const KIND_LABEL: Record<ExportKind, string> = {
  attendance: '點名',
  grade_summary: '成績總表',
  activity_result: '作答結果',
  exam_scores: '考卷成績',
};

const BATCH = 500;

async function hasLiveUnits(env: Env, courseId: string): Promise<boolean> {
  const r = await env.DB.prepare(
    `SELECT EXISTS (SELECT 1 FROM activities WHERE course_id = ?1 AND status IN ('open', 'closing', 'flushing', 'flush_failed'))
         OR EXISTS (SELECT 1 FROM attendance_sessions WHERE course_id = ?1 AND status IN ('open', 'closing', 'flushing', 'flush_failed')) AS live`,
  )
    .bind(courseId)
    .first<{ live: number }>();
  return r?.live === 1;
}

const NOTE = '註：進行中或結算中的活動與點名未納入';

async function* attendance(env: Env, courseId: string): AsyncGenerator<unknown[][]> {
  if (await hasLiveUnits(env, courseId)) yield [[NOTE]];
  yield await attendanceRows(env, courseId);
}

async function* gradeSummary(env: Env, courseId: string): AsyncGenerator<unknown[][]> {
  if (await hasLiveUnits(env, courseId)) yield [[NOTE]];
  yield [['座號', '學號', '姓名', '準時', '遲到', '未到', '請假', '出席率', '作答數', '題數', '作答率', '答對數', '答對率']];
  let cursor;
  for (;;) {
    const page = await summaryStats(env, courseId, { cursor, limit: 100 });
    yield page.results.map((r) => [
      r.seat_no,
      r.student_no,
      r.display_name,
      r.on_time,
      r.late,
      r.absent,
      r.leave,
      r.attendance_rate,
      r.answered,
      r.total_items,
      r.answer_rate,
      r.correct,
      r.correct_rate,
    ]);
    if (page.next_cursor === null) break;
    const { decodeCursor } = await import('../../lib/cursor');
    cursor = decodeCursor(page.next_cursor) ?? undefined;
    if (cursor === undefined) break;
  }
}

/** Preconditions checked when the job is requested (409 while settling, SDD §15). */
export async function assertActivityExportable(
  env: Env,
  courseId: string,
  activityId: string | undefined,
  opts: { examOnly?: boolean } = {},
): Promise<void> {
  if (activityId === undefined)
    throw new AppError('common.errValidation', { extra: { fields: { 'params.activity_id': 'exports.validation.activityRequired' } } });
  const a = await env.DB.prepare(`SELECT status, kind FROM activities WHERE id = ? AND course_id = ? AND deleted_at IS NULL`)
    .bind(activityId, courseId)
    .first<{ status: string; kind: string }>();
  if (a === null) throw new AppError('common.errNotFound');
  if (opts.examOnly === true && a.kind !== 'exam') throw new AppError('exam.errNotExam');
  if (a.status !== 'closed')
    throw new AppError(['open', 'closing', 'flushing', 'flush_failed'].includes(a.status) ? 'live.errSettling' : 'export.errNotReady');
}

async function* activityResult(env: Env, courseId: string, activityId: string): AsyncGenerator<unknown[][]> {
  const act = await env.DB.prepare(
    `SELECT run_no, anonymous, answer_mode FROM activities WHERE id = ? AND course_id = ? AND status = 'closed'`,
  )
    .bind(activityId, courseId)
    .first<{ run_no: number; anonymous: number; answer_mode: string }>();
  if (act === null) throw new AppError('export.errNotReady');
  const anonymous = act.anonymous === 1;
  // Group activities (T-QST-09) name the answering group; never for anonymous ones (D-05).
  const group = act.answer_mode === 'group' && !anonymous;
  const labels = new Map(
    (
      await env.DB.prepare(`SELECT o.id, o.label FROM item_options o JOIN activity_items i ON i.id = o.item_id WHERE i.activity_id = ?`)
        .bind(activityId)
        .all<{ id: string; label: string }>()
    ).results.map((o) => [o.id, o.label]),
  );
  yield [
    anonymous
      ? ['題目', '回答', '是否正確', '送出時間']
      : [...(group ? ['組別'] : []), '座號', '學號', '姓名', '題目', '回答', '是否正確', '送出時間'],
  ];
  // Anonymous rows are ordered by response id, never by seat (ordering by seat would leak identity).
  const order = anonymous ? 'r.id' : 'COALESCE(cm.seat_no, 1000000000), r.user_id, i.sort';
  for (let offset = 0; ; offset += BATCH) {
    const { results } = await env.DB.prepare(
      `SELECT cm.seat_no, cm.student_no, u.display_name, i.prompt, r.answer_json, r.is_correct, r.submitted_at,
              (SELECT s.group_name FROM activity_group_snapshots s WHERE s.activity_id = r.activity_id AND s.run_no = r.run_no AND s.group_id = r.group_id LIMIT 1) AS group_name
         FROM responses r JOIN activity_items i ON i.id = r.item_id JOIN users u ON u.id = r.user_id
         LEFT JOIN course_members cm ON cm.course_id = ? AND cm.user_id = r.user_id
        WHERE r.activity_id = ? AND r.run_no = ? ORDER BY ${order} LIMIT ? OFFSET ?`,
    )
      .bind(courseId, activityId, act.run_no, BATCH, offset)
      .all<{
        seat_no: number | null;
        student_no: string | null;
        display_name: string;
        prompt: string;
        answer_json: string;
        is_correct: number | null;
        submitted_at: number;
        group_name: string | null;
      }>();
    yield results.map((r) => {
      const a = JSON.parse(r.answer_json) as { options?: string[]; text?: string; file_id?: string; note?: string };
      const answer =
        a.file_id !== undefined
          ? `[圖片]${a.note ? ` ${a.note}` : ''}` // image answer (T-QST-08): the file itself is viewed in the app
          : (a.text ?? (a.options ?? []).map((id) => labels.get(id) ?? id).join('、'));
      const correct = r.is_correct === null ? '' : r.is_correct === 1 ? '正確' : '錯誤';
      const at = new Date(r.submitted_at + 8 * 3_600_000).toISOString().slice(0, 19).replace('T', ' ');
      return anonymous
        ? [r.prompt, answer, correct, at]
        : [...(group ? [r.group_name] : []), r.seat_no, r.student_no, r.display_name, r.prompt, answer, correct, at];
    });
    if (results.length < BATCH) break;
  }
}

/**
 * exam_scores (SDD §15, T-EXAM-06): one row per active student by seat — status, hand-in time, auto / manual /
 * total score and every item's score (blank = unanswered or not yet graded).
 */
async function* examScores(env: Env, courseId: string, activityId: string): AsyncGenerator<unknown[][]> {
  const act = await env.DB.prepare(`SELECT run_no FROM activities WHERE id = ? AND course_id = ? AND kind = 'exam' AND status = 'closed'`)
    .bind(activityId, courseId)
    .first<{ run_no: number }>();
  if (act === null) throw new AppError('export.errNotReady');
  const { results: items } = await env.DB.prepare(`SELECT id, type, points FROM activity_items WHERE activity_id = ? ORDER BY sort, id`)
    .bind(activityId)
    .all<{ id: string; type: string; points: number | null }>();
  const total = Math.round(items.reduce((s, i) => s + (i.points ?? 0), 0) * 100) / 100;
  const STATUS: Record<string, string> = { in_progress: '作答中未交卷', submitted: '已交卷（待批改）', graded: '已批改' };
  yield [
    [
      '座號',
      '學號',
      '姓名',
      '狀態',
      '交卷時間',
      '自動計分',
      '人工批改',
      `總分（滿分 ${total}）`,
      ...items.map((i, k) => `第 ${k + 1} 題（${i.points ?? 0} 分）`),
    ],
  ];
  for (let offset = 0; ; offset += BATCH) {
    const { results } = await env.DB.prepare(
      `SELECT cm.user_id, cm.seat_no, cm.student_no, u.display_name, s.id AS sid, s.status, s.submitted_at, s.auto_score, s.manual_score, s.total_score
         FROM course_members cm JOIN users u ON u.id = cm.user_id
         LEFT JOIN submissions s ON s.activity_id = ?2 AND s.run_no = ?3 AND s.respondent_key = 'u:' || cm.user_id
        WHERE cm.course_id = ?1 AND cm.course_role = 'student' AND cm.status = 'active'
        ORDER BY COALESCE(cm.seat_no, 1000000000), cm.user_id LIMIT ?4 OFFSET ?5`,
    )
      .bind(courseId, activityId, act.run_no, BATCH, offset)
      .all<{
        user_id: string;
        seat_no: number | null;
        student_no: string | null;
        display_name: string;
        sid: string | null;
        status: string | null;
        submitted_at: number | null;
        auto_score: number | null;
        manual_score: number | null;
        total_score: number | null;
      }>();
    const sids = results.flatMap((r) => (r.sid === null ? [] : [r.sid]));
    const scores = new Map<string, number | null>();
    if (sids.length > 0) {
      const { results: rs } = await env.DB.prepare(
        `SELECT r.submission_id, r.item_id, r.score, r.graded_at, i.type FROM responses r JOIN activity_items i ON i.id = r.item_id
          WHERE r.submission_id IN (SELECT value FROM json_each(?))`,
      )
        .bind(JSON.stringify(sids))
        .all<{ submission_id: string; item_id: string; score: number | null; graded_at: number | null; type: string }>();
      for (const x of rs)
        scores.set(
          `${x.submission_id}:${x.item_id}`,
          x.type === 'text' || x.type === 'image' ? (x.graded_at === null ? null : x.score) : x.score,
        );
    }
    yield results.map((r) => [
      r.seat_no,
      r.student_no,
      r.display_name,
      r.status === null ? '未作答' : (STATUS[r.status] ?? r.status),
      r.submitted_at === null ? '' : new Date(r.submitted_at + 8 * 3_600_000).toISOString().slice(0, 19).replace('T', ' '),
      r.auto_score,
      r.manual_score,
      r.total_score,
      ...items.map((i) => (r.sid === null ? null : (scores.get(`${r.sid}:${i.id}`) ?? null))),
    ]);
    if (results.length < BATCH) break;
  }
}

export function rowsFor(env: Env, courseId: string, kind: ExportKind, params: { activity_id?: string }): AsyncGenerator<unknown[][]> {
  switch (kind) {
    case 'attendance':
      return attendance(env, courseId);
    case 'grade_summary':
      return gradeSummary(env, courseId);
    case 'activity_result':
      return activityResult(env, courseId, params.activity_id ?? '');
    case 'exam_scores':
      return examScores(env, courseId, params.activity_id ?? '');
  }
}
