/**
 * Active-account analytics (ported from UniBooks services/admin/activityAnalytics.ts).
 *
 * Writing: middleware/auth.ts records at most one data point per user per 5 minutes per isolate to the
 * UNICOU_ACTIVITY_EVENTS dataset (`unicou_activity`):
 *   index1 = userId (sampling key: all of a user's events are kept or dropped together)
 *   blob1  = the user's school id, or ''
 *   blob2  = userId
 *   blob3  = global role (student / ta / teacher / admin)
 *   double1 = 1
 * Distinct counting needs only one point per user per bucket, so the throttle does not distort DAU / MAU.
 *
 * Reading: the Analytics Engine SQL API (`COUNT(DISTINCT blob2)`), which needs CF_ACCOUNT_ID (var) and
 * CF_ANALYTICS_TOKEN (secret, "Account Analytics: Read"). Without them, or when the API fails, the answer is
 * `{available: false}` and the console says so. Analytics Engine keeps about 90 days; answers are cached in KV for 10
 * minutes. https://developers.cloudflare.com/analytics/analytics-engine/sql-reference/
 */
import { getContext } from 'hono/context-storage';
import type { AppEnv, Env } from '../../env';
import { INTERNAL_CACHE_ORIGIN } from '../../lib/edgeCache';
import { fetchWithTimeout } from '../../lib/http';
import { calendarMonthBounds, periodStart, ratio, SeriesBuckets, STATS_TZ, type Bucket } from './statsTime';

export const ACTIVITY_DATASET = 'unicou_activity';
const CACHE_TTL_SECONDS = 600;
const QUERY_TIMEOUT_MS = 8000;

export interface ActiveUserCounts {
  available: true;
  school_id: string | null;
  days: number;
  today_dau: number;
  active_7d: number;
  active_30d: number;
  /** Average DAU over the last 30 days ÷ 30-day actives (null without actives). */
  stickiness: number | null;
  /** Distinct actives of the last 30 days by global role. */
  by_role: Record<'student' | 'ta' | 'teacher' | 'admin', number>;
  dau_series: { date: string; dau: number }[];
  mau_series: { month: string; mau: number }[];
}

export type ActiveUsersResult = ActiveUserCounts | { available: false };

type Row = Record<string, string | number | null>;

export const activityAnalyticsConfigured = (env: Env): boolean => !!(env.CF_ACCOUNT_ID?.trim() && env.CF_ANALYTICS_TOKEN);

/** Run one statement against the Analytics Engine SQL API; null on any error or timeout. */
export async function queryAnalyticsEngine(env: Env, sqlText: string): Promise<Row[] | null> {
  if (!activityAnalyticsConfigured(env)) return null;
  try {
    const res = await fetchWithTimeout(
      `https://api.cloudflare.com/client/v4/accounts/${encodeURIComponent(env.CF_ACCOUNT_ID?.trim() ?? '')}/analytics_engine/sql`,
      { method: 'POST', headers: { Authorization: `Bearer ${env.CF_ANALYTICS_TOKEN}`, 'Content-Type': 'text/plain' }, body: sqlText },
      QUERY_TIMEOUT_MS,
    );
    if (!res.ok) return null;
    const json = await res.json<{ data?: Row[] }>();
    return Array.isArray(json.data) ? json.data : null;
  } catch {
    return null;
  }
}

const num = (v: unknown): number => {
  const n = Number(v);
  return Number.isFinite(n) ? Math.max(0, Math.round(n)) : 0;
};

/** Epoch ms → 'YYYY-MM-DD HH:MM:SS' (UTC) for Analytics Engine's toDateTime(). */
export function aeDateTime(ms: number): string {
  return Number.isFinite(ms) ? new Date(ms).toISOString().slice(0, 19).replace('T', ' ') : '1970-01-01 00:00:00';
}

/** Only ids we generate (UUIDs) ever reach the SQL text. */
const SAFE_ID = /^[0-9a-fA-F-]{1,64}$/;

