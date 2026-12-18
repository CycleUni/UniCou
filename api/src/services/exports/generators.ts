/**
 * Export row generators (SDD §15). Each yields batches of rows (header first) read from D1 only, ordered
 * by seat number, including only `closed` units. Anonymous activities never carry identities.
 */
import { itemType } from '../../db/itemType';
import { specFields } from '../../durable-objects/live/policies/questionTypes';
import { and, asc, eq, exists, inArray, isNull, sql } from 'drizzle-orm';
import {
  activities,
  activityGroupSnapshots,
  activityItems,
  attendanceSessions,
  courseMembers,
  createDb,
  itemOptions,
  responses,
  submissions,
  users,
  runBatch,
} from '../../db';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { attendanceRows } from '../attendance/summary';
import { inList } from '../../lib/sql';
import { summaryStats } from '../stats/stats';
import { decodeCursor } from '../../lib/cursor';
import { gradePage, homeworkColumns, type HomeworkCell, type HomeworkColumn } from '../grades/grades';
import type { GradeComponent } from '../../schemas/grades';
import { POLICY } from '../../lib/policy';
import { deviceLabel, monitorTotals, type MonitorDevice, type MonitorTotals } from '../exams/monitor';
import { examSettingsOf, paperShape } from '../../durable-objects/live/policies/exam';
import { now } from '../../lib/time';
import { activeWindows, isPending, type WindowRecord } from '../exams/windows';
import { countedResponse, countedStudents } from '../roster/counted';

export type ExportKind = 'attendance' | 'grade_summary' | 'activity_result' | 'exam_scores' | 'weighted_grades';
/** Kinds accepted by POST /courses/{cid}/exports (exam_scores since M5-B06, T-EXAM-06; weighted_grades T-GRD-08). */
export const MVP_KINDS: readonly ExportKind[] = ['attendance', 'grade_summary', 'activity_result', 'exam_scores', 'weighted_grades'];

export const KIND_LABEL: Record<ExportKind, string> = {
  attendance: '點名',
  grade_summary: '成績總表',
  activity_result: '作答結果',
  exam_scores: '考卷成績',
  weighted_grades: '平時成績',
};

const BATCH = 500;

async function hasLiveUnits(env: Env, courseId: string): Promise<boolean> {
  const db = createDb(env.UNICOU_DB);
  const LIVE = ['open', 'closing', 'flushing', 'flush_failed'] as const;
  // A bare `SELECT EXISTS … OR EXISTS …` has no FROM, which the builder cannot express.
  const [r] = await db.execute<{ live: number }>(
    sql`SELECT ${exists(
      db
        .select({ one: sql`1` })
        .from(activities)
        .where(and(eq(activities.courseId, courseId), inArray(activities.status, LIVE))),
    )} OR ${exists(
      db
        .select({ one: sql`1` })
        .from(attendanceSessions)
        .where(and(eq(attendanceSessions.courseId, courseId), inArray(attendanceSessions.status, LIVE))),
    )} AS live`,
  );
  return r?.live === 1;
}

const NOTE = '註：進行中或結算中的活動與點名未納入';

async function* attendance(env: Env, courseId: string): AsyncGenerator<unknown[][]> {
  if (await hasLiveUnits(env, courseId)) yield [[NOTE]];
  yield await attendanceRows(env, courseId);
}

/**
 * Per-assignment columns (T-HW-03, SDD §22.26), in due order: a scored assignment gives the score (「未評分」
 * when submitted but not graded yet, 「未繳」 otherwise) and its header names the full marks — 「未公布」 while
 * students cannot see the scores; an unscored one gives 「已繳」／「未繳」.
 */
export function homeworkHeader(a: HomeworkColumn): string {
  if (a.max_score === null) return `作業：${a.title}（繳交）`;
  return `作業：${a.title}（滿分 ${a.max_score}${a.scores_released ? '' : '，未公布'}）`;
}

export function homeworkCell(a: HomeworkColumn, c: HomeworkCell | undefined): string | number {
  if (!c?.submitted) return '未繳';
  if (a.max_score === null) return '已繳';
  return c.score ?? '未評分';
}

export interface ExportColumn {
  key: string;
  title: string;
}

const STUDENT_COLUMNS: ExportColumn[] = [
  { key: 'seat_no', title: '座號' },
  { key: 'student_no', title: '學號' },
  { key: 'name', title: '姓名' },
];

