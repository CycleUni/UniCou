/**
 * Typed seam to UniAuth (the CycleUni account; design in the UniAuth repo, docs/02-rpc-api.md).
 * Every method returns a Result: `ok` with data, or an error code plus optional extras. Inputs are `unknown` on
 * the wire (UniAuth validates them), so these types describe what UniCou sends, not what UniAuth trusts.
 */
export type UniAuthResult<T> = { ok: true; data: T } | { ok: false; code: string; extra?: Record<string, unknown> };

export interface UniAuthUser {
  id: string;
  email: string;
  emailVerified: boolean;
  username: string | null;
  displayName: string;
  givenName: string | null;
  familyName: string | null;
  avatarUrl: string | null;
  locale: 'zh-TW' | 'zh-HK' | 'en';
  tokenVersion: number;
  profileVersion: number;
  hasPassword: boolean;
  passkeyRequired: boolean;
}

// ── standing (UniAuth docs/11-standing-sync.md §4; copied, products cannot import UniAuth's types) ──

export type ConsentDocument = 'cycleuni' | 'unibooks' | 'unicou';
export interface UniAuthScope {
  global: boolean;
  regions: string[];
  schools: string[];
}

export interface UniAuthRestriction {
  kind: 'security_lock' | 'ban' | 'suspension';
  reasonCode: string;
  /** Always null for security_lock; never UniAuth's internal note. */
  publicNote: string | null;
  /** When all the sanctions in force are over (null: one of them has no end). Read against UniCou's own clock. */
  expiresAt: number | null;
  appealUrl: string | null;
}

/** A person as UniAuth sees them, already filtered for UniCou. Events and `getStanding` share this shape. */
export interface UniAuthStanding {
  userId: string;
  /** Apply only when greater than the version held (events) or not lower (RPC answers). */
  version: number;
  readAt: number;
  status: 'ok' | 'locked' | 'deleted' | 'not_found';
  /** Only goes up; applied with MAX, independent of `version`. */
  tokenVersion: number;
  restriction: UniAuthRestriction | null;
  /** UniCou's roles only (unicou_admin, unicou_school_admin). Empty when locked or deleted; `dormant`: roles held, no passkey yet. */
  staff: {
    roles: { role: string; scopeType: 'global' | 'region' | 'school'; scopeValue: string }[];
    permissions: Record<string, UniAuthScope>;
    dormant: boolean;
  };
  terms: {
    accepted: Partial<Record<ConsentDocument, string | null>>;
    current: Partial<Record<ConsentDocument, { version: string; publishedAt: number }>>;
  };
  /** School data: UniCou does not mirror it yet (docs/05-school-verification.md is a spec), so it is carried and ignored. */
  school?: unknown;
}

/** `getStanding` and every successful sign-in also carry the profile. */
export interface UniAuthStandingResult extends UniAuthStanding {
  user?: UniAuthUser;
}

export interface UniAuthSessionCheck {
  status: 'ok' | 'locked' | 'deleted' | 'not_found';
  tokenVersion: number;
  consentsOutdated: boolean;
  user?: UniAuthUser;
}

/** UniAuth's hosted sign-in page (authorization code + PKCE); `env.UNIAUTH_AUTHORIZE_URL` overrides it (local development). */
export const UNIAUTH_AUTHORIZE_URL = 'https://cycleuni.com/account/authorize';

export interface UniAuthExchange {
  user: UniAuthUser;
  /** What `exchangeCode` adds: the nonce sent to /authorize and how the person authenticated (`amr` includes 'passkey' for a passkey). */
  ctx?: { nonce?: string; amr?: string[]; authTime?: number; [key: string]: unknown };
  /** Documents the person still has to accept for this product (empty: all accepted at their current versions). */
  consentsRequired?: string[];
  /** The person's standing right after the sign-in: mirrored, so the first request needs no UniAuth call. */
  standing?: UniAuthStandingResult;
  [key: string]: unknown;
}

export interface UniAuthRpc {
  ping(): UniAuthResult<{ client: string; env: string }>;
  signInWithPassword(input: {
    email: string;
    password: string;
    turnstileToken?: string | undefined;
    clientIp?: string | undefined;
  }): Promise<UniAuthResult<UniAuthExchange>>;
  signInWithIdToken(input: {
    provider: 'google' | 'apple';
    credential: string;
    nonce?: string | undefined;
    name?: string | undefined;
    clientIp?: string | undefined;
  }): Promise<UniAuthResult<UniAuthExchange>>;
  rebind(input: Record<string, unknown>): Promise<UniAuthResult<UniAuthExchange>>;
  /**
   * The RPCs that can lead to a mail take an optional `locale` (zh-TW | zh-HK | en, max 16 chars): the language of that mail.
   * Without it UniAuth uses the account's stored locale, then 'en' (UniAuth docs/02-rpc-api.md, language section).
   * UniCou calls none of them today (no self-registration or password reset in the app); pass the user's locale when it does.
   */
  register(input: { locale?: string | undefined; [key: string]: unknown }): Promise<UniAuthResult<{ status: 'pending' }>>;
  requestPasswordReset(input: { locale?: string | undefined; [key: string]: unknown }): Promise<UniAuthResult<{ status: 'pending' }>>;
  exchangeCode(input: Record<string, unknown>): Promise<UniAuthResult<UniAuthExchange>>;
  checkSession(input: { userId: string; tokenVersion?: number }): Promise<UniAuthResult<UniAuthSessionCheck>>;
  /** The one re-check UniCou makes: when a session is refreshed and when the mirror is missing or older than 30 minutes. */
  getStanding(input: { userId: string }): Promise<UniAuthResult<UniAuthStandingResult>>;
  getProfiles(input: { userIds: string[] }): Promise<UniAuthResult<Record<string, unknown>>>;
  getTerms(): Promise<UniAuthResult<{ documents: { document: string; version: string }[] }>>;
  acceptConsents(input: {
    userId: string;
    documents: { document: string; version: string }[];
  }): Promise<UniAuthResult<{ missing: string[]; standing?: UniAuthStanding }>>;
  createInvite(input: {
    email: string;
    displayName?: string | undefined;
  }): Promise<UniAuthResult<{ userId: string; created: boolean; activated: boolean }>>;
  ackMerge(input: { requestId: string; ok: boolean; reason?: string | undefined }): Promise<UniAuthResult<{ status: string }>>;
  resolveUsername(input: { username: string }): Promise<UniAuthResult<{ userId: string } | null>>;
}
