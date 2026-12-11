/**
 * The standing mirror (UniAuth docs/11-standing-sync.md): what UniAuth knows about a person, kept on the `users` row (migration
 * 0003) so a request asks UniAuth nothing.
 *
 *   - Sources: sign-in results, `getStanding` at refresh, write-through answers (`acceptConsents`) and queue events all
 *     carry a full snapshot and go through ONE function, `applyStanding`, behind a version gate: a snapshot applies only
 *     when its version is higher (events) / not lower (RPC answers) than the one held. Duplicates and old events are no-ops;
 *     `tokenVersion` only goes up and is applied with MAX, outside the gate.
 *   - Request path (`standingGate`): reads the mirror that `loadAuthUser` already fetched. The only RPC is one `getStanding` when
 *     the mirror was never synced or is older than STANDING_MAX_AGE (single-flight per isolate, a failure is remembered briefly).
 *   - Outage rule: a restriction already known is never cleared by a failed call or by age (only by its own `expiresAt` on the
 *     local clock, or a newer snapshot); staff powers vanish when no call has succeeded for STANDING_GRACE; ordinary use goes on.
 *   - UA_STANDING: only under AUTH_BACKEND=uniauth. `mirror` = the mirror decides (platform restriction, staff powers, terms);
 *     anything else (`legacy`, the default) = UniCou decides exactly as before, the mirror is still kept current, and a sample
 *     of requests logs `[standing] mismatch` where the mirror would have decided differently.
 */
import type { Env } from '../../env';
import { AppError } from '../../lib/errors';
import type { UniAuthRestriction, UniAuthScope, UniAuthStanding, UniAuthStandingResult, UniAuthUser } from '../../lib/uniauth';
import { now } from '../../lib/time';
import { revokeAllForUser, revokeFamily } from './sessions';
import { createDb } from '../../db';
import type { AdminScope, AuthUser, GlobalRole } from './users';

/** Longest a mirror is trusted without a successful check, on the request path (docs/11 S6). */
export const STANDING_MAX_AGE = 30 * 60 * 1000;
/** Without any successful check for this long, staff powers go to zero (docs/11 S7; UniAuth 02-rpc-api §3.2 CHECK_GRACE). */
export const STANDING_GRACE = 6 * 3600 * 1000;
/** After a failed getStanding the request path does not ask again for this long (per user, per isolate). */
export const STANDING_FAILURE_MEMO = 60 * 1000;
/** Share of requests the legacy mode compares with the mirror (docs/11 §11 step 2). */
export const SHADOW_RATE = 0.01;

export type StandingMode = 'off' | 'legacy' | 'mirror';

export function standingMode(env: Pick<Env, 'AUTH_BACKEND' | 'UA_STANDING'>): StandingMode {
  if (env.AUTH_BACKEND !== 'uniauth') return 'off';
  return env.UA_STANDING === 'mirror' ? 'mirror' : 'legacy';
}

// ── the mirror as a value ──

export interface StaffMirror {
  roles: { role: string; scopeType: 'global' | 'region' | 'school'; scopeValue: string }[];
  permissions: Record<string, UniAuthScope>;
  dormant: boolean;
}
export type TermsCurrent = Partial<Record<string, { version: string; publishedAt: number }>>;

export interface Mirror {
  version: number | null;
  checkedAt: number | null;
  status: 'ok' | 'locked' | 'deleted' | null;
  restrictedUntil: number | null;
  restriction: UniAuthRestriction | null;
  staff: StaffMirror | null;
  /** Versions the person holds of the documents UniCou needs; null = never synced. */
  terms: Partial<Record<string, string | null>> | null;
  /** The platform's current versions (ua_state 'terms'); null = unknown (before the first sync). */
  termsCurrent: TermsCurrent | null;
  tokenVersion: number | null;
}

/** The ua_* columns as a row carries them (loadAuthUser, userRowCols); `terms_current` is the ua_state scalar subquery. */
export interface MirrorColumns {
  ua_version: number | null;
  ua_checked_at: number | null;
  ua_status: 'ok' | 'locked' | 'deleted' | null;
  ua_restricted_until: number | null;
  ua_restriction: string | null;
  ua_staff: string | null;
  ua_terms: string | null;
  ua_token_version: number | null;
  terms_current?: string | null;
}

/** The stored JSON text as an object (the caller names its shape: only this file writes these columns), or null. */
function parseJson(raw: string | null | undefined): object | null {
  if (raw === null || raw === undefined) return null;
  try {
    const v: unknown = JSON.parse(raw);
    return v !== null && typeof v === 'object' ? v : null;
  } catch {
    return null;
  }
}

