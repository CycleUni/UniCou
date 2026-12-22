/**
 * Fixed-window counters (SDD §7 #13, layer 3). One DO instance per limiter key (idFromName(key)),
 * so the counter is strongly consistent and contention stays per user/IP.
 * Used for hour/day-scale and login-class limits that the Rate Limiting binding cannot express.
 */
import { DurableObject } from 'cloudflare:workers';
import type { Env } from '../env';

export interface WindowState {
  /** Events counted in the current window (after this call). */
  count: number;
  limit: number;
  /** Epoch ms when the current window ends. */
  resetAt: number;
  allowed: boolean;
}

interface Stored {
  start: number;
  count: number;
  /** Epoch ms when this window ends; absent only on rows written before it was recorded. */
  resetAt?: number;
}

export class RateLimiter extends DurableObject<Env> {
  private async load(windowMs: number, now: number): Promise<Stored> {
    const start = Math.floor(now / windowMs) * windowMs;
    const stored = await this.ctx.storage.get<Stored>('w');
    return stored?.start === start ? stored : { start, count: 0 };
  }

  private async save(w: Stored, windowMs: number, firstInWindow: boolean): Promise<void> {
    w.resetAt = w.start + windowMs;
    await this.ctx.storage.put('w', w);
    // Garbage-collect the instance's storage once the window has passed. The alarm time is fixed for the
    // whole window, so only the first counted event sets it: re-setting the same time on every hit would
    // spend one more row written per hit for no change. A window with a stored count already has its alarm
    // (set by its first event, or by the older code that set it on every hit); reset() clears both together.
    if (firstInWindow) await this.ctx.storage.setAlarm(w.resetAt);
  }

  /** Count one event and report whether it is within the limit (rateLimit). */
  async hit(limit: number, windowMs: number, now: number = Date.now()): Promise<WindowState> {
    const w = await this.load(windowMs, now);
    if (w.count >= limit) return { count: w.count, limit, resetAt: w.start + windowMs, allowed: false };
    const firstInWindow = w.count === 0;
    w.count += 1;
    await this.save(w, windowMs, firstInWindow);
    return { count: w.count, limit, resetAt: w.start + windowMs, allowed: true };
  }

  /** Read without counting (outcomeLimit pre-check). */
  async peek(limit: number, windowMs: number, now: number = Date.now()): Promise<WindowState> {
    const w = await this.load(windowMs, now);
    return { count: w.count, limit, resetAt: w.start + windowMs, allowed: w.count < limit };
  }

  /** Record one failed outcome (outcomeLimit post-step). Counts even past the limit. */
  async fail(limit: number, windowMs: number, now: number = Date.now()): Promise<WindowState> {
    const w = await this.load(windowMs, now);
    const firstInWindow = w.count === 0;
    w.count += 1;
    await this.save(w, windowMs, firstInWindow);
    return { count: w.count, limit, resetAt: w.start + windowMs, allowed: w.count < limit };
  }

  /** Clear the counter (e.g. after a successful login, if a route opts in). */
  async reset(): Promise<void> {
    await this.ctx.storage.deleteAll();
  }

  override async alarm(): Promise<void> {
    // An alarm queued for a window that has since rolled over must not clear the new window's count:
    // if the stored window still runs, re-arm at its end instead of deleting it.
    const stored = await this.ctx.storage.get<Stored>('w');
    if (stored?.resetAt !== undefined && stored.resetAt > Date.now()) {
      await this.ctx.storage.setAlarm(stored.resetAt);
      return;
    }
    await this.ctx.storage.deleteAll();
  }
}
