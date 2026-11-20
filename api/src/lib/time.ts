/** Time helpers. All server time is epoch milliseconds (C-SYS-03: server clock is authoritative). */

export const SECOND = 1000;
export const MINUTE = 60 * SECOND;
export const HOUR = 60 * MINUTE;
export const DAY = 24 * HOUR;

let clock: () => number = () => Date.now();

/** Current server time in epoch ms. Tests may swap the clock with {@link setClock}. */
export function now(): number {
  return clock();
}

/** Current server time in whole epoch seconds (JWT `iat`/`exp`). */
export function nowSeconds(): number {
  return Math.floor(clock() / SECOND);
}

/** Replace the clock (tests only). Returns a function restoring the previous clock. */
export function setClock(fn: () => number): () => void {
  const prev = clock;
  clock = fn;
  return () => {
    clock = prev;
  };
}

export function toIso(ms: number): string {
  return new Date(ms).toISOString();
}
