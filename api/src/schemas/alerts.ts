/** Learning alerts 學習預警 (T-ALT-01～05, SDD §22.20). Messages are i18n keys (SDD §7 #16). */
import { z } from 'zod';
import { ALERT_RULES, ALERT_STATUSES } from '../db/schema';
import { uuid } from './common';

export type AlertRule = (typeof ALERT_RULES)[number];
export type AlertStatus = (typeof ALERT_STATUSES)[number];
export { ALERT_RULES, ALERT_STATUSES };

const int = (min: number, max: number) =>
  z
    .number('alerts.validation.thresholdRange')
    .int('alerts.validation.thresholdRange')
    .min(min, 'alerts.validation.thresholdRange')
    .max(max, 'alerts.validation.thresholdRange');

/**
 * Rule thresholds. Each rule can be switched off on its own; `enabled: false` turns the whole course off.
 *  consecutive_absence  the student's last `count` counted sheets were all absent
 *  absence_rate         absent / counted sheets > `percent` %, once at least `min_sheets` sheets closed
 *  answer_rate          answered / the last `recent` closed questions < `percent` %
 *  grade                weighted course grade (SDD §22.19) < `below`
 *  overdue_homework     published assignments past due without a submission ≥ `count`
 */
export const alertConfig = z
  .object({
    enabled: z.boolean(),
    consecutive_absence: z.object({ enabled: z.boolean(), count: int(2, 20) }).strict(),
    absence_rate: z.object({ enabled: z.boolean(), percent: int(1, 100), min_sheets: int(1, 50) }).strict(),
    answer_rate: z.object({ enabled: z.boolean(), recent: int(1, 100), percent: int(1, 100) }).strict(),
    grade: z.object({ enabled: z.boolean(), below: int(1, 100) }).strict(),
    overdue_homework: z.object({ enabled: z.boolean(), count: int(1, 20) }).strict(),
  })
  .strict();
export type AlertConfig = z.infer<typeof alertConfig>;

export const DEFAULT_ALERT_CONFIG: AlertConfig = {
  enabled: true,
  consecutive_absence: { enabled: true, count: 2 },
  absence_rate: { enabled: true, percent: 20, min_sheets: 3 },
  answer_rate: { enabled: true, recent: 5, percent: 50 },
  grade: { enabled: true, below: 60 },
  overdue_homework: { enabled: true, count: 1 },
};

const department = z.string().trim().max(60, 'alerts.validation.departmentTooLong');

export const putAlertSettingsBody = alertConfig
  .extend({
    rev: z.number().int().min(0),
    /** The course's department for the school's statistics; null or '' clears it. */
    department: department.nullable().optional(),
  })
  .strict();

export const alertListQuery = z.object({
  status: z.enum(ALERT_STATUSES).optional(),
  /** Include alerts whose condition has since cleared (default: only still-active ones). */
  include_cleared: z
    .enum(['0', '1'])
    .default('0')
    .transform((v) => v === '1'),
});

export const alertParams = z.object({ cid: uuid, aid: uuid });

export const patchAlertBody = z
  .object({
    rev: z.number().int().min(0),
    status: z.enum(ALERT_STATUSES).optional(),
    note: z.string().trim().max(1000, 'alerts.validation.noteTooLong').nullable().optional(),
  })
  .strict();

export const careMessageBody = z
  .object({ message: z.string().trim().min(1, 'alerts.validation.messageLength').max(200, 'alerts.validation.messageLength') })
  .strict();

export const adminAlertsQuery = z.object({
  /** Alerts triggered in the last `days` days (default one semester). */
  days: z.coerce.number().int().min(1).max(400).default(180),
  school_id: uuid.optional(),
});

export const adminAlertsExportQuery = adminAlertsQuery.extend({ format: z.enum(['csv', 'xlsx']).default('csv') });
