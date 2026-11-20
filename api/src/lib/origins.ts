/**
 * Origin allowlist parsing (SDD §4.3 startup checks, §6.2 #4, §6.8.2).
 * Config entries are normalised (lowercase); request Origins are compared byte-for-byte against them,
 * so case variants, trailing slashes and paths in a request Origin never match.
 */
import type { Env } from '../env';

export interface OriginConfig {
  /** Normalised API_ORIGIN. */
  readonly apiOrigin: string;
  /** Normalised cross-origin App allowlist (APP_ORIGINS). Empty = CORS fully disabled. */
  readonly appOrigins: ReadonlySet<string>;
  /** apiOrigin ∪ appOrigins — the "allowed origins" of SDD §6.2. */
  readonly allowed: ReadonlySet<string>;
  readonly webAuthMode: 'cookie' | 'bearer';
}

export class ConfigError extends Error {
  constructor(message: string) {
    super(message);
    this.name = 'ConfigError';
  }
}

const LOCAL_HOSTS = new Set(['localhost', '127.0.0.1', '[::1]']);

/** Parse and normalise one `scheme://host[:port]` origin. Throws ConfigError when invalid. */
export function normaliseOrigin(raw: string, opts: { allowLocalHttp: boolean }): string {
  const value = raw.trim();
  if (value === '' || value.includes('*')) throw new ConfigError(`invalid origin "${raw}": wildcards are not allowed`);
  let url: URL;
  try {
    url = new URL(value);
  } catch {
    throw new ConfigError(`invalid origin "${raw}": not a URL`);
  }
  const isLocal = LOCAL_HOSTS.has(url.hostname);
  if (url.protocol !== 'https:' && !(url.protocol === 'http:' && isLocal && opts.allowLocalHttp)) {
    throw new ConfigError(`invalid origin "${raw}": must be https (http only for localhost in development/test)`);
  }
  if (value.endsWith('/') || url.username || url.password || url.search || url.hash || url.pathname !== '/') {
    throw new ConfigError(`invalid origin "${raw}": must be exactly scheme://host[:port]`);
  }
  return url.origin; // URL lowercases scheme/host and drops default ports
}

export function parseOriginConfig(
  env: Pick<Env, 'ENVIRONMENT' | 'API_ORIGIN' | 'APP_ORIGINS' | 'WEB_AUTH_MODE' | 'SMOKE_ENABLED'>,
): OriginConfig {
  const allowLocalHttp = env.ENVIRONMENT === 'development' || env.ENVIRONMENT === 'test';
  const apiOrigin = normaliseOrigin(env.API_ORIGIN, { allowLocalHttp });
  const appOrigins = new Set<string>();
  for (const part of env.APP_ORIGINS.split(',')) {
    if (part.trim() === '') continue;
    const o = normaliseOrigin(part, { allowLocalHttp });
    if (o === apiOrigin) throw new ConfigError(`APP_ORIGINS must not contain API_ORIGIN (${o})`);
    appOrigins.add(o);
  }
  const mode: string = env.WEB_AUTH_MODE; // untrusted var despite the narrow type
  if (mode !== 'cookie' && mode !== 'bearer') {
    throw new ConfigError(`WEB_AUTH_MODE must be "cookie" or "bearer"`);
  }
  if (env.ENVIRONMENT === 'production' && env.SMOKE_ENABLED === '1') {
    throw new ConfigError('SMOKE_ENABLED=1 is forbidden in production');
  }
  return { apiOrigin, appOrigins, allowed: new Set([apiOrigin, ...appOrigins]), webAuthMode: env.WEB_AUTH_MODE };
}

const cache = new WeakMap<object, OriginConfig | ConfigError>();

/** Memoised per env object (one per isolate). Returns the ConfigError instead of throwing. */
export function getOriginConfig(env: Env): OriginConfig | ConfigError {
  let hit = cache.get(env);
  if (hit === undefined) {
    try {
      hit = parseOriginConfig(env);
    } catch (e) {
      hit = e instanceof ConfigError ? e : new ConfigError(String(e));
    }
    cache.set(env, hit);
  }
  return hit;
}
