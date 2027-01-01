/**
 * Reads again while something is being worked on: after 2 s, then less often (to 15 s) while nothing moves; not at all while the page
 * is hidden, and at once when it is looked at again.
 */
export const POLL_MIN = 2000;
export const POLL_MAX = 15_000;

/** [read] answers a mark of how far it is, or null when there is nothing more to wait for. */
export function poll(read: () => Promise<string | null>): { stop: () => void } {
  let delay = POLL_MIN;
  let seen: string | null = null;
  let timer: ReturnType<typeof setTimeout> | undefined;
  let stopped = false;
  let reading = false;
  const stop = () => {
    stopped = true;
    clearTimeout(timer);
    document.removeEventListener('visibilitychange', look);
  };
  const next = () => {
    clearTimeout(timer);
    if (!stopped && !document.hidden) timer = setTimeout(run, delay);
  };
  const run = async () => {
    if (reading || stopped) return;
    reading = true;
    try {
      const mark = await read();
      if (mark === null) return stop();
      delay = mark === seen ? Math.min(POLL_MAX, Math.round(delay * 1.5)) : POLL_MIN;
      seen = mark;
    } catch {
      delay = Math.min(POLL_MAX, delay * 2);
    } finally {
      reading = false;
    }
    next();
  };
  const look = () => {
    if (document.hidden) clearTimeout(timer);
    else void run();
  };
  document.addEventListener('visibilitychange', look);
  next();
  return { stop };
}
