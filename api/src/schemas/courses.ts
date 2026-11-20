import { z } from 'zod';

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
  })
  .refine((b) => b.title !== undefined || b.semester !== undefined || b.description !== undefined, {
    message: 'common.validation.nothingToUpdate',
  });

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
