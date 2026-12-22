/** Shared zod pieces. Messages are i18n keys (SDD §7 #16). */
import { z } from 'zod';
import { UUID_RE } from '../lib/ids';
import { isValidUsername, normaliseUsername } from '../lib/username';

export const uuid = z.string().regex(UUID_RE, 'common.validation.invalidId');
export const email = z
  .string()
  .trim()
  .max(254, 'common.validation.emailTooLong')
  .pipe(z.email('common.validation.invalidEmail'))
  .transform((e) => e.toLowerCase());
export const displayName = z.string().trim().min(1, 'auth.validation.displayNameRequired').max(50, 'auth.validation.displayNameTooLong');
export const studentNo = z.string().trim().min(1, 'roster.validation.studentNoInvalid').max(20, 'roster.validation.studentNoInvalid');
/** A calendar date that exists (`2027-02-30` does not); [error] is the field's message key. */
export const isoDate = (error: string) =>
  z
    .string(error)
    .regex(/^\d{4}-\d{2}-\d{2}$/, error)
    .refine((d) => !Number.isNaN(Date.parse(`${d}T00:00:00Z`)) && new Date(`${d}T00:00:00Z`).toISOString().startsWith(d), { error });
export const turnstileToken = z.string().min(1, 'auth.validation.turnstileRequired').max(2048, 'auth.validation.turnstileRequired');
export const clientKind = z.enum(['web', 'native', 'web_bearer'], 'auth.validation.invalidClient');
export const deviceLabel = z.string().trim().max(60).optional();

export const params = {
  cid: z.object({ cid: uuid }),
  fid: z.object({ fid: uuid }),
  iid: z.object({ iid: uuid }),
  uid: z.object({ uid: uuid }),
  schoolId: z.object({ schoolId: uuid }),
  appId: z.object({ appId: uuid }),
  cidUid: z.object({ cid: uuid, uid: uuid }),
};

/** For bodyless writes: rejects any JSON body content beyond `{}`. */
export const emptyBody = z.strictObject({});

/** A username as typed (SDD §22.13): normalized (trim, one leading `@` dropped, lowercase), then checked. */
export const username = z
  .string('users.validation.usernameFormat')
  .max(64, 'users.validation.usernameFormat')
  .transform(normaliseUsername)
  .refine(isValidUsername, 'users.validation.usernameFormat');

/** The raw OpenID Connect nonce a client sends with a Google / Apple ID token (services/accounts/nonce.ts); ours are
 *  32 random bytes as base64url (43 chars). */
export const rawNonce = z
  .string()
  .min(16, 'auth.validation.invalidToken')
  .max(128, 'auth.validation.invalidToken')
  .regex(/^[A-Za-z0-9._~-]+$/, 'auth.validation.invalidToken');
