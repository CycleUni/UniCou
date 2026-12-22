/**
 * Answers worth a look (P1-21, SDD §22.55): GET /activities/{aid}/answer-patterns. Handed-in papers of a settled exam whose
 * answering looks unlike the rest of the class, with the numbers behind it, for a teacher to look at.
 *
 * It is a hint, not a finding: nothing here is stored, nothing is sent to students, and no score, grade or statistic
 * reads it. Computed on request from D1, never while answers are being taken.
 *
 * Three rules (thresholds below, checked against planted samples in test/services/answerPatterns.test.ts):
 *  - fast: handed in with very little time per question, both in absolute terms and next to the class median;
 *  - same_position: a long run of the same option position, as that student saw the options (shuffling undone),
 *    and mostly wrong, so a key that really is "all A" is not flagged;
 *  - reversed_difficulty: person-fit by normed Guttman errors — questions most of the class got right are missed while
 *    harder ones are answered correctly. 0 = exactly the expected order, 0.5 = no relation, 1 = exactly reversed.
 *
 * Exams are handed in as a whole, so there is no time per question and no history of changed answers.
 */
import { and, eq } from 'drizzle-orm';
import { courseMembers, createDb, responses, submissions, users, runBatch } from '../../db';
import type { Env } from '../../env';
import { examOrder, examSettingsOf, isKeyedText, orderSeed } from '../../durable-objects/live/policies/exam';
import { AppError } from '../../lib/errors';
import { isSettling, loadActivity } from '../activities/activities';
import { notAuditor } from '../roster/counted';

export const ANSWER_PATTERN = {
  /** Below this many handed-in papers there is no "rest of the class" to compare with. */
  MIN_PAPERS: 10,
  /** fast: at least this many answered questions, under this many seconds each AND under this share of the median. */
  FAST_MIN_ANSWERED: 8,
  FAST_SECONDS_PER_ITEM: 8,
  FAST_OF_MEDIAN: 0.35,
  /** same_position: this many single-choice answers in a row on one position, at most this share of them right. */
  SAME_POSITION_RUN: 8,
  SAME_POSITION_MAX_CORRECT: 0.5,
  /** Positions mean something only with this many options (true / false would run long by chance). */
  SAME_POSITION_MIN_OPTIONS: 3,
  /** reversed_difficulty: enough scored questions, enough both right and wrong, difficulties that really differ. */
  FIT_MIN_ITEMS: 10,
  FIT_MIN_RIGHT_AND_WRONG: 3,
  FIT_MIN_SPREAD: 0.3,
  FIT_GUTTMAN_AT: 0.65,
} as const;

export interface PatternAnswer {
  item_id: string;
  answered: boolean;
  /** null = not scored automatically (hand-graded, or no key). A blank scored question is false. */
  correct: boolean | null;
  /** 0-based position of the one chosen option as the student saw it; null for anything but such a single choice. */
  position: number | null;
}

export interface PatternPaper {
  /** From opening the paper to handing it in; null = unknown. */
  seconds: number | null;
  /** The questions on the paper, in the order the student saw them. */
  answers: readonly PatternAnswer[];
}

export type PatternReason =
  | { code: 'fast'; seconds_per_item: number; class_median_seconds_per_item: number; correct: number; scored: number }
  | { code: 'same_position'; run_length: number; position: number; correct_in_run: number }
  | { code: 'reversed_difficulty'; easy_correct: number; easy_count: number; hard_correct: number; hard_count: number };

const round1 = (x: number) => Math.round(x * 10) / 10;

function medianOf(xs: readonly number[]): number {
  const s = [...xs].sort((a, b) => a - b);
  const m = Math.floor(s.length / 2);
  return s.length % 2 === 1 ? (s[m] ?? 0) : ((s[m - 1] ?? 0) + (s[m] ?? 0)) / 2;
}

const secondsPerItem = (p: PatternPaper): number | null => {
  const answered = p.answers.filter((a) => a.answered).length;
  return p.seconds === null || answered < ANSWER_PATTERN.FAST_MIN_ANSWERED ? null : p.seconds / answered;
};

