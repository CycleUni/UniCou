import { z } from 'zod';
import { pageQuery } from '../lib/cursor';
import { displayName, email, studentNo } from './common';

export const listMembersQuery = pageQuery.extend({ role: z.enum(['student', 'staff']).default('student') });

export const addMemberBody = z.object({
  email,
  display_name: displayName.optional(),
  student_no: studentNo.optional(),
});

/** CSV text (UTF-8, header row: name/姓名, email, student_no/學號). Raw text/csv bodies are accepted too. */
export const rosterImportBody = z.object({ csv: z.string().min(1, 'roster.validation.csvEmpty') });

/** T-AUTH-02: invite a TA by e-mail (D-11). */
export const addTaBody = z.object({ email, display_name: displayName.optional() });