const SUMMARY_COLUMNS: ExportColumn[] = [
  ...STUDENT_COLUMNS,
  { key: 'on_time', title: '準時' },
  { key: 'late', title: '遲到' },
  { key: 'absent', title: '未到' },
  { key: 'leave', title: '請假' },
  { key: 'attendance_rate', title: '出席率' },
  { key: 'answered', title: '作答數' },
  { key: 'total_items', title: '題數' },
  { key: 'answer_rate', title: '作答率' },
  { key: 'correct', title: '答對數' },
  { key: 'correct_rate', title: '答對率' },
];

const homeworkColumn = (a: HomeworkColumn): ExportColumn => ({ key: `homework:${a.id}`, title: homeworkHeader(a) });

const weightedColumns = (page: Awaited<ReturnType<typeof gradePage>>): ExportColumn[] => [
  ...STUDENT_COLUMNS,
  ...page.components.map((c) => ({
    key: `component:${c.key}`,
    title: `${COMPONENT_LABEL[c.key]}（${c.weight}%${c.available ? '' : '，未納入'}）`,
  })),
  { key: 'total', title: '平時成績' },
  ...page.assignments.map(homeworkColumn),
];

/** The columns of a grade export, in the order its rows have them (what a school format picks from). */
export async function exportColumns(env: Env, courseId: string, kind: 'grade_summary' | 'weighted_grades'): Promise<ExportColumn[]> {
  if (kind === 'weighted_grades') return weightedColumns(await gradePage(env, courseId, { limit: 1 }));
  return [...SUMMARY_COLUMNS, ...(await homeworkColumns(env, courseId, [])).assignments.map(homeworkColumn)];
}

/** `note`: say that running activities are not counted. A file for the school's system must not carry that line. */
async function* gradeSummary(env: Env, courseId: string, note: boolean): AsyncGenerator<unknown[][]> {
  if (note && (await hasLiveUnits(env, courseId))) yield [[NOTE]];
  let cursor;
  let header = false;
  for (;;) {
    const page = await summaryStats(env, courseId, { cursor, limit: 100 });
    const hw = await homeworkColumns(
      env,
      courseId,
      page.results.map((r) => r.user_id),
    );
    if (!header) {
      header = true;
      yield [[...SUMMARY_COLUMNS, ...hw.assignments.map(homeworkColumn)].map((c) => c.title)];
    }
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
      ...hw.assignments.map((a) => homeworkCell(a, hw.of(r.user_id, a.id))),
    ]);
    if (page.next_cursor === null) break;
    const { decodeCursor } = await import('../../lib/cursor');
    cursor = decodeCursor(page.next_cursor) ?? undefined;
    if (cursor === undefined) break;
  }
}

const COMPONENT_LABEL: Record<GradeComponent, string> = {
  attendance: '出席',
  answer_rate: '作答率',
  correct_rate: '答對率',
  exam: '考卷',
  homework: '作業',
  peer: '互評',
};

const pct = (f: number | null) => (f === null ? null : Math.round(f * 10_000) / 100);

/**
 * weighted_grades (T-GRD-08, SDD §22.19): one row per active student by seat — each weighted component as a
 * percentage, then the weighted total, then one column per assignment (homeworkCell). A component without data
 * yet is marked 「未納入」 in its header.
 */
