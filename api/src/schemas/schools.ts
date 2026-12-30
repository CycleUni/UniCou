import * as z from 'zod';
import { deviceLabel, uuid } from './common';
import { REGION_IDS } from '../services/courses/terms';

/** School name: unique case-insensitively (ux_schools_name). */
export const schoolName = z.string().trim().min(1, 'schools.validation.nameRequired').max(60, 'schools.validation.nameTooLong');

export const createSchoolBody = z.object({ name: schoolName });
/** PATCH /admin/schools/{id}: rename, and/or the school's term calendar (SDD §22.62; null = the platform default). */
export const updateSchoolBody = z
  .object({
    name: schoolName.optional(),
    term_region: z.enum(REGION_IDS, { error: 'courses.validation.regionInvalid' }).nullable().optional(),
  })
  .refine((b) => b.name !== undefined || b.term_region !== undefined, { error: 'common.validation.nothingToUpdate' });

/** `null` clears the user's school. */
export const schoolIdOrNull = uuid.nullable();

// ── shared school registry (SDD §22.42; AUTH_BACKEND=uniauth) ──
/** PUT /admin/schools/{id}/uniauth: which registry school this is; null = none. */
export const linkSchoolBody = z.strictObject({
  uniauth_id: z
    .string({ error: 'common.validation.invalid_value' })
    .trim()
    .regex(/^[A-Z]{2,3}-[A-Z0-9_-]{1,32}$/, 'schools.validation.registryIdInvalid')
    .nullable(),
});

/** PUT /admin/schools/{id}/teacher-rules. */
export const teacherRulesBody = z.strictObject({
  auto_approve_staff_domain: z.boolean({ error: 'common.validation.invalid_value' }),
  /** null = the built-in list; [] = a school sign-in never makes a teacher. */
  staff_affiliations: z
    .array(
      z
        .string()
        .trim()
        .min(1, 'common.validation.invalid_value')
        .max(60, 'common.validation.invalid_value')
        .regex(/^[^;,|]+$/, 'common.validation.invalid_value'),
    )
    .max(20, 'common.validation.invalid_value')
    .nullable(),
});

// ── school sign-in (SDD §22.20) ─────────────────────────
const httpsUrl = z.url({ protocol: /^https$/, error: 'schools.validation.httpsRequired' }).max(500);
const claimName = z
  .string()
  .trim()
  .regex(/^[A-Za-z0-9_:.-]{1,80}$/, 'common.validation.invalid_value');
const domain = z
  .string()
  .trim()
  .toLowerCase()
  .regex(/^(?=.{1,253}$)([a-z0-9-]{1,63}\.)+[a-z]{2,63}$/, 'schools.validation.domainInvalid');

/** PUT /admin/schools/{id}/sso (platform admins). */
export const putSchoolSsoBody = z.object({
  enabled: z.boolean(),
  button_label: z.string().trim().min(1).max(40).nullable().optional(),
  issuer: z.string().trim().min(1).max(500).nullable().optional(),
  authorization_endpoint: httpsUrl,
  token_endpoint: httpsUrl,
  userinfo_endpoint: httpsUrl.nullable().optional(),
  jwks_uri: httpsUrl.nullable().optional(),
  client_id: z.string().trim().min(1).max(255),
  client_secret: z.string().min(1).max(1000).nullable().optional(),
  scopes: z
    .string()
    .trim()
    .regex(/^[\x21\x23-\x5b\x5d-\x7e]+( [\x21\x23-\x5b\x5d-\x7e]+)*$/, 'common.validation.invalid_value')
    .max(300)
    .optional(),
  claims: z
    .object({
      subject: claimName.optional(),
      email: claimName.optional(),
      name: claimName.optional(),
      student_no: claimName.optional(),
      role: claimName.optional(),
      teacher_values: z.array(z.string().trim().min(1).max(60)).max(20).optional(),
    })
    .optional(),
  email_domains: z.array(domain).max(20).optional(),
});

/** POST /admin/sso/discover: read a provider's OpenID discovery document. */
export const discoverSsoBody = z.object({ url: httpsUrl });

/** GET /auth/sso/{schoolId}/start. */
export const ssoStartQuery = z.object({
  client: z.enum(['web', 'native']).default('web'),
  return_to: z.string().max(500).optional(),
  code_challenge: z.string().max(100).optional(),
  /** Native on Windows: the port of 127.0.0.1 the app listens on. */
  port: z.coerce.number().int().min(1024).max(65535).optional(),
});

/** GET /auth/sso/account/start: the apps' sign-in on CycleUni's page. */
export const ssoAccountStartQuery = ssoStartQuery.pick({ code_challenge: true, port: true }).extend({
  method: z.enum(['apple', 'google', 'passkey']).optional(),
  /** To confirm an identity: the code that comes back is for POST /auth/reauth. */
  reauth: z.literal('1').optional(),
});

/** GET /auth/sso/callback: whatever the school's provider sends back. */
export const ssoCallbackQuery = z.object({
  state: z.string().max(200).optional(),
  code: z.string().max(4096).optional(),
  error: z.string().max(200).optional(),
});

/** POST /auth/sso/exchange (native). */
export const ssoExchangeBody = z.object({
  code: z.string().min(20).max(200),
  code_verifier: z.string().regex(/^[A-Za-z0-9._~-]{43,128}$/, 'common.validation.invalid_value'),
  device_label: deviceLabel,
});

// ── roster sync (SDD §22.20) ────────────────────────────
export const term = z
  .string()
  .trim()
  .regex(/^[\w-]{1,20}$/, 'schools.validation.termInvalid');

export const syncRow = z.object({
  course_code: z.string().trim().min(1).max(60),
  course_title: z.string().trim().min(1).max(100),
  role: z.enum(['teacher', 'ta', 'student']),
  email: z.email('roster.validation.invalidEmail').max(254),
  name: z.string().trim().max(50).optional(),
  student_no: z.string().trim().max(20).optional(),
});

/** POST /admin/schools/{id}/roster-sync: one batch of whole courses (the console splits the file). */
export const rosterSyncBody = z.object({
  term,
  rows: z.array(syncRow).min(1, 'schools.validation.rosterEmpty').max(2000),
  dry_run: z.boolean().default(false),
});

/** PUT /admin/schools/{id}/roster-source: the school's enrollment API. */
export const putRosterSourceBody = z.object({
  enabled: z.boolean(),
  url: z.url({ protocol: /^https$/, error: 'schools.validation.httpsRequired' }).max(500),
  /** Omitted = keep; null = none. */
  token: z.string().min(1).max(2000).nullable().optional(),
  term,
});

/** What the school's API answers: GET {url}?term=…&cursor=… with `Authorization: Bearer <token>`. */
export const rosterSourcePage = z.object({
  rows: z.array(syncRow).max(20000),
  next_cursor: z.string().max(500).nullable().optional(),
});