function where(start: number, end: number, schoolId: string | null): string {
  const conds = [`timestamp >= toDateTime('${aeDateTime(start)}')`, `timestamp < toDateTime('${aeDateTime(end)}')`];
  if (schoolId !== null && SAFE_ID.test(schoolId)) conds.push(`blob1 = '${schoolId}'`);
  return conds.join(' AND ');
}

/**
 * Distinct users per local day / month: the bucket is the timestamp formatted in Taipei time (formatDateTime takes a
 * zone), not a CASE over the bounds, which Analytics Engine's SQL does not document.
 */
function bucketSql(alias: string, value: string, format: string, bounds: Bucket[], schoolId: string | null): string {
  const first = bounds[0];
  const last = bounds[bounds.length - 1];
  if (!first || !last) throw new Error('no buckets');
  return `SELECT formatDateTime(timestamp, '${format}', '${STATS_TZ}') AS ${alias}, COUNT(DISTINCT blob2) AS ${value} FROM ${ACTIVITY_DATASET} WHERE ${where(first.start, last.end, schoolId)} GROUP BY ${alias} FORMAT JSON`;
}

export const dauSql = (bounds: Bucket[], schoolId: string | null) => bucketSql('bucket', 'dau', '%Y-%m-%d', bounds, schoolId);
export const mauSql = (bounds: Bucket[], schoolId: string | null) => bucketSql('month', 'mau', '%Y-%m', bounds, schoolId);
export const rollingActiveSql = (start: number, end: number, schoolId: string | null) =>
  `SELECT COUNT(DISTINCT blob2) AS active_users FROM ${ACTIVITY_DATASET} WHERE ${where(start, end, schoolId)} FORMAT JSON`;
export const roleActiveSql = (start: number, end: number, schoolId: string | null) =>
  `SELECT blob3 AS role, COUNT(DISTINCT blob2) AS active_users FROM ${ACTIVITY_DATASET} WHERE ${where(start, end, schoolId)} GROUP BY role FORMAT JSON`;

/** Cache API (per data center, no write quota), not KV: an admin opening the stats page should not spend KV writes. */
async function cachedJson<T>(key: string, load: () => Promise<T | undefined>): Promise<T | undefined> {
  const req = new Request(`${INTERNAL_CACHE_ORIGIN}/admin/${encodeURIComponent(key)}`);
  try {
    const hit = await caches.default.match(req);
    if (hit) return await hit.json();
  } catch {
    // fall through to load
  }
  const value = await load();
  if (value !== undefined) {
    try {
      const put = caches.default
        .put(
          req,
          new Response(JSON.stringify(value), {
            headers: { 'Content-Type': 'application/json', 'Cache-Control': `max-age=${CACHE_TTL_SECONDS}` },
          }),
        )
        .catch(() => undefined);
      try {
        getContext<AppEnv>().executionCtx.waitUntil(put);
      } catch {
        await put;
      }
    } catch {
      // uncached is fine
    }
  }
  return value;
}

