/**
 * Export row generators (SDD §15). Each yields batches of rows (header first) read from D1 only, ordered
 * by seat number, including only `closed` units. Anonymous activities never carry identities.
 */
import { itemType } from '../../db/itemType';
import { specFields } from '../../durable-objects/live/policies/questionTypes';
import { and, asc, eq, exists, gt, inArray, isNull, sql } from 'drizzle-orm';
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
import { readTogether, runRead } from '../../db/read';
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import { attendanceRows } from '../attendance/summary';
import { inList } from '../../lib/sql';
import { studentPageIds, summaryStatsRead } from '../stats/stats';
import { type Cursor, decodeCursor } from '../../lib/cursor';
import { GRADE_CLASS_PAGE, gradePage, homeworkRead, type HomeworkCell, type HomeworkColumn } from '../grades/grades';
import { POLICY } from '../../lib/policy';
import { deviceLabel, monitorTotals, signalKey, type MonitorExportRow } from '../exams/monitor';
import { examSettingsOf, paperShape } from '../../durable-objects/live/policies/exam';
import { now } from '../../lib/time';
import { activeWindows, isPending, type WindowRecord } from '../exams/windows';
import { countedResponse, countedStudents, GUESTS_SHOWN } from '../roster/counted';
import { localized, type UiLocale } from '../../lib/localeText';
import { versionPapers } from '../exams/versions';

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

/** English kind labels, matching the notification export labels. */
const KIND_LABEL_EN: Record<ExportKind, string> = {
  attendance: 'Attendance',
  grade_summary: 'Grade summary',
  activity_result: 'Answer results',
  exam_scores: 'Exam scores',
  weighted_grades: 'Course grade',
};

/** The export kind label in the operator's locale (used in file names). */
export function kindLabel(kind: ExportKind, locale: UiLocale = 'zh-TW'): string {
  return localized(locale, KIND_LABEL[kind], KIND_LABEL_EN[kind]);
}

/**
 * Every server-generated label and template in an export file, paired by locale. Teacher- and
 * student-written content (course, assignment, question and option text) is inserted as given.
 * The Chinese variants are the historical output and must stay byte-for-byte identical.
 */
