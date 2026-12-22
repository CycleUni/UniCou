/**
 * Mutex with leases (SDD §7 #26; carried over from UniBooks' OrderLock). One instance per lock name.
 * Used by runAlone() for cron jobs and for per-course roster imports.
 * A lease expires after ttlMs so a crashed holder never blocks forever; runAlone() renews it while
 * the holder runs, so a live holder is not displaced just for outlasting one ttl.
 *
 * Every fresh acquisition also takes the next fencing token for this lock name. Tokens only ever
 * increase for a name (the counter survives release, expiry, and eviction), so a write path that
 * checks validate() — or records the highest token it has seen — can refuse a stale holder whose
 * lease lapsed and was taken over. Renewing or re-acquiring as the same live owner keeps the token:
 * it is the same hold, not a successor.
 */
import { DurableObject } from 'cloudflare:workers';
import type { Env } from '../env';

interface Lease {
  owner: string;
  expiresAt: number;
  /** Fencing token of this hold; absent only on leases written before tokens existed. */
  token?: number;
}

export interface AcquiredLease {
  token: number;
  expiresAt: number;
}

export class JobLock extends DurableObject<Env> {
  /**
   * Take the lock if free or expired, returning the fencing token, or null if a live holder has it.
   * Re-acquiring by the same live owner extends the lease and keeps its token.
   */
  async acquireLease(owner: string, ttlMs: number, now: number = Date.now()): Promise<AcquiredLease | null> {
    const lease = await this.ctx.storage.get<Lease>('lease');
    if (lease && lease.expiresAt > now) {
      if (lease.owner !== owner) return null;
      const token = lease.token ?? (await this.nextToken());
      const expiresAt = now + ttlMs;
      await this.store({ owner, expiresAt, token });
      return { token, expiresAt };
    }
    // Free, expired, or never held: a new hold, so a new token above every earlier holder's.
    const token = await this.nextToken();
    const expiresAt = now + ttlMs;
    await this.store({ owner, expiresAt, token });
    return { token, expiresAt };
  }

  /** Take the lock if free or expired. Re-acquiring by the same owner extends the lease. */
  async acquire(owner: string, ttlMs: number, now: number = Date.now()): Promise<boolean> {
    return (await this.acquireLease(owner, ttlMs, now)) !== null;
  }

  /**
   * Extend the caller's lease by ttlMs from `now`. Only the current owner with the current token can
   * renew; a successor's takeover (higher token) makes this return null, which is how a holder learns
   * it lost the lock. Renewing a lease that already expired but was never taken over still succeeds:
   * the token is still the highest, so no successor can have written in between.
   */
  async renew(owner: string, token: number, ttlMs: number, now: number = Date.now()): Promise<AcquiredLease | null> {
    const lease = await this.ctx.storage.get<Lease>('lease');
    if (!lease || lease.owner !== owner || lease.token !== token) return null;
    const expiresAt = now + ttlMs;
    await this.store({ owner, expiresAt, token });
    return { token, expiresAt };
  }

  /** True only while `owner` holds the lock under exactly this token and the lease has not expired. */
  async validate(owner: string, token: number, now: number = Date.now()): Promise<boolean> {
    const lease = await this.ctx.storage.get<Lease>('lease');
    return lease !== undefined && lease.owner === owner && lease.token === token && lease.expiresAt > now;
  }

  /**
   * Release only if `owner` still holds it (a holder whose lease expired cannot free a successor's
   * lock). When `token` is given it must match too, so a stale hold of the same owner string cannot
   * free its own successor hold.
   */
  async release(owner: string, token?: number): Promise<boolean> {
    const lease = await this.ctx.storage.get<Lease>('lease');
    if (lease?.owner !== owner) return false;
    if (token !== undefined && lease.token !== token) return false;
    await this.ctx.storage.delete('lease');
    await this.ctx.storage.deleteAlarm();
    return true;
  }

  async holder(now: number = Date.now()): Promise<string | null> {
    const lease = await this.ctx.storage.get<Lease>('lease');
    return lease && lease.expiresAt > now ? lease.owner : null;
  }

  /**
   * Recycle an expired lease row. The fencing counter stays: deleting it would let a later holder
   * reuse an old token, which is exactly what fencing must prevent. One small counter per lock name
   * is the price; lease rows themselves never pile up.
   */
  override async alarm(): Promise<void> {
    const lease = await this.ctx.storage.get<Lease>('lease');
    if (!lease) return;
    if (lease.expiresAt > Date.now()) {
      // Renewed after this alarm was set (setAlarm normally replaces it; stay correct regardless).
      await this.ctx.storage.setAlarm(lease.expiresAt);
      return;
    }
    await this.ctx.storage.delete('lease');
  }

  private async nextToken(): Promise<number> {
    const token = ((await this.ctx.storage.get<number>('fence')) ?? 0) + 1;
    await this.ctx.storage.put('fence', token);
    return token;
  }

  private async store(lease: Lease): Promise<void> {
    await this.ctx.storage.put('lease', lease);
    // Wake at expiry to recycle the row even if nobody ever asks for this lock again. Renewals push
    // the alarm out with the lease. An expiry already in the past is a test's fake clock, not a real
    // lease: scheduling it would fire at once and delete a lease the fake clock still considers live,
    // so only real future expiries get an alarm (the next acquire recycles the row either way).
    if (lease.expiresAt > Date.now()) await this.ctx.storage.setAlarm(lease.expiresAt);
  }
}