function fast(p: PatternPaper, classMedian: number | null): PatternReason | null {
  const mine = secondsPerItem(p);
  if (mine === null || classMedian === null) return null;
  if (mine >= ANSWER_PATTERN.FAST_SECONDS_PER_ITEM || mine >= classMedian * ANSWER_PATTERN.FAST_OF_MEDIAN) return null;
  const scored = p.answers.filter((a) => a.correct !== null);
  return {
    code: 'fast',
    seconds_per_item: round1(mine),
    class_median_seconds_per_item: round1(classMedian),
    correct: scored.filter((a) => a.correct).length,
    scored: scored.length,
  };
}

/** The longest run of one position over the single-choice answers, other questions skipped. */
function samePosition(p: PatternPaper): PatternReason | null {
  const picks = p.answers.filter((a) => a.position !== null);
  let best = { from: 0, length: 0 };
  for (let from = 0; from < picks.length;) {
    let to = from + 1;
    while (to < picks.length && picks[to]?.position === picks[from]?.position) to++;
    if (to - from > best.length) best = { from, length: to - from };
    from = to;
  }
  if (best.length < ANSWER_PATTERN.SAME_POSITION_RUN) return null;
  const run = picks.slice(best.from, best.from + best.length);
  const right = run.filter((a) => a.correct === true).length;
  if (right / run.length > ANSWER_PATTERN.SAME_POSITION_MAX_CORRECT) return null;
  return { code: 'same_position', run_length: best.length, position: (run[0]?.position ?? 0) + 1, correct_in_run: right };
}

function reversedDifficulty(p: PatternPaper, easiness: ReadonlyMap<string, number>): PatternReason | null {
  // Easiest first.
  const mine = p.answers
    .flatMap((a) => {
      const share = easiness.get(a.item_id);
      return a.correct === null || share === undefined ? [] : [{ right: a.correct, share }];
    })
    .sort((a, b) => b.share - a.share);
  const right = mine.filter((a) => a.right).length;
  const wrong = mine.length - right;
  if (mine.length < ANSWER_PATTERN.FIT_MIN_ITEMS || Math.min(right, wrong) < ANSWER_PATTERN.FIT_MIN_RIGHT_AND_WRONG) return null;
  if ((mine[0]?.share ?? 0) - (mine.at(-1)?.share ?? 0) < ANSWER_PATTERN.FIT_MIN_SPREAD) return null;
  // A Guttman error: an easier question wrong and a harder one right. Equally hard pairs count half.
  let errors = 0;
  for (const w of mine) {
    if (w.right) continue;
    for (const r of mine) if (r.right) errors += w.share > r.share ? 1 : w.share === r.share ? 0.5 : 0;
  }
  if (errors / (right * wrong) < ANSWER_PATTERN.FIT_GUTTMAN_AT) return null;
  const half = Math.floor(mine.length / 2);
  const easy = mine.slice(0, half);
  const hard = mine.slice(-half);
  return {
    code: 'reversed_difficulty',
    easy_correct: easy.filter((a) => a.right).length,
    easy_count: easy.length,
    hard_correct: hard.filter((a) => a.right).length,
    hard_count: hard.length,
  };
}

/** Pure: for each paper, why it is worth a look (empty = nothing stands out). */
export function analyzePatterns(papers: readonly PatternPaper[]): PatternReason[][] {
  if (papers.length < ANSWER_PATTERN.MIN_PAPERS) return papers.map(() => []);
  const times = papers.flatMap((p) => secondsPerItem(p) ?? []);
  const classMedian = times.length < ANSWER_PATTERN.MIN_PAPERS ? null : medianOf(times);
  // Share of the class that got each question right, over the papers that had it (drawn questions: not everyone).
  const tally = new Map<string, { n: number; right: number }>();
  for (const p of papers)
    for (const a of p.answers) {
      if (a.correct === null) continue;
      const t = tally.get(a.item_id) ?? { n: 0, right: 0 };
      tally.set(a.item_id, { n: t.n + 1, right: t.right + (a.correct ? 1 : 0) });
    }
  const easiness = new Map([...tally].filter(([, t]) => t.n >= ANSWER_PATTERN.MIN_PAPERS).map(([id, t]) => [id, t.right / t.n]));
  return papers.map((p) => [fast(p, classMedian), samePosition(p), reversedDifficulty(p, easiness)].filter((r) => r !== null));
}

