/** Bindings, vars and secrets of the API Worker (SDD §4.2, §4.3). */
import type { OAuthStore } from '../../mcp-server/src/store';
import type { ImportRunner } from './durable-objects/ImportRunner';
import type { JobAlarm } from './durable-objects/JobAlarm';
import type { JobLock } from './durable-objects/JobLock';
import type { CourseLive } from './durable-objects/live/CourseLive';
import type { UserLive } from './durable-objects/live/UserLive';
import type { RateLimiter } from './durable-objects/RateLimiter';
import type { AdminAccess } from './middleware/adminAccess';
import type { AuthContext } from './middleware/auth';
import type { UniAuthRpc } from './lib/uniauth';
import type { FirstRows } from './services/accounts/users';
import type { CourseAccess } from './services/courses/membership';
import type { Guest } from './services/public/public';

export interface Env {
  // Storage
  UNICOU_DB: Hyperdrive;
  UNICOU_KV: KVNamespace;
  UNICOU_R2_FILES: R2Bucket;
  UNICOU_R2_EXPORTS: R2Bucket;

  // Durable Objects
  UNICOU_COURSE_LIVE: DurableObjectNamespace<CourseLive>;
  /** One per user: the Home page's live channel. */
  UNICOU_USER_LIVE: DurableObjectNamespace<UserLive>;
  UNICOU_RATE_LIMITER: DurableObjectNamespace<RateLimiter>;
  UNICOU_JOB_LOCK: DurableObjectNamespace<JobLock>;
  /** One instance: the alarm that runs the time-driven jobs when something is due (durable-objects/JobAlarm.ts). */
  UNICOU_JOB_ALARM: DurableObjectNamespace<JobAlarm>;
  /** One per school import run: the alarm that does its steps (durable-objects/ImportRunner.ts). */
  UNICOU_IMPORT_RUNNER: DurableObjectNamespace<ImportRunner>;

