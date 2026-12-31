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
  /** For anyone to see; null unless the person shows it to everyone. */
  avatarUrl: string | null;
  /** The picture itself and who may see it (the person always does). Absent from a UniAuth that has only `avatarUrl`. */
  picture?: string | null;
  avatarVisibility?: 'self' | 'friends' | 'everyone';
  /** UniAuth's own set; UniCou has no Hong Kong Chinese, so `localeHere` maps it before anything is stored. */
  locale: 'zh-TW' | 'zh-HK' | 'en';
  tokenVersion: number;
  profileVersion: number;
  hasPassword: boolean;
  passkeyRequired: boolean;
}

/** One school of the shared registry. `id` is `<REGION>-<CODE>`, e.g. TW-NTU. */
export interface UniAuthSchool {
  id: string;
  name: string;
  translations: Record<string, Record<string, string>>;
  emailDomain: string;
  emailDomains: string[];
  /** Where students' mailboxes are, when the school gives them their own; '' otherwise. */
  studentEmailDomain: string;
  isActive: boolean;
}

/** UniAuth's SetLocaleResult (scripts/check-contract.mjs there compares this copy). */
export interface UniAuthSetLocaleResult {
  locale: 'zh-TW' | 'zh-HK' | 'en';
  profileVersion: number;
}

export interface UniAuthSessionCheck {
  status: 'ok' | 'locked' | 'deleted' | 'not_found';
  tokenVersion: number;
  consentsOutdated: boolean;
  user?: UniAuthUser;
  /** Only with 'deleted', and absent when UniAuth is not certain: deleted by the person, or merged into another account. */
  deletion?: 'account' | 'merged';
}

export interface UniAuthExchange {
  user: UniAuthUser;
  /** Documents the person still has to accept for this product (empty: all accepted at their current versions). */
  consentsRequired?: string[];
  /**
   * Evidence of this sign-in. A passkey shows as "passkey" in `amr` (UniAuth sends no `passkeyAt` today; UniCou then
   * takes `authTime`). `schoolId` / `schoolClaims` only after a school sign-in (`exchangeCode` only). `affiliation` is the
   * school's own wording, ";"-joined if several; UniAuth never sends `studentNo` (it keeps student numbers to itself).
   */
  ctx?: {
    authTime: number;
    amr: string[];
    passkeyAt?: number;
    schoolId?: string;
    schoolClaims?: { studentNo?: string; affiliation?: string };
  };
  [key: string]: unknown;
}

/** UniCou's language for a UniAuth one: zh-HK is shown as UniCou's Traditional Chinese. */
export const localeHere = (l: UniAuthUser['locale']): 'zh-TW' | 'en' => (l === 'en' ? 'en' : 'zh-TW');

/** What UniAuth answers for one invitation. `activated`: the address already had a real account, which was left alone. */
export interface UniAuthInviteResult {
  userId: string;
  created: boolean;
  activated: boolean;
  /** Null for a real account; an older UniAuth leaves it out. */
  expiresAt?: number | null;
}