const TEXT = {
  'zh-TW': {
    note: '註：進行中或結算中的活動與點名未納入',
    homeworkSubmission: (title: string) => `作業：${title}（繳交）`,
    homeworkScored: (title: string, max: number, unpublished: boolean) => `作業：${title}（滿分 ${max}${unpublished ? '，未公布' : ''}）`,
    notSubmitted: '未繳',
    submitted: '已繳',
    notGraded: '未評分',
    seatNo: '座號',
    studentNo: '學號',
    name: '姓名',
    onTime: '準時',
    late: '遲到',
    absent: '未到',
    leave: '請假',
    attendanceRate: '出席率',
    answered: '作答數',
    totalItems: '題數',
    answerRate: '作答率',
    correctCount: '答對數',
    correctRate: '答對率',
    componentHeader: (label: string, weight: number, excluded: boolean) => `${label}（${weight}%${excluded ? '，未納入' : ''}）`,
    courseworkGrades: '平時成績',
    components: { attendance: '出席', answer_rate: '作答率', correct_rate: '答對率', exam: '考卷', homework: '作業', peer: '互評' },
    leastCertain: (step: string) => `（最不確定：${step}）`,
    numberWithVars: (value: number, vars: string[]) => `${value}（${vars.join('、')}）`,
    point: (x: number, y: number) => `[圖上位置] 左 ${x}%、上 ${y}%`,
    image: '[圖片]',
    other: (text: string) => `其他：${text}`,
    listJoin: '、',
    group: '組別',
    question: '題目',
    answer: '回答',
    isCorrect: '是否正確',
    submittedAt: '送出時間',
    correct: '正確',
    incorrect: '錯誤',
    examStatus: { in_progress: '作答中未交卷', submitted: '已交卷（待批改）', graded: '已批改' } as Record<string, string>,
    status: '狀態',
    handInTime: '交卷時間',
    autoScore: '自動計分',
    manualScore: '人工批改',
    total: (total: number) => `總分（滿分 ${total}）`,
    answerWindow: '作答時段',
    drawnItems: '抽到的題目',
    item: (no: number, points: number, drawGroup: string | null) =>
      `第 ${no} 題（${points} 分）${drawGroup === null ? '' : `〔抽題 ${drawGroup}〕`}`,
    leaveCount: '離開作答畫面次數',
    suspiciousLeaves: (seconds: number) => `可疑離開次數（超過 ${seconds} 秒）`,
    awaySeconds: '累計離開秒數',
    deviceCount: '作答裝置數',
    deviceTypes: '裝置類型',
    otherRecords: '其他紀錄',
    awaitingMakeup: '待補考',
    notAttempted: '未作答',
    wholeClass: '班級',
    extensionMinutes: (minutes: number) => `延時 +${minutes} 分`,
    extensionMultiplier: (factor: number) => `延時 ×${factor}`,
    makeup: (start: string, end: string) => `補考 ${start}～${end}`,
    partJoin: '／',
    signals: {
      'clipboard:paste': '貼上',
      'clipboard:paste:internal': '貼上本卷內複製的內容',
      'clipboard:copy': '複製',
      'clipboard:cut': '剪下',
      fullscreen_exit: '離開全螢幕',
      blur: '失焦',
      no_fullscreen: '未在全螢幕',
      'no_fullscreen:unsupported': '瀏覽器不支援全螢幕',
      picker: '使用檔案或相機選擇器',
      multi_window: '分割畫面',
      screenshot: '截圖',
      recording: '錄影',
    } as Record<string, string>,
    signalLength: (seconds: number) => `（${seconds} 秒）`,
    noReturn: '離開後未返回',
    monitorData: '監控資料',
    afterSubmit: ['交卷後離開次數', '交卷後離開秒數', '交卷後其他紀錄數', '交卷後不在全螢幕秒數'],
    dataState: {
      none: () => '無監控資料',
      gaps: (minutes: number) => `缺少 ${minutes} 分鐘`,
      ok: () => '完整',
      unknown: () => 'App 未回報',
    },
  },
  en: {
    note: 'Note: activities and attendance sheets in progress or being settled are not included',
    homeworkSubmission: (title: string) => `Assignment: ${title} (submission)`,
    homeworkScored: (title: string, max: number, unpublished: boolean) =>
      `Assignment: ${title} (full marks ${max}${unpublished ? ', not published' : ''})`,
    notSubmitted: 'Not submitted',
    submitted: 'Submitted',
    notGraded: 'Not graded',
    seatNo: 'Seat no.',
    studentNo: 'Student no.',
    name: 'Name',
    onTime: 'On time',
    late: 'Late',
    absent: 'Absent',
    leave: 'Leave',
    attendanceRate: 'Attendance rate',
    answered: 'Answered',
    totalItems: 'Questions',
    answerRate: 'Answer rate',
    correctCount: 'Correct',
    correctRate: 'Correct rate',
    componentHeader: (label: string, weight: number, excluded: boolean) => `${label} (${weight}%${excluded ? ', not included' : ''})`,
    courseworkGrades: 'Course grade',
    components: {
      attendance: 'Attendance',
      answer_rate: 'Answer rate',
      correct_rate: 'Correct rate',
      exam: 'Exam',
      homework: 'Assignments',
      peer: 'Peer review',
    },
    leastCertain: (step: string) => ` (least certain: ${step})`,
    numberWithVars: (value: number, vars: string[]) => `${value} (${vars.join(', ')})`,
    point: (x: number, y: number) => `[Image position] left ${x}%, top ${y}%`,
    image: '[Image]',
    other: (text: string) => `Other: ${text}`,
    listJoin: ', ',
    group: 'Group',
    question: 'Question',
    answer: 'Answer',
    isCorrect: 'Correct?',
    submittedAt: 'Submitted at',
    correct: 'Correct',
    incorrect: 'Incorrect',
    examStatus: {
      in_progress: 'In progress, not handed in',
      submitted: 'Handed in (awaiting grading)',
      graded: 'Graded',
    } as Record<string, string>,
    status: 'Status',
    handInTime: 'Hand-in time',
    autoScore: 'Auto-graded score',
    manualScore: 'Manually graded score',
    total: (total: number) => `Total (full marks ${total})`,
    answerWindow: 'Answer window',
    drawnItems: 'Drawn questions',
    item: (no: number, points: number, drawGroup: string | null) =>
      `Question ${no} (${points} points)${drawGroup === null ? '' : ` [draw group ${drawGroup}]`}`,
    leaveCount: 'Times leaving the answer screen',
    suspiciousLeaves: (seconds: number) => `Suspicious leaves (over ${seconds} seconds)`,
    awaySeconds: 'Total seconds away',
    deviceCount: 'Answer devices',
    deviceTypes: 'Device types',
    otherRecords: 'Other records',
    awaitingMakeup: 'Awaiting make-up exam',
    notAttempted: 'Not attempted',
    wholeClass: 'Whole class',
    extensionMinutes: (minutes: number) => `Extension +${minutes} min`,
    extensionMultiplier: (factor: number) => `Extension ×${factor}`,
    makeup: (start: string, end: string) => `Make-up exam ${start}–${end}`,
    partJoin: ' / ',
    signals: {
      'clipboard:paste': 'Paste',
      'clipboard:paste:internal': 'Paste of text copied on this paper',
      'clipboard:copy': 'Copy',
      'clipboard:cut': 'Cut',
      fullscreen_exit: 'Left full screen',
      blur: 'Lost focus',
      no_fullscreen: 'Not in full screen',
      'no_fullscreen:unsupported': 'Browser has no full screen',
      picker: 'Used the file or camera picker',
      multi_window: 'Split screen',
      screenshot: 'Screenshot',
      recording: 'Screen recording',
    } as Record<string, string>,
    signalLength: (seconds: number) => ` (${seconds} s)`,
    noReturn: 'Left and did not return',
    monitorData: 'Monitoring data',
    afterSubmit: [
      'Times left after hand-in',
      'Seconds away after hand-in',
      'Other records after hand-in',
      'Seconds outside full screen after hand-in',
    ],
    dataState: {
      none: () => 'No monitoring data',
      gaps: (minutes: number) => `${minutes} min missing`,
      ok: () => 'Complete',
      unknown: () => 'Not reported by the app',
    },
  },
};

