/**
 * Security headers for API responses (SDD §7 #31, §7.1 last bullet).
 * CORP is `same-site` so the W-phase App can <img> private files from the API host;
 * in bearer fallback mode (cross-site) /api/v1/files/* switches to `cross-origin` (files stay token-protected).
 */
import type { MiddlewareHandler } from 'hono';
import { secureHeaders as honoSecureHeaders } from 'hono/secure-headers';
import type { AppEnv } from '../env';

type SecureHeadersOptions = NonNullable<Parameters<typeof honoSecureHeaders>[0]>;

const base: SecureHeadersOptions = {
  contentSecurityPolicy: { defaultSrc: ["'none'"], frameAncestors: ["'none'"] },
  strictTransportSecurity: 'max-age=31536000; includeSubDomains',
  xContentTypeOptions: 'nosniff',
  referrerPolicy: 'strict-origin-when-cross-origin',
  xFrameOptions: 'DENY',
  crossOriginEmbedderPolicy: false,
  crossOriginOpenerPolicy: 'same-origin',
  permissionsPolicy: { geolocation: ['self'], camera: ['self'] },
};

const sameSite = honoSecureHeaders({ ...base, crossOriginResourcePolicy: 'same-site' });
const crossOrigin = honoSecureHeaders({ ...base, crossOriginResourcePolicy: 'cross-origin' });

export const FILES_PREFIX = '/api/v1/files/';
/** Slide page images (SDD §22.51.3) are signed private files too. */
const SLIDES_PREFIX = '/api/v1/slides/pages/';

export const secureHeaders = (): MiddlewareHandler<AppEnv> => async (c, next) => {
  const isFile = c.req.path.startsWith(FILES_PREFIX) || c.req.path.startsWith(SLIDES_PREFIX);
  await (c.env.WEB_AUTH_MODE === 'bearer' && isFile ? crossOrigin : sameSite)(c, next);
  // Private file bodies are user content: sandbox them (SDD §7 #20, §13.3) instead of the JSON API policy.
  if (isFile && c.res.status === 200) c.res.headers.set('Content-Security-Policy', 'sandbox');
};
