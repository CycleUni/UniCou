/**
 * Mutex with leases (SDD §7 #26; 承襲 UniBooks OrderLock). One instance per lock name.
 * Used by runAlone() for cron jobs (incl. the live sweeper) and for per-course roster imports.
 * A lease expires after ttlMs so a crashed holder never blocks forever.
 */
import { DurableObject } from 'cloudflare:workers';
import type { Env } from '../env';

interface Lease {
  owner: string;
  expiresAt: number;
}

export class JobLock extends DurableObject<Env> {
  /** Take the lock if free or expired. Re-acquiring by the same owner extends the lease. */
  async acquire(owner: string, ttlMs: number, now: number = Date.now()): Promise<boolean> {
    const lease = await this.ctx.storage.get<Lease>('lease');
    if (lease && lease.expiresAt > now && lease.owner !== owner) return false;
    await this.ctx.storage.put('lease', { owner, expiresAt: now + ttlMs } satisfies Lease);
    return true;
  }

  /** Release only if `owner` still holds it (a holder whose lease expired cannot free a successor's lock). */
  async release(owner: string): Promise<boolean> {
    const lease = await this.ctx.storage.get<Lease>('lease');
    if (lease?.owner !== owner) return false;
    await this.ctx.storage.delete('lease');
    return true;
  }

  async holder(now: number = Date.now()): Promise<string | null> {
    const lease = await this.ctx.storage.get<Lease>('lease');
    return lease && lease.expiresAt > now ? lease.owner : null;
  }
}
