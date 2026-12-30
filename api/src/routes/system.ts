/**
 * System routes (SDD §9.2 system): /health, /config, /error-codes, /periods.
 * /config and /error-codes are viewer-independent and edge-cached (SDD §12.2); the cache key embeds the
 * deployment version, so a deploy never serves a previous version's config. (Cache API is a no-op on
 * *.workers.dev hosts, so in the W phase these are simply computed per request.)
 */
import { Hono } from 'hono';
import * as z from 'zod';
import type { AppEnv, Env } from '../env';
import { primeVersions } from '../lib/cache';
import { edgeCached } from '../lib/edgeCache';
import { uniauthEnabled } from '../services/accounts/uniauth';
import { configWarnings } from '../lib/envCheck';
import { AppError, ERROR_CODES } from '../lib/errors';
import { POLICY, PUBLIC_POLICY } from '../lib/policy';
import { optionalAuth } from '../middleware/auth';
import { limitsDisabled } from '../middleware/rateLimit';
import { validate } from '../middleware/validate';
import { uuid } from '../schemas/common';
import { appleAudiences } from '../services/accounts/apple';
import { passwordSignInEnabled } from '../services/accounts/uniauth';
import { termCalendars } from '../services/courses/terms';
import { readDefaultPeriods, readSchoolTable, schoolLevel, schoolPeriodsRev } from '../services/periods/periods';
import { listPublicSchools } from '../services/schools/schools';
import { missingMigrations, pingD1, pingUniauth } from '../services/system/health';
import { activeNotice, NOTICE_NS } from '../services/system/notice';
import { publicSsoSchools, SSO_SCHOOLS_NS } from './schoolSso';

export const API_VERSION = 'v1';

async function check(fn: () => Promise<unknown>): Promise<'ok' | 'fail'> {
  try {
    await fn();
    return 'ok';
  } catch {
    return 'fail';
  }
}

export function errorCodesDocument() {
  return {
    version: 1,
    codes: Object.entries(ERROR_CODES)
      .map(([code, status]) => ({ code, status }))
      .sort((a, b) => a.code.localeCompare(b.code)),
  };
}

/** UniAuth's account center and its hosted pages; all "" with local accounts or when no center is configured. */
function accountPages(env: Env) {
  const center = env.AUTH_BACKEND === 'uniauth' ? (env.ACCOUNT_CENTER_URL?.trim() ?? '') : '';
  const base = center.replace(/\/+$/, '');
  return {
    account_center_url: center,
    register_url: base && `${base}/register`,
  };
}

export function configDocument(env: Env) {
  const pages = accountPages(env);
  return {
    api_version: API_VERSION,
    environment: env.ENVIRONMENT,
    /** The e-mail / password form (local development only). */
    password_sign_in: passwordSignInEnabled(env),
    /** The sign-in pages show a Google button: with an account center it leads there, else it needs a client id of our own. */
    google_enabled: pages.account_center_url !== '' || !!env.GOOGLE_CLIENT_ID?.trim(),
    /** Client id for a Google sign-in made here (public; local accounts only); "" = none. App 1.0.0 shows its button only with one. */
    google_client_id: env.GOOGLE_CLIENT_ID?.trim() ?? '',
    /** SDD §22.15: Sign in with Apple is configured (clients show the button). */
    apple_enabled: appleAudiences(env).length > 0,
    /** Sign in with Apple on the web (Apple JS client id, public); "" = no Apple button on the web. */
    apple_services_id: env.APPLE_SERVICES_ID?.trim() ?? '',
    /** True when anyone can create an account: UniAuth's sign-up page (`register_url`). With local accounts it is false
     *  (no e-mail is sent, so accounts come from Google / Apple / school sign-in). Clients default a missing flag to true. */
    signup_enabled: pages.register_url !== '',
    min_app_version: env.MIN_APP_VERSION,
    /** UniAuth's account center (password, e-mail, sign-in methods, devices, deletion, merging duplicate accounts) and
     *  its hosted sign-up / forgot-password pages; "" = not linked, or UniCou keeps its own accounts. */
    ...pages,
    /** Where passkeys live: 'uniauth' = UniAuth's (UniCou lists, renames and removes them; adding needs Related Origin
     *  Request support in the browser, else `manage_url`), 'local' = UniCou's own. */
    passkeys: { provider: env.AUTH_BACKEND === 'uniauth' ? 'uniauth' : 'local', manage_url: pages.account_center_url },
    /** Privacy Policy / Terms of Service: public URLs ("" = not linked) and the version users must accept. */
    privacy_url: env.PRIVACY_URL?.trim() ?? '',
    terms_url: env.TERMS_URL?.trim() ?? '',
    terms_version: POLICY.TERMS_VERSION,
    /** SDD §22.44: support mailbox for the teacher FAQ; "" = none given yet. */
    support_email: env.SUPPORT_EMAIL?.trim() ?? '',
    /** SDD §22.51.3: the slides feature is switched on. */
    slides_enabled: env.SLIDES_ENABLED === '1',
    /** SDD §22.59.4: ordering questions can be written. */
    ordering_enabled: env.ORDERING_ENABLED === '1',
    /** SDD §22.57.2: the decision card is switched on. */
    decision_card_enabled: env.DECISION_CARD_ENABLED === '1',
    /** SDD §22.75: each region's current and next term (pure calendar arithmetic), for the App's timetable. */
    terms: termCalendars(Date.now()),
    policy: PUBLIC_POLICY,
  };
}

const deployKey = (env: Env) => `${env.ENVIRONMENT}/${env.UNICOU_VERSION_METADATA.id}`;

