/**
 * Daily learning-alert run (cron `0 23 * * *` = 07:00 Taipei, T-ALT-02, SDD §22.23). Evaluates every live course
 * (not deleted, not archived, with at least one active student, rules not switched off) through evaluateCourse(),
 * a few courses at a time, and pushes each course's new alerts to its staff as one count. Under runAlone(), so an
 * overlapping trigger never evaluates twice; a failing course is logged and skipped, never stopping the run.
 */
import { sql } from 'drizzle-orm';
import { alertSettings, createDb } from '../db';
import type { Env } from '../env';
import { forEachLimit } from '../lib/concurrency';
import { log } from '../lib/log';
import { jsonField } from '../lib/sql';
import { now } from '../lib/time';
import { evaluateCourse } from '../services/alerts/alerts';

export interface LearningAlertsReport {
  courses: number;
  created: number;
  cleared: number;
  notified: number;
  failed: number;
}

// One at a time: the reads share this run's one connection, which hangs when queries overlap (Hyperdrive).
const CONCURRENCY = 1;

export async function learningAlerts(env: Env): Promise<LearningAlertsReport> {
  const t = now();
  const db = createDb(env.UNICOU_DB);
  const rows = await db.execute<{ id: string }>(sql`
    SELECT c.id AS id FROM courses c
    LEFT JOIN ${alertSettings} ON ${alertSettings.courseId} = c.id
    WHERE c.deleted_at IS NULL AND c.archived_at IS NULL
      AND (${alertSettings.configJson} IS NULL OR ${jsonField(alertSettings.configJson, 'enabled')} IS DISTINCT FROM '0')
      AND EXISTS (SELECT 1 FROM course_members m WHERE m.course_id = c.id AND m.course_role = 'student' AND m.status = 'active')
    ORDER BY c.id`);
  const report: LearningAlertsReport = { courses: rows.length, created: 0, cleared: 0, notified: 0, failed: 0 };
  await forEachLimit(rows, CONCURRENCY, async ({ id }) => {
    try {
      const r = await evaluateCourse(env, id, t);
      report.created += r.created;
      report.cleared += r.cleared;
      report.notified += r.notified;
    } catch (e) {
      report.failed++;
      log('error', { msg: 'alerts.course_failed', course_id: id, err: e instanceof Error ? e.message : String(e) });
    }
  });
  return report;
}