export function rowToMirror(r: MirrorColumns): Mirror {
  return {
    version: r.ua_version,
    checkedAt: r.ua_checked_at,
    status: r.ua_status,
    restrictedUntil: r.ua_restricted_until,
    restriction: parseJson(r.ua_restriction) as UniAuthRestriction | null,
    staff: parseJson(r.ua_staff) as StaffMirror | null,
    terms: parseJson(r.ua_terms),
    termsCurrent: parseJson(r.terms_current),
    tokenVersion: r.ua_token_version,
  };
}

// ── the decision (pure; `t` is the local clock) ──

export interface Decision {
  deleted: boolean;
  /** A platform restriction in force at `t` by the local clock; null = none. */
  restriction: UniAuthRestriction | null;
  /** UniAuth's staff roles count: held, not dormant, and checked within STANDING_GRACE. */
  staffActive: boolean;
  /** The platform's current terms are known and the person does not hold them. */
  termsOutdated: boolean;
}

const FALLBACK_RESTRICTION: UniAuthRestriction = {
  kind: 'security_lock',
  reasonCode: 'security',
  publicNote: null,
  expiresAt: null,
  appealUrl: null,
};

export function decide(m: Mirror, t: number): Decision {
  const deleted = m.status === 'deleted';
  // A known lock holds however old the mirror is and whatever a failed call said; it ends only at its own time or by a newer snapshot.
  const locked = m.status === 'locked' && (m.restrictedUntil === null || m.restrictedUntil > t);
  const restriction = locked ? (m.restriction ?? FALLBACK_RESTRICTION) : null;
  const staff = m.staff;
  const staffActive =
    !deleted &&
    !locked &&
    staff !== null &&
    !staff.dormant &&
    staff.roles.length > 0 &&
    m.checkedAt !== null &&
    t - m.checkedAt <= STANDING_GRACE;
  let termsOutdated = false;
  if (m.termsCurrent !== null) {
    for (const [doc, cur] of Object.entries(m.termsCurrent)) {
      if (cur !== undefined && m.terms?.[doc] !== cur.version) termsOutdated = true;
    }
  }
  return { deleted, restriction, staffActive, termsOutdated };
}

export interface LocalAuthority {
  role: GlobalRole;
  adminScope: AdminScope;
  schoolId: string | null;
}

/**
 * What the person may do in UniCou under AUTH_BACKEND=uniauth + UA_STANDING=mirror (docs/11 §9). Admin power comes from UniAuth
 * only: `unicou.admin` (global) = platform admin; else `unicou.school_admin` with a school = school admin of that school (the
 * local school when it is one of them, else the first by id). The local role keeps meaning teacher / ta / student; a local
 * 'admin' without active UniAuth power is an ordinary student here.
 */
export function authorityFromStanding(local: LocalAuthority, staff: StaffMirror | null, staffActive: boolean): LocalAuthority {
  if (staffActive && staff !== null) {
    if (staff.permissions['unicou.admin']?.global === true) return { role: 'admin', adminScope: 'platform', schoolId: local.schoolId };
    const schools = [...(staff.permissions['unicou.school_admin']?.schools ?? [])].sort();
    if (schools.length > 0) {
      const school = local.schoolId !== null && schools.includes(local.schoolId) ? local.schoolId : (schools[0] ?? null);
      return { role: 'admin', adminScope: 'school', schoolId: school };
    }
  }
  return { ...local, role: local.role === 'admin' ? 'student' : local.role };
}

/** Whether the stored ua_staff holds any UniCou staff role (dormant or not): such a person is an admin to the school admins' rules. */
export function holdsStaffRole(uaStaff: string | null): boolean {
  const roles: unknown = (parseJson(uaStaff) as Partial<StaffMirror> | null)?.roles;
  return Array.isArray(roles) && roles.length > 0;
}

export function restrictionExtra(r: UniAuthRestriction): Record<string, unknown> {
  return { kind: r.kind, reason_code: r.reasonCode, public_note: r.publicNote, expires_at: r.expiresAt, appeal_url: r.appealUrl };
}

export const restrictedError = (r: UniAuthRestriction) => new AppError('auth.errAccountRestricted', { extra: restrictionExtra(r) });

// ── applying a snapshot (the only writer of ua_*) ──

