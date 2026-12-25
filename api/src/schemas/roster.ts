import { z } from 'zod';
import { pageQuery } from '../lib/cursor';
import { POLICY } from '../lib/policy';
import { displayName, email, studentNo, uuid } from './common';

export const listMembersQuery = pageQuery.extend({
  role: z.enum(['student', 'staff', 'withdrawn']).default('student'),
  /** Only the numbers that need a look (SDD §22.69): typed in and not on the roster, or in conflict with a roster row. */
  student_no_state: z.enum(['claimed', 'conflict']).optional(),
});

/** SDD §22.69: omitted = confirm the number held, a string = set it, null = clear it. */
export const settleStudentNoBody = z.strictObject({ student_no: studentNo.nullable().optional() });

/** SDD §22.43: the auditing-student flag. */
export const updateMemberBody = z.strictObject({ auditing: z.boolean({ error: 'roster.validation.auditing' }) });

export const addMemberBody = z.object({
  email,
  display_name: displayName.optional(),
  student_no: studentNo.optional(),
  /** Add as an auditing student (the only way to add anyone while the roster is frozen). */
  auditing: z.boolean({ error: 'roster.validation.auditing' }).optional(),
});

/** T-ROS-06: "school.edu.tw" (a leading "@" is tolerated). */
export const emailDomain = z
  .string()
  .trim()
  .toLowerCase()
  .transform((d) => d.replace(/^@/, ''))
  .pipe(
    z
      .string()
      .max(253, 'roster.validation.emailDomainInvalid')
      .regex(/^(?:[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$/, 'roster.validation.emailDomainInvalid'),
  );

/** Lengths are checked row by row in the preview, where one bad row does not refuse the file; these only bound the size. */
const fileRow = z.strictObject({
  line: z.number().int().min(1).max(1_000_000),
  name: z.string().max(1000),
  student_no: z.string().max(1000).nullable(),
  account: z.string().max(1000),
  group: z.string().max(1000).nullable(),
});

/**
 * Exactly one of `rows` (a file the web App converted, SDD §22.87), `csv` (UTF-8, header row: name, email, student_no, group, or their Chinese aliases…) or `paste`
 * (T-ROS-05: lines of "<student_no or email>\t<name>[\t<group>]" (Chinese header aliases work too)). Raw text/csv bodies are accepted too
 * (`?email_domain=` in the query string). `saved` stands for the kept list.
 */
export const rosterImportBody = z
  .object({
    csv: z.string().min(1, 'roster.validation.csvEmpty').optional(),
    paste: z.string().min(1, 'roster.validation.pasteEmpty').optional(),
    rows: z.array(fileRow).min(1, 'roster.validation.csvEmpty').max(POLICY.ROSTER_MAX, 'roster.validation.csvTooManyRows').optional(),
    /** Compare with the list staff kept instead of a file (SDD §22.89). */
    saved: z.literal(true).optional(),
    /** What the converted file was. */
    source: z.enum(['table', 'chihlee', 'zuvio_attendance']).optional(),
    /** The App shows a comparison by student number when no row has an e-mail (SDD §22.88). */
    match: z.boolean().optional(),
    email_domain: emailDomain.optional(),
  })
  .refine((b) => [b.csv, b.paste, b.rows, b.saved].filter((x) => x !== undefined).length === 1, {
    error: 'roster.validation.csvEmpty',
    path: ['csv'],
  });

const plainText = (max: number, error: string) =>
  z
    .string()
    .trim()
    .max(max, error)
    // Postgres JSONB can hold neither U+0000 nor half of a surrogate pair.
    .refine((s) => !s.includes('\0') && !/\p{Cs}/u.test(s), { error });

const savedRow = z.strictObject({
  student_no: plainText(20, 'roster.validation.studentNoInvalid').refine((s) => s !== '' && !s.includes('@'), {
    error: 'roster.validation.studentNoInvalid',
  }),
  name: plainText(50, 'roster.validation.nameTooLong'),
  group: plainText(30, 'roster.validation.groupNameTooLong').nullable(),
});
export type SavedRosterRow = z.infer<typeof savedRow>;

/** The class list to keep (SDD §22.89): the rows of a comparison without its errors, under the same limits. */
export const saveRosterBody = z
  .strictObject({
    rows: z.array(savedRow).min(1, 'roster.validation.csvEmpty').max(POLICY.ROSTER_MAX, 'roster.validation.csvTooManyRows'),
  })
  .refine((b) => new Set(b.rows.map((r) => r.student_no.toUpperCase())).size === b.rows.length, {
    error: 'roster.validation.duplicateStudentNo',
    path: ['rows'],
  })
  .refine((b) => new Set(b.rows.flatMap((r) => r.group ?? [])).size <= POLICY.GROUPS_MAX, {
    error: 'group.validation.tooMany',
    path: ['rows'],
  });

/** Members whose typed-in number staff confirm from a comparison preview. */
export const confirmNumbersBody = z
  .strictObject({ user_ids: z.array(uuid).max(POLICY.ROSTER_MAX, 'group.validation.tooManyMembers') })
  .refine((b) => new Set(b.user_ids).size === b.user_ids.length, { error: 'common.validation.duplicateIds', path: ['user_ids'] });

export const rosterImportQuery = z.object({ email_domain: emailDomain.optional() });

export const rosterTemplateQuery = z.object({
  format: z.enum(['csv', 'xlsx']).default('xlsx'),
  kind: z.enum(['full', 'numbers']).default('full'),
  lang: z.enum(['zh', 'en']).default('zh'),
});

const userIds = z
  .array(uuid)
  .max(POLICY.ROSTER_MAX, 'group.validation.tooManyMembers')
  .refine((a) => new Set(a).size === a.length, 'common.validation.duplicateIds');

/** T-ROS-07: full order, or move one student right after another (null = to the front). */
export const reorderBody = z.union([
  z.strictObject({ user_ids: userIds.min(1, 'roster.validation.reorderMismatch') }),
  z.strictObject({ user_id: uuid, after_user_id: uuid.nullable() }),
]);

const groupName = z.string().trim().min(1, 'group.validation.nameRequired').max(30, 'group.validation.nameTooLong');

export const createGroupBody = z.object({ name: groupName.optional(), user_ids: userIds.optional() });
export const updateGroupBody = z
  .object({ name: groupName.optional(), sort: z.number().int().min(0).max(100_000).optional() })
  .refine((b) => b.name !== undefined || b.sort !== undefined, { error: 'common.validation.nothingToUpdate' });
export const groupMembersBody = z.object({ user_ids: userIds });
/** The whole arrangement: every group that is to be there, a student in one of them at most. */
export const groupLayoutBody = z.strictObject({
  groups: z
    .array(z.strictObject({ id: uuid, user_ids: userIds }))
    .max(POLICY.GROUPS_MAX, 'group.validation.countRange')
    .refine((gs) => new Set(gs.map((g) => g.id)).size === gs.length, 'common.validation.duplicateIds')
    .refine((gs) => new Set(gs.flatMap((g) => g.user_ids)).size === gs.flatMap((g) => g.user_ids).length, 'common.validation.duplicateIds'),
});
/** Putting a removed member back: the group they were in. */
export const restoreMemberBody = z.strictObject({ group_id: uuid.nullable().optional() });
export const autoGroupBody = z.object({
  group_count: z.number().int().min(1, 'group.validation.countRange').max(POLICY.GROUPS_MAX, 'group.validation.countRange'),
});

/** T-AUTH-02: invite a TA by e-mail (D-11). */
export const addTaBody = z.object({ email, display_name: displayName.optional() });

/** SDD §22.14: an existing teacher account, by e-mail. */
export const addTeacherBody = z.object({ email });