  /** One instance: the MCP server's OAuth grants and pending consents (mcp-server/src/store.ts). */
  UNICOU_MCP_OAUTH: DurableObjectNamespace<OAuthStore>;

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
  UNICOU_LIMIT_300_PER_MIN: RateLimit;
  UNICOU_LIMIT_6000_PER_MIN: RateLimit;
  UNICOU_MCP_AUTHORIZE_LIMIT: RateLimit;
  UNICOU_MCP_TOKEN_LIMIT: RateLimit;
  UNICOU_MCP_USER_LIMIT: RateLimit;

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
  SMOKE_ENABLED: string;
  /** "uniauth": every sign-in goes through UNICOU_AUTH (UniAuth); anything else: UniCou's own, with passwords (development only). */
  AUTH_BACKEND?: string;
  /** AUTH_BACKEND=uniauth: hours a session keeps refreshing while UniAuth cannot be reached (default 6; 0 = none). */
  UNIAUTH_CHECK_GRACE_HOURS?: string;
  FCM_PROJECT_ID: string;
  /** Native apps below this version are told to update (GET /config, SDD §4.4). */
  MIN_APP_VERSION: string;
  /** SDD §22.37: from this App version on, joining by code requires a student number. Empty = never required. */
  JOIN_STUDENT_NO_MIN_APP_VERSION?: string;
  /** UniAuth's account center (account settings, merging; sign-up and password reset live under it); only with AUTH_BACKEND=uniauth. */
  ACCOUNT_CENTER_URL?: string;
  /** SDD §22.51.3: "1" = slides with live questions. Anything else: every slides route is 404 and the App hides it. */
  SLIDES_ENABLED?: string;
  /** SDD §22.59.4: "1" = ordering questions can be written and played. Anything else: refused, and the App hides them. */
  ORDERING_ENABLED?: string;
  /** SDD §22.57.2: "1" = the decision card after a choice question. */
  DECISION_CARD_ENABLED?: string;
  /** docs/11-mcp-server.md: "1" = AI tools may connect through the MCP server. Anything else: every connection ends at once. */
  MCP_ENABLED?: string;
  /** "1" = dynamic client registration (local clients such as MCP Inspector). Never in production (docs/11 §6). */
  MCP_DCR_ENABLED?: string;
  /** The site's public origin; the MCP server's address is <SITE_ORIGIN>/mcp. Empty = there is none. */
  SITE_ORIGIN?: string;
  /** The help centre, no trailing slash. */
  ABOUT_BASE?: string;
  /** Web push (FCM web): the Firebase Web app's public config and the Web Push certificate's public key. Only build tooling reads them (app/tool/defines.dart). VAPID key empty = no push on the Web App. */
  FCM_WEB_API_KEY?: string;
  FCM_WEB_APP_ID?: string;
  FCM_WEB_SENDER_ID?: string;
  FCM_WEB_VAPID_KEY?: string;
  /** Google sign-in: the OAuth web client id (public). Empty = Google sign-in off. */
  GOOGLE_CLIENT_ID?: string;
  /** Sign in with Apple: accepted audiences, comma-separated (the iOS bundle id, the web services id). Empty = off. */
  APPLE_CLIENT_IDS?: string;
  /** Sign in with Apple on the web: the Services ID (public; Apple JS client id, also an accepted audience). */
  APPLE_SERVICES_ID?: string;
  /**
   * '1' = the admin API needs two-step verification: a sign-in with a passkey, Google, Apple or a school, not a password
   * alone (SDD §22.16, §22.39). Local accounts: a password followed by the admin's UniCou passkey counts too.
   */
  ADMIN_PASSKEY_REQUIRED?: string;
  /** '0': a student who applies becomes a teacher at once (no review). Anything else: an admin reviews (the default). */
  TEACHER_REVIEW?: string;
  /** Cloudflare account id (not a secret): reading active-user analytics back through the Analytics Engine SQL API. */
  CF_ACCOUNT_ID?: string;
  /** Web analytics ids; the Web build reads them (app/tool/defines.dart). The Worker only reports in the school review
   *  pack (SDD §22.44) whether they are set. */
  GA_MEASUREMENT_ID?: string;
  /** The zone's Google tag gateway path ('/metrics/'); empty = the tag comes from Google itself. */
  GA_GATEWAY_PATH?: string;
  CLARITY_PROJECT_ID?: string;
  /** '1': Cloudflare Web Analytics is on for the zone; the App's CSP allows its script (app/tool/gen_headers.dart). */
  CF_WEB_ANALYTICS?: string;
  /** Support mailbox shown in the teacher FAQ and in the review pack (SDD §22.44). Empty = not yet given. */
  SUPPORT_EMAIL?: string;
  /** Public URLs of the Privacy Policy and the Terms of Service (published separately; GET /config). Empty = not linked. */
  PRIVACY_URL?: string;
  TERMS_URL?: string;

  // Secrets (absent until `wrangler secret put`)
  SECRET_KEY?: string;
  /** Only during a SECRET_KEY rotation: the old key, to open secrets sealed under it until they are re-sealed (SDD §22.46). */
  SECRET_KEY_PREVIOUS?: string;
  FCM_SERVICE_ACCOUNT?: string;
  SENTRY_DSN?: string;
  /** API token with "Account Analytics: Read"; without it the admin console shows no active-user figures. */
  CF_ANALYTICS_TOKEN?: string;

  /** Local debugging only: "1" puts the stack trace in the body of a 500. Never set in a deployed config (scripts/deploy-config.mjs refuses it). */
  EXPOSE_STACK?: string;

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
  /** Epoch ms the request entered the Worker (middleware/observe.ts); the live DO's deadline checks start from it. */
  receivedAt?: number;
  /** /admin: who this is as an administrator, and the school the route is about (middleware/adminAccess.ts). */
  adminAccess?: AdminAccess;
  adminSchool?: string | null;
  /** Set by requireCourseRole. */
  course?: CourseAccess;
  /** Read in the sign-in check's statement for the course the path names (middleware/firstRead.ts). */
  first?: FirstRows;
  /** The route's own read that rode the sign-in check (middleware/auth.ts signedInWith). */
  own?: () => unknown;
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
