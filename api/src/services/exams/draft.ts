/**
 * Exam drafts (SDD §22.70): the student's App saves the answers of a paper in progress on the server, best
 * effort, so a dead phone or a dropped connection at the deadline does not cost the student what they had
 * written. A draft lives in the CourseLive DO only (never D1, no per-save D1 write); it is a private copy:
 * the student may read it back, nobody else can, and no result view counts it. When the exam seals and the
 * student never handed in, the DO turns the draft into their submission (CourseLive.settleExamDrafts).
 *
 * On a monitored exam the App lets its minute's beat ride along (`beat`), so it sends one request a minute, not two.
 */
import type { ExamDraftResult, ExamDraftView } from '../../durable-objects/live/CourseLive';
import type { ExamDraftInput } from '../../schemas/activities';
import { liveStub, unwrap } from '../live/liveClient';
import { usableAnswerFiles } from '../activities/live';
import { beatWithDraft } from './monitor';
import type { Env } from '../../env';
import type { ActivityRow } from '../activities/activities';

export async function saveExamDraft(
  env: Env,
  courseId: string,
  activityId: string,
  userId: string,
  input: ExamDraftInput,
  activity?: ActivityRow,
): Promise<Omit<ExamDraftResult, 'window'> & { beat?: true }> {
  const answers = input.answers.map((a) => ({ itemId: a.item_id, answer: a.answer }));
  const { window, ...saved } = unwrap(
    await liveStub(env, courseId).putExamDraft({
      courseId,
      activityId,
      actor: { userId, courseRole: 'student', displayName: '' },
      answers,
      seq: input.seq,
      ...(input.base !== undefined ? { base: input.base } : {}),
      ...(input.run_no !== undefined ? { runNo: input.run_no } : {}),
      usableFileIds: await usableAnswerFiles(
        env,
        courseId,
        userId,
        answers.map((a) => a.answer),
      ),
      ...(input.beat !== undefined ? { withWindow: true } : {}),
    }),
  );
  // The draft is saved whatever becomes of the beat: without `beat` in the answer the App sends it by itself.
  const taken =
    input.beat !== undefined &&
    window !== undefined &&
    (await beatWithDraft(env, activityId, userId, input.beat.device_id, window, activity));
  return taken ? { ...saved, beat: true } : saved;
}

export async function readExamDraft(env: Env, courseId: string, activityId: string, userId: string): Promise<ExamDraftView> {
  return unwrap(await liveStub(env, courseId).getExamDraft({ courseId, activityId, userId }));
}