/** Merges the platform's current terms into ua_state, newest publishedAt per document; writes only when something changed. */
export async function mergeTermsCurrent(env: Env, incoming: TermsCurrent | undefined): Promise<void> {
  if (incoming === undefined || Object.keys(incoming).length === 0) return;
  const held = await env.UNICOU_DB.prepare("SELECT value FROM ua_state WHERE key = 'terms'").first<{ value: string }>();
  const merged: TermsCurrent = (parseJson(held?.value) as TermsCurrent | null) ?? {};
  let changed = held === null;
  for (const [doc, cur] of Object.entries(incoming)) {
    if (cur === undefined) continue;
    const have = merged[doc];
    if (have === undefined || cur.publishedAt > have.publishedAt) {
      merged[doc] = cur;
      changed = true;
    }
  }
  if (!changed) return;
  const value = JSON.stringify(merged);
  await env.UNICOU_DB.prepare(
    `INSERT INTO ua_state (key, value, updated_at) VALUES ('terms', ?1, ?2)
     ON CONFLICT (key) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at WHERE ua_state.value IS NOT excluded.value`,
  )
    .bind(value, now())
    .run();
}

export interface Applied {
  /** The snapshot passed the version gate and was written. */
  applied: boolean;
  /** UniAuth's tokenVersion went up past a value held before: its sessions were ended there, so end UniCou's too. */
  tokenRaised: boolean;
}

/**
 * Applies a snapshot. `event`: strictly newer only (a duplicate or old event writes nothing). `rpc`: not older (the same version may
 * apply again, which refreshes `ua_checked_at`; only an RPC answer proves the mirror is current). A person UniCou has no row for is ignored:
 * their first sign-in creates the row from the sign-in result.
 */
export async function applyStanding(env: Env, s: UniAuthStanding, source: 'event' | 'rpc'): Promise<Applied> {
  if (s.status === 'not_found') return { applied: false, tokenRaised: false };
  const t = now();
  const status = s.status;
  const restrictedUntil = status === 'locked' ? (s.restriction?.expiresAt ?? null) : null;
  const gate = source === 'rpc' ? '<=' : '<';
  const db = env.UNICOU_DB;
  const [before, gated] = (await db.batch<{ tv: number | null }>([
    db.prepare('SELECT ua_token_version AS tv FROM users WHERE id = ?1').bind(s.userId),
    db
      .prepare(
        `UPDATE users SET ua_version = ?2, ua_status = ?3, ua_restricted_until = ?4, ua_restriction = ?5, ua_staff = ?6, ua_terms = ?7
         WHERE id = ?1 AND deleted_at IS NULL AND (ua_version IS NULL OR ua_version ${gate} ?2)`,
      )
      .bind(
        s.userId,
        s.version,
        status,
        restrictedUntil,
        status === 'locked' && s.restriction ? JSON.stringify(s.restriction) : null,
        JSON.stringify(s.staff),
        JSON.stringify(s.terms.accepted),
      ),
    // Outside the gate: the token version only goes up. An RPC answer also stamps the check time.
    source === 'rpc'
      ? db
          .prepare(
            'UPDATE users SET ua_token_version = MAX(COALESCE(ua_token_version, 0), ?2), ua_checked_at = ?3 WHERE id = ?1 AND deleted_at IS NULL',
          )
          .bind(s.userId, s.tokenVersion, t)
      : db
          .prepare(
            'UPDATE users SET ua_token_version = ?2 WHERE id = ?1 AND deleted_at IS NULL AND (ua_token_version IS NULL OR ua_token_version < ?2)',
          )
          .bind(s.userId, s.tokenVersion),
  ])) as [D1Result<{ tv: number | null }>, D1Result, D1Result];
  const held = before.results[0];
  const applied = gated.meta.changes > 0;
  // A first sync (nothing held) is not a raise.
  const tokenRaised = held !== undefined && held.tv !== null && s.tokenVersion > held.tv;
  if (applied || source === 'rpc') await mergeTermsCurrent(env, s.terms.current);
  return { applied, tokenRaised };
}

/** One person's mirror, read fresh (after an apply). */
export async function readMirror(env: Env, userId: string): Promise<Mirror | null> {
  const row = await env.UNICOU_DB.prepare(
    `SELECT ua_version, ua_checked_at, ua_status, ua_restricted_until, ua_restriction, ua_staff, ua_terms, ua_token_version,
            (SELECT value FROM ua_state WHERE key = 'terms') AS terms_current
     FROM users WHERE id = ?1 AND deleted_at IS NULL`,
  )
    .bind(userId)
    .first<MirrorColumns>();
  return row === null ? null : rowToMirror(row);
}