export async function answerPatterns(env: Env, id: string) {
  const a = await loadActivity(env, id);
  const r = a.row;
  // An exam is never anonymous (a database constraint); said here too, because this names students.
  if (r.kind !== 'exam' || r.anonymous) throw new AppError('exam.errNotExam');
  if (r.status === 'open') throw new AppError('live.errStillOpen');
  if (isSettling(r.status)) throw new AppError('live.errSettling');
  if (r.status !== 'closed') throw new AppError('live.errNotClosed');

  const db = createDb(env.UNICOU_DB);
  const [subs, resps] = await runBatch(db, [
    db
      .select({
        id: submissions.id,
        user_id: submissions.userId,
        status: submissions.status,
        started_at: submissions.startedAt,
        submitted_at: submissions.submittedAt,
        order_seed: submissions.orderSeed,
        assigned_json: submissions.assignedJson,
        display_name: users.displayName,
        seat_no: courseMembers.seatNo,
        student_no: courseMembers.studentNo,
      })
      .from(submissions)
      .innerJoin(users, eq(users.id, submissions.userId))
      .leftJoin(courseMembers, and(eq(courseMembers.courseId, r.course_id), eq(courseMembers.userId, submissions.userId)))
      .where(and(eq(submissions.activityId, id), eq(submissions.runNo, r.run_no), notAuditor(r.course_id, submissions.userId))),
    db
      .select({
        submission_id: responses.submissionId,
        item_id: responses.itemId,
        answer_json: responses.answerJson,
        is_correct: responses.isCorrect,
      })
      .from(responses)
      .where(and(eq(responses.activityId, id), eq(responses.runNo, r.run_no))),
  ]);

  const settings = examSettingsOf(r.settings_json);
  const answered = new Map(resps.map((x) => [`${x.submission_id}:${x.item_id}`, x]));
  const handedIn = subs.filter((s) => s.status !== 'in_progress');
  const papers = handedIn.map((s): PatternPaper => {
    const assigned = s.assigned_json === null ? null : new Set(JSON.parse(s.assigned_json) as string[]);
    const items = a.items.filter((i) => assigned === null || assigned.has(i.id));
    const seen = examOrder(items, s.order_seed ?? orderSeed(r.id, r.run_no, s.user_id), settings);
    // A paper handed in without ever being opened has the same two times: how long it took is unknown.
    const took = s.started_at === null || s.submitted_at === null ? 0 : s.submitted_at - s.started_at;
    return {
      seconds: took > 0 ? took / 1000 : null,
      answers: seen.map((i) => {
        const x = answered.get(`${s.id}:${i.id}`);
        const scored = isKeyedText(i) || i.options.some((o) => o.is_correct);
        let position: number | null = null;
        if (x !== undefined && i.type === 'single' && i.options.length >= ANSWER_PATTERN.SAME_POSITION_MIN_OPTIONS) {
          const chosen = (JSON.parse(x.answer_json) as { options?: string[] }).options;
          const at = chosen?.length === 1 ? i.options.findIndex((o) => o.id === chosen[0]) : -1;
          position = at < 0 ? null : at;
        }
        return { item_id: i.id, answered: x !== undefined, correct: scored ? x?.is_correct === true : null, position };
      }),
    };
  });

  const reasons = analyzePatterns(papers);
  const students = handedIn
    .flatMap((s, k) => {
      const why = reasons[k] ?? [];
      if (why.length === 0) return [];
      return [{ user_id: s.user_id, display_name: s.display_name, seat_no: s.seat_no, student_no: s.student_no, reasons: why }];
    })
    // By seat, not by "how bad": this is not a ranking.
    .sort((x, y) => (x.seat_no ?? Infinity) - (y.seat_no ?? Infinity) || x.user_id.localeCompare(y.user_id));
  return {
    activity_id: id,
    run_no: r.run_no,
    status: papers.length < ANSWER_PATTERN.MIN_PAPERS ? ('insufficient_data' as const) : ('ok' as const),
    paper_count: papers.length,
    min_papers: ANSWER_PATTERN.MIN_PAPERS,
    students,
  };
}
