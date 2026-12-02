import { schoolIdOrNull } from './schools';
import { z } from 'zod';
import { clientKind, deviceLabel, displayName, email, linkToken, password, studentNo, turnstileToken } from './common';

export const registerBody = z.object({
  email,
  password,
  display_name: displayName,
  is_teacher: z.boolean().default(false),
  turnstile_token: turnstileToken,
});

export const verifyEmailBody = z.object({ token: linkToken });

export const loginBody = z.object({
  email,
  password: z.string().min(1).max(256),
  client: clientKind,
  device_label: deviceLabel,
  turnstile_token: turnstileToken,
});

/** POST /auth/google: a Google ID token from Google Identity Services (web) or google_sign_in (native). */
export const googleSignInBody = z.object({
  credential: z.string().min(20, 'auth.validation.invalidToken').max(8192, 'auth.validation.invalidToken'),
  client: clientKind,
  device_label: deviceLabel,
  /** false (admin console): sign in only an existing account; never create one. */
  create_account: z.boolean().default(true),
});

/** SDD §22.15: Apple identity token; `name` only on the first authorisation (Apple sends it to the app once). */
export const appleSignInBody = googleSignInBody.extend({ name: z.string().trim().max(100).optional() });

export const activateBody = z.object({
  token: linkToken,
  password,
  client: clientKind,
  device_label: deviceLabel,
});

export const resendActivationBody = z.object({ email, turnstile_token: turnstileToken });

export const refreshBody = z.object({ refresh_token: z.string().min(1).max(4096).optional() });

export const logoutBody = z.object({ refresh_token: z.string().min(1).max(4096).optional() });

export const changePasswordBody = z.object({ current_password: z.string().min(1).max(256), new_password: password });

export const forgotPasswordBody = z.object({ email, turnstile_token: turnstileToken });

export const resetPasswordBody = z.object({ token: linkToken, password });

/** PATCH /me (S-AUTH-02, C-AUTH-05). */
export const updateMeBody = z
  .object({
    display_name: displayName.optional(),
    default_student_no: studentNo.nullable().optional(),
    locale: z.enum(['zh-TW', 'en'], 'auth.validation.invalidLocale').optional(),
    /** Pick a school, or null for none (docs/04-admin.md §4.3). */
    school_id: schoolIdOrNull.optional(),
    notify_prefs: z
      .object({
        announcement: z.boolean().optional(),
        // `attendance_open` was removed (D-18: attendance never pushes); old clients sending it are not rejected,
        // the key is stripped like any unknown key.
        activity_open: z.boolean().optional(),
      })
      .optional(),
  })
  .refine(
    (b) =>
      b.display_name !== undefined ||
      b.default_student_no !== undefined ||
      b.locale !== undefined ||
      b.school_id !== undefined ||
      b.notify_prefs !== undefined,
    { message: 'common.validation.nothingToUpdate' },
  );
