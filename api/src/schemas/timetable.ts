/** Personal timetable (SDD §22.10): the user's own classes, replaced as a whole like course meetings. */
import { z } from 'zod';
import { POLICY } from '../lib/policy';

const optionalText = (max: number, message: string) =>
  z
    .string()
    .trim()
    .max(max, message)
    .nullable()
    .optional()
    .transform((v) => (v === undefined || v === null || v === '' ? null : v));

const periodIndex = z
  .number('timetable.validation.periodRange')
  .int('timetable.validation.periodRange')
  .min(0, 'timetable.validation.periodRange')
  .max(POLICY.PERIODS_MAX - 1, 'timetable.validation.periodRange');

export const personalEntry = z
  .object({
    title: z
      .string('timetable.validation.titleRequired')
      .trim()
      .min(1, 'timetable.validation.titleRequired')
      .max(100, 'timetable.validation.titleTooLong'),
    weekday: z
      .number()
      .int('courses.validation.meetingWeekday')
      .min(0, 'courses.validation.meetingWeekday')
      .max(6, 'courses.validation.meetingWeekday'),
    period_from: periodIndex,
    period_to: periodIndex,
    location: optionalText(50, 'courses.validation.meetingLocationTooLong'),
    teacher: optionalText(50, 'timetable.validation.teacherTooLong'),
  })
  .refine((m) => m.period_to >= m.period_from, { message: 'courses.validation.meetingPeriodOrder', path: ['period_to'] });
export type PersonalEntryInput = z.output<typeof personalEntry>;

export const putPersonalTimetableBody = z.object({
  entries: z
    .array(personalEntry)
    .max(POLICY.PERSONAL_ENTRIES_MAX, 'timetable.validation.tooMany')
    .superRefine((list, ctx) => {
      for (let i = 0; i < list.length; i++)
        for (let j = 0; j < i; j++) {
          const a = list[i];
          const b = list[j];
          if (a && b && a.weekday === b.weekday && a.period_from <= b.period_to && b.period_from <= a.period_to) {
            ctx.addIssue({ code: 'custom', message: 'courses.validation.meetingsOverlap', path: [i] });
            return;
          }
        }
    }),
});