const textOf = (locale: UiLocale) => localized(locale, TEXT['zh-TW'], TEXT.en);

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

async function* attendance(env: Env, courseId: string, locale: UiLocale): AsyncGenerator<unknown[][]> {
  if (await hasLiveUnits(env, courseId)) yield [[textOf(locale).note]];
  yield await attendanceRows(env, courseId, locale);
}

/**
 * Per-assignment columns (T-HW-03, SDD §22.26), in due order: a scored assignment gives the score (ungraded
 * when submitted but not graded yet, not handed in otherwise) and its header names the full marks — marked
 * unpublished while students cannot see the scores; an unscored one gives handed in / not handed in.
 */
export function homeworkHeader(a: HomeworkColumn, locale: UiLocale = 'zh-TW'): string {
  const t = textOf(locale);
  if (a.max_score === null) return t.homeworkSubmission(a.title);
  return t.homeworkScored(a.title, a.max_score, !a.scores_released);
}

export function homeworkCell(a: HomeworkColumn, c: HomeworkCell | undefined, locale: UiLocale = 'zh-TW'): string | number {
  const t = textOf(locale);
  if (!c?.submitted) return t.notSubmitted;
  if (a.max_score === null) return t.submitted;
  return c.score ?? t.notGraded;
}

export interface ExportColumn {
  key: string;
  title: string;
}

const studentColumns = (locale: UiLocale): ExportColumn[] => {
  const t = textOf(locale);
  return [
    { key: 'seat_no', title: t.seatNo },
    { key: 'student_no', title: t.studentNo },
    { key: 'name', title: t.name },
  ];
};

