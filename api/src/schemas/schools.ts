import { z } from 'zod';
import { uuid } from './common';

/** School name: unique case-insensitively (ux_schools_name). */
export const schoolName = z.string().trim().min(1, 'schools.validation.nameRequired').max(60, 'schools.validation.nameTooLong');

export const createSchoolBody = z.object({ name: schoolName });
export const updateSchoolBody = z.object({ name: schoolName });

/** `null` clears the user's school. */
export const schoolIdOrNull = uuid.nullable();