export interface UniAuthRpc {
  ping(): Promise<UniAuthResult<{ client: string; env: string }>>;
  signInWithIdToken(input: {
    provider: 'google' | 'apple';
    credential: string;
    nonce?: string | undefined;
    name?: string | undefined;
    givenName?: string | undefined;
    familyName?: string | undefined;
    clientIp?: string | undefined;
  }): Promise<UniAuthResult<UniAuthExchange>>;
  /** `origin` as the ceremony will report it; absent = cycleuni.com's own (what iOS reports for an app). */
  passkeyLoginOptions(input: {
    origin?: string | undefined;
  }): Promise<UniAuthResult<{ challengeId: string; options: Record<string, unknown> }>>;
  signInWithPasskey(input: {
    challengeId: string;
    response: unknown;
    origin?: string | undefined;
  }): Promise<UniAuthResult<UniAuthExchange>>;
  rebind(input: Record<string, unknown>): Promise<UniAuthResult<UniAuthExchange>>;
  /** Redeem the one-time code a browser brought back from `/account/authorize` (PKCE). */
  exchangeCode(input: { code: string; codeVerifier: string; redirectUri: string }): Promise<UniAuthResult<UniAuthExchange>>;
  /** At refresh rotation. UniCou compares `tokenVersion` with the one the session started with. */
  checkSession(input: { userId: string }): Promise<UniAuthResult<UniAuthSessionCheck>>;
  getAuthState(input: { userId: string }): Promise<
    UniAuthResult<{
      user: UniAuthUser;
      /** `schoolPassword`: a school account whose password `reauthProof` accepts from a person with no password there. */
      identities: { provider: string; email: string | null; createdAt: number; schoolPassword?: true }[];
    }>
  >;
  reauthProof(input: {
    userId: string;
    proof:
      | { type: 'password'; password: string }
      | { type: 'google' | 'apple'; credential: string; nonce?: string | undefined }
      /** Options from `passkeyLoginOptions`; `origin`: where the ceremony ran. */
      | { type: 'passkey'; challengeId: string; response: unknown; origin: string };
  }): Promise<UniAuthResult<{ user: UniAuthUser }>>;
  /** The account's language; the name and the rest of the profile are changed in the account center only. */
  setLocale(input: { userId: string; locale: 'zh-TW' | 'zh-HK' | 'en' }): Promise<UniAuthResult<UniAuthSetLocaleResult>>;
  /** The first username, typed in the product: stored only while the account has none (409 `common.errConflict` otherwise). */
  setInitialUsername(input: { userId: string; username: string }): Promise<UniAuthResult<{ username: string; profileVersion: number }>>;
  getTerms(): Promise<UniAuthResult<{ documents: { document: string; version: string }[] }>>;
  acceptConsents(input: {
    userId: string;
    documents: { document: string; version: string }[];
  }): Promise<UniAuthResult<{ missing: string[] }>>;
  /** `expiresAt` (ms): when the pending account lapses (default 14 days, capped at 180); never shortens an invite. */
  createInvite(input: {
    email: string;
    displayName?: string | undefined;
    expiresAt?: number | undefined;
  }): Promise<UniAuthResult<UniAuthInviteResult>>;
  /**
   * `createInvite` for up to 200 people at once; `data` holds what it answers for each, in input order. All or nothing in the
   * answer: one refused is the whole call refused. A UniAuth deployed before it has no such method (services/accounts/uniauth.ts
   * inviteIdsFor then asks one by one).
   */
  createInvites(input: {
    invites: { email: string; displayName?: string | undefined }[];
    expiresAt?: number | undefined;
    locale?: 'zh-TW' | 'zh-HK' | 'en' | undefined;
  }): Promise<UniAuthResult<UniAuthInviteResult[]>>;
  /**
   * Extend up to 500 pending invites of this product. Ids in neither list are unknown to UniAuth. An `expiresAt` that is
   * not in the future extends nothing: the invitation cleanup calls it that way to learn who has activated.
   */
  extendInvites(input: {
    userIds: string[];
    expiresAt: number;
  }): Promise<UniAuthResult<{ invites: { userId: string; expiresAt: number }[]; activated: string[] }>>;
  ackMerge(input: { requestId: string; ok: boolean; reason?: string | undefined }): Promise<UniAuthResult<{ status: string }>>;
  /** With `since` (a version from an earlier answer) only what changed, inactive schools included. */
  listSchools(input: { since?: number | undefined }): Promise<UniAuthResult<{ version: number; schools: UniAuthSchool[] }>>;
  getSchool(input: { id: string }): Promise<UniAuthResult<UniAuthSchool | null>>;
  /** By mailbox domain, parent domains included. */
  matchSchoolByEmail(input: { email: string }): Promise<UniAuthResult<UniAuthSchool | null>>;
  /** Schools whose school sign-in is on. */
  listSsoSchools(): Promise<UniAuthResult<{ id: string; buttonLabel: string | null }[]>>;
  /** Passkeys live at UniAuth (RP ID cycleuni.com). The product checks its own session is recent before it calls these. */
  listPasskeys(input: { userId: string }): Promise<UniAuthResult<{ passkeys: UniAuthPasskey[] }>>;
  /** `origin` is the browser's own origin (`location.origin`); UniAuth checks it against the product's allowed origins. */
  passkeyRegistrationOptions(input: {
    userId: string;
    origin: string;
  }): Promise<UniAuthResult<{ challengeId: string; options: Record<string, unknown> }>>;
  verifyPasskeyRegistration(input: {
    userId: string;
    challengeId: string;
    response: unknown;
    origin: string;
    name?: string | undefined;
    locale?: string | undefined;
  }): Promise<UniAuthResult<{ id: string; name: string }>>;
  renamePasskey(input: { userId: string; id: string; name: string }): Promise<UniAuthResult<{ id: string; name: string }>>;
  deletePasskey(input: { userId: string; id: string }): Promise<UniAuthResult<{ status: 'deleted' }>>;
  /** This product's staff roles and permission scopes of [userId], read live. */
  getStaffScopes(input: { userId: string }): Promise<UniAuthResult<UniAuthStaffScopes>>;
}

/** What UniAuth answers about one person's staff roles in this product (its docs/02-rpc-api.md, getStaffScopes). */
export interface UniAuthStaffScopes {
  /** Roles held, but the account only signs in with a password: roles and permissions then come back empty. */
  dormant: boolean;
  roles: { role: string; scopeType: 'global' | 'region' | 'school'; scopeValue: string }[];
  permissions: Record<string, { global: boolean; regions: string[]; schools: string[] } | undefined>;
}

/** One passkey as UniAuth lists it (oldest first). */
export interface UniAuthPasskey {
  id: string;
  name: string;
  deviceType: string;
  backedUp: boolean;
  createdAt: number;
  lastUsedAt: number | null;
}
