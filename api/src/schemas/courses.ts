import { z } from 'zod';
import { POLICY } from '../lib/policy';
import { uuid } from './common';

const title = z.string().trim().min(1, 'courses.validation.titleRequired').max(100, 'courses.validation.titleTooLong');
const semester = z.string().trim().max(20, 'courses.validation.semesterTooLong');
const description = z.string().max(2000, 'courses.validation.descriptionTooLong');

export const createCourseBody = z.object({ title, semester: semester.optional(), description: description.optional() });

export const updateCourseBody = z
  .object({
    rev: z.number().int().min(0),
    title: title.optional(),
    semester: semester.nullable().optional(),
    description: description.nullable().optional(),
    /** T-CRS-06 */
    visible_to_students: z.boolean().optional(),
    /** T-CRS-08 (D-19) */
    student_history_enabled: z.boolean().optional(),
  })
  .refine(
    (b) =>
      b.title !== undefined ||
      b.semester !== undefined ||
      b.description !== undefined ||
      b.visible_to_students !== undefined ||
      b.student_history_enabled !== undefined,
    { message: 'common.validation.nothingToUpdate' },
  );

export const joinBody = z.object({
  code: z
    .string()
    .trim()
    .transform((s) => s.toUpperCase())
    .pipe(z.string().regex(/^[A-Z0-9]{6}$/, 'courses.validation.joinCodeFormat')),
});

const folderName = z.string().trim().min(1, 'folders.validation.nameRequired').max(50, 'folders.validation.nameTooLong');
export const createFolderBody = z.object({ name: folderName, sort: z.number().int().min(0).max(1_000_000).optional() });
export const updateFolderBody = z
  .object({ name: folderName.optional(), sort: z.number().int().min(0).max(1_000_000).optional() })
  .refine((b) => b.name !== undefined || b.sort !== undefined, { message: 'common.validation.nothingToUpdate' });

/** T-CRS-07: copy activities from another course the caller is staff of (or the same course). */
export const COPY_ACTIVITIES_MAX = 50;
export const copyActivitiesBody = z.object({
  source_course_id: uuid,
  activity_ids: z
    .array(uuid)
    .min(1, 'courses.validation.copyNothingSelected')
    .max(COPY_ACTIVITIES_MAX, 'courses.validation.copyTooMany')
    .refine((ids) => new Set(ids).size === ids.length, 'courses.validation.copyDuplicateIds'),
  folder_id: uuid.nullable().optional(),
});

/** Timetable (SDD §22.10): Asia/Taipei wall-clock `HH:MM`, weekday 0 = Sunday … 6 = Saturday. */
const hhmm = z.string().regex(/^([01]\d|2[0-3]):[0-5]\d$/, 'courses.validation.meetingTimeFormat');
const meeting = z
  .object({
    weekday: z
      .number()
      .int('courses.validation.meetingWeekday')
      .min(0, 'courses.validation.meetingWeekday')
      .max(6, 'courses.validation.meetingWeekday'),
    start_time: hhmm,
    end_time: hhmm,
    location: z
      .string()
      .trim()
      .max(50, 'courses.validation.meetingLocationTooLong')
      .nullable()
      .optional()
      .transform((l) => (l === undefined || l === null || l === '' ? null : l)),
  })
  .refine((m) => m.end_time > m.start_time, { message: 'courses.validation.meetingEndBeforeStart', path: ['end_time'] });

export const putMeetingsBody = z.object({
  meetings: z
    .array(meeting)
    .max(POLICY.COURSE_MEETINGS_MAX, 'courses.validation.meetingsTooMany')
    .superRefine((list, ctx) => {
      // Same weekday: [start, end) intervals may touch (10:00–12:00 then 12:00–13:00) but not overlap.
      for (let i = 0; i < list.length; i++)
        for (let j = 0; j < i; j++) {
          const a = list[i];
          const b = list[j];
          if (a && b && a.weekday === b.weekday && a.start_time < b.end_time && b.start_time < a.end_time) {
            ctx.addIssue({ code: 'custom', message: 'courses.validation.meetingsOverlap', path: [i] });
            return;
          }
        }
    }),
});
