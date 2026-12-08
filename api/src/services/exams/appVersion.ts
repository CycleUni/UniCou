/**
 * Minimum App version for exams that need a current client (SDD §22.32.5 #4): proctored exams, exams with draw groups and
 * students with an individual window. The App sends `X-UniCou-App: <platform>/<semver>+<build>` on every request; the header
 * can be forged and only serves compatibility (D-07 holds). `EXAM_MIN_APP_VERSION` empty = no check. Hand-in is never checked.
 */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';

export const APP_HEADER = 'X-UniCou-App';

/** The semver of an `X-UniCou-App` value (null when missing or malformed). */
export function appSemver(header: string | null | undefined): [number, number, number] | null {
  const m = /^[a-z]+\/(\d+)\.(\d+)\.(\d+)(?:[+-][0-9A-Za-z.+-]*)?$/.exec((header ?? '').trim());
  return m === null ? null : [Number(m[1]), Number(m[2]), Number(m[3])];
}

function parseMin(v: string): [number, number, number] | null {
  const m = /^(\d+)\.(\d+)\.(\d+)$/.exec(v.trim());
  return m === null ? null : [Number(m[1]), Number(m[2]), Number(m[3])];
}

export function below(v: readonly number[], min: readonly number[]): boolean {
  for (let i = 0; i < 3; i++) if ((v[i] ?? 0) !== (min[i] ?? 0)) return (v[i] ?? 0) < (min[i] ?? 0);
  return false;
}

/** 426 `exam.errAppUpdateRequired` (`min_version`) when the exam needs a current App and this one is older or unknown. */
export function assertExamApp(env: Env, header: string | null | undefined, needed: boolean): void {
  const raw = env.EXAM_MIN_APP_VERSION ?? '';
  if (!needed || raw.trim() === '') return;
  const min = parseMin(raw);
  if (min === null) return;
  const v = appSemver(header);
  if (v === null || below(v, min)) throw new AppError('exam.errAppUpdateRequired', { extra: { min_version: raw.trim() } });
}
