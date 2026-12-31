import { schoolIdOrNull } from './schools';
import * as z from 'zod';
import { clientKind, deviceLabel, rawNonce, displayName, email, studentNo, username } from './common';

export const loginBody = z.object({
  email,
  password: z.string().min(1).max(256),
  client: clientKind,
  device_label: deviceLabel,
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

/** SDD §22.15: Apple identity token; the names only on the first authorization (Apple sends it to the app once). */
export const appleSignInBody = googleSignInBody.extend({
  name: z.string().trim().max(100).optional(),
  /** The two parts, for UniAuth's name fields. */
  given_name: z.string().trim().max(100).optional(),
  family_name: z.string().trim().max(100).optional(),
});

/** POST /auth/uniauth/exchange: what the browser brought back from CycleUni's `/account/authorize` (PKCE). */
export const uniauthExchangeBody = z.strictObject({
  code: z.string().min(1).max(512),
  code_verifier: z.string().min(43).max(128),
  redirect_uri: z.url().max(2048),
  client: clientKind,
  device_label: deviceLabel,
});

/** A passkey's answer to a challenge (WebAuthn's AuthenticationResponseJSON): the verifier reads it; here only its outline and size. */
const passkeyAssertion = z.looseObject({
  id: z.string().min(1).max(1024),
  response: z.looseObject({
    clientDataJSON: z.string().min(1).max(8192),
    authenticatorData: z.string().min(1).max(8192),
    signature: z.string().min(1).max(8192),
  }),
});

/**
 * POST /auth/passkey (the apps): the answer to the challenge of POST /auth/passkey/options, as WebAuthn's
 * AuthenticationResponseJSON. UniAuth checks it; here only its outline and size.
 */
export const passkeySignInBody = z.strictObject({
  challenge_id: z.string().min(1).max(128),
  response: passkeyAssertion,
  client: z.literal('native', 'auth.validation.invalidClient'),
  device_label: deviceLabel,
});

export const refreshBody = z.object({ refresh_token: z.string().min(1).max(4096).optional() });

export const logoutBody = z.object({ refresh_token: z.string().min(1).max(4096).optional() });

const idToken = z.string().min(20, 'auth.validation.invalidToken').max(8192, 'auth.validation.invalidToken');

const accountProof = [
  z.object({ provider: z.literal('google'), credential: idToken, nonce: rawNonce.optional() }),
  z.object({ provider: z.literal('apple'), credential: idToken, nonce: rawNonce.optional() }),
  z.object({ provider: z.literal('sso'), password: z.string().min(1).max(256) }),
] as const;

/**
 * POST /auth/reauth: one of the account's own sign-in methods again (school SSO = its password), or a fresh sign-in
 * on CycleUni's page (`account_center`: its one-time code, PKCE; the apps get theirs from GET /auth/sso/account/start?reauth=1).
 */
export const reauthBody = z.discriminatedUnion('provider', [
  ...accountProof,
  z.object({ provider: z.literal('passkey'), challenge_id: z.string().min(1).max(128), response: passkeyAssertion }),
  z.object({
    provider: z.literal('account_center'),
    code: z.string().min(1).max(512),
    code_verifier: z.string().min(43).max(128),
    redirect_uri: z.url().max(2048),
  }),
]);

/**
 * POST /auth/rebind: replace the account's Google / Apple identity after a sign-in conflict, proving the account with
 * one of its current sign-in methods (the shapes of /auth/reauth, without `account_center`).
 */
export const rebindBody = z.object({
  rebind_token: z.string().min(20).max(4096),
  proof: z.discriminatedUnion('provider', [...accountProof]),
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
        /** T-EXAM-14 (Q9): the push when one's own make-up period starts. */
        exam_makeup: z.boolean().optional(),
        /** SDD §22.33: the push telling the result of the user's own teacher application. */
        teacher_application: z.boolean().optional(),
        /** SDD §22.52: the daily study reminder (off until turned on). */
        study_reminder: z.boolean().optional(),
        /** SDD §22.58: the push telling that a correction changed one's own exam score. */
        score_change: z.boolean().optional(),
      })
      .optional(),
    /** SDD §22.13: null clears it. Taken → users.errUsernameTaken, reserved → users.errUsernameReserved. */
    username: username.nullable().optional(),
    timetable_visibility: z.enum(['private', 'friends', 'public'], 'users.validation.timetableVisibility').optional(),
    friend_requests_open: z.boolean().optional(),
    /** Remember that a tip or notice was closed (kept on the account; see users.dismissed_hints_json). */
    dismiss_hint: z
      .string()
      .regex(/^[a-z0-9_:.-]{1,64}$/)
      .optional(),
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
      b.notify_prefs !== undefined ||
      b.dismiss_hint !== undefined,
    { error: 'common.validation.nothingToUpdate' },
  );

/**
 * POST /me/teacher-application (SDD §22.33). `school_id` must be present: a school's id sends the application to that
 * school's admins; null (the school is not listed) to the platform admins. Nothing else is collected (the reviewer sees
 * the account's own name and email): an older app's `unit_title` / `note` are accepted and ignored (not strict).
 */
export const teacherApplicationBody = z.object({
  school_id: schoolIdOrNull,
  /** The invitation link's token (SDD §22.114); `school_id` is then the invitation's school. */
  invite: z.string().max(100).optional(),
});

/** POST /me/teacher-invite/open (SDD §22.114): the token is in the body, never in the address. */
export const teacherInviteBody = z.strictObject({ token: z.string().max(100) });
