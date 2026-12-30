import * as z from 'zod';
import { POLICY } from '../lib/policy';
import { isoDate, studentNo, uuid } from './common';
import { periodTable } from './periods';
import { DATE_MODES, REGION_IDS, type DateMode } from '../services/courses/terms';

const title = z.string().trim().min(1, 'courses.validation.titleRequired').max(100, 'courses.validation.titleTooLong');
/**
 * SDD §22.62: a term as the course's region writes it ("115-1", "Fall 2026"); the service takes only the current or the
 * next term of that region. On edit the course's own term may come back unchanged, also a school's spelling ("1151").
 */
const semester = z.string().trim().min(1, 'courses.validation.semesterInvalid').max(30, 'courses.validation.semesterInvalid');
/** SDD §22.62: a preset term calendar. */
const region = z.enum(REGION_IDS, { error: 'courses.validation.regionInvalid' });
const description = z.string().max(2000, 'courses.validation.descriptionTooLong');

/**
 * SDD §22.71: how the course's dates are set. Absent = `term` (older Apps). `range` takes both dates (the end is the last
 * day), `open` an optional start; the service checks them against today in the region's time zone.
 */
const courseDate = isoDate('courses.validation.dateInvalid').nullable().optional();
const dates = {
  date_mode: z.enum(DATE_MODES, { error: 'courses.validation.dateModeInvalid' }).optional(),
  start_date: courseDate,
  end_date: courseDate,
};
interface DatesBody {
  date_mode?: DateMode | undefined;
  semester?: string | undefined;
  start_date?: string | null | undefined;
  end_date?: string | null | undefined;
}
/** Each mode takes its own fields only. */
function checkDateFields(b: DatesBody, ctx: z.RefinementCtx): void {
  const mode = b.date_mode ?? 'term';
  const issue = (field: string, message: string) => {
    ctx.addIssue({ code: 'custom', message, path: [field] });
  };
  const start = b.start_date ?? null;
  const end = b.end_date ?? null;
  if (mode === 'range') {
    if (start === null) issue('start_date', 'courses.validation.dateRequired');
    if (end === null) issue('end_date', 'courses.validation.dateRequired');
    if (start !== null && end !== null && end < start) issue('end_date', 'courses.validation.dateOrder');
  } else {
    if (mode === 'term' && start !== null) issue('start_date', 'courses.validation.dateNotForMode');
    if (end !== null) issue('end_date', 'courses.validation.dateNotForMode');
  }
  if (mode !== 'term' && b.semester !== undefined) issue('semester', 'courses.validation.dateNotForMode');
}

export const createCourseBody = z
  .object({
    title,
    region: region.optional(),
    semester: semester.optional(),
    ...dates,
    description: description.optional(),
  })
  .superRefine(checkDateFields);

export const updateCourseBody = z
  .object({
    rev: z.number().int().min(0),
    title: title.optional(),
    region: region.optional(),
    semester: semester.optional(),
    /** SDD §22.71: `date_mode` comes with every change of the dates, and with all of that mode's dates. */
    ...dates,
    description: description.nullable().optional(),
    /** T-CRS-06 */
    visible_to_students: z.boolean().optional(),
    /** T-CRS-08 (D-19) */
    student_history_enabled: z.boolean().optional(),
  })
  .refine(
    (b) =>
      b.title !== undefined ||
      b.region !== undefined ||
      b.semester !== undefined ||
      b.date_mode !== undefined ||
      b.description !== undefined ||
      b.visible_to_students !== undefined ||
      b.student_history_enabled !== undefined,
    { error: 'common.validation.nothingToUpdate' },
  )
  .superRefine(checkDateFields);

export const joinBody = z.object({
  code: z
    .string()
    .trim()
    .transform((s) => s.toUpperCase())
    .pipe(z.string().regex(/^[A-Z0-9]{6}$/, 'courses.validation.joinCodeFormat')),
  /** Omitted by older Apps (the profile's default number is used then). See JOIN_STUDENT_NO_MIN_APP_VERSION. */
  student_no: studentNo.optional(),
});

/** A preview names the course the code opens; it takes no student number. */
export const joinPreviewBody = joinBody.pick({ code: true });

const folderName = z.string().trim().min(1, 'folders.validation.nameRequired').max(50, 'folders.validation.nameTooLong');
export const createFolderBody = z.object({ name: folderName, sort: z.number().int().min(0).max(1_000_000).optional() });
export const updateFolderBody = z
  .object({ name: folderName.optional(), sort: z.number().int().min(0).max(1_000_000).optional() })
  .refine((b) => b.name !== undefined || b.sort !== undefined, { error: 'common.validation.nothingToUpdate' });