async function* weightedGrades(env: Env, courseId: string, note: boolean): AsyncGenerator<unknown[][]> {
  if (note && (await hasLiveUnits(env, courseId))) yield [[NOTE]];
  let cursor;
  let header = false;
  for (;;) {
    const page = await gradePage(env, courseId, { cursor, limit: 100 });
    if (!header) {
      header = true;
      yield [weightedColumns(page).map((c) => c.title)];
    }
    yield page.results.map((r) => [
      r.seat_no,
      r.student_no,
      r.display_name,
      ...page.components.map((c) => pct(r.scores[c.key])),
      r.total,
      ...page.assignments.map((a) => homeworkCell(a, r.homework[a.id])),
    ]);
    if (page.next_cursor === null) break;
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
  const [a] = await createDb(env.UNICOU_DB)
    .select({ status: activities.status, kind: activities.kind })
    .from(activities)
    .where(and(eq(activities.id, activityId), eq(activities.courseId, courseId), isNull(activities.deletedAt)))
    .limit(1);
  if (!a) throw new AppError('common.errNotFound');
  if (opts.examOnly === true && a.kind !== 'exam') throw new AppError('exam.errNotExam');
  if (a.status !== 'closed')
    throw new AppError(
      (['open', 'closing', 'flushing', 'flush_failed'] as string[]).includes(a.status) ? 'live.errSettling' : 'export.errNotReady',
    );
}

/** The answer column of activity_result: option labels, the text, an image marker, or 其他：<text> (T-QST-13). */
export function answerCell(answerJson: string, labels: ReadonlyMap<string, string>): string {
  const a = JSON.parse(answerJson) as {
    options?: string[];
    text?: string;
    file_id?: string;
    note?: string;
    other?: string;
    point?: { x: number; y: number };
    number?: number;
    vars?: Record<string, number>;
    order?: string[];
    unsure?: string;
  };
  // P1-31: the steps in the order given (`labels` holds their text).
  if (a.order !== undefined) {
    const text = (id: string) => labels.get(id) ?? id;
    return `${a.order.map(text).join(' → ')}${a.unsure === undefined ? '' : `（最不確定：${text(a.unsure)}）`}`;
  }
  // P1-6: the answer with the values that student was given.
  if (a.number !== undefined) {
    const vars = Object.entries(a.vars ?? {}).map(([k, v]) => `${k}=${v}`);
    return vars.length === 0 ? String(a.number) : `${a.number}（${vars.join('、')}）`;
  }
  // P1-5: where on the image, in percent from the left and the top.
  if (a.point !== undefined) return `[圖上位置] 左 ${Math.round(a.point.x * 100)}%、上 ${Math.round(a.point.y * 100)}%`;
  if (a.file_id !== undefined) return `[圖片]${a.note ? ` ${a.note}` : ''}`; // image answer (T-QST-08): the file itself is viewed in the app
  if (a.other !== undefined) return `其他：${a.other}`;
  return a.text ?? (a.options ?? []).map((id) => labels.get(id) ?? id).join('、');
}

async function* activityResult(env: Env, courseId: string, activityId: string): AsyncGenerator<unknown[][]> {
  const db = createDb(env.UNICOU_DB);
  const [act] = await db
    .select({ run_no: activities.runNo, anonymous: activities.anonymous, answer_mode: activities.answerMode })
    .from(activities)
    .where(and(eq(activities.id, activityId), eq(activities.courseId, courseId), eq(activities.status, 'closed')))
    .limit(1);
  if (!act) throw new AppError('export.errNotReady');
  const anonymous = act.anonymous;
  // Group activities (T-QST-09) name the answering group; never for anonymous ones (D-05).
  const group = act.answer_mode === 'group' && !anonymous;
  const [options, specs] = await runBatch(db, [
    db
      .select({ id: itemOptions.id, label: itemOptions.label })
      .from(itemOptions)
      .innerJoin(activityItems, eq(activityItems.id, itemOptions.itemId))
      .where(eq(activityItems.activityId, activityId)),
    // P1-31: an ordering answer names steps, which live in the item's definition.
    db
      .select({ spec_json: activityItems.specJson })
      .from(activityItems)
      .where(and(eq(activityItems.activityId, activityId), eq(activityItems.extKind, 'ordering'))),
  ]);
  const labels = new Map(options.map((o) => [o.id, o.label]));
  for (const s of specs) for (const step of specFields('ordering', s.spec_json).ordering?.steps ?? []) labels.set(step.id, step.text);
  yield [
    anonymous
      ? ['題目', '回答', '是否正確', '送出時間']
      : [...(group ? ['組別'] : []), '座號', '學號', '姓名', '題目', '回答', '是否正確', '送出時間'],
  ];
  // Anonymous rows are ordered by response id, never by seat (ordering by seat would leak identity).
  const order = anonymous
    ? [asc(responses.id)]
    : [sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, asc(responses.userId), asc(activityItems.sort)];
  const s = activityGroupSnapshots;
  for (let offset = 0; ; offset += BATCH) {
    const results = await db
      .select({
        seat_no: courseMembers.seatNo,
        student_no: courseMembers.studentNo,
        display_name: users.displayName,
        prompt: activityItems.prompt,
        answer_json: responses.answerJson,
        is_correct: responses.isCorrect,
        submitted_at: responses.submittedAt,
        group_name: sql<
          string | null
        >`(SELECT ${s.groupName} FROM ${s} WHERE ${s.activityId} = ${responses.activityId} AND ${s.runNo} = ${responses.runNo} AND ${s.groupId} = ${responses.groupId} LIMIT 1)`,
      })
      .from(responses)
      .innerJoin(activityItems, eq(activityItems.id, responses.itemId))
      .innerJoin(users, eq(users.id, responses.userId))
      .leftJoin(courseMembers, and(eq(courseMembers.courseId, courseId), eq(courseMembers.userId, responses.userId)))
      .where(
        and(
          eq(responses.activityId, activityId),
          eq(responses.runNo, act.run_no),
          countedResponse(courseId, responses.groupId, responses.userId),
        ),
      )
      .orderBy(...order)
      .limit(BATCH)
      .offset(offset);
    yield results.map((r) => {
      const answer = answerCell(r.answer_json, labels);
      const correct = r.is_correct === null ? '' : r.is_correct ? '正確' : '錯誤';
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
 * total score and every item's score (blank = unanswered or not yet graded), then — only when proctoring is on
 * (T-EXAM-11) — the proctoring totals (T-EXAM-09, SDD §22.28 / §22.30): times left, suspicious leaves, seconds
 * away, devices and device types.
 */
async function* examScores(env: Env, courseId: string, activityId: string): AsyncGenerator<unknown[][]> {
  const db = createDb(env.UNICOU_DB);
  const [act] = await db
    .select({
      run_no: activities.runNo,
      settings_json: activities.settingsJson,
      status: activities.status,
      ends_at: activities.endsAt,
      duration_sec: activities.durationSec,
      general_ended_at: activities.generalEndedAt,
      makeup_base_json: activities.makeupBaseJson,
    })
    .from(activities)
    .where(
      and(eq(activities.id, activityId), eq(activities.courseId, courseId), eq(activities.kind, 'exam'), eq(activities.status, 'closed')),
    )
    .limit(1);
  if (!act) throw new AppError('export.errNotReady');
  const items = await db
    .select({
      id: activityItems.id,
      type: itemType,
      points: activityItems.points,
      draw_group: activityItems.drawGroup,
      full_credit_run: activityItems.fullCreditRun,
    })
    .from(activityItems)
    .where(eq(activityItems.activityId, activityId))
    .orderBy(activityItems.sort, activityItems.id);
  const settings = examSettingsOf(act.settings_json);
  // Full marks per student (T-EXAM-13): fixed items + Σ pick × group points.
  const total = paperShape(items, settings.draw_groups).total_points;
  const monitored = settings.monitor;
  // T-EXAM-13 / 14 (SDD §22.32.9): which items each student drew, and each student's window (never the reason or note).
  const drawing = settings.draw_groups.length > 0;
  const windows = new Map(
    (await activeWindows(db, { id: activityId, course_id: courseId, run_no: act.run_no })).map((w) => [w.user_id, w]),
  );
  const t = now();
  const pendingUsers = new Set([...windows.values()].filter((w) => isPending(act, w, t)).map((w) => w.user_id));
  const itemNo = new Map(items.map((i, k) => [i.id, k + 1]));
  const monitor = monitored ? await monitorTotals(env, activityId, act.run_no) : null;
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
      ...(windows.size > 0 ? ['作答時段'] : []),
      ...(drawing ? ['抽到的題目'] : []),
      ...items.map((i, k) => `第 ${k + 1} 題（${i.points ?? 0} 分）${i.draw_group === null ? '' : `〔抽題 ${i.draw_group}〕`}`),
      ...(monitored
        ? [
            '離開作答畫面次數',
            `可疑離開次數（超過 ${POLICY.EXAM_MONITOR_SUSPICIOUS_MS / 1000} 秒）`,
            '累計離開秒數',
            '作答裝置數',
            '裝置類型',
            '其他紀錄',
          ]
        : []),
    ],
  ];
  for (let offset = 0; ; offset += BATCH) {
    const results = await db
      .select({
        user_id: courseMembers.userId,
        seat_no: courseMembers.seatNo,
        student_no: courseMembers.studentNo,
        display_name: users.displayName,
        sid: submissions.id,
        assigned_json: submissions.assignedJson,
        status: submissions.status,
        submitted_at: submissions.submittedAt,
        auto_score: submissions.autoScore,
        manual_score: submissions.manualScore,
        total_score: submissions.totalScore,
      })
      .from(courseMembers)
      .innerJoin(users, eq(users.id, courseMembers.userId))
      .leftJoin(
        submissions,
        and(
          eq(submissions.activityId, activityId),
          eq(submissions.runNo, act.run_no),
          eq(submissions.respondentKey, sql`'u:' || ${courseMembers.userId}`),
        ),
      )
      .where(countedStudents(courseId))
      .orderBy(sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, courseMembers.userId)
      .limit(BATCH)
      .offset(offset);
    const sids = results.flatMap((r) => (r.sid === null ? [] : [r.sid]));
    const scores = new Map<string, number | null>();
    if (sids.length > 0) {
      const rs = await db
        .select({
          submission_id: responses.submissionId,
          item_id: responses.itemId,
          score: responses.score,
        })
        .from(responses)
        .where(inList(responses.submissionId, sids));
      // A text / image item without a score is ungraded (blank); an automatic key score (T-EXAM-07) counts.
      for (const x of rs) scores.set(`${x.submission_id}:${x.item_id}`, x.score);
    }
    yield results.map((r) => {
      const mine = r.assigned_json === null ? null : new Set(JSON.parse(r.assigned_json) as string[]);
      const drew = (i: (typeof items)[number]) => i.draw_group === null || mine === null || mine.has(i.id);
      const pending = pendingUsers.has(r.user_id);
      return [
        r.seat_no,
        r.student_no,
        r.display_name,
        pending && r.status === null ? '待補考' : r.status === null ? '未作答' : (STATUS[r.status] ?? r.status),
        r.submitted_at === null ? '' : taipeiTime(r.submitted_at),
        r.auto_score,
        r.manual_score,
        pending ? '待補考' : r.total_score,
        ...(windows.size > 0 ? [windowLabel(windows.get(r.user_id))] : []),
        ...(drawing
          ? [
              mine === null
                ? ''
                : [...mine]
                    .map((id) => itemNo.get(id))
                    .filter((n): n is number => n !== undefined)
                    .sort((a, b) => a - b)
                    .join('、'),
            ]
          : []),
        // A drawn item the student did not get reads "—" (not unanswered).
        ...items.map((i) =>
          drawing && mine !== null && !drew(i)
            ? '—'
            : r.sid === null
              ? null
              : scores.has(`${r.sid}:${i.id}`)
                ? (scores.get(`${r.sid}:${i.id}`) ?? null)
                : // 整題送分 (SDD §22.58): a blank handed-in paper has the points too.
                  i.full_credit_run === act.run_no && r.status !== 'in_progress'
                  ? i.points
                  : null,
        ),
        ...(monitor === null ? [] : monitorCells(monitor.get(r.user_id))),
      ];
    });
    if (results.length < BATCH) break;
  }
}

const taipeiTime = (ms: number) => new Date(ms + 8 * 3_600_000).toISOString().slice(0, 19).replace('T', ' ');

/** 作答時段 (SDD §22.32.9): 班級, 延時 +N 分 / ×1.5, 補考 起～迄 — both when a student has both. */
function windowLabel(w: WindowRecord | undefined): string {
  if (w === undefined) return '班級';
  const parts: string[] = [];
  if (w.extra_sec !== null) parts.push(`延時 +${Math.round(w.extra_sec / 60)} 分`);
  if (w.multiplier_pct !== null) parts.push(`延時 ×${w.multiplier_pct / 100}`);
  if (w.makeup_starts_at !== null && w.makeup_ends_at !== null)
    parts.push(`補考 ${taipeiTime(w.makeup_starts_at).slice(5, 16)}～${taipeiTime(w.makeup_ends_at).slice(11, 16)}`);
  return parts.join('／');
}

/** 其他紀錄 (migration 0001_init.sql): the signals by kind with their repeats, e.g. 「貼上 2、離開全螢幕 1、失焦 1」. */
const SIGNAL_LABELS: Record<string, string> = {
  'clipboard:paste': '貼上',
  'clipboard:copy': '複製',
  'clipboard:cut': '剪下',
  fullscreen_exit: '離開全螢幕',
  blur: '失焦',
  multi_window: '分割畫面',
  screenshot: '截圖',
  recording: '錄影',
};

/** Proctoring totals; a student with no event left nothing (0), devices unknown (blank). */
function monitorCells(m: (MonitorTotals & { devices: MonitorDevice[] }) | undefined): (number | string | null)[] {
  if (m === undefined) return [0, 0, 0, null, null, null];
  return [
    m.leave_count,
    m.suspicious_leave_count,
    Math.round(m.away_ms / 1000),
    m.device_count === 0 ? null : m.device_count,
    m.devices.length === 0 ? null : [...new Set(m.devices.map(deviceLabel))].join('、'),
    m.signals.length === 0
      ? null
      : m.signals.map((k) => `${SIGNAL_LABELS[k.action === null ? k.kind : `${k.kind}:${k.action}`] ?? k.kind} ${k.count}`).join('、'),
  ];
}

export function rowsFor(
  env: Env,
  courseId: string,
  kind: ExportKind,
  params: { activity_id?: string },
  opts: { note?: boolean } = {},
): AsyncGenerator<unknown[][]> {
  const note = opts.note ?? true;
  switch (kind) {
    case 'attendance':
      return attendance(env, courseId);
    case 'grade_summary':
      return gradeSummary(env, courseId, note);
    case 'activity_result':
      return activityResult(env, courseId, params.activity_id ?? '');
    case 'exam_scores':
      return examScores(env, courseId, params.activity_id ?? '');
    case 'weighted_grades':
      return weightedGrades(env, courseId, note);
  }
}
