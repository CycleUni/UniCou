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

export interface UniAuthSessionCheck {
  status: 'ok' | 'locked' | 'deleted' | 'not_found';
  tokenVersion: number;
  consentsOutdated: boolean;
  user?: UniAuthUser;
}

export interface UniAuthExchange {
  user: UniAuthUser;
  /** Documents the person still has to accept for this product (empty: all accepted at their current versions). */
  consentsRequired?: string[];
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
  getProfiles(input: { userIds: string[] }): Promise<UniAuthResult<Record<string, unknown>>>;
  getTerms(): Promise<UniAuthResult<{ documents: { document: string; version: string }[] }>>;
  acceptConsents(input: {
    userId: string;
    documents: { document: string; version: string }[];
  }): Promise<UniAuthResult<{ missing: string[] }>>;
  createInvite(input: {
    email: string;
    displayName?: string | undefined;
  }): Promise<UniAuthResult<{ userId: string; created: boolean; activated: boolean }>>;
  ackMerge(input: { requestId: string; ok: boolean; reason?: string | undefined }): Promise<UniAuthResult<{ status: string }>>;
  resolveUsername(input: { username: string }): Promise<UniAuthResult<{ userId: string } | null>>;
}
