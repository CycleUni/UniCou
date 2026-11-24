/**
 * Fixed-window counters (SDD §7 #13, 第 3 層). One DO instance per limiter key (idFromName(key)),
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
}

export class RateLimiter extends DurableObject<Env> {
  private async load(windowMs: number, now: number): Promise<Stored> {
    const start = Math.floor(now / windowMs) * windowMs;
    const stored = await this.ctx.storage.get<Stored>('w');
    return stored?.start === start ? stored : { start, count: 0 };
  }

  private async save(w: Stored, windowMs: number): Promise<void> {
    await this.ctx.storage.put('w', w);
    // Garbage-collect the instance's storage once the window has passed.
    await this.ctx.storage.setAlarm(w.start + windowMs);
  }

  /** Count one event and report whether it is within the limit (rateLimit). */
  async hit(limit: number, windowMs: number, now: number = Date.now()): Promise<WindowState> {
    const w = await this.load(windowMs, now);
    if (w.count >= limit) return { count: w.count, limit, resetAt: w.start + windowMs, allowed: false };
    w.count += 1;
    await this.save(w, windowMs);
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
    w.count += 1;
    await this.save(w, windowMs);
    return { count: w.count, limit, resetAt: w.start + windowMs, allowed: w.count < limit };
  }

  /** Clear the counter (e.g. after a successful login, if a route opts in). */
  async reset(): Promise<void> {
    await this.ctx.storage.deleteAll();
  }

  override async alarm(): Promise<void> {
    await this.ctx.storage.deleteAll();
  }
}
