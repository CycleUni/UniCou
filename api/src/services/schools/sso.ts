/**
 * A school's sign-in provider (SDD §22.20): the school's account system (school administration system / single-entry portal) as an OAuth 2.0 or
 * OpenID Connect provider. Platform admins set it up (the provider may vouch for e-mail addresses, so it is not a
 * school admin's to point elsewhere); school admins can read their own school's settings. The client secret is
 * sealed at rest and never returned.
 */
import { eq, sql } from 'drizzle-orm';
import { createDb, schools, schoolSso, runBatch } from '../../db';
import type { Env } from '../../env';
import { openSealed, requireSecret, sealSecret } from '../../lib/crypto';
import { AppError } from '../../lib/errors';
import { fetchWithTimeout } from '../../lib/http';
import { now } from '../../lib/time';
import { writeTogether } from '../../lib/writeTogether';
import { auditInsert, type RequestMeta } from '../admin/audit';

export const SSO_SECRET_INFO = 'unicou/v1/school-sso-secret';
const DISCOVERY_TIMEOUT_MS = 5000;

/** Which claims of the provider's ID token / userinfo carry what (defaults: the OpenID standard claims). */
export interface SsoClaims {
  subject: string;
  email: string;
  name: string;
  /** Student number; absent = not provided. */
  student_no?: string | undefined;
  /** A claim whose value says whether the person is staff (e.g. "eduPersonAffiliation"); absent = everyone is a student. */
  role?: string | undefined;
  /** Values of [role] that mean teacher (e.g. ["faculty", "staff"]). */
  teacher_values?: string[] | undefined;
}

export const DEFAULT_CLAIMS: SsoClaims = { subject: 'sub', email: 'email', name: 'name' };

export interface SchoolSsoConfig {
  schoolId: string;
  enabled: boolean;
  buttonLabel: string | null;
  issuer: string | null;
  authorizationEndpoint: string;
  tokenEndpoint: string;
  userinfoEndpoint: string | null;
  jwksUri: string | null;
  clientId: string;
  hasClientSecret: boolean;
  scopes: string;
  claims: SsoClaims;
  emailDomains: string[];
}

export interface SchoolSsoInput {
  enabled: boolean;
  button_label?: string | null | undefined;
  issuer?: string | null | undefined;
  authorization_endpoint: string;
  token_endpoint: string;
  userinfo_endpoint?: string | null | undefined;
  jwks_uri?: string | null | undefined;
  client_id: string;
  /** Omitted = keep the stored one; null = remove it (a public client using PKCE only). */
  client_secret?: string | null | undefined;
  scopes?: string | undefined;
  claims?: Partial<SsoClaims> | undefined;
  email_domains?: string[] | undefined;
}

function parseJson<T>(raw: string, fallback: T): T {
  try {
    return JSON.parse(raw) as T;
  } catch {
    return fallback;
  }
}

type Row = typeof schoolSso.$inferSelect;

function toConfig(r: Row): SchoolSsoConfig {
  return {
    schoolId: r.schoolId,
    enabled: r.enabled,
    buttonLabel: r.buttonLabel,
    issuer: r.issuer,
    authorizationEndpoint: r.authorizationEndpoint,
    tokenEndpoint: r.tokenEndpoint,
    userinfoEndpoint: r.userinfoEndpoint,
    jwksUri: r.jwksUri,
    clientId: r.clientId,
    hasClientSecret: r.clientSecretSealed !== null,
    scopes: r.scopes,
    claims: { ...DEFAULT_CLAIMS, ...parseJson<Partial<SsoClaims>>(r.claimsJson, {}) },
    emailDomains: parseJson<string[]>(r.emailDomainsJson, []),
  };
}

export function ssoJson(c: SchoolSsoConfig) {
  return {
    school_id: c.schoolId,
    enabled: c.enabled,
    button_label: c.buttonLabel,
    issuer: c.issuer,
    authorization_endpoint: c.authorizationEndpoint,
    token_endpoint: c.tokenEndpoint,
    userinfo_endpoint: c.userinfoEndpoint,
    jwks_uri: c.jwksUri,
    client_id: c.clientId,
    has_client_secret: c.hasClientSecret,
    scopes: c.scopes,
    claims: c.claims,
    email_domains: c.emailDomains,
  };
}

async function readRow(env: Env, schoolId: string): Promise<Row | null> {
  const [row] = await createDb(env.UNICOU_DB).select().from(schoolSso).where(eq(schoolSso.schoolId, schoolId)).limit(1);
  return row ?? null;
}

export async function getSchoolSso(env: Env, schoolId: string): Promise<SchoolSsoConfig | null> {
  const row = await readRow(env, schoolId);
  return row === null ? null : toConfig(row);
}

/** The settings plus the opened client secret, for the sign-in flow only. */
export async function loadEnabledSso(env: Env, schoolId: string): Promise<{ config: SchoolSsoConfig; clientSecret: string | null }> {
  const row = await readRow(env, schoolId);
  if (row === null || !row.enabled) throw new AppError('auth.errSchoolSsoUnavailable');
  let clientSecret: string | null = null;
  if (row.clientSecretSealed !== null) {
    clientSecret = (await openSealed(env, SSO_SECRET_INFO, row.clientSecretSealed))?.plaintext ?? null;
    if (clientSecret === null) {
      // Sealed under an earlier SECRET_KEY that SECRET_KEY_PREVIOUS no longer holds: the admin must enter it again.
      console.error(JSON.stringify({ level: 'error', msg: 'school SSO client secret cannot be opened', school_id: schoolId }));
      throw new AppError('auth.errSchoolSsoUnavailable');
    }
  }
  return { config: toConfig(row), clientSecret };
}