// ── asking UniAuth ──

/** One getStanding call; null when UniAuth could not answer (exception, refusal, binding missing). Never throws. */
export async function fetchStanding(env: Env, userId: string): Promise<UniAuthStandingResult | null> {
  try {
    const r = await env.UNICOU_AUTH.getStanding({ userId });
    if (r.ok) return r.data;
    console.warn(JSON.stringify({ level: 'warn', msg: 'getStanding refused', code: r.code }));
    return null;
  } catch (e) {
    console.warn(JSON.stringify({ level: 'warn', msg: 'getStanding failed', err: e instanceof Error ? e.message : 'unknown' }));
    return null;
  }
}

const inflight = new Map<string, Promise<Revalidated | null>>();
const failedAt = new Map<string, number>();

/** For tests: the isolate-level single-flight and failure memo carry over between tests otherwise. */
export function resetStandingCaches(): void {
  inflight.clear();
  failedAt.clear();
}

export interface Revalidated {
  mirror: Mirror;
}

/**
 * Request-path re-check: one getStanding, applied as an RPC answer. Concurrent callers for the same person share the call; after a
 * failure the next STANDING_FAILURE_MEMO is answered null without calling. Throws errSessionRevoked when UniAuth's token version
 * went up (its sessions ended there; ours end too, including the one making this request).
 */
export async function revalidate(env: Env, userId: string): Promise<Revalidated | null> {
  const failed = failedAt.get(userId);
  if (failed !== undefined && now() - failed < STANDING_FAILURE_MEMO) return null;
  let flight = inflight.get(userId);
  if (flight === undefined) {
    flight = (async () => {
      const s = await fetchStanding(env, userId);
      if (s === null || s.status === 'not_found') {
        failedAt.set(userId, now());
        if (failedAt.size > 1000) failedAt.clear();
        return null;
      }
      failedAt.delete(userId);
      const res = await applyStanding(env, s, 'rpc');
      if (res.tokenRaised) {
        await createDb(env.UNICOU_DB).batch(revokeAllForUser(createDb(env.UNICOU_DB), userId));
        throw new AppError('auth.errSessionRevoked');
      }
      const mirror = await readMirror(env, userId);
      return mirror === null ? null : { mirror };
    })().finally(() => inflight.delete(userId));
    inflight.set(userId, flight);
  }
  return flight;
}

// ── the gate on the request path ──

export interface GateOptions {
  /** Do not hold back for outdated terms (GET /me, POST /me/terms, ...). */
  pendingTerms?: boolean;
}

/** What the two decisions would be, for the sampled comparison and for tests. */
function verdict(user: AuthUser, authority: LocalAuthority, d: Decision) {
  return {
    denied: d.deleted || d.restriction !== null,
    role: authority.role,
    adminScope: authority.role === 'admin' ? authority.adminScope : null,
    schoolId: authority.role === 'admin' && authority.adminScope === 'school' ? authority.schoolId : null,
    id: user.id,
  };
}

/**
 * UA_STANDING=legacy: UniCou decided as before; a sample of requests compares that with what the mirror would say (no I/O)
 * and logs the difference. Returns whether it logged (tests).
 */
export function shadowCompare(user: AuthUser, t: number = now(), rate: number = SHADOW_RATE, rnd: () => number = Math.random): boolean {
  if (user.mirror.version === null || rnd() >= rate) return false;
  const d = decide(user.mirror, t);
  const local: LocalAuthority = { role: user.role, adminScope: user.adminScope, schoolId: user.schoolId };
  const legacy = { ...verdict(user, local, { ...d, deleted: false, restriction: null }) };
  const mirror = verdict(user, authorityFromStanding(local, user.mirror.staff, d.staffActive), d);
  if (JSON.stringify(legacy) === JSON.stringify(mirror)) return false;
  console.warn('[standing] mismatch', JSON.stringify({ legacy, mirror }));
  return true;
}

/**
 * Judges a user the middleware already loaded and found usable locally (not banned, not deactivated), by UA_STANDING:
 * off: untouched. legacy: untouched, sampled comparison. mirror: re-check when stale, deny a platform restriction or a deleted
 * account, hold back outdated terms, and give admin power from UniAuth's staff roles. Returns the user with that authority.
 */
