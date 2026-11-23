/**
 * Class-period tables (SDD §22.10): an ordered list of `{label, start_time, end_time}` in Asia/Taipei wall
 * clock. Labels are free text (≤ PERIOD_LABEL_MAX characters, unique in the table); 1…PERIODS_MAX periods;
 * every period ends after it starts; periods are strictly increasing and do not overlap (touching is fine).
 */
import { z } from 'zod';
import { POLICY } from '../lib/policy';

const hhmm = z.string('periods.validation.timeFormat').regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'periods.validation.timeFormat');

const period = z
  .object({
    label: z
      .string('periods.validation.labelRequired')
      .trim()
      .min(1, 'periods.validation.labelRequired')
      .max(POLICY.PERIOD_LABEL_MAX, 'periods.validation.labelTooLong'),
    start_time: hhmm,
    end_time: hhmm,
  })
  .refine((p) => p.end_time > p.start_time, { message: 'periods.validation.endBeforeStart', path: ['end_time'] });

export type Period = z.output<typeof period>;

export const periodTable = z
  .array(period, 'periods.validation.required')
  .min(1, 'periods.validation.required')
  .max(POLICY.PERIODS_MAX, 'periods.validation.tooMany')
  .superRefine((list, ctx) => {
    const seen = new Set<string>();
    list.forEach((p, i) => {
      if (seen.has(p.label)) ctx.addIssue({ code: 'custom', message: 'periods.validation.labelDuplicate', path: [i, 'label'] });
      seen.add(p.label);
      const prev = list[i - 1];
      if (prev && p.start_time < prev.end_time) ctx.addIssue({ code: 'custom', message: 'periods.validation.overlap', path: [i] });
    });
  });

export const putPeriodsBody = z.object({ periods: periodTable });