/** POST /courses/{cid}/copy (SDD §22.34): the new course. An omitted description is taken from the source. */
export const copyCourseBody = z
  .strictObject({
    title,
    region: region.optional(),
    semester: semester.optional(),
    ...dates,
    description: description.optional(),
  })
  .superRefine(checkDateFields);

/** T-CRS-07: copy activities from another course the caller is staff of (or the same course). */
/** T-CRS-07 (SDD §22.31): activities per copy (was 50 before pictures were copied along). */
export const COPY_ACTIVITIES_MAX = POLICY.COPY_ACTIVITIES_MAX;
export const copyActivitiesBody = z.object({
  source_course_id: uuid,
  activity_ids: z
    .array(uuid)
    .min(1, 'courses.validation.copyNothingSelected')
    .max(COPY_ACTIVITIES_MAX, 'courses.validation.copyTooMany')
    .refine((ids) => new Set(ids).size === ids.length, 'courses.validation.copyDuplicateIds'),
  folder_id: uuid.nullable().optional(),
});

/** T-EXAM-08 (SDD §22.31): POST /courses/{cid}/question-picks — items of another course, in the order picked. */
export const questionPicksBody = z
  .object({
    source_course_id: uuid,
    item_ids: z
      .array(uuid)
      .min(1, 'courses.validation.copyNothingSelected')
      .max(POLICY.QUESTION_PICK_MAX, 'courses.validation.copyTooMany')
      .refine((ids) => new Set(ids).size === ids.length, 'courses.validation.copyDuplicateIds'),
  })
  .strict();

/**
 * Timetable (SDD §22.10): meetings are class-period ranges, weekday 0 = Sunday … 6 = Saturday;
 * `period_from`／`period_to` are 0-based inclusive indices into the course's effective period table.
 * Indices beyond that table are rejected by the service (it knows the table).
 */
const periodIndex = z
  .number('courses.validation.meetingPeriodRange')
  .int('courses.validation.meetingPeriodRange')
  .min(0, 'courses.validation.meetingPeriodRange')
  .max(POLICY.PERIODS_MAX - 1, 'courses.validation.meetingPeriodRange');
const meeting = z
  .object({
    weekday: z
      .number()
      .int('courses.validation.meetingWeekday')
      .min(0, 'courses.validation.meetingWeekday')
      .max(6, 'courses.validation.meetingWeekday'),
    period_from: periodIndex,
    period_to: periodIndex,
    location: z
      .string()
      .trim()
      .max(50, 'courses.validation.meetingLocationTooLong')
      .nullable()
      .optional()
      .transform((l) => (l === undefined || l === null || l === '' ? null : l)),
  })
  .refine((m) => m.period_to >= m.period_from, { error: 'courses.validation.meetingPeriodOrder', path: ['period_to'] });

export const meetingsList = z
  .array(meeting)
  .max(POLICY.COURSE_MEETINGS_MAX, 'courses.validation.meetingsTooMany')
  .superRefine((list, ctx) => {
    // Same weekday: inclusive period ranges may not share a period (1–2 then 3–4 is fine).
    for (let i = 0; i < list.length; i++)
      for (let j = 0; j < i; j++) {
        const a = list[i];
        const b = list[j];
        if (a && b && a.weekday === b.weekday && a.period_from <= b.period_to && b.period_from <= a.period_to) {
          ctx.addIssue({ code: 'custom', message: 'courses.validation.meetingsOverlap', path: [i] });
          return;
        }
      }
  });
export type MeetingInput = z.output<typeof meeting>;

export const putMeetingsBody = z.object({ meetings: meetingsList });

/** PUT /courses/{cid}/periods: the course's own table, optionally with replacement meetings (validated against it). */
export const putCoursePeriodsBody = z.object({ periods: periodTable, meetings: meetingsList.optional() });

/** GET /courses — `archived=true` lists only archived courses; default (false) only active ones (SDD §22.11). */
export const listCoursesQuery = z.object({
  archived: z
    .enum(['true', 'false'], 'courses.validation.archivedFlag')
    .optional()
    .transform((v) => v === 'true'),
});

/** GET /courses/{cid} — `open=true` (the course page opening) also brings the tab counts and a socket ticket. */
export const courseDetailQuery = z.object({
  open: z
    .enum(['true', 'false'], 'common.errValidation')
    .optional()
    .transform((v) => v === 'true'),
  /** With `open=true`, a student: also the exams opened at or after this time (epoch ms), for the live tab. */
  exams_since: z.coerce.number().int().nonnegative().optional(),
});
