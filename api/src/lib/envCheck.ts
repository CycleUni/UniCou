/**
 * Production configuration warnings (SDD §4.3). Unlike the fail-closed checks of middleware/config.ts these never
 * stop a request: a setting that is missing or still a placeholder is logged once per isolate (level fatal, so alerting
 * catches it) and listed for platform admins in GET /health. Messages name the setting, never its value.
 */
import type { Env } from '../env';
import { log } from './log';
import { ConfigError, getOriginConfig } from './origins';
import { POLICY } from './policy';

export function configWarnings(env: Env): string[] {
  if (env.ENVIRONMENT !== 'production') return [];
  const warnings: string[] = [];
  if (env.SECRET_KEY === undefined || env.SECRET_KEY.length < POLICY.SECRET_KEY_MIN_LEN) {
    warnings.push(`SECRET_KEY is missing or shorter than ${POLICY.SECRET_KEY_MIN_LEN} characters (sign-in is unavailable)`);
  }
  // A var that was never set is undefined at runtime whatever the type says.
  // eslint-disable-next-line @typescript-eslint/no-unnecessary-condition
  const siteKey = env.TURNSTILE_SITE_KEY?.trim() ?? '';
  if (siteKey === '' || siteKey.includes('TODO_')) {
    warnings.push('TURNSTILE_SITE_KEY is empty or still a TODO_ placeholder (Turnstile cannot render)');
  }
  const cfg = getOriginConfig(env);
  if (cfg instanceof ConfigError) warnings.push(`APP_ORIGINS / WEB_AUTH_MODE / SMOKE_ENABLED: ${cfg.message}`);
  return warnings;
}

const logged = new WeakSet<object>();

/** Log [configWarnings] once per env object (one per isolate). Never throws. */
export function logConfigWarningsOnce(env: Env): void {
  if (logged.has(env)) return;
  logged.add(env);
  try {
    for (const warning of configWarnings(env)) log('fatal', { msg: 'configuration warning', warning });
  } catch {
    // A diagnostic must not take a request down.
  }
}
