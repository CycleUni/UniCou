/** UNICOU_EXPORT_QUEUE consumer: export jobs and background statistics (SDD §15, §12.2). */
import type { Env } from '../env';
import { log } from '../lib/log';
import { processExport, processStatsWarm } from '../services/exports/exports';

type ExportMessage =
  { type: 'export'; job_id: string } | { type: 'stats_warm'; routeId: string; courseId: string; statsRev: number; url: string };

export async function handleExportBatch(batch: MessageBatch, env: Env): Promise<void> {
  for (const message of batch.messages) {
    const m = message.body as ExportMessage;
    // Bodies come only from our own producers; anything unrecognised is acked rather than retried forever.
    if ((m as { type?: unknown }).type !== 'export' && (m as { type?: unknown }).type !== 'stats_warm') {
      message.ack();
      continue;
    }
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
