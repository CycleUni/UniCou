/**
 * The App version of a request (SDD §22.32.5 #4). The App sends `X-UniCou-App: <platform>/<semver>+<build>` on every
 * request; the header can be forged and only serves compatibility (D-07 holds).
 */

export const APP_HEADER = 'X-UniCou-App';

/** The semver of an `X-UniCou-App` value (null when missing or malformed). */
export function appSemver(header: string | null | undefined): [number, number, number] | null {
  const m = /^[a-z]+\/(\d+)\.(\d+)\.(\d+)(?:[+-][0-9A-Za-z.+-]*)?$/.exec((header ?? '').trim());
  return m === null ? null : [Number(m[1]), Number(m[2]), Number(m[3])];
}

export function below(v: readonly number[], min: readonly number[]): boolean {
  for (let i = 0; i < 3; i++) if ((v[i] ?? 0) !== (min[i] ?? 0)) return (v[i] ?? 0) < (min[i] ?? 0);
  return false;
}
