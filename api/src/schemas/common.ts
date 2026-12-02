/** Shared zod pieces. Messages are i18n keys (SDD §7 #16). */
import { z } from 'zod';
import { isCommonPassword, isNumericPassword } from '../services/accounts/passwordRules';
import { UUID_RE } from '../lib/ids';
import { POLICY } from '../lib/policy';
import { isValidUsername, normaliseUsername } from '../lib/username';

export const uuid = z.string().regex(UUID_RE, 'common.validation.invalidId');
export const email = z
  .string()
  .trim()
  .max(254, 'common.validation.emailTooLong')
  .pipe(z.email('common.validation.invalidEmail'))
  .transform((e) => e.toLowerCase());
export const password = z
  .string()
  .min(POLICY.PASSWORD_MIN_LEN, 'auth.validation.passwordTooShort')
  .max(POLICY.PASSWORD_MAX_LEN, 'auth.validation.passwordTooLong')
  // UniBooks' rules: not a well-known password, not digits only (similarity to the account: services).
  .refine((p) => !isCommonPassword(p), 'auth.validation.passwordTooCommon')
  .refine((p) => !isNumericPassword(p), 'auth.validation.passwordNumeric');
export const displayName = z.string().trim().min(1, 'auth.validation.displayNameRequired').max(50, 'auth.validation.displayNameTooLong');
export const studentNo = z.string().trim().min(1, 'roster.validation.studentNoInvalid').max(20, 'roster.validation.studentNoInvalid');
export const turnstileToken = z.string().min(1, 'auth.validation.turnstileRequired').max(2048, 'auth.validation.turnstileRequired');
export const clientKind = z.enum(['web', 'native', 'web_bearer'], 'auth.validation.invalidClient');
export const deviceLabel = z.string().trim().max(60).optional();

export const params = {
  cid: z.object({ cid: uuid }),
  fid: z.object({ fid: uuid }),
  iid: z.object({ iid: uuid }),
  uid: z.object({ uid: uuid }),
  schoolId: z.object({ schoolId: uuid }),
  cidUid: z.object({ cid: uuid, uid: uuid }),
};

/** For bodyless writes: rejects any JSON body content beyond `{}`. */
export const emptyBody = z.object({}).strict();

/** A username as typed (SDD §22.13): normalised (trim, one leading `@` dropped, lowercase), then checked. */
export const username = z
  .string('users.validation.usernameFormat')
  .max(64, 'users.validation.usernameFormat')
  .transform(normaliseUsername)
  .refine(isValidUsername, 'users.validation.usernameFormat');