export async function standingGate(env: Env, user: AuthUser, opts: GateOptions = {}): Promise<AuthUser> {
  const mode = standingMode(env);
  if (mode === 'off') return user;
  if (mode === 'legacy') {
    shadowCompare(user);
    return user;
  }
  const t = now();
  let m = user.mirror;
  let asked = false;
  if (m.checkedAt === null || t - m.checkedAt > STANDING_MAX_AGE) {
    const r = await revalidate(env, user.id);
    asked = r !== null;
    m = r?.mirror ?? m;
  }
  let d = decide(m, t);
  if (d.deleted) {
    await createDb(env.UNICOU_DB).batch(revokeAllForUser(createDb(env.UNICOU_DB), user.id));
    throw new AppError('auth.errSessionRevoked');
  }
  if (d.restriction !== null) throw restrictedError(d.restriction);
  if (d.termsOutdated && opts.pendingTerms !== true) {
    // Held back by what the mirror says: confirm once with UniAuth before blocking (the person may have accepted at the account
    // centre, which sends no event). Not again when this request has just asked.
    if (!asked) m = (await revalidate(env, user.id))?.mirror ?? m;
    d = decide(m, t);
    if (d.restriction !== null) throw restrictedError(d.restriction);
    if (d.termsOutdated) throw new AppError('auth.errTermsRequired');
  }
  const authority = authorityFromStanding(
    { role: user.role, adminScope: user.adminScope, schoolId: user.schoolId },
    m.staff,
    d.staffActive,
  );
  return { ...user, ...authority, mirror: m };
}

/**
 * A refresh asks UniAuth once (docs/11 §7.3). An answer is applied; a deleted or locked person ends the family (a lock also tells
 * why); a raised tokenVersion ends every session (UniAuth ended its own). No answer: nothing is written and the mirror decides
 * (a restriction already known still refuses; staff powers age out by STANDING_GRACE).
 */
export async function standingAtRefresh(env: Env, userId: string, familyId: string): Promise<void> {
  const s = await fetchStanding(env, userId);
  if (s === null) return;
  const db = createDb(env.UNICOU_DB);
  // UniAuth does not know this id: a family made while AUTH_BACKEND was still local (UniCou's own ids are not UniAuth's). Under
  // `legacy` those keep rotating as before; only `mirror`, which has taken the cutover, ends them (docs/11 §7.3).
  if (s.status === 'not_found' && standingMode(env) !== 'mirror') return;
  if (s.status === 'deleted' || s.status === 'not_found') {
    await revokeFamily(env, familyId);
    throw new AppError('auth.errSessionRevoked');
  }
  const res = await applyStanding(env, s, 'rpc');
  if (s.user !== undefined) await syncProfile(env, userId, s.user);
  if (res.tokenRaised) await db.batch(revokeAllForUser(db, userId));
  if (s.status === 'locked') {
    await revokeFamily(env, familyId);
    throw restrictedError(s.restriction ?? FALLBACK_RESTRICTION);
  }
  if (res.tokenRaised) throw new AppError('auth.errSessionRevoked');
}

/** A platform restriction or deletion the mirror already holds, by UA_STANDING=mirror (no I/O). Refresh and sign-in use it. */
export function assertMirrorUsable(env: Env, m: Mirror, t: number = now()): void {
  if (standingMode(env) !== 'mirror') return;
  const d = decide(m, t);
  if (d.restriction !== null) throw restrictedError(d.restriction);
}

/** The local role / scope / school with UniAuth's staff powers laid over them (for /me); the row as it is outside mirror mode. */
export function effectiveAuthority(env: Env, local: LocalAuthority, cols: MirrorColumns, t: number = now()): LocalAuthority {
  if (standingMode(env) !== 'mirror') return local;
  const m = rowToMirror(cols);
  return authorityFromStanding(local, m.staff, decide(m, t).staffActive);
}

/** Display data from a getStanding answer: written only when it differs (name, address, language), best effort. */
export async function syncProfile(env: Env, userId: string, au: UniAuthUser): Promise<void> {
  const locale = au.locale === 'en' ? 'en' : 'zh-TW';
  const email = au.email.trim().toLowerCase();
  try {
    await env.UNICOU_DB.prepare(
      `UPDATE users SET display_name = ?2, email = ?3, locale = ?4, updated_at = ?5
       WHERE id = ?1 AND (display_name IS NOT ?2 OR email IS NOT ?3 OR locale IS NOT ?4)`,
    )
      .bind(userId, au.displayName, email, locale, now())
      .run();
  } catch {
    // The address is taken by another row here: keep the old one rather than fail a refresh.
  }
}
