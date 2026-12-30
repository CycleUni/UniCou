/** UNICOU_EXPORT_QUEUE consumer: export jobs and background statistics (SDD §15, §12.2). */
import * as z from 'zod';
import type { Env } from '../env';
import { log } from '../lib/log';
import { processExport, processStatsWarm } from '../services/exports/exports';

const exportMessage = z.discriminatedUnion('type', [
  z.object({ type: z.literal('export'), job_id: z.string(), traceId: z.string().optional() }),
  z.object({
    type: z.literal('stats_warm'),
    traceId: z.string().optional(),
    routeId: z.string(),
    courseId: z.string(),
    statsRev: z.number(),
    url: z.string(),
  }),
]);

export async function handleExportBatch(batch: MessageBatch, env: Env): Promise<void> {
  for (const message of batch.messages) {
    const parsed = exportMessage.safeParse(message.body);
    // Bodies come only from our own producers; anything unrecognized is acked rather than retried forever.
    if (!parsed.success) {
      message.ack();
      continue;
    }
    const m = parsed.data;
    try {
      if (m.type === 'export') {
        const r = await processExport(env, m.job_id, message.attempts);
        if (r === 'retry') message.retry();
        else message.ack();
      } else {
        await processStatsWarm(env, m);
        message.ack();
      }
    } catch (e) {
      log('error', { msg: 'export.unexpected', message_id: message.id, err: e instanceof Error ? e.message : String(e) });
      message.retry();
    }
  }
}