const summaryColumns = (locale: UiLocale): ExportColumn[] => {
  const t = textOf(locale);
  return [
    ...studentColumns(locale),
    { key: 'on_time', title: t.onTime },
    { key: 'late', title: t.late },
    { key: 'absent', title: t.absent },
    { key: 'leave', title: t.leave },
    { key: 'attendance_rate', title: t.attendanceRate },
    { key: 'answered', title: t.answered },
    { key: 'total_items', title: t.totalItems },
    { key: 'answer_rate', title: t.answerRate },
    { key: 'correct', title: t.correctCount },
    { key: 'correct_rate', title: t.correctRate },
  ];
};

const homeworkColumn =
  (locale: UiLocale) =>
  (a: HomeworkColumn): ExportColumn => ({ key: `homework:${a.id}`, title: homeworkHeader(a, locale) });

const weightedColumns = (page: Awaited<ReturnType<typeof gradePage>>, locale: UiLocale): ExportColumn[] => {
  const t = textOf(locale);
  return [
    ...studentColumns(locale),
    ...page.components.map((c) => ({
      key: `component:${c.key}`,
      title: t.componentHeader(t.components[c.key], c.weight, !c.available),
    })),
    { key: 'total', title: t.courseworkGrades },
    ...page.assignments.map(homeworkColumn(locale)),
  ];
};

/** The columns of a grade export, in the order its rows have them (what a school format picks from). */
export async function exportColumns(
  env: Env,
  courseId: string,
  kind: 'grade_summary' | 'weighted_grades',
  locale: UiLocale = 'zh-TW',
): Promise<ExportColumn[]> {
  if (kind === 'weighted_grades') return weightedColumns(await gradePage(env, courseId, { limit: 1 }), locale);
  const db = createDb(env.UNICOU_DB);
  return [...summaryColumns(locale), ...(await runRead(db, homeworkRead(db, courseId))).assignments.map(homeworkColumn(locale))];
}

/** `note`: say that running activities are not counted. A file for the school's system must not carry that line. */
async function* gradeSummary(env: Env, courseId: string, note: boolean, locale: UiLocale): AsyncGenerator<unknown[][]> {
  if (note && (await hasLiveUnits(env, courseId))) yield [[textOf(locale).note]];
  const db = createDb(env.UNICOU_DB);
  let cursor: Cursor | undefined;
  let header = false;
  for (;;) {
    const q = { cursor, limit: GRADE_CLASS_PAGE };
    const { page, hw } = await runRead(
      db,
      readTogether({ page: summaryStatsRead(db, courseId, q), hw: homeworkRead(db, courseId, studentPageIds(db, courseId, q)) }),
    );
    if (!header) {
      header = true;
      yield [[...summaryColumns(locale), ...hw.assignments.map(homeworkColumn(locale))].map((c) => c.title)];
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
      ...hw.assignments.map((a) => homeworkCell(a, hw.of(r.user_id, a.id), locale)),
    ]);
    if (page.next_cursor === null) break;
    cursor = decodeCursor(page.next_cursor) ?? undefined;
    if (cursor === undefined) break;
  }
}

const pct = (f: number | null) => (f === null ? null : Math.round(f * 10_000) / 100);

/**
 * weighted_grades (T-GRD-08, SDD §22.19): one row per active student by seat — each weighted component as a
 * percentage, then the weighted total, then one column per assignment (homeworkCell). A component without data
 * yet is marked as not included in its header.
 */
