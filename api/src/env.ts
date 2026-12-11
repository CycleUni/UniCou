/** Bindings, vars and secrets of the API Worker (SDD §4.2, §4.3). */
import type { JobLock } from './durable-objects/JobLock';
import type { CourseLive } from './durable-objects/live/CourseLive';
import type { UserLive } from './durable-objects/live/UserLive';
import type { RateLimiter } from './durable-objects/RateLimiter';
import type { AuthContext } from './middleware/auth';
import type { UniAuthRpc } from './lib/uniauth';
import type { CourseAccess } from './services/courses/membership';
import type { Guest } from './services/public/public';

export interface Env {
  // Storage
  UNICOU_DB: D1Database;
  UNICOU_KV: KVNamespace;
  UNICOU_R2_FILES: R2Bucket;
  UNICOU_R2_EXPORTS: R2Bucket;

  // Durable Objects
  UNICOU_COURSE_LIVE: DurableObjectNamespace<CourseLive>;
  /** One per user: the Home page's live channel. */
  UNICOU_USER_LIVE: DurableObjectNamespace<UserLive>;
  UNICOU_RATE_LIMITER: DurableObjectNamespace<RateLimiter>;
  UNICOU_JOB_LOCK: DurableObjectNamespace<JobLock>;

  /** UniAuth RPC (UniCouClient entrypoint). See src/lib/uniauth.ts. */
  UNICOU_AUTH: UniAuthRpc;

  // Queues (producers)
  UNICOU_PUSH_QUEUE: Queue;
  UNICOU_EXPORT_QUEUE: Queue;

  // Rate Limiting bindings
  UNICOU_API_READ_LIMIT: RateLimit;
  UNICOU_API_WRITE_LIMIT: RateLimit;
  UNICOU_API_USER_READ_LIMIT: RateLimit;
  UNICOU_API_USER_WRITE_LIMIT: RateLimit;
  UNICOU_CACHE_BYPASS_LIMIT: RateLimit;
  UNICOU_LIMIT_10_PER_MIN: RateLimit;
  UNICOU_LIMIT_30_PER_MIN: RateLimit;
  UNICOU_LIMIT_60_PER_MIN: RateLimit;
  UNICOU_LIMIT_120_PER_MIN: RateLimit;

  // Analytics Engine
  UNICOU_API_METRICS: AnalyticsEngineDataset;
  UNICOU_LIVE_METRICS: AnalyticsEngineDataset;
  /** Active-user events (services/admin/activity.ts); optional so a missing binding never breaks auth. */
  UNICOU_ACTIVITY_EVENTS?: AnalyticsEngineDataset;

  // Deployment version (id/tag) for /health and Sentry release
  UNICOU_VERSION_METADATA: WorkerVersionMetadata;

  // Vars
  ENVIRONMENT: 'development' | 'test' | 'staging' | 'production';
  APP_ORIGINS: string;
  WEB_AUTH_MODE: 'cookie' | 'bearer';
  SMOKE_ENABLED: string;
  /** "uniauth": password and Google / Apple sign-in go through UNICOU_AUTH (UniAuth); anything else: UniCou's own. */
  AUTH_BACKEND?: string;
  /**
   * With AUTH_BACKEND=uniauth: "mirror" = the standing mirror decides (platform restrictions, UniAuth staff powers, terms) and
   * the request path asks UniAuth nothing; anything else = "legacy": decisions as before the mirror, which is still kept and
   * sampled for differences (UniAuth docs/11 §11). Without uniauth it does nothing.
   */
  UA_STANDING?: string;
  /** UniAuth's hosted sign-in page (https, or http on localhost in development/test). Default: lib/uniauth.ts UNIAUTH_AUTHORIZE_URL. */
  UNIAUTH_AUTHORIZE_URL?: string;
  TURNSTILE_SITE_KEY: string;
  FCM_PROJECT_ID: string;
  /** Native apps below this version are told to update (GET /config, SDD §4.4). */
  MIN_APP_VERSION: string;
  /** Google sign-in: the OAuth web client id (public). Empty = Google sign-in off. */
  GOOGLE_CLIENT_ID?: string;
  /** Sign in with Apple: accepted audiences, comma-separated (the iOS bundle id, the web services id). Empty = off. */
  APPLE_CLIENT_IDS?: string;
  /** Sign in with Apple on the web: the Services ID (public; Apple JS client id, also an accepted audience). */
  APPLE_SERVICES_ID?: string;
  /** '1' = every admin must register a passkey and pass it per session to use the admin API (SDD §22.16). */
  ADMIN_PASSKEY_REQUIRED?: string;
  /** Cloudflare account id (not a secret): reading active-user analytics back through the Analytics Engine SQL API. */
  CF_ACCOUNT_ID?: string;
  /** Public URLs of the Privacy Policy and the Terms of Service (published separately; GET /config). Empty = not linked. */
  PRIVACY_URL?: string;
  TERMS_URL?: string;

  // Secrets (absent until `wrangler secret put`)
  SECRET_KEY?: string;
  TURNSTILE_SECRET?: string;
  FCM_SERVICE_ACCOUNT?: string;
  SENTRY_DSN?: string;
  /** API token with "Account Analytics: Read"; without it the admin console shows no active-user figures. */
  CF_ANALYTICS_TOKEN?: string;

  /** Test-only: set to "1" to exercise rate limiting under ENVIRONMENT=test (skipped otherwise, SDD §17.1). */
  RATE_LIMIT_IN_TEST?: string;
}

export interface AppVariables {
  /** Set by the auth middleware (M1-B01) once a user is authenticated. */
  userId?: string;
  auth?: AuthContext;
  /** Validated Idempotency-Key header (middleware/idempotency.ts). */
  idemKey?: string;
  /** Set by the public-play guest middleware (routes/public.ts). */
  guest?: Guest;
  /** Set by requireCourseRole. */
  course?: CourseAccess;
  /** Set by errorHandler so the observe middleware can log/measure the error code. */
  errorCode?: string;
}

export interface AppEnv {
  Bindings: Env;
  Variables: AppVariables;
}

type AppBindings = Env;

declare global {
  // Makes `env` from `cloudflare:workers` / `cloudflare:test` typed in tests.
  // eslint-disable-next-line @typescript-eslint/no-namespace
  namespace Cloudflare {
    // eslint-disable-next-line @typescript-eslint/no-empty-object-type
    interface Env extends AppBindings {}
  }
}