/** Shorter than PUBLIC_CACHE_CONTROL: an admin change should reach clients within a minute. */
const periodsQuery = z.object({ school_id: uuid.optional() });
const PERIODS_CACHE_CONTROL = 'public, max-age=60, stale-while-revalidate=300';

export const systemRoutes = new Hono<AppEnv>()
  // Anonymous probes (uptime monitors) get the status code and `status` only; the per-dependency checks and the
  // deployed version are for a signed-in platform admin (rollback verification in runbook-launch).
  .get('/health', async (c) => {
    // Best effort: a stale / malformed credential must never turn a monitor's probe into a 401.
    await optionalAuth()(c, () => Promise.resolve()).catch(() => undefined);
    const auth = c.get('auth');
    const detail = auth?.role === 'admin' && auth.adminScope !== 'school';
    // Core (this Worker's own database, schema and KV) gates the status; external (UniAuth) is reported
    // apart for admins and never turns an anonymous probe red on its own: existing sessions ride the
    // refresh grace period through a UniAuth outage.
    const probe = async () => {
      const [d1, kv, missing, uniauth] = await Promise.all([
        check(() => pingD1(c.env)),
        check(() => c.env.UNICOU_KV.get('health:probe')),
        missingMigrations(c.env).catch(() => null),
        detail ? pingUniauth(c.env) : Promise.resolve<'ok' | 'fail' | 'off'>('off'),
      ]);
      const migrations = missing === null ? 'fail' : missing.length === 0 ? 'ok' : 'missing';
      return { d1, kv, migrations, missing: missing ?? [], uniauth, ok: d1 === 'ok' && kv === 'ok' && migrations === 'ok' };
    };
    if (!detail) {
      // Anonymous probes share one result for HEALTH_CACHE_SECONDS (a monitor or a flood costs one D1 + KV check per window
      // per colo); only a healthy answer is stored, so an outage shows on the next probe. Clients are told not to cache it.
      const anonymous = async () => {
        const r = await probe();
        return Response.json({ status: r.ok ? 'ok' : 'degraded' }, { status: r.ok ? 200 : 503 });
      };
      const res = limitsDisabled(c.env)
        ? await anonymous()
        : await edgeCached(c, `health/${deployKey(c.env)}`, anonymous, `public, max-age=${POLICY.HEALTH_CACHE_SECONDS}`);
      res.headers.set('Cache-Control', 'no-store');
      return res;
    }
    const { d1, kv, migrations, missing, uniauth, ok } = await probe();
    c.header('Cache-Control', 'no-store');
    const status = ok ? 'ok' : 'degraded';
    // Production settings that are missing or still placeholders (never their values); the key is absent when there are none.
    const warnings = configWarnings(c.env);
    return c.json(
      {
        status,
        checks: { core: { d1, kv, migrations }, external: { uniauth } },
        ...(missing.length > 0 ? { missing_migrations: missing } : {}),
        version: c.env.UNICOU_VERSION_METADATA.id,
        ...(warnings.length > 0 ? { config_warnings: warnings } : {}),
      },
      ok ? 200 : 503,
    );
  })
  // The public status page and the App's banner (SDD §22.50.2): up or not, and the platform's notice. Nothing about
  // which dependency failed, versions or settings — those are /health's, for a signed-in platform admin.
  // Every App launch and resume asks, so the notice is read through the Cache API (dropped on publish/withdraw):
  // a version check per isolate every 30 s, not a D1 read per launch. That check doubles as the liveness probe, so
  // a D1 outage shows here within about 30 s.
  .get('/status', async (c) => {
    c.header('Cache-Control', 'public, max-age=30');
    try {
      await primeVersions(c.env, [NOTICE_NS, SSO_SCHOOLS_NS]);
      // The sign-in page's school buttons ride along: it asks for /config and this, nothing else.
      const [notice, sso_schools] = await Promise.all([activeNotice(c.env), publicSsoSchools(c.env).catch(() => [])]);
      return c.json({ status: 'ok', notice, sso_schools });
    } catch {
      return c.json({ status: 'degraded', notice: null, sso_schools: [] });
    }
  })
  .get('/config', (c) => edgeCached(c, `config/${deployKey(c.env)}`, () => Response.json(configDocument(c.env))))
  .get('/error-codes', (c) => edgeCached(c, `error-codes/${deployKey(c.env)}`, () => Response.json(errorCodesDocument())))
  // Schools for the picker (docs/04-admin.md §4.3). Public: shown before sign-in too. Short TTL, no per-user data.
  // The key holds the version every change to a school bumps, and whether the shared registry decides which ones are offered.
  .get('/schools', async (c) =>
    edgeCached(
      c,
      `schools/${deployKey(c.env)}/${await schoolPeriodsRev(c.env)}/${uniauthEnabled(c.env) ? 'registry' : 'own'}`,
      async () => Response.json({ results: await listPublicSchools(c.env) }),
      'public, max-age=60',
    ),
  )
  // Period table for the picker and "start from my school": the platform default, or with `school_id` that school's
  // school-level table (own → platform default → built-in). Public: the App needs it before sign-in. Not part of /config,
  // which is cached per deployment; the key embeds the school-level version, which every school/default change bumps.
  .get('/periods', validate('query', periodsQuery), async (c) => {
    const { school_id: schoolId } = c.req.valid('query');
    return edgeCached(
      c,
      `periods/${deployKey(c.env)}/${await schoolPeriodsRev(c.env)}/${schoolId ?? '-'}`,
      async () => {
        if (schoolId === undefined) return Response.json(schoolLevel(await readDefaultPeriods(c.env)));
        const school = await readSchoolTable(c.env, schoolId);
        if (school.name === null) throw new AppError('common.errNotFound');
        return Response.json(schoolLevel(school.periods));
      },
      PERIODS_CACHE_CONTROL,
    );
  });