async function* weightedGrades(env: Env, courseId: string, note: boolean, locale: UiLocale): AsyncGenerator<unknown[][]> {
  if (note && (await hasLiveUnits(env, courseId))) yield [[textOf(locale).note]];
  let cursor;
  let header = false;
  for (;;) {
    const page = await gradePage(env, courseId, { cursor, limit: GRADE_CLASS_PAGE });
    if (!header) {
      header = true;
      yield [weightedColumns(page, locale).map((c) => c.title)];
    }
    yield page.results.map((r) => [
      r.seat_no,
      r.student_no,
      r.display_name,
      ...page.components.map((c) => pct(r.scores[c.key])),
      r.total,
      ...page.assignments.map((a) => homeworkCell(a, r.homework[a.id], locale)),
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

/** The answer column of activity_result: option labels, the text, an image marker, or an "other" entry: <text> (T-QST-13). */
export function answerCell(answerJson: string, labels: ReadonlyMap<string, string>, locale: UiLocale = 'zh-TW'): string {
  const t = textOf(locale);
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
    return `${a.order.map(text).join(' → ')}${a.unsure === undefined ? '' : t.leastCertain(text(a.unsure))}`;
  }
  // P1-6: the answer with the values that student was given.
  if (a.number !== undefined) {
    const vars = Object.entries(a.vars ?? {}).map(([k, v]) => `${k}=${v}`);
    return vars.length === 0 ? String(a.number) : t.numberWithVars(a.number, vars);
  }
  // P1-5: where on the image, in percent from the left and the top.
  if (a.point !== undefined) return t.point(Math.round(a.point.x * 100), Math.round(a.point.y * 100));
  if (a.file_id !== undefined) return `${t.image}${a.note ? ` ${a.note}` : ''}`; // image answer (T-QST-08): the file itself is viewed in the app
  if (a.other !== undefined) return t.other(a.other);
  return a.text ?? (a.options ?? []).map((id) => labels.get(id) ?? id).join(t.listJoin);
}

async function* activityResult(env: Env, courseId: string, activityId: string, locale: UiLocale): AsyncGenerator<unknown[][]> {
  const t = textOf(locale);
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
      ? [t.question, t.answer, t.isCorrect, t.submittedAt]
      : [...(group ? [t.group] : []), t.seatNo, t.studentNo, t.name, t.question, t.answer, t.isCorrect, t.submittedAt],
  ];
  // Anonymous rows are ordered by response id, never by seat (ordering by seat would leak identity).
  const order = anonymous
    ? [asc(responses.id)]
    : [sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, asc(responses.userId), asc(activityItems.sort), asc(responses.id)];
  const s = activityGroupSnapshots;
  let lastId: string | undefined;
  let lastKey: { seat: number; userId: string; sort: number; id: string } | undefined;
  for (;;) {
    const after = anonymous
      ? lastId === undefined
        ? undefined
        : gt(responses.id, lastId)
      : lastKey === undefined
        ? undefined
        : sql`(COALESCE(${courseMembers.seatNo}, 1000000000), ${responses.userId}, ${activityItems.sort}, ${responses.id}) > (${lastKey.seat}, ${lastKey.userId}, ${lastKey.sort}, ${lastKey.id})`;
    const results = await db
      .select({
        id: responses.id,
        user_id: responses.userId,
        sort: activityItems.sort,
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
          countedResponse(courseId, responses.groupId, responses.userId, GUESTS_SHOWN),
          after,
        ),
      )
      .orderBy(...order)
      .limit(BATCH);
    yield results.map((r) => {
      const answer = answerCell(r.answer_json, labels, locale);
      const correct = r.is_correct === null ? '' : r.is_correct ? t.correct : t.incorrect;
      const at = new Date(r.submitted_at + 8 * 3_600_000).toISOString().slice(0, 19).replace('T', ' ');
      return anonymous
        ? [r.prompt, answer, correct, at]
        : [...(group ? [r.group_name] : []), r.seat_no, r.student_no, r.display_name, r.prompt, answer, correct, at];
    });
    const last = results.at(-1);
    if (!last || results.length < BATCH) break;
    if (anonymous) lastId = last.id;
    else lastKey = { seat: last.seat_no ?? 1_000_000_000, userId: last.user_id, sort: last.sort, id: last.id };
  }
}

/** One published version of an exam's scores (SDD §22.58.5): every paper as it stood then, by seat. Blank = no score. */
async function* versionScores(env: Env, courseId: string, activityId: string, versionNo: number, locale: UiLocale) {
  const t = textOf(locale);
  const db = createDb(env.UNICOU_DB);
  const items = await db
    .select({ id: activityItems.id, points: activityItems.points, draw_group: activityItems.drawGroup })
    .from(activityItems)
    .where(eq(activityItems.activityId, activityId))
    .orderBy(asc(activityItems.sort), asc(activityItems.id));
  const total = items.reduce((n, i) => n + (i.draw_group === null ? (i.points ?? 0) : 0), 0);
  yield [[t.seatNo, t.studentNo, t.name, t.total(total), ...items.map((i, k) => t.item(k + 1, i.points ?? 0, i.draw_group))]];
  const rows = await versionPapers(env, courseId, activityId, versionNo);
  yield rows.map((r) => [r.seat_no, r.student_no, r.display_name, r.total, ...items.map((i) => r.items[i.id] ?? '')]);
}

/**
 * exam_scores (SDD §15, T-EXAM-06): one row per active student by seat — status, hand-in time, auto / manual /
 * total score and every item's score (blank = unanswered or not yet graded), then — only when proctoring is on
 * (T-EXAM-11) — the proctoring totals (T-EXAM-09, SDD §22.28 / §22.30): times left, suspicious leaves, seconds
 * away, devices and device types, the other records, whether the monitoring data is complete, and what happened after the hand-in.
 */
async function* examScores(env: Env, courseId: string, activityId: string, locale: UiLocale): AsyncGenerator<unknown[][]> {
  const t = textOf(locale);
  const db = createDb(env.UNICOU_DB);
  const [act] = await db
    .select({
      run_no: activities.runNo,
      settings_json: activities.settingsJson,
      status: activities.status,
      opened_at: activities.openedAt,
      ends_at: activities.endsAt,
      closed_at: activities.closedAt,
      status_changed_at: activities.statusChangedAt,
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
  const nowMs = now();
  const pendingUsers = new Set([...windows.values()].filter((w) => isPending(act, w, nowMs)).map((w) => w.user_id));
  const itemNo = new Map(items.map((i, k) => [i.id, k + 1]));
  const monitor = monitored ? await monitorTotals(env, { ...act, id: activityId, course_id: courseId }, [...windows.values()]) : null;
  yield [
    [
      t.seatNo,
      t.studentNo,
      t.name,
      t.status,
      t.handInTime,
      t.autoScore,
      t.manualScore,
      t.total(total),
      ...(windows.size > 0 ? [t.answerWindow] : []),
      ...(drawing ? [t.drawnItems] : []),
      ...items.map((i, k) => t.item(k + 1, i.points ?? 0, i.draw_group)),
      ...(monitored
        ? [
            t.leaveCount,
            t.suspiciousLeaves(POLICY.EXAM_MONITOR_SUSPICIOUS_MS / 1000),
            t.awaySeconds,
            t.deviceCount,
            t.deviceTypes,
            t.otherRecords,
            t.monitorData,
            ...t.afterSubmit,
          ]
        : []),
    ],
  ];
  let lastKey: { seat: number; userId: string } | undefined;
  for (;;) {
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
      .where(
        and(
          countedStudents(courseId),
          lastKey === undefined
            ? undefined
            : sql`(COALESCE(${courseMembers.seatNo}, 1000000000), ${courseMembers.userId}) > (${lastKey.seat}, ${lastKey.userId})`,
        ),
      )
      .orderBy(sql`COALESCE(${courseMembers.seatNo}, 1000000000)`, courseMembers.userId)
      .limit(BATCH);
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
        pending && r.status === null ? t.awaitingMakeup : r.status === null ? t.notAttempted : (t.examStatus[r.status] ?? r.status),
        r.submitted_at === null ? '' : taipeiTime(r.submitted_at),
        r.auto_score,
        r.manual_score,
        pending ? t.awaitingMakeup : r.total_score,
        ...(windows.size > 0 ? [windowLabel(windows.get(r.user_id), locale)] : []),
        ...(drawing
          ? [
              mine === null
                ? ''
                : [...mine]
                    .map((id) => itemNo.get(id))
                    .filter((n): n is number => n !== undefined)
                    .sort((a, b) => a - b)
                    .join(t.listJoin),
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
                : // Full credit for the whole item (SDD §22.58): a blank handed-in paper has the points too.
                  i.full_credit_run === act.run_no && r.status !== 'in_progress'
                  ? i.points
                  : null,
        ),
        ...(monitor === null ? [] : monitorCells(monitor.get(r.user_id), locale)),
      ];
    });
    const last = results.at(-1);
    if (!last || results.length < BATCH) break;
    lastKey = { seat: last.seat_no ?? 1_000_000_000, userId: last.user_id };
  }
}

const taipeiTime = (ms: number) => new Date(ms + 8 * 3_600_000).toISOString().slice(0, 19).replace('T', ' ');

/** Answer window (SDD §22.32.9): whole class, extension +N min / ×1.5, make-up start–end — both when a student has both. */
function windowLabel(w: WindowRecord | undefined, locale: UiLocale): string {
  const t = textOf(locale);
  if (w === undefined) return t.wholeClass;
  const parts: string[] = [];
  if (w.extra_sec !== null) parts.push(t.extensionMinutes(Math.round(w.extra_sec / 60)));
  if (w.multiplier_pct !== null) parts.push(t.extensionMultiplier(w.multiplier_pct / 100));
  if (w.makeup_starts_at !== null && w.makeup_ends_at !== null)
    parts.push(t.makeup(taipeiTime(w.makeup_starts_at).slice(5, 16), taipeiTime(w.makeup_ends_at).slice(11, 16)));
  return parts.join(t.partJoin);
}

/** Other records: the signals by kind with their repeats and length, e.g. "paste 2, fullscreen exit 1, blur 1 (12 s)". */
function otherRecords(m: MonitorExportRow, locale: UiLocale): string | null {
  const t = textOf(locale);
  const parts = m.signals.map((k) => {
    const key = signalKey(k);
    const name = t.signals[key] ?? k.kind;
    if (k.action === 'unsupported') return name;
    return `${name} ${k.count}${k.duration_ms === null ? '' : t.signalLength(Math.round(k.duration_ms / 1000))}`;
  });
  if (m.no_return_count > 0) parts.unshift(`${t.noReturn} ${m.no_return_count}`);
  return parts.length === 0 ? null : parts.join(t.listJoin);
}

/** Proctoring totals; a student with no paper and no event left nothing (0), devices unknown (blank). */
function monitorCells(m: MonitorExportRow | undefined, locale: UiLocale): (number | string | null)[] {
  const t = textOf(locale);
  if (m === undefined) return [0, 0, 0, null, null, null, null, 0, 0, 0, 0];
  return [
    m.leave_count,
    m.suspicious_leave_count,
    Math.round(m.away_ms / 1000),
    m.device_count === 0 ? null : m.device_count,
    m.devices.length === 0 ? null : [...new Set(m.devices.map((d) => deviceLabel(d, locale)))].join(t.listJoin),
    otherRecords(m, locale),
    t.dataState[m.data](Math.max(1, Math.round(m.gap_ms / 60_000))),
    m.after_submit.leave_count,
    Math.round(m.after_submit.away_ms / 1000),
    m.after_submit.signal_count,
    Math.round(m.after_submit.no_fullscreen_ms / 1000),
  ];
}

export function rowsFor(
  env: Env,
  courseId: string,
  kind: ExportKind,
  params: { activity_id?: string; version_no?: number | undefined },
  opts: { note?: boolean; locale?: UiLocale } = {},
): AsyncGenerator<unknown[][]> {
  const note = opts.note ?? true;
  const locale = opts.locale ?? 'zh-TW';
  switch (kind) {
    case 'attendance':
      return attendance(env, courseId, locale);
    case 'grade_summary':
      return gradeSummary(env, courseId, note, locale);
    case 'activity_result':
      return activityResult(env, courseId, params.activity_id ?? '', locale);
    case 'exam_scores':
      return params.version_no === undefined
        ? examScores(env, courseId, params.activity_id ?? '', locale)
        : versionScores(env, courseId, params.activity_id ?? '', params.version_no, locale);
    case 'weighted_grades':
      return weightedGrades(env, courseId, note, locale);
  }
}
