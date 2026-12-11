import { schoolIdOrNull } from './schools';
import { z } from 'zod';
import { clientKind, deviceLabel, rawNonce, displayName, email, studentNo, turnstileToken, username } from './common';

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
  /** The raw nonce whose SHA-256 the provider signed into the token (services/accounts/nonce.ts). */
  nonce: rawNonce.optional(),
  client: clientKind,
  device_label: deviceLabel,
  /** false (admin console): sign in only an existing account; never create one. */
  create_account: z.boolean().default(true),
});

/** SDD §22.15: Apple identity token; `name` only on the first authorisation (Apple sends it to the app once). */
export const appleSignInBody = googleSignInBody.extend({ name: z.string().trim().max(100).optional() });

export const refreshBody = z.object({ refresh_token: z.string().min(1).max(4096).optional() });

export const logoutBody = z.object({ refresh_token: z.string().min(1).max(4096).optional() });

const idToken = z.string().min(20, 'auth.validation.invalidToken').max(8192, 'auth.validation.invalidToken');

/** POST /auth/reauth: one of the account's own sign-in methods again (school SSO = its password). */
export const reauthBody = z.discriminatedUnion('provider', [
  z.object({ provider: z.literal('google'), credential: idToken, nonce: rawNonce.optional() }),
  z.object({ provider: z.literal('apple'), credential: idToken, nonce: rawNonce.optional() }),
  z.object({ provider: z.literal('sso'), password: z.string().min(1).max(256) }),
]);

/**
 * POST /auth/rebind: replace the account's Google / Apple identity after a sign-in conflict, proving the account with
 * one of its current sign-in methods (same shapes as /auth/reauth).
 */
export const rebindBody = z.object({
  rebind_token: z.string().min(20).max(4096),
  proof: reauthBody,
  client: clientKind,
  device_label: deviceLabel,
});

/** POST /me/terms: the POLICY.TERMS_VERSION the client showed. */
export const acceptTermsBody = z.object({ version: z.string().min(1).max(32) });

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
    /** SDD §22.13: null clears it. Taken → users.errUsernameTaken, reserved → users.errUsernameReserved. */
    username: username.nullable().optional(),
    timetable_visibility: z.enum(['private', 'friends', 'public'], 'users.validation.timetableVisibility').optional(),
    friend_requests_open: z.boolean().optional(),
  })
  .refine(
    (b) =>
      b.display_name !== undefined ||
      b.username !== undefined ||
      b.timetable_visibility !== undefined ||
      b.friend_requests_open !== undefined ||
      b.default_student_no !== undefined ||
      b.locale !== undefined ||
      b.school_id !== undefined ||
      b.notify_prefs !== undefined,
    { message: 'common.validation.nothingToUpdate' },
  );

/** GET /auth/uniauth/start. `next` is judged by safeNext (anything not a site path becomes "/"), so it is not narrowed here: a browser navigation gets a redirect, not a JSON error. */
export const uniauthStartQuery = z.object({
  next: z.string().max(4096).optional(),
  require: z.string().max(32).optional(),
});

/** GET /auth/uniauth/callback: what UniAuth's redirect carries (length limits only; the values are checked against the cookie). */
export const uniauthCallbackQuery = z.object({
  state: z.string().max(4096).optional(),
  code: z.string().max(4096).optional(),
  error: z.string().max(4096).optional(),
});