/** Schools whose sign-in is on: the buttons of the sign-in page (public). */
export async function listSsoSchools(env: Env): Promise<{ id: string; name: string; button_label: string | null }[]> {
  return createDb(env.UNICOU_DB)
    .select({ id: schools.id, name: schools.name, button_label: schoolSso.buttonLabel })
    .from(schoolSso)
    .innerJoin(schools, eq(schools.id, schoolSso.schoolId))
    .where(eq(schoolSso.enabled, true))
    .orderBy(sql`lower(${schools.name})`);
}

/**
 * A stored secret goes only to the server it was entered for: pointing the setting at another origin needs the secret again (or an
 * explicit null), so nobody who can edit the setting can have it sent to a host of their own (SDD §22.76).
 */
export function assertSecretKeepsHost(
  field: string,
  sealed: string | null,
  input: string | null | undefined,
  before: string,
  after: string,
): void {
  if (sealed !== null && input === undefined && new URL(before).origin !== new URL(after).origin)
    throw new AppError('common.errValidation', { extra: { fields: { [field]: 'schools.validation.secretAgain' } } });
}

export async function putSchoolSso(
  env: Env,
  actorId: string,
  schoolId: string,
  input: SchoolSsoInput,
  meta: RequestMeta,
): Promise<SchoolSsoConfig> {
  const db = createDb(env.UNICOU_DB);
  const [[school], [existing]] = await runBatch(db, [
    db.select({ id: schools.id }).from(schools).where(eq(schools.id, schoolId)).limit(1),
    db.select().from(schoolSso).where(eq(schoolSso.schoolId, schoolId)).limit(1),
  ]);
  if (school === undefined) throw new AppError('common.errNotFound');
  if (existing)
    assertSecretKeepsHost('client_secret', existing.clientSecretSealed, input.client_secret, existing.tokenEndpoint, input.token_endpoint);
  let sealed = existing?.clientSecretSealed ?? null;
  if (input.client_secret === null) sealed = null;
  else if (input.client_secret !== undefined)
    sealed = await sealSecret(requireSecret(env.SECRET_KEY), SSO_SECRET_INFO, input.client_secret);

  const t = now();
  const values = {
    enabled: input.enabled,
    buttonLabel: input.button_label ?? null,
    issuer: input.issuer ?? null,
    authorizationEndpoint: input.authorization_endpoint,
    tokenEndpoint: input.token_endpoint,
    userinfoEndpoint: input.userinfo_endpoint ?? null,
    jwksUri: input.jwks_uri ?? null,
    clientId: input.client_id,
    clientSecretSealed: sealed,
    scopes: input.scopes ?? 'openid email profile',
    claimsJson: JSON.stringify({ ...DEFAULT_CLAIMS, ...input.claims }),
    emailDomainsJson: JSON.stringify([...new Set((input.email_domains ?? []).map((d) => d.toLowerCase()))]),
    updatedAt: t,
    updatedBy: actorId,
  };
  await writeTogether(db, [
    db
      .insert(schoolSso)
      .values({ schoolId, ...values })
      .onConflictDoUpdate({ target: schoolSso.schoolId, set: values }),
    auditInsert(db, {
      actorId,
      action: 'school.sso_update',
      targetType: 'school',
      targetId: schoolId,
      details: { enabled: input.enabled, secret_changed: input.client_secret !== undefined },
      ...meta,
    }),
  ]);
  const saved = await getSchoolSso(env, schoolId);
  if (saved === null) throw new AppError('common.errNotFound');
  return saved;
}

export async function deleteSchoolSso(env: Env, actorId: string, schoolId: string, meta: RequestMeta): Promise<void> {
  const db = createDb(env.UNICOU_DB);
  await writeTogether(db, [
    db.delete(schoolSso).where(eq(schoolSso.schoolId, schoolId)),
    auditInsert(db, { actorId, action: 'school.sso_delete', targetType: 'school', targetId: schoolId, ...meta }),
  ]);
}

/**
 * Read a provider's OpenID discovery document (`.well-known/openid-configuration`) so the admin console can fill in
 * the endpoints. Only https; nothing is saved.
 */
export async function discoverSso(url: string) {
  let doc: Record<string, unknown>;
  try {
    const res = await fetchWithTimeout(url, { headers: { Accept: 'application/json' } }, DISCOVERY_TIMEOUT_MS);
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    doc = await res.json<Record<string, unknown>>();
  } catch (e) {
    throw new AppError('admin.errSsoDiscoveryFailed', { cause: e });
  }
  const str = (k: string) => (typeof doc[k] === 'string' && doc[k].startsWith('https://') ? doc[k] : null);
  const out = {
    issuer: typeof doc.issuer === 'string' ? doc.issuer : null,
    authorization_endpoint: str('authorization_endpoint'),
    token_endpoint: str('token_endpoint'),
    userinfo_endpoint: str('userinfo_endpoint'),
    jwks_uri: str('jwks_uri'),
  };
  if (out.authorization_endpoint === null || out.token_endpoint === null) throw new AppError('admin.errSsoDiscoveryFailed');
  return out;
}
