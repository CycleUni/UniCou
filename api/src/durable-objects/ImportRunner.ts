/**
 * One per import run, named by it (SDD §22.116): its alarm does one step under the run's lease and sets the next one, so no request and no
 * cron waits for a run. It keeps only the run's id; everything else is in Postgres.
 */
import { DurableObject } from 'cloudflare:workers';
import { withDb } from '../db';
import type { Env } from '../env';
import { POLICY } from '../lib/policy';
import { now } from '../lib/time';
import { stepRun } from '../services/schools/imports/runner';

const RUN = 'run';

export class ImportRunner extends DurableObject<Env> {
  /** Counts the wakes, so that one that comes while a step ends is not taken away with it. */
  private wakes = 0;

  /** Look at the run now. */
  async wake(runId: string): Promise<void> {
    this.wakes++;
    await this.ctx.storage.put(RUN, runId);
    await this.ctx.storage.setAlarm(now());
  }

  override async alarm(): Promise<void> {
    const runId = await this.ctx.storage.get<string>(RUN);
    if (runId === undefined) return;
    // Set first: a step that takes the object down with it is taken up again when its lease lapses.
    await this.ctx.storage.setAlarm(now() + POLICY.SCHOOL_IMPORT_LEASE + 1000);
    const seen = this.wakes;
    const { next } = await withDb(this.ctx, () => stepRun(this.env, runId));
    if (this.wakes !== seen) await this.ctx.storage.setAlarm(now());
    else if (next === null) await this.ctx.storage.deleteAll();
    else await this.ctx.storage.setAlarm(next);
  }
}