/** DAU / MAU / 7- and 30-day actives / stickiness, platform-wide or for one school; days 1..90. */
export async function activeUserAnalytics(
  env: Env,
  opts: { schoolId: string | null; days: number },
  now = Date.now(),
): Promise<ActiveUsersResult> {
  if (!activityAnalyticsConfigured(env)) return { available: false };
  const days = Math.min(Math.max(1, opts.days), 90);
  const schoolId = opts.schoolId;
  const key = `stats:active-users:${schoolId ?? 'all'}:${days}`;

  const result = await cachedJson<ActiveUserCounts>(key, async () => {
    // days=1 would give hourly buckets; DAU always wants days (today alone for days=1).
    const dayBounds = new SeriesBuckets(Math.max(days, 2), now).buckets.slice(days === 1 ? -1 : 0);
    const monthBounds = calendarMonthBounds(3, now);
    const end = dayBounds[dayBounds.length - 1]?.end ?? now;
    const start7 = periodStart(7, now) ?? end;
    const start30 = periodStart(30, now) ?? end;
    // The 30-day stickiness needs 30 days of DAU even when the chart shows fewer.
    const stickBounds = new SeriesBuckets(30, now).buckets;

    const [dauRows, stickRows, mauRows, a7, a30, roles] = await Promise.all([
      queryAnalyticsEngine(env, dauSql(dayBounds, schoolId)),
      days >= 30 ? Promise.resolve(null) : queryAnalyticsEngine(env, dauSql(stickBounds, schoolId)),
      queryAnalyticsEngine(env, mauSql(monthBounds, schoolId)),
      queryAnalyticsEngine(env, rollingActiveSql(start7, end, schoolId)),
      queryAnalyticsEngine(env, rollingActiveSql(start30, end, schoolId)),
      queryAnalyticsEngine(env, roleActiveSql(start30, end, schoolId)),
    ]);
    if (!dauRows || !mauRows || !a7 || !a30 || !roles || (days < 30 && !stickRows)) return undefined;

    const dauMap = new Map<string, number>();
    for (const r of [...(stickRows ?? []), ...dauRows]) if (typeof r.bucket === 'string') dauMap.set(r.bucket, num(r.dau));
    const dau_series = dayBounds.map((b) => ({ date: b.label, dau: dauMap.get(b.label) ?? 0 }));
    const mauMap = new Map<string, number>();
    for (const r of mauRows) if (typeof r.month === 'string') mauMap.set(r.month, num(r.mau));
    const by_role = { student: 0, ta: 0, teacher: 0, admin: 0 };
    for (const r of roles)
      if (typeof r.role === 'string' && r.role in by_role) by_role[r.role as keyof typeof by_role] = num(r.active_users);

    const active_30d = num(a30[0]?.active_users);
    const last30 = stickBounds.map((b) => dauMap.get(b.label) ?? 0);
    const avgDau = last30.reduce((s, n) => s + n, 0) / Math.max(1, last30.length);
    return {
      available: true as const,
      school_id: schoolId,
      days,
      today_dau: dau_series[dau_series.length - 1]?.dau ?? 0,
      active_7d: num(a7[0]?.active_users),
      active_30d,
      stickiness: active_30d > 0 ? ratio(avgDau, active_30d) : null,
      by_role,
      dau_series,
      mau_series: monthBounds.map((b) => ({ month: b.label, mau: mauMap.get(b.label) ?? 0 })),
    };
  });
  return result ?? { available: false };
}

// ── writing ──────────────────────────────────────────────

/**
 * In-isolate throttle bounding Analytics Engine writes: at most one point per user per 5 minutes. Distinct daily and
 * monthly counts only need one point per user per bucket, so this loses nothing.
 */
const ACTIVITY_THROTTLE_MS = 5 * 60_000;
const MAX_THROTTLE_ENTRIES = 10_000;
const throttle = new Map<string, number>();

export function _resetActivityThrottle(): void {
  throttle.clear();
}

function throttled(userId: string, t: number): boolean {
  const last = throttle.get(userId);
  if (last !== undefined && t - last < ACTIVITY_THROTTLE_MS) return true;
  if (throttle.size >= MAX_THROTTLE_ENTRIES) {
    for (const [id, ts] of throttle) if (t - ts >= ACTIVITY_THROTTLE_MS) throttle.delete(id);
    if (throttle.size >= MAX_THROTTLE_ENTRIES) throttle.clear();
  }
  throttle.set(userId, t);
  return false;
}

/**
 * Requests that are not a person using UniCou: the admin console (staff work must not inflate usage), background
 * token refresh (an idle open tab would count as active forever), and the live socket's automatic reconnects.
 */
export function countsAsActivity(path: string): boolean {
  if (path.startsWith('/api/v1/admin')) return false;
  if (path.endsWith('/auth/refresh') || path.endsWith('/auth/logout')) return false;
  if (path.endsWith('/live/ws')) return false;
  return true;
}

export function recordActivity(env: Env, path: string, user: { id: string; role: string; schoolId: string | null }, t = Date.now()): void {
  try {
    const dataset = env.UNICOU_ACTIVITY_EVENTS;
    if (dataset === undefined || !countsAsActivity(path) || throttled(user.id, t)) return;
    dataset.writeDataPoint({ indexes: [user.id], blobs: [user.schoolId ?? '', user.id, user.role], doubles: [1] });
  } catch {
    // Activity recording never affects the request.
  }
}
