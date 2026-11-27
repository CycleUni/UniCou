/** Bindings, vars and secrets of the API Worker (SDD §4.2, §4.3). */
import type { JobLock } from './durable-objects/JobLock';
import type { CourseLive } from './durable-objects/live/CourseLive';
import type { RateLimiter } from './durable-objects/RateLimiter';
import type { AuthContext } from './middleware/auth';
import type { CourseAccess } from './services/courses/membership';
import type { Guest } from './services/public/public';

export interface Env {
  // Storage
  DB: D1Database;
  KV: KVNamespace;
  R2_FILES: R2Bucket;
  R2_EXPORTS: R2Bucket;

  // Durable Objects
  COURSE_LIVE: DurableObjectNamespace<CourseLive>;
  RATE_LIMITER: DurableObjectNamespace<RateLimiter>;
  JOB_LOCK: DurableObjectNamespace<JobLock>;

  // Queues (producers)
  EMAIL_QUEUE: Queue;
  PUSH_QUEUE: Queue;
  EXPORT_QUEUE: Queue;

  // Rate Limiting bindings
  API_READ_LIMIT: RateLimit;
  API_WRITE_LIMIT: RateLimit;
  CACHE_BYPASS_LIMIT: RateLimit;
  LIMIT_10_PER_MIN: RateLimit;
  LIMIT_30_PER_MIN: RateLimit;
  LIMIT_60_PER_MIN: RateLimit;
  LIMIT_120_PER_MIN: RateLimit;

  // Analytics Engine
  API_METRICS: AnalyticsEngineDataset;
  LIVE_METRICS: AnalyticsEngineDataset;

  // Deployment version (id/tag) for /health and Sentry release
  CF_VERSION_METADATA: WorkerVersionMetadata;

  // Vars
  ENVIRONMENT: 'development' | 'test' | 'staging' | 'production';
  API_ORIGIN: string;
  APP_URL: string;
  APP_ORIGINS: string;
  WEB_AUTH_MODE: 'cookie' | 'bearer';
  SMOKE_ENABLED: string;
  TURNSTILE_SITE_KEY: string;
  FCM_PROJECT_ID: string;
  EMAIL_PROVIDER: string;
  EMAIL_FROM: string;
  EMAIL_SANDBOX: string;
  /** Native apps below this version are told to update (GET /config, SDD §4.4). */
  MIN_APP_VERSION: string;

  // Secrets (absent until `wrangler secret put`)
  SECRET_KEY?: string;
  TURNSTILE_SECRET?: string;
  EMAIL_API_KEY?: string;
  EMAIL_API_SECRET?: string;
  FCM_SERVICE_ACCOUNT?: string;
  SENTRY_DSN?: string;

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
