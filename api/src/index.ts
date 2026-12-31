/** API Worker entrypoint (SDD §5.2). Errors go to Sentry (disabled when SENTRY_DSN is unset): lib/sentry.ts for requests, its wrappers for the rest. */
import * as Sentry from '@sentry/cloudflare';
import { app } from './app';
import { withDb } from './db';
import { sentryOptions, withErrorReports } from './lib/sentry';
import { signInCallback } from './lib/signInCallback';
import type { Env } from './env';
import { runCron } from './jobs';
import { HOURLY_CRON, runHourly } from './jobs/hourly';
import { dispatchQueue } from './queues';
import { CourseLive as CourseLiveClass } from './durable-objects/live/CourseLive';
import { ImportRunner as ImportRunnerClass } from './durable-objects/ImportRunner';
import { JobAlarm as JobAlarmClass } from './durable-objects/JobAlarm';
import { mcpSite } from './mcp/site';

// The Durable Objects that run application code (every live RPC, the job alarms, the import steps) report their errors to Sentry too; disabled
// without SENTRY_DSN like the Worker. The others hold no logic worth the wrapper.
export const CourseLive = Sentry.instrumentDurableObjectWithSentry((env: Env) => sentryOptions(env), CourseLiveClass);
export const JobAlarm = Sentry.instrumentDurableObjectWithSentry((env: Env) => sentryOptions(env), JobAlarmClass);
export const ImportRunner = Sentry.instrumentDurableObjectWithSentry((env: Env) => sentryOptions(env), ImportRunnerClass);

export { UserLive } from './durable-objects/live/UserLive';
export { JobLock } from './durable-objects/JobLock';
export { RateLimiter } from './durable-objects/RateLimiter';
/** Grants, token hashes and pending consents of the MCP server (docs/11-mcp-server.md §6). */
export { OAuthStore } from '../../mcp-server/src/store';

/**
 * One cron trigger only (the Workers Free plan allows 5 per account): the hourly one also runs the two daily
 * schedules in the hour they were due before (19:00 and 23:00 UTC), 17 minutes later.
 */
export function cronsFor(cron: string, scheduledTime: number): string[] {
  if (cron !== HOURLY_CRON) return [cron];
  const hour = new Date(scheduledTime).getUTCHours();
  return [cron, ...(hour === 19 ? ['0 19 * * *'] : []), ...(hour === 23 ? ['0 23 * * *'] : [])];
}

const jobs = {
  scheduled(controller, env, ctx) {
    ctx.waitUntil(
      withDb(ctx, async () => {
        const crons = cronsFor(controller.cron, controller.scheduledTime);
        for (const cron of crons) await (cron === HOURLY_CRON ? runHourly(env, crons.length > 1) : runCron(cron, env));
      }),
    );
  },
  queue(batch, env, ctx) {
    return withDb(ctx, () => dispatchQueue(batch, env, ctx));
  },
} satisfies ExportedHandler<Env>;

export default {
  ...Sentry.withSentry((env: Env) => sentryOptions(env), jobs),
  fetch(request, env, ctx) {
    return withErrorReports(
      request,
      env,
      ctx,
      async () => signInCallback(request) ?? (await mcpSite(request, env, ctx)) ?? app.fetch(request, env, ctx),
    );
  },
} satisfies ExportedHandler<Env>;
