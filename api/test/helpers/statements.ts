import { setQueryProbe } from '../../src/db';
import { POLICY } from '../../src/lib/policy';

const QUIET = 500;

/**
 * Lets the background work of the requests before (waitUntil: notices, nudges) end, so that it is not counted with the next one:
 * until nothing was sent for QUIET ms. A fixed wait was too short on a busy machine. The Home hint of a course (homeHints.ts) sends its
 * statement a whole window after the change, longer than any quiet: call `shortHints` first in a file that counts.
 */
export async function settled(): Promise<void> {
  let last = Date.now();
  const giveUp = last + 20 * QUIET;
  setQueryProbe({ query: () => undefined, batch: () => undefined, sent: () => (last = Date.now()) });
  try {
    while (Date.now() - last < QUIET && Date.now() < giveUp) await new Promise((r) => setTimeout(r, 50));
  } finally {
    setQueryProbe(undefined);
  }
}

/** The window in which CourseLive collects Home hints, within what `settled` waits for. */
export function shortHints(): void {
  (POLICY as { LIVE_HOME_HINT_WINDOW_MS: number }).LIVE_HOME_HINT_WINDOW_MS = 100;
}
